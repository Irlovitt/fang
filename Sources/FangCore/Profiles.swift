import Foundation

public struct Profile: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var settings: MouseSettings
    public var apps: [LinkedApp]

    public struct LinkedApp: Codable, Equatable, Hashable {
        public var bundleID: String
        public var name: String
        public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
    }
    public init(id: UUID = UUID(), name: String, settings: MouseSettings, apps: [LinkedApp] = []) {
        self.id = id; self.name = name; self.settings = settings; self.apps = apps
    }
}

/// The profiles of one mouse model.
public struct ProfileBook: Codable, Equatable {
    public private(set) var profiles: [Profile]
    /// The profile in use now.
    public private(set) var activeID: UUID
    /// The one the user picked, which returns when no linked app is in front.
    public private(set) var chosenID: UUID

    public init(first: Profile) {
        profiles = [first]; activeID = first.id; chosenID = first.id
    }

    public var active: Profile {
        get { profiles.first { $0.id == activeID } ?? profiles[0] }
        set { if let i = profiles.firstIndex(where: { $0.id == newValue.id }) { profiles[i] = newValue } }
    }

    public mutating func fillGaps(from settings: MouseSettings) {
        for i in profiles.indices { profiles[i].settings.fillGaps(from: settings) }
    }

    public mutating func choose(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeID = id; chosenID = id
    }

    public mutating func chooseNext() {
        let i = profiles.firstIndex { $0.id == activeID } ?? 0
        choose(profiles[(i + 1) % profiles.count].id)
    }

    /// Returns true when the active profile changed.
    @discardableResult
    public mutating func frontAppChanged(to bundleID: String?) -> Bool {
        let match = profiles.first { p in p.apps.contains { $0.bundleID == bundleID } }
        let next = match?.id ?? chosenID
        defer { activeID = next }
        return next != activeID
    }

    public mutating func add(_ profile: Profile) {
        var p = profile
        if profiles.contains(where: { $0.id == p.id }) { p.id = UUID() }
        let base = p.name
        var n = 2
        while profiles.contains(where: { $0.name == p.name }) { p.name = "\(base) \(n)"; n += 1 }
        profiles.append(p)
        choose(p.id)
    }

    public mutating func remove(_ id: UUID) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        if chosenID == id { chosenID = profiles[0].id }
        if activeID == id { activeID = chosenID }
    }

    /// An app belongs to one profile at most.
    public mutating func link(_ app: Profile.LinkedApp, to id: UUID) {
        for i in profiles.indices {
            profiles[i].apps.removeAll { $0.bundleID == app.bundleID }
            if profiles[i].id == id { profiles[i].apps.append(app) }
        }
    }
}

public struct Configuration: Codable, Equatable {
    public var version = 1
    public var books: [String: ProfileBook] = [:]      // by Family.rawValue
    public var macros: [Macro] = []
    /// Each mouse's settings as they were before the app first changed anything, by serial number.
    public var originals: [String: MouseSettings] = [:]
    public var autoSwitch = true
    public var lowBatteryAlert = true
    public init() {}

    public subscript(family: Family) -> ProfileBook? {
        get { books[family.rawValue] }
        set { books[family.rawValue] = newValue }
    }
}

/// A profile saved as a file, with the macros it needs.
public struct ProfileFile: Codable {
    public var family: Family
    public var profile: Profile
    public var macros: [Macro]

    public init(family: Family, profile: Profile, macros all: [Macro]) {
        self.family = family
        self.profile = profile
        let used = profile.settings.buttons.compactMap { b -> UUID? in
            if case .app(.macro(let id)) = b.action { return id } else { return nil }
        }
        macros = all.filter { used.contains($0.id) }
    }
}

public enum Sensitivity {
    /// Both mice travelled the same distance. Returns the DPI at which `mouse` matches `reference`.
    public static func match(dpi: Int, counts: Double, referenceCounts: Double, family: Family) -> Int? {
        guard counts > 0, referenceCounts > 0 else { return nil }
        let value = Double(dpi) * referenceCounts / counts
        guard value.isFinite, value < 1_000_000 else { return nil }
        return family.clampDPI(Int(value.rounded()))
    }
}
