import AppKit
import SwiftUI
import UniformTypeIdentifiers
import FangCore

struct PerformancePage: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    @Local private var splitAxes = false
    private var family: Family { mouse.product.family }
    private var settings: MouseSettings { model.settings(family) }

    var body: some View {
        Form {
            Section("DPI stages") {
                ForEach(settings.stages.indices, id: \.self) { i in
                    StageRow(number: i + 1, dpi: stage(i), family: family, split: splitAxes,
                             active: settings.activeStage == i,
                             activate: { model.edit(family) { $0.activeStage = i } },
                             remove: settings.stages.count > 1 ? { remove(i) } : nil)
                }
                HStack {
                    Button("Add stage") {
                        model.edit(family) { s in s.stages.append(s.stages.last ?? DPI(800)) }
                    }
                    .disabled(settings.stages.count >= 5)
                    Spacer()
                    Toggle("Separate X and Y", isOn: Binding(get: { splitAxes }, set: setSplit))
                }
            }
            if let hz = settings.pollingHz {
                Section("Polling rate") {
                    Picker("Reports per second", selection: Binding(get: { mouse.product.nearestRate(to: hz) },
                                                                    set: { v in model.edit(family) { $0.pollingHz = v } })) {
                        ForEach(mouse.product.rates, id: \.self) { Text("\($0) Hz").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if mouse.product.extendedPolling {
                        Text("Rates above 1000 Hz drain the battery much faster and use more processor time on the Mac.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if hz > 1000 {
                        Text("This connection goes up to 1000 Hz. The profile keeps \(hz) Hz for the dongle.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            DynamicSection(family: family)
            Section("Pointer speed in macOS") {
                HStack {
                    Text("macOS adds its own speed and acceleration on top of DPI.")
                    Spacer()
                    Button("Open Mouse settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Mouse-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            splitAxes = settings.stages.contains { $0.x != $0.y }
            model.watchDPI = true
        }
        .onDisappear { model.watchDPI = false }
    }

    private func stage(_ i: Int) -> Binding<DPI> {
        Binding(get: { settings.stages.indices.contains(i) ? settings.stages[i] : DPI(800) },
                set: { v in model.edit(family) { if $0.stages.indices.contains(i) { $0.stages[i] = v } } })
    }

    private func remove(_ i: Int) {
        model.edit(family) { s in
            s.stages.remove(at: i)
            if s.activeStage > i || s.activeStage >= s.stages.count { s.activeStage = max(s.activeStage - 1, 0) }
        }
    }

    private func setSplit(_ on: Bool) {
        splitAxes = on
        if !on { model.edit(family) { s in s.stages = s.stages.map { DPI($0.x) } } }
    }
}

struct StageRow: View {
    let number: Int
    @Binding var dpi: DPI
    let family: Family
    let split: Bool
    let active: Bool
    let activate: () -> Void
    let remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Button(action: activate) {
                Image(systemName: active ? "largecircle.fill.circle" : "circle").foregroundStyle(active ? Theme.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Use this stage now")
            .accessibilityLabel(active ? "Stage \(number), in use" : "Use stage \(number)")
            Text("Stage \(number)").frame(width: 60, alignment: .leading)
            DPIField(label: split ? "X" : "", value: Binding(get: { dpi.x }, set: { dpi = split ? DPI($0, dpi.y) : DPI($0) }), family: family)
            if split {
                DPIField(label: "Y", value: Binding(get: { dpi.y }, set: { dpi = DPI(dpi.x, $0) }), family: family)
            }
            if let remove {
                Button(action: remove) { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove stage \(number)")
            }
        }
    }
}

struct DPIField: View {
    let label: String
    @Binding var value: Int
    let family: Family

    var body: some View {
        HStack(spacing: 8) {
            if !label.isEmpty { Text(label).foregroundStyle(.secondary) }
            // The slider is logarithmic, so the everyday range isn't squeezed into one end.
            Slider(value: Binding(get: { log(Double(value)) }, set: { v in
                let raw = exp(v)
                let step: Double = raw < 3000 ? 50 : 100
                value = family.clampDPI(Int((raw / step).rounded() * step))
            }), in: log(100.0)...log(Double(family.maxDPI)))
            .accessibilityLabel("\(label) DPI")
            TextField("", value: Binding(get: { value }, set: { value = family.clampDPI($0) }), format: .number.grouping(.never))
                .frame(width: 64)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
        }
    }
}

struct SensorPage: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    private var family: Family { mouse.product.family }

    var body: some View {
        Form {
            if let t = model.settings(family).tracking {
                Section("Smart tracking") {
                    Toggle("Set lift-off and landing separately", isOn: Binding(get: { t.asymmetric }, set: { on in
                        set(Tracking(asymmetric: on, level: t.level, lift: t.lift, landing: t.landing))
                    }))
                    if t.asymmetric {
                        LevelSlider(title: "Lift-off", value: t.lift, range: 2...26) { set(t.with(lift: $0)) }
                        LevelSlider(title: "Landing", value: t.landing, range: 1...25) { set(t.with(landing: $0)) }
                        Text("Lift-off is the height where tracking stops when you raise the mouse. Landing is where it starts again, and is always lower.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Picker("Lift-off distance", selection: Binding(get: { t.level }, set: { l in
                            set(Tracking(asymmetric: false, level: l, lift: t.lift, landing: t.landing))
                        })) {
                            ForEach(Tracking.Level.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text("Low stops tracking soonest when you lift the mouse.").font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("This mouse didn't report any lift-off settings.")
            }
            RotationSection(family: family)
        }
        .formStyle(.grouped)
    }

    private func set(_ t: Tracking) { model.edit(family) { $0.tracking = t } }
}

struct RotationSection: View {
    @EnvironmentObject private var model: AppModel
    let family: Family

    var body: some View {
        if let angle = model.settings(family).rotation {
            Section("Rotation") {
                HStack {
                    Slider(value: degrees, in: -30.0...30.0).accessibilityLabel("Rotation")
                    Text("\(angle)°").frame(width: 40, alignment: .trailing)
                    Button("Reset") { set(0) }.disabled(angle == 0)
                }
                Text("Corrects for holding the mouse at an angle, so that a straight swipe moves the pointer straight.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var degrees: Binding<Double> {
        Binding<Double>(get: { Double(model.settings(family).rotation ?? 0) }, set: { v in set(Int(v.rounded())) })
    }
    private func set(_ n: Int) { model.edit(family) { $0.rotation = n } }
}

struct DynamicSection: View {
    @EnvironmentObject private var model: AppModel
    let family: Family

    var body: some View {
        if let d = model.settings(family).dynamic {
            Section("Dynamic sensitivity") {
                Toggle("Change sensitivity with movement speed", isOn: on)
                if d.on {
                    Picker("Curve", selection: mode) {
                        ForEach(DynamicSensitivity.Mode.allCases, id: \.self) { (m: DynamicSensitivity.Mode) in
                            Text(m.name).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    if d.mode == .custom {
                        ForEach(DynamicSensitivity.speeds.indices, id: \.self) { (i: Int) in
                            point(i, d.multipliers[i])
                        }
                    }
                }
            }
        }
    }

    private func point(_ i: Int, _ value: Double) -> some View {
        HStack {
            Text(i == 0 ? "Slowest" : "Speed \(DynamicSensitivity.speeds[i])").frame(width: 80, alignment: .leading)
            Slider(value: multiplier(i), in: DynamicSensitivity.range).accessibilityLabel("Multiplier at speed \(DynamicSensitivity.speeds[i])")
            Text(String(format: "× %.2f", value)).frame(width: 60, alignment: .trailing)
        }
    }

    private var current: DynamicSensitivity { model.settings(family).dynamic ?? DynamicSensitivity() }
    private func change(_ edit: (inout DynamicSensitivity) -> Void) {
        var d = current
        edit(&d)
        model.edit(family) { $0.dynamic = d }
    }
    private var on: Binding<Bool> { Binding<Bool>(get: { current.on }, set: { v in change { $0.on = v } }) }
    private var mode: Binding<DynamicSensitivity.Mode> {
        Binding<DynamicSensitivity.Mode>(get: { current.mode }, set: { v in change { $0.mode = v } })
    }
    private func multiplier(_ i: Int) -> Binding<Double> {
        Binding<Double>(get: { current.multipliers[i] }, set: { v in change { $0.multipliers[i] = (v * 20).rounded() / 20 } })
    }
}

struct LevelSlider: View {
    let title: String
    let value: Int
    let range: ClosedRange<Double>
    let change: (Int) -> Void

    var body: some View {
        HStack {
            Text(title).frame(width: 70, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { change(Int($0.rounded())) }), in: range)
                .accessibilityLabel(title)
            Text("\(value)").frame(width: 28, alignment: .trailing)
        }
    }
}

struct PowerPage: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    @Local private var confirmRestore = false
    private var family: Family { mouse.product.family }
    private var settings: MouseSettings { model.settings(family) }

    var body: some View {
        Form {
            batterySection
            savingSection
            dongleSection
            Section("App") {
                Toggle("Open Fang at login", isOn: opensAtLogin)
            }
            mouseSection
        }
        .formStyle(.grouped)
        .alert("Restore the original settings?", isPresented: $confirmRestore) {
            Button("Restore") { restore() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They're added as a new profile, and your other profiles stay as they are.")
        }
    }

    private var batterySection: some View {
        Section("Battery") {
            HStack {
                Text(mouse.power?.charging == true ? "Charging" : "Charge")
                Spacer()
                if let p = mouse.power { BatteryLabel(power: p) }
            }
            Toggle("Notify me at 20%", isOn: alerts)
        }
    }

    private var savingSection: some View {
        Section("Saving power") {
            if settings.sleepSeconds != nil {
                Picker("Sleep after", selection: sleepMinutes) {
                    ForEach(Array(1...15), id: \.self) { (n: Int) in
                        Text(minutes(n)).tag(n)
                    }
                }
            }
            if let low = settings.lowPowerPercent {
                HStack {
                    Text("Low power mode below")
                    Slider(value: lowPower, in: 5.0...100.0)
                        .accessibilityLabel("Low power mode threshold")
                    Text("\(low)%").frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder private var dongleSection: some View {
        if mouse.product.dongleLight, settings.dongleLight != nil {
            Section("Dongle light") {
                Picker("Shows", selection: dongleLight) {
                    Text("Connection").tag(1)
                    Text("Battery level").tag(2)
                    Text("Battery warnings only").tag(3)
                }
            }
        }
    }

    private var mouseSection: some View {
        Section("This mouse") {
            row("Firmware", mouse.firmware)
            row("Serial number", mouse.serial)
            HStack {
                Text("Put back the settings it had before Fang first connected.")
                Spacer()
                Button("Restore…") { confirmRestore = true }.disabled(model.original(for: mouse) == nil)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.isEmpty ? "Not reported" : value).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func minutes(_ n: Int) -> String { n == 1 ? "1 minute" : "\(n) minutes" }

    private var alerts: Binding<Bool> {
        Binding<Bool>(get: { model.config.lowBatteryAlert }, set: { on in model.editConfig { $0.lowBatteryAlert = on } })
    }
    private var opensAtLogin: Binding<Bool> {
        Binding<Bool>(get: { model.opensAtLogin }, set: { on in model.opensAtLogin = on })
    }
    private var sleepMinutes: Binding<Int> {
        Binding<Int>(get: {
            let seconds: Int = settings.sleepSeconds ?? 300
            return max(1, (seconds + 30) / 60)
        }, set: { n in model.edit(family) { $0.sleepSeconds = n * 60 } })
    }
    private var lowPower: Binding<Double> {
        Binding<Double>(get: { Double(settings.lowPowerPercent ?? 5) }, set: { v in
            let steps: Int = Int((v / 5).rounded())
            model.edit(family) { $0.lowPowerPercent = steps * 5 }
        })
    }
    private var dongleLight: Binding<Int> {
        Binding<Int>(get: { settings.dongleLight ?? 1 }, set: { v in model.edit(family) { $0.dongleLight = v } })
    }

    private func restore() {
        guard let original = model.original(for: mouse) else { return }
        model.editBook(family) { $0.add(Profile(name: "Original settings", settings: original)) }
    }
}

struct ProfilesPage: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    @Local private var confirmDelete = false
    private var family: Family { mouse.product.family }

    var body: some View {
        if let book = model.config[family] {
            Form {
                listSection(book)
                selectedSection(book.active)
                Section("Switching") {
                    Toggle("Switch profiles with the app in front", isOn: autoSwitch)
                }
            }
            .formStyle(.grouped)
            .alert("Delete \(book.active.name)?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { delete() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can't be undone.")
            }
        }
    }

    private func listSection(_ book: ProfileBook) -> some View {
        Section("Profiles for the \(family.name)") {
            ForEach(book.profiles) { (p: Profile) in
                row(p, active: p.id == book.activeID)
            }
            HStack {
                Button("Duplicate") { duplicate(book.active) }
                Button("Import…") { model.importProfile(family) }
                Button("Export…") { model.exportProfile(family) }
                Spacer()
                Button("Delete", role: .destructive) { confirmDelete = true }.disabled(book.profiles.count < 2)
            }
        }
    }

    private func row(_ p: Profile, active: Bool) -> some View {
        HStack {
            Button { choose(p.id) } label: {
                Image(systemName: active ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(active ? Theme.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Use \(p.name)")
            Text(p.name)
            Spacer()
            Text(appNames(p)).foregroundStyle(.secondary)
        }
    }

    private func selectedSection(_ profile: Profile) -> some View {
        Section("Selected profile") {
            TextField("Name", text: name)
            ForEach(profile.apps, id: \.self) { (app: Profile.LinkedApp) in
                HStack {
                    Text(app.name)
                    Spacer()
                    Button("Unlink") { unlink(app) }.controlSize(.small)
                }
            }
            Button("Link an app…") { linkApp() }
            Text("A linked profile turns on while its app is in front. The profile you picked comes back afterwards.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var name: Binding<String> {
        Binding<String>(get: { model.config[family]?.active.name ?? "" },
                        set: { v in model.editBook(family) { $0.active.name = v } })
    }
    private var autoSwitch: Binding<Bool> {
        Binding<Bool>(get: { model.config.autoSwitch }, set: { on in model.editConfig { $0.autoSwitch = on } })
    }

    private func appNames(_ p: Profile) -> String {
        let names: [String] = p.apps.map { $0.name }
        return names.joined(separator: ", ")
    }
    private func choose(_ id: UUID) { model.editBook(family) { $0.choose(id) } }
    private func delete() { model.editBook(family) { $0.remove($0.activeID) } }
    private func duplicate(_ profile: Profile) {
        var copy = profile
        copy.id = UUID()
        copy.apps = []
        model.editBook(family) { $0.add(copy) }
    }
    private func unlink(_ app: Profile.LinkedApp) {
        model.editBook(family) { book in book.active.apps.removeAll { $0 == app } }
    }
    private func linkApp() {
        guard let url = chooseApplication(), let id = Bundle(url: url)?.bundleIdentifier else { return }
        let app = Profile.LinkedApp(bundleID: id, name: url.deletingPathExtension().lastPathComponent)
        model.editBook(family) { $0.link(app, to: $0.activeID) }
    }
}

func chooseApplication() -> URL? {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = false
    return panel.runModal() == .OK ? panel.url : nil
}
