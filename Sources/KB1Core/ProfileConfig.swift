import Foundation

/// A global default profile (`bundleIdentifier == nil`) or an application-specific override profile.
public struct AppProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// `nil` means the global default fallback profile.
    public var bundleIdentifier: String?
    public var isEnabled: Bool
    public var mappings: [KB1Control: KB1Action]
    /// Optional per-app lighting override applied live to RAM when this app becomes frontmost.
    public var lightingOverride: LightingPreset?

    public init(
        id: UUID = UUID(),
        name: String,
        bundleIdentifier: String?,
        isEnabled: Bool = true,
        mappings: [KB1Control: KB1Action],
        lightingOverride: LightingPreset? = nil
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.isEnabled = isEnabled
        self.mappings = mappings
        self.lightingOverride = lightingOverride
    }

    public var isDefaultProfile: Bool {
        bundleIdentifier == nil
    }

    public func action(for control: KB1Control) -> KB1Action {
        if let action = mappings[control] {
            return action
        }
        return isDefaultProfile ? Self.factoryDefaultAction(for: control) : .inheritDefault
    }

    public mutating func setAction(_ action: KB1Action, for control: KB1Control) {
        mappings[control] = action
    }

    public static func factoryDefaultAction(for control: KB1Control) -> KB1Action {
        switch control {
        case .leftKey: .systemMedia(.previousTrack)
        case .middleKey: .systemMedia(.playPause)
        case .rightKey: .systemMedia(.nextTrack)
        case .knobCCW: .systemMedia(.volumeDown)
        case .knobCW: .systemMedia(.volumeUp)
        case .knobPress: .systemMedia(.mute)
        }
    }

    public static func makeDefault() -> AppProfile {
        var map: [KB1Control: KB1Action] = [:]
        for control in KB1Control.allCases {
            map[control] = factoryDefaultAction(for: control)
        }
        return AppProfile(
            name: "默认配置",
            bundleIdentifier: nil,
            isEnabled: true,
            mappings: map
        )
    }

    public static func makeAppProfile(name: String, bundleIdentifier: String) -> AppProfile {
        var map: [KB1Control: KB1Action] = [:]
        for control in KB1Control.allCases {
            map[control] = .inheritDefault
        }
        return AppProfile(
            name: name,
            bundleIdentifier: bundleIdentifier,
            isEnabled: true,
            mappings: map,
            lightingOverride: nil
        )
    }
}

/// Resolution result indicating which concrete action should execute and which profile supplied it.
public struct ResolvedAction: Equatable, Sendable {
    public let action: KB1Action
    public let sourceProfileName: String
    public let inheritedFromDefault: Bool

    public init(action: KB1Action, sourceProfileName: String, inheritedFromDefault: Bool) {
        self.action = action
        self.sourceProfileName = sourceProfileName
        self.inheritedFromDefault = inheritedFromDefault
    }
}

/// Top-level persisted configuration for kb1.
public struct KB1Config: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public var version: Int
    public var interceptionEnabled: Bool
    public var previewOnlyInConfigWindow: Bool
    public var defaultProfile: AppProfile
    public var appProfiles: [AppProfile]
    /// Global lighting preset applied when connected or when switching to apps without an override.
    public var globalLighting: LightingPreset
    /// When true, kb1 pushes `globalLighting` (or per-app lighting override) to hardware RAM automatically.
    public var autoSyncLighting: Bool

    public init(
        version: Int = KB1Config.currentVersion,
        interceptionEnabled: Bool = true,
        previewOnlyInConfigWindow: Bool = true,
        defaultProfile: AppProfile = .makeDefault(),
        appProfiles: [AppProfile] = [],
        globalLighting: LightingPreset = LightingPreset(),
        autoSyncLighting: Bool = false
    ) {
        self.version = version
        self.interceptionEnabled = interceptionEnabled
        self.previewOnlyInConfigWindow = previewOnlyInConfigWindow
        self.defaultProfile = defaultProfile
        self.appProfiles = appProfiles
        self.globalLighting = globalLighting
        self.autoSyncLighting = autoSyncLighting
    }

    enum CodingKeys: String, CodingKey {
        case version
        case interceptionEnabled
        case previewOnlyInConfigWindow
        case defaultProfile
        case appProfiles
        case globalLighting
        case autoSyncLighting
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        interceptionEnabled = try c.decodeIfPresent(Bool.self, forKey: .interceptionEnabled) ?? true
        previewOnlyInConfigWindow = try c.decodeIfPresent(Bool.self, forKey: .previewOnlyInConfigWindow) ?? true
        defaultProfile = try c.decodeIfPresent(AppProfile.self, forKey: .defaultProfile) ?? .makeDefault()
        appProfiles = try c.decodeIfPresent([AppProfile].self, forKey: .appProfiles) ?? []
        globalLighting = try c.decodeIfPresent(LightingPreset.self, forKey: .globalLighting) ?? LightingPreset()
        autoSyncLighting = try c.decodeIfPresent(Bool.self, forKey: .autoSyncLighting) ?? false
    }

    /// Returns the enabled app-specific profile matching `bundleIdentifier`, if any.
    public func matchingAppProfile(for bundleIdentifier: String?) -> AppProfile? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return nil
        }
        return appProfiles.first { profile in
            profile.isEnabled && profile.bundleIdentifier == bundleIdentifier
        }
    }

    /// Resolves the concrete action for `control` given the frontmost app's bundle identifier.
    public func resolve(control: KB1Control, frontmostBundleID: String?) -> ResolvedAction {
        if let appProfile = matchingAppProfile(for: frontmostBundleID) {
            let overrideAction = appProfile.action(for: control)
            if overrideAction != .inheritDefault {
                return ResolvedAction(
                    action: overrideAction,
                    sourceProfileName: appProfile.name,
                    inheritedFromDefault: false
                )
            }
        }

        let fallback = defaultProfile.action(for: control)
        let concrete = fallback == .inheritDefault
            ? AppProfile.factoryDefaultAction(for: control)
            : fallback

        return ResolvedAction(
            action: concrete,
            sourceProfileName: defaultProfile.name,
            inheritedFromDefault: matchingAppProfile(for: frontmostBundleID) != nil
        )
    }

    /// Resolves the lighting preset to apply for the frontmost app, or `nil` if lighting shouldn't be changed.
    public func resolveLighting(frontmostBundleID: String?) -> LightingPreset? {
        if let appProfile = matchingAppProfile(for: frontmostBundleID),
           let override = appProfile.lightingOverride {
            return override
        }
        return autoSyncLighting ? globalLighting : nil
    }
}

/// Persistence helper for loading/saving `KB1Config` JSON safely (atomic write).
public enum KB1ConfigStore {
    public static func defaultConfigURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("kb1", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    public static func load(from url: URL = defaultConfigURL()) -> KB1Config {
        guard let data = try? Data(contentsOf: url) else {
            return KB1Config()
        }
        let decoder = JSONDecoder()
        if let config = try? decoder.decode(KB1Config.self, from: data) {
            return config
        }
        return KB1Config()
    }

    public static func save(_ config: KB1Config, to url: URL = defaultConfigURL()) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: url, options: .atomic)
    }
}
