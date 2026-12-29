import Foundation
import Testing
@testable import KB1Core

@Suite("KB1Core Tests")
struct KB1CoreTests {
    @Test("HIDReportParser decodes all six default FiiO KB1 controls and transitions")
    func parserDecodesAllSixControls() {
        var parser = HIDReportParser()

        for control in KB1Control.allCases {
            let usage = control.defaultConsumerUsage
            let pressReport: [UInt8] = [0x04, UInt8(usage & 0xFF), UInt8(usage >> 8)]
            let releaseReport: [UInt8] = [0x04, 0x00, 0x00]

            #expect(parser.parse(report: pressReport) == [.pressed(control)])
            // Duplicate report while held should not re-trigger press.
            #expect(parser.parse(report: pressReport) == [])
            #expect(parser.parse(report: releaseReport) == [.released(control)])
            // Duplicate zero report should be a no-op.
            #expect(parser.parse(report: releaseReport) == [])
        }
    }

    @Test("HIDReportParser handles direct control switch and ignores non-0x04 reports")
    func parserHandlesDirectSwitchAndIgnoresOtherReports() {
        var parser = HIDReportParser()

        // Non-0x04 report IDs and short buffers must be ignored.
        #expect(parser.parse(report: [0x01, 0x00, 0x04]) == [])
        #expect(parser.parse(report: [0x02, 0x00, 0x00]) == [])
        #expect(parser.parse(report: [0x04, 0xE9]) == [])

        // Direct switch from leftKey (0x00B6) to rightKey (0x00B5) without zero packet.
        #expect(parser.parse(report: [0x04, 0xB6, 0x00]) == [.pressed(.leftKey)])
        #expect(parser.parse(report: [0x04, 0xB5, 0x00]) == [.released(.leftKey), .pressed(.rightKey)])

        // Unknown usage emits unknownConsumerUsage after releasing active control.
        #expect(parser.parse(report: [0x04, 0x34, 0x02]) == [.released(.rightKey), .unknownConsumerUsage(0x0234)])

        parser.reset()
        #expect(parser.activeConsumerUsage == 0)
    }

    @Test("KB1Config resolves per-app overrides, inheritDefault, and disabled profiles")
    func configResolvesProfilesCorrectly() {
        var chrome = AppProfile.makeAppProfile(name: "Google Chrome", bundleIdentifier: "com.google.Chrome")
        let nextTab = KB1Action.keyShortcut(KeyShortcut(keyCode: 0x1E, modifiers: [.command, .shift])) // ⇧⌘]
        chrome.setAction(nextTab, for: .knobCW)
        chrome.setAction(.disabled, for: .knobPress)

        var disabledSafari = AppProfile.makeAppProfile(name: "Safari", bundleIdentifier: "com.apple.Safari")
        disabledSafari.isEnabled = false
        disabledSafari.setAction(.disabled, for: .leftKey)

        var config = KB1Config(appProfiles: [chrome, disabledSafari])
        config.defaultProfile.setAction(.systemMedia(.brightnessUp), for: .rightKey)

        // Chrome explicit override
        let chromeCW = config.resolve(control: .knobCW, frontmostBundleID: "com.google.Chrome")
        #expect(chromeCW == ResolvedAction(action: nextTab, sourceProfileName: "Google Chrome", inheritedFromDefault: false))

        // Chrome explicit disable
        let chromePress = config.resolve(control: .knobPress, frontmostBundleID: "com.google.Chrome")
        #expect(chromePress == ResolvedAction(action: .disabled, sourceProfileName: "Google Chrome", inheritedFromDefault: false))

        // Chrome control left at inheritDefault -> picks up customized Default profile
        let chromeRight = config.resolve(control: .rightKey, frontmostBundleID: "com.google.Chrome")
        #expect(chromeRight == ResolvedAction(
            action: .systemMedia(.brightnessUp),
            sourceProfileName: "默认配置",
            inheritedFromDefault: true
        ))

        // Disabled Safari profile -> ignored, falls back to Default profile
        let safariLeft = config.resolve(control: .leftKey, frontmostBundleID: "com.apple.Safari")
        #expect(safariLeft == ResolvedAction(
            action: .systemMedia(.previousTrack),
            sourceProfileName: "默认配置",
            inheritedFromDefault: false
        ))

        // Unknown app -> uses Default profile
        let finderCCW = config.resolve(control: .knobCCW, frontmostBundleID: "com.apple.finder")
        #expect(finderCCW == ResolvedAction(
            action: .systemMedia(.volumeDown),
            sourceProfileName: "默认配置",
            inheritedFromDefault: false
        ))
    }

    @Test("KB1ConfigStore round-trips config JSON cleanly")
    func configStoreRoundTrip() throws {
        var appProfile = AppProfile.makeAppProfile(name: "VS Code", bundleIdentifier: "com.microsoft.VSCode")
        appProfile.setAction(.scroll(ScrollAction(direction: .left, lines: 4, modifiers: [.command])), for: .knobCCW)
        appProfile.setAction(.shellCommand("echo hi"), for: .leftKey)
        appProfile.setAction(.openApp(bundleIdentifier: "com.apple.Terminal", appName: "Terminal"), for: .middleKey)

        let original = KB1Config(
            interceptionEnabled: false,
            previewOnlyInConfigWindow: false,
            defaultProfile: .makeDefault(),
            appProfiles: [appProfile]
        )

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kb1-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try KB1ConfigStore.save(original, to: tempURL)
        let loaded = KB1ConfigStore.load(from: tempURL)
        #expect(loaded == original)
    }

    @Test("KeyShortcut formats macOS modifiers in canonical order")
    func keyShortcutFormatting() {
        let shortcut = KeyShortcut(keyCode: 0x08, modifiers: [.command, .shift, .option, .control])
        #expect(shortcut.displayString == "⌃⌥⇧⌘C")

        let space = KeyShortcut(keyCode: 0x31, modifiers: [])
        #expect(space.displayString == "Space")
    }

    @Test("SayoProtocol builds exact O2 frames and checksums for info, save, v1, and v2 lighting")
    func sayoProtocolFramesAndChecksums() {
        // Device info request: [0x02, 0x00, 0x00, 0x02, 0...]
        let info = SayoProtocol.buildInfoRequest()
        #expect(info.count == 64)
        #expect(Array(info.prefix(4)) == [0x02, 0x00, 0x00, 0x02])

        // Save to flash request: [0x02, 0x04, 0x02, 0x72, 0x96, 0x10, 0...]
        let save = SayoProtocol.buildSaveToFlashRequest()
        #expect(save.count == 64)
        #expect(Array(save.prefix(6)) == [0x02, 0x04, 0x02, 0x72, 0x96, 0x10])

        // Lighting v2 read LED #2: [0x02, 0x10, 0x02, 0x00, 0x02, 0x16]
        let readV2 = SayoProtocol.buildReadLEDRequest(protocolVersion: .v2, ledIndex: 2)
        #expect(Array(readV2.prefix(6)) == [0x02, 0x10, 0x02, 0x00, 0x02, 0x16])

        // Lighting v1 read LED #1: [0x02, 0x07, 0x02, 0x00, 0x01, 0x0C]
        let readV1 = SayoProtocol.buildReadLEDRequest(protocolVersion: .v1, ledIndex: 1)
        #expect(Array(readV1.prefix(6)) == [0x02, 0x07, 0x02, 0x00, 0x01, 0x0C])
    }

    @Test("SayoProtocol encodes and decodes v2 (0x10) and v1 (0x07) lighting packets")
    func sayoProtocolLightingRoundTrip() {
        let preset = LightingPreset(
            mode: .breathing,
            color: RGBColor(r: 0x40, g: 0x80, b: 0xC0),
            brightness: 0.5,
            speed: .fast, // 64 (0x40)
            trigger: .pressFadeIn,
            interval: 30
        )

        // v2 write packet -> convert response byte[1] to 0x00 (device echo on success) -> parse back
        var v2Packet = SayoProtocol.buildWriteLEDRequest(protocolVersion: .v2, ledIndex: 1, preset: preset)
        #expect(v2Packet[0] == 0x02)
        #expect(v2Packet[1] == 0x10)
        #expect(v2Packet[2] == 11)
        #expect(v2Packet[3] == 0x01) // write
        #expect(v2Packet[4] == 1)    // ledIndex
        #expect(v2Packet[5] == 2)    // breathing
        #expect(v2Packet[6] == 0)    // specified color
        #expect(v2Packet[7] == 64)   // 4x speed
        #expect(v2Packet[8] == 4)    // pressFadeIn
        #expect(v2Packet[9] == 0x20) // 0x40 * 0.5
        #expect(v2Packet[10] == 0x40)
        #expect(v2Packet[11] == 0x60)
        #expect(v2Packet[12] == 30)
        #expect(v2Packet[13] == 30)

        v2Packet[1] = 0x00
        let decodedV2 = SayoProtocol.parseReadLEDResponse(v2Packet, protocolVersion: .v2)
        #expect(decodedV2?.ledIndex == 1)
        #expect(decodedV2?.preset.mode == .breathing)
        #expect(decodedV2?.preset.speed == .fast)
        #expect(decodedV2?.preset.trigger == .pressFadeIn)
        #expect(decodedV2?.preset.color == RGBColor(r: 0x20, g: 0x40, b: 0x60))

        // v1 write packet -> echo success -> parse back
        var v1Packet = SayoProtocol.buildWriteLEDRequest(protocolVersion: .v1, ledIndex: 2, preset: preset)
        #expect(v1Packet[1] == 0x07)
        #expect(v1Packet[2] == 9)
        #expect(v1Packet[5] == (2 | 64))
        #expect(v1Packet[6] == (1 | 0x80))
        #expect(v1Packet[7] == 6)
        #expect(v1Packet[8] == 0x20)
        #expect(v1Packet[9] == 0x40)
        #expect(v1Packet[10] == 0x60)
        #expect(v1Packet[11] == 30)

        v1Packet[1] = 0x00
        let decodedV1 = SayoProtocol.parseReadLEDResponse(v1Packet, protocolVersion: .v1)
        #expect(decodedV1?.ledIndex == 2)
        #expect(decodedV1?.preset.mode == .breathing)
        #expect(decodedV1?.preset.speed == .fast)
        #expect(decodedV1?.preset.trigger == .pressFadeIn)
        #expect(decodedV1?.preset.color == RGBColor(r: 0x20, g: 0x40, b: 0x60))
    }

    @Test("KB1Config resolves per-app lighting overrides and decodes legacy v1 JSON cleanly")
    func configLightingResolutionAndLegacyDecode() throws {
        let chromeLight = LightingPreset(mode: .staticColor, color: .skyCyan, brightness: 0.9)
        let globalLight = LightingPreset(mode: .breathing, color: .auroraPurple, brightness: 0.7)

        var chrome = AppProfile.makeAppProfile(name: "Chrome", bundleIdentifier: "com.google.Chrome")
        chrome.lightingOverride = chromeLight

        let config = KB1Config(
            appProfiles: [chrome],
            globalLighting: globalLight,
            autoSyncLighting: true
        )

        #expect(config.resolveLighting(frontmostBundleID: "com.google.Chrome") == chromeLight)
        #expect(config.resolveLighting(frontmostBundleID: "com.apple.finder") == globalLight)

        // Legacy v1 JSON without globalLighting/autoSyncLighting fields should decode with defaults.
        let legacyJSON = """
        {
          "version": 1,
          "interceptionEnabled": true,
          "previewOnlyInConfigWindow": true,
          "defaultProfile": {
            "id": "00000000-0000-0000-0000-000000000001",
            "name": "默认配置",
            "isEnabled": true,
            "mappings": []
          },
          "appProfiles": []
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(KB1Config.self, from: legacyJSON)
        #expect(decoded.autoSyncLighting == false)
        #expect(decoded.globalLighting.mode == .staticColor)
    }

    @Test("SayoProtocol.classifyResponse filters stale mismatched LED replies and recognizes firmware errors")
    func sayoProtocolResponseClassification() {
        // Matching LED #3 success reply
        let okLed3: [UInt8] = [0x02, 0x00, 0x0B, 0x01, 0x03, 0x00]
        #expect(SayoProtocol.classifyResponse(okLed3, expectedLEDIndex: 3) == .success)

        // Late echo from LED #1 while awaiting LED #3 -> staleMismatch (must be ignored, not consumed!)
        let staleLed1: [UInt8] = [0x02, 0x00, 0x0B, 0x01, 0x01, 0x00]
        #expect(SayoProtocol.classifyResponse(staleLed1, expectedLEDIndex: 3) == .staleMismatch)

        // Explicit firmware end-of-LEDs / unsupported status (cmd != 0)
        let endOfList: [UInt8] = [0x02, 0x01, 0x02, 0x00, 0x04, 0x09]
        #expect(SayoProtocol.classifyResponse(endOfList, expectedLEDIndex: 4) == .firmwareError(0x01))

        // Unindexed request (info / save) accepts any Report ID 0x02 with cmd == 0
        #expect(SayoProtocol.classifyResponse(staleLed1, expectedLEDIndex: nil) == .success)

        // Non-0x02 report ID is ignored
        #expect(SayoProtocol.classifyResponse([0x04, 0x00, 0x00, 0x00, 0x00], expectedLEDIndex: nil) == .staleMismatch)
    }
}
