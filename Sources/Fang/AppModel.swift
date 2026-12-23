import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications
import FangCore

/// Everything the interface shows about one connected mouse.
struct Mouse: Identifiable {
    enum Status: Equatable {
        case connecting, ready, asleep, needsPermission
        case failed(String)
    }
    let id: String
    let product: Product
    var status: Status = .connecting
    var power: Power?
    var firmware = ""
    var serial = ""
    var issues: [String] = []
    var name: String { product.family.name }
}

/// The connection to one mouse. `held` is only touched on `queue`.
private final class Link {
    let queue = DispatchQueue(label: "fang.mouse", qos: .userInitiated)
    var makeTransport: () throws -> Transport
    let product: Product
    var session: MouseSession?
    var held: MouseSettings?
    var serial = ""
    var busy = false          // main thread only

    init(product: Product, makeTransport: @escaping () throws -> Transport) {
        self.product = product
        self.makeTransport = makeTransport
    }
}

/// Used from the main thread. Slow mouse traffic runs on each Link's queue.
final class AppModel: ObservableObject {
    @Published private(set) var mice: [Mouse] = []
    @Published private(set) var config = Configuration()
    @Published var selectedID: String?
    @Published var message: String?
    @Published private(set) var canPost = Player.allowed
    @Published private(set) var demo = CommandLine.arguments.contains("--demo")

    let movement = MovementMonitor()
    private var links: [String: Link] = [:]
    private let hotKeys = HotKeys()
    private let player = Player()
    private var pendingApply: [Family: DispatchWorkItem] = [:]
    private var pendingSave: DispatchWorkItem?
    private var timer: Timer?
    private var ticks = 0
    private var warned: Set<String> = []
    private var canSave = true
    var watchDPI = false

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Fang", isDirectory: true)
    private static let file = folder.appendingPathComponent("config.json")

    init() {
        load()
        hotKeys.pressed = { [weak self] in self?.trigger($0, down: true) }
        hotKeys.released = { [weak self] in self?.trigger($0, down: false) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontApp(app?.bundleIdentifier)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.player.stopAll()
            self?.saveNow()
        }
        tick()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refreshHotKeys()
    }

    // MARK: Connecting

    var selected: Mouse? { mice.first { $0.id == selectedID } ?? mice.first }

    private func update(_ id: String, _ change: (inout Mouse) -> Void) {
        guard let i = mice.firstIndex(where: { $0.id == id }) else { return }
        change(&mice[i])
    }

    private func tick() {
        ticks += 1
        if canPost != Player.allowed { canPost = Player.allowed }
        if !demo { scan() }
        for mouse in mice {
            guard let link = links[mouse.id], !link.busy else { continue }
            switch mouse.status {
            case .ready:
                // Every 10 seconds, so plugging in a charger shows up quickly.
                if ticks % 5 == 0 { readPower(mouse.id) } else if watchDPI { readStage(mouse.id) }
            case .asleep, .needsPermission, .failed:
                connect(mouse.id)
            case .connecting: break
            }
        }
    }

    private func scan() {
        let found = FoundMouse.scan()
        let ids = Set(found.map(\.id))
        for gone in mice where !ids.contains(gone.id) { links[gone.id] = nil; warned.remove(gone.id) }
        if mice.contains(where: { !ids.contains($0.id) }) { mice.removeAll { !ids.contains($0.id) } }
        for f in found {
            let open: () throws -> Transport = { try HIDTransport(f.device) }
            if let link = links[f.id] {
                // After a quick replug the old device handle is dead, so the next connection uses this one.
                link.queue.async { link.makeTransport = open }
            } else {
                Log.shared.add("found \(f.id), feature report \(hidInt(f.device, "MaxFeatureReportSize")), usage \(hidInt(f.device, "PrimaryUsagePage"))/\(hidInt(f.device, "PrimaryUsage"))")
                add(f.id, f.product, open)
            }
        }
    }

    private func add(_ id: String, _ product: Product, _ makeTransport: @escaping () throws -> Transport) {
        links[id] = Link(product: product, makeTransport: makeTransport)
        mice.append(Mouse(id: id, product: product))
        if selectedID == nil { selectedID = id }
        connect(id)
    }

    func stopDemo() {
        demo = false
        mice = []; links = [:]; selectedID = nil
        config = Configuration()
        canSave = true
        load()
        refreshHotKeys()
        tick()
    }

    func startDemo() {
        if !demo { saveNow() }
        demo = true
        config = Configuration()
        for pid in [0xA6, 0xC1] {
            guard let p = Product.find(pid) else { continue }
            let sim = SimulatedMouse(product: p)
            add("demo-\(pid)", p) { sim }
        }
        selectedID = mice.first?.id
    }

    private func run(_ id: String, _ work: @escaping (Link) throws -> Void) {
        guard let link = links[id] else { return }
        link.busy = true
        link.queue.async {
            var failure: Error?
            do { try work(link) } catch {
                failure = error
                switch error as? MouseError {
                case .asleep, .badAnswer: break
                default: link.session = nil
                }
            }
            DispatchQueue.main.async {
                link.busy = false
                if let failure { self.failed(id, failure) }
            }
        }
    }

    private func failed(_ id: String, _ error: Error) {
        Log.shared.add("\(id): \(error)")
        let status: Mouse.Status
        switch error as? MouseError {
        case .needsPermission: status = .needsPermission
        case .asleep: status = .asleep
        case .badAnswer: status = .failed("The mouse sent a reply Fang doesn't understand.")
        case .disconnected: status = .failed("The mouse was disconnected.")
        case .io(let code): status = .failed("macOS reported USB error 0x\(String(UInt32(bitPattern: code), radix: 16)).")
        default: status = .failed("The mouse didn't accept the request.")
        }
        update(id) { if $0.status != status { $0.status = status } }
    }

    private func connect(_ id: String) {
        run(id) { link in
            if link.session == nil {
                let session = MouseSession(product: link.product, transport: try link.makeTransport())
                let pid = String(link.product.pid, radix: 16)
                session.log = { Log.shared.add("[\(pid)] " + $0) }
                link.session = session
            }
            guard let session = link.session else { return }
            // Power first: it is the quickest way to tell whether the mouse is awake.
            let power = try session.power()
            let serial = (try? session.serial()) ?? ""
            let firmware = (try? session.firmware()) ?? ""
            let settings = try session.readSettings()
            link.held = settings
            link.serial = serial
            DispatchQueue.main.async { self.connected(id, link.product, settings, power, serial, firmware) }
        }
    }

    private func connected(_ id: String, _ product: Product, _ settings: MouseSettings, _ power: Power, _ serial: String, _ firmware: String) {
        update(id) {
            $0.status = .ready; $0.power = power; $0.serial = serial; $0.firmware = firmware; $0.issues = []
        }
        Log.shared.add("\(id): connected, firmware \(firmware), \(settings)")
        // The first time, the app copies the mouse. After that the mouse follows the app's profile.
        let key = originalKey(product.family, serial)
        // Anything an earlier version of Fang couldn't read, it couldn't change either, so it is still original.
        if config.originals[key] == nil { config.originals[key] = settings } else { config.originals[key]?.fillGaps(from: settings) }
        if var book = config[product.family] {
            book.fillGaps(from: settings)
            config[product.family] = book
        } else {
            config[product.family] = ProfileBook(first: Profile(name: "Default", settings: settings))
        }
        settingsChanged(product.family)
        checkBattery(id)
    }

    private func originalKey(_ family: Family, _ serial: String) -> String { family.rawValue + "/" + serial }

    private func readPower(_ id: String) {
        run(id) { link in
            guard let power = try link.session?.power() else { return }
            DispatchQueue.main.async {
                self.update(id) { m in
                    if m.power?.charging != power.charging { Log.shared.add("\(id): \(power.charging ? "charging" : "not charging"), \(power.percent)%") }
                    m.power = power
                }
                self.checkBattery(id)
            }
        }
    }

    /// Follows the DPI button on the mouse.
    private func readStage(_ id: String) {
        run(id) { link in
            guard let now = try link.session?.stages(), let held = link.held,
                  now.stages == held.stages, now.active != held.activeStage else { return }
            link.held?.activeStage = now.active
            DispatchQueue.main.async {
                guard var book = self.config[link.product.family] else { return }
                book.active.settings.activeStage = now.active
                self.config[link.product.family] = book
                self.save()
            }
        }
    }

    private func checkBattery(_ id: String) {
        guard config.lowBatteryAlert, let mouse = mice.first(where: { $0.id == id }), let power = mouse.power else { return }
        if power.charging || power.percent > 20 { warned.remove(id); return }
        guard !demo, power.percent > 0, !warned.contains(id) else { return }
        warned.insert(id)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { allowed, _ in
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(mouse.name) battery is at \(power.percent)%"
            content.body = "Plug it in soon."
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    // MARK: Editing

    func settings(_ family: Family) -> MouseSettings { config[family]?.active.settings ?? MouseSettings() }

    func edit(_ family: Family, _ change: (inout MouseSettings) -> Void) {
        guard var book = config[family] else { return }
        change(&book.active.settings)
        guard book != config[family] else { return }
        config[family] = book
        settingsChanged(family)
    }

    func editBook(_ family: Family, _ change: (inout ProfileBook) -> Void) {
        guard var book = config[family] else { return }
        change(&book)
        guard book != config[family] else { return }
        config[family] = book
        settingsChanged(family)
    }

    func editConfig(_ change: (inout Configuration) -> Void) {
        change(&config)
        refreshHotKeys()
        save()
    }

    func binding<T>(_ family: Family, _ path: WritableKeyPath<MouseSettings, T>) -> Binding<T> {
        Binding(get: { self.settings(family)[keyPath: path] },
                set: { value in self.edit(family) { $0[keyPath: path] = value } })
    }

    private func settingsChanged(_ family: Family) {
        refreshHotKeys()
        save()
        // Waits for a pause in slider movement before writing to the mouse.
        pendingApply[family]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyNow(family) }
        pendingApply[family] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func applyNow(_ family: Family) {
        let wanted = settings(family)
        for mouse in mice where mouse.product.family == family && mouse.status == .ready {
            let id = mouse.id
            run(id) { link in
                guard let session = link.session, let held = link.held else { return }
                do {
                    let result = try session.apply(wanted, over: held)
                    link.held = result.settings
                    DispatchQueue.main.async { self.applied(id, family, wanted, result.settings, result.issues) }
                } catch {
                    // Stopped halfway, so what the mouse holds is unknown. Reconnecting reads it again.
                    link.held = nil
                    throw error
                }
            }
        }
    }

    private func applied(_ id: String, _ family: Family, _ wanted: MouseSettings, _ held: MouseSettings, _ issues: [ApplyIssue]) {
        for issue in issues { Log.shared.add("\(id): \(issue.message)") }
        update(id) { $0.issues = issues.map(\.message) }
        // Show what the mouse really holds, unless the user has changed something since.
        guard !issues.isEmpty, settings(family) == wanted, var book = config[family] else { return }
        for feature in Set(issues.map(\.feature)) {
            switch feature {
            case .dpi: book.active.settings.stages = held.stages; book.active.settings.activeStage = held.activeStage
            case .polling: book.active.settings.pollingHz = held.pollingHz
            case .tracking: book.active.settings.tracking = held.tracking
            case .rotation: book.active.settings.rotation = held.rotation
            case .dynamic: book.active.settings.dynamic = held.dynamic
            case .sleep: book.active.settings.sleepSeconds = held.sleepSeconds
            case .lowPower: book.active.settings.lowPowerPercent = held.lowPowerPercent
            case .dongleLight: book.active.settings.dongleLight = held.dongleLight
            case .buttons: for s in Slot.all { book.active.settings[s] = held[s] }
            }
        }
        config[family] = book
        refreshHotKeys()
        save()
    }

    func dismissIssues(_ id: String) { update(id) { $0.issues = [] } }

    func original(for mouse: Mouse) -> MouseSettings? { config.originals[originalKey(mouse.product.family, mouse.serial)] }

    // MARK: Profiles

    private func frontApp(_ bundleID: String?) {
        guard config.autoSwitch else { return }
        for family in Family.allCases { editBook(family) { $0.frontAppChanged(to: bundleID) } }
    }

    func exportProfile(_ family: Family) {
        guard let profile = config[family]?.active else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(profile.name).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try encode(ProfileFile(family: family, profile: profile, macros: config.macros)).write(to: url, options: .atomic) }
        catch { message = "The profile couldn't be saved: \(error.localizedDescription)" }
    }

    func importProfile(_ family: Family) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(ProfileFile.self, from: data) else {
            message = "\(url.lastPathComponent) isn't a Fang profile."
            return
        }
        guard file.family == family else {
            message = "This profile is for the \(file.family.name). Select that mouse first."
            return
        }
        guard file.profile.settings.hasLeftClick, !file.profile.settings.stages.isEmpty else {
            message = "This profile is damaged or has no left click, so it wasn't added."
            return
        }
        for m in file.macros where !config.macros.contains(where: { $0.id == m.id }) { config.macros.append(m) }
        editBook(family) { $0.add(file.profile) }
    }

    // MARK: Actions the app performs

    private func refreshHotKeys() {
        var wanted: Set<Trigger> = []
        for family in Family.allCases {
            let s = settings(family)
            for slot in Slot.all { if case .app = s.effective(slot) { wanted.insert(Trigger(family, slot)) } }
        }
        hotKeys.listen(for: wanted)
    }

    private func trigger(_ trigger: Trigger, down: Bool) {
        if !down { player.release(trigger); return }
        guard case .app(let action) = settings(trigger.family).effective(trigger.slot) else { return }
        if case .macro(let id) = action {
            guard let macro = config.macros.first(where: { $0.id == id }) else { return }
            if allowedToPost() { player.press(macro, trigger: trigger) }
            return
        }
        switch action {
        case .macro: break
        case .launch(let path):
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        case .website(let text):
            if let url = AppModel.webURL(text) { NSWorkspace.shared.open(url) }
        case .text(let text):
            if allowedToPost() { player.type(text) }
        case .profile(let id):
            editBook(trigger.family) { $0.choose(id) }
        case .nextProfile:
            editBook(trigger.family) { $0.chooseNext() }
        }
    }

    static func webURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let url = URL(string: t.contains("://") ? t : "https://" + t),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }

    private func allowedToPost() -> Bool {
        if Player.allowed { return true }
        Player.askPermission()
        return false
    }

    // MARK: Saving

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(value)
    }

    private func load() {
        guard !demo, FileManager.default.fileExists(atPath: AppModel.file.path) else {
            if demo { DispatchQueue.main.async { self.startDemo() } }
            return
        }
        do { config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: AppModel.file)) }
        catch {
            // Never overwrite a file that couldn't be read.
            let aside = AppModel.folder.appendingPathComponent("config-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            do {
                try FileManager.default.moveItem(at: AppModel.file, to: aside)
                message = "Your saved profiles couldn't be read. The file was kept as \(aside.lastPathComponent)."
            } catch { canSave = false; message = "Your saved profiles couldn't be read, so changes won't be saved this time." }
        }
    }

    private func save() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func saveNow() {
        guard canSave, !demo else { return }
        do {
            try FileManager.default.createDirectory(at: AppModel.folder, withIntermediateDirectories: true)
            try encode(config).write(to: AppModel.file, options: .atomic)
        } catch { message = "Your profiles couldn't be saved: \(error.localizedDescription)" }
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { message = "The login setting couldn't be changed. Move Fang to your Applications folder and try again." }
        }
    }
}
