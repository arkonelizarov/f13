import ServiceManagement
import XCTest
@testable import F13Core

private let caps = SourceKey.capsLock
private let rightCommand: UInt64 = 0x7_0000_00E7
private let rightOption: UInt64 = 0x7_0000_00E6
private let escape: UInt64 = 0x7_0000_0029
private let letterA: UInt64 = 0x7_0000_0004
private let letterB: UInt64 = 0x7_0000_0005

private func map(_ source: UInt64, _ target: UInt64) -> KeyMapping { KeyMapping(source: source, target: target) }
private func map(_ source: UInt64, _ key: FunctionKey) -> KeyMapping { map(source, key.usage) }

private final class FakeKeyboard: Keyboard {
    let id: String
    var mapping: [KeyMapping]
    var writes = 0
    var refuses = false
    init(_ mapping: [KeyMapping] = [], id: String = "one") {
        self.mapping = mapping
        self.id = id
    }
    /// Like macOS: a mapping that holds a letter is ignored without a word.
    func write(_ mapping: [KeyMapping]) {
        writes += 1
        if !refuses, !mapping.contains(where: { (0x7_0000_0004...0x7_0000_0027).contains($0.source) }) { self.mapping = mapping }
    }
}

@MainActor
class KeyTestCase: XCTestCase {
    fileprivate var defaults: UserDefaults!
    fileprivate var shared: [KeyMapping] = []
    fileprivate var capsLockTurnedOff = 0
    /// A path as the name keeps the settings there, so the tests leave nothing in the user's own Preferences folder.
    fileprivate var folder = URL(filePath: "/")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "F13Tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: folder.appending(path: "settings").path)
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    fileprivate func system(_ keyboards: [FakeKeyboard], changedInSettings: [UInt64] = []) -> KeyboardSystem {
        KeyboardSystem(keyboards: { keyboards }, shared: { [unowned self] in MainActor.assumeIsolated { shared } },
                       changedInSettings: { changedInSettings },
                       turnOffCapsLock: { [unowned self] in MainActor.assumeIsolated { capsLockTurnedOff += 1 } })
    }
    fileprivate func remapper(_ keyboards: FakeKeyboard...) -> Remapper { Remapper(defaults: defaults, system: system(keyboards)) }
}

final class CoreTests: KeyTestCase {
    func testKeyCodesMatchTheUSBTable() {
        XCTAssertEqual(FunctionKey.allCases.map(\.usage), (0x68...0x6F).map { 0x7_0000_0000 + $0 })
        XCTAssertEqual(FunctionKey(usage: 0x7_0000_006D), .f18)
        XCTAssertNil(FunctionKey(usage: 0x7_0000_0070), "F21 never reaches apps")
        XCTAssertEqual(SourceKey(keyCode: 57)?.usage, caps)
        XCTAssertEqual(SourceKey(keyCode: 54)?.name, "Right ⌘")
        XCTAssertNil(SourceKey(keyCode: 0), "A is needed for typing")
        XCTAssertNil(SourceKey(keyCode: 55), "left Command is needed")
    }

    func testKeysThatWouldBreakTheWholeMappingAreNotOffered() {
        // Number pad: 0-9 and . = / * - +
        for code: UInt16 in [82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 65, 81, 75, 67, 78, 69] { XCTAssertNil(SourceKey(keyCode: code)) }
    }

    func testAssignAndRelease() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        XCTAssertTrue(remapper.assign(caps, to: .f18))
        XCTAssertEqual(keyboard.mapping, [map(caps, .f18)])
        XCTAssertEqual(remapper.inUse, [.f18: [caps]])
        XCTAssertTrue(remapper.release(.f18))
        XCTAssertEqual(keyboard.mapping, [])
        XCTAssertEqual(remapper.inUse, [:])
    }

    func testOtherToolsEntriesStay() {
        let keyboard = FakeKeyboard([map(rightOption, escape)])
        let remapper = remapper(keyboard)
        _ = remapper.assign(caps, to: .f18)
        XCTAssertEqual(Set(keyboard.mapping), [map(rightOption, escape), map(caps, .f18)])
        _ = remapper.release(.f18)
        XCTAssertEqual(keyboard.mapping, [map(rightOption, escape)])
    }

    func testAKeySetForAllKeyboardsIsTakenOver() {
        shared = [map(caps, .f18)]
        let old = FakeKeyboard(shared), new = FakeKeyboard(id: "two")
        let remapper = remapper(old, new)
        remapper.apply()
        XCTAssertEqual(remapper.inUse, [.f18: [caps]])
        XCTAssertEqual(old.writes, 0)
        XCTAssertEqual(new.mapping, [map(caps, .f18)])
    }

    func testAKeySetOnOneKeyboardIsShownButDoesNotSpread() {
        let one = FakeKeyboard([map(rightCommand, .f18)]), two = FakeKeyboard(id: "two")
        let remapper = remapper(one, two)
        remapper.apply()
        XCTAssertEqual(remapper.inUse, [.f18: [rightCommand]])
        XCTAssertEqual(two.mapping, [])
        remapper.pause()
        XCTAssertEqual(remapper.inUse, [.f18: [rightCommand]])
        remapper.resume()
        XCTAssertEqual(one.mapping, [map(rightCommand, .f18)])
        XCTAssertTrue(remapper.release(.f18))
        XCTAssertEqual(one.mapping, [])
    }

    func testReleaseHoldsWhenALoginScriptMapsTheKeyAgain() {
        shared = [map(caps, .f18)]
        let keyboard = FakeKeyboard(shared)
        let first = remapper(keyboard)
        first.apply()
        _ = first.release(.f18)
        keyboard.mapping = shared
        let second = remapper(keyboard)
        second.apply()
        XCTAssertEqual(keyboard.mapping, [])
        XCTAssertEqual(second.inUse, [:])
    }

    func testALoginScriptThatReplacesTheWholeMappingIsMerged() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        _ = remapper.assign(caps, to: .f19)
        _ = remapper.assign(rightCommand, to: .f13)
        shared = [map(caps, .f18)]
        keyboard.mapping = shared
        remapper.apply()
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, .f19), map(rightCommand, .f13)])
    }

    func testEarlierJobComesBackAlsoWhenReplacedThroughTheWindow() {
        let keyboard = FakeKeyboard([map(caps, escape)])
        let remapper = remapper(keyboard)
        for key in [FunctionKey.f18, .f19] {
            remapper.pause()
            XCTAssertEqual(keyboard.mapping, [], "Caps Lock acts as itself, so it can be pressed")
            XCTAssertTrue(remapper.assign(caps, to: key))
            XCTAssertEqual(keyboard.mapping, [map(caps, key)])
        }
        remapper.pause()
        _ = remapper.assign(rightCommand, to: .f19)
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, escape), map(rightCommand, .f19)])
    }

    func testEarlierJobStaysOnItsKeyboard() {
        let one = FakeKeyboard([map(caps, escape)]), two = FakeKeyboard(id: "two")
        let remapper = remapper(one, two)
        remapper.pause()
        _ = remapper.assign(caps, to: .f18)
        _ = remapper.release(.f18)
        XCTAssertEqual(one.mapping, [map(caps, escape)])
        XCTAssertEqual(two.mapping, [])
    }

    func testEarlierJobIsForgottenWithItsKeyboard() {
        _ = remapper(FakeKeyboard([map(caps, escape)])).assign(caps, to: .f18)
        let afterRestart = FakeKeyboard(id: "restarted")
        let second = remapper(afterRestart)
        second.apply()
        XCTAssertEqual(afterRestart.mapping, [map(caps, .f18)])
        _ = second.release(.f18)
        XCTAssertEqual(afterRestart.mapping, [])
    }

    func testANewKeyReplacesTheOldOne() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        _ = remapper.assign(caps, to: .f18)
        _ = remapper.assign(rightCommand, to: .f18)
        XCTAssertEqual(keyboard.mapping, [map(rightCommand, .f18)])
        XCTAssertEqual(remapper.inUse, [.f18: [rightCommand]])
    }

    func testComesBackAfterRestartAndOnANewKeyboard() {
        _ = remapper(FakeKeyboard()).assign(caps, to: .f18)
        let old = FakeKeyboard(id: "two"), new = FakeKeyboard([map(rightOption, escape)], id: "three")
        remapper(old, new).apply()
        XCTAssertEqual(old.mapping, [map(caps, .f18)])
        XCTAssertEqual(Set(new.mapping), [map(rightOption, escape), map(caps, .f18)])
    }

    func testPauseLastsUntilResume() {
        let keyboard = FakeKeyboard([map(caps, escape), map(escape, caps)])
        let remapper = remapper(keyboard)
        _ = remapper.assign(rightCommand, to: .f13)
        remapper.pause()
        XCTAssertEqual(keyboard.mapping, [map(escape, caps)], "only keys F13 offers are set aside")
        remapper.apply()
        XCTAssertEqual(keyboard.mapping, [map(escape, caps)], "stays paused")
        remapper.resume()
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, escape), map(escape, caps), map(rightCommand, .f13)])
    }

    func testACrashWhilePausedLosesNothing() {
        let keyboard = FakeKeyboard([map(caps, escape)])
        let first = remapper(keyboard)
        _ = first.assign(rightCommand, to: .f13)
        first.pause()
        XCTAssertEqual(keyboard.mapping, [])
        remapper(keyboard).apply()
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, escape), map(rightCommand, .f13)])
    }

    func testARefusedChangeLeavesEverythingAsItWas() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        _ = remapper.assign(caps, to: .f18)
        keyboard.refuses = true
        XCTAssertFalse(remapper.assign(rightCommand, to: .f18))
        XCTAssertEqual(remapper.inUse, [.f18: [caps]])
        XCTAssertFalse(remapper.release(.f18))
        XCTAssertEqual(remapper.inUse, [.f18: [caps]])
    }

    func testAMappingMacOSIgnoresIsNoticed() {
        let keyboard = FakeKeyboard([map(letterA, letterB)])
        let remapper = remapper(keyboard)
        XCTAssertFalse(remapper.assign(caps, to: .f18))
        XCTAssertEqual(keyboard.mapping, [map(letterA, letterB)])
        XCTAssertEqual(remapper.inUse, [:])
    }

    func testOneStubbornKeyboardDoesNotStopTheOthers() {
        let stubborn = FakeKeyboard(), good = FakeKeyboard(id: "two")
        stubborn.refuses = true
        XCTAssertTrue(remapper(stubborn, good).assign(caps, to: .f18))
        XCTAssertEqual(good.mapping, [map(caps, .f18)])
    }

    func testADeviceThatNeverTakesAMappingIsNotReported() {
        let deaf = FakeKeyboard(), good = FakeKeyboard([map(caps, .f18)], id: "two")
        deaf.refuses = true
        shared = good.mapping
        let remapper = remapper(deaf, good)
        XCTAssertTrue(remapper.apply(), "the keys are in place on the real keyboard")
        XCTAssertTrue(remapper.assign(rightCommand, to: .f13))
        good.refuses = true
        XCTAssertFalse(remapper.release(.f13), "a real refusal is still reported")
        XCTAssertFalse(remapper.assign(rightOption, to: .f14))
    }

    func testCapsLockIsTurnedOffWheneverItIsMapped() {
        let remapper = remapper(FakeKeyboard())
        _ = remapper.assign(rightCommand, to: .f13)
        XCTAssertEqual(capsLockTurnedOff, 0)
        _ = remapper.assign(caps, to: .f18)
        XCTAssertEqual(capsLockTurnedOff, 1)
        remapper.pause()
        remapper.resume()
        XCTAssertEqual(capsLockTurnedOff, 2)
    }

    func testDamagedSettingsChangeNoKeys() throws {
        var bad = Assignments()
        bad.choose(letterA, as: .f13)
        bad.choose(caps, as: .f18)
        for (data, expected) in [(Data("{".utf8), []), (try JSONEncoder().encode(bad), [map(caps, .f18)])] {
            defaults.set(data, forKey: "assignments")
            let keyboard = FakeKeyboard()
            remapper(keyboard).apply()
            XCTAssertEqual(keyboard.mapping, expected)
        }
    }

    /// Entries of other tools that F13 put aside are saved too, so they can be damaged as well.
    private func saveAside(_ table: String, _ entries: [KeyMapping], chosen: [UInt64]) throws {
        var saved: [String: Any] = ["chosen": chosen, "released": [], "lifted": [:], "earlier": [:]]
        saved[table] = ["one": entries.flatMap { [$0.source, $0.target] }]
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: "assignments")
    }

    func testDamagedEntriesPutAsideChangeNoKeys() throws {
        let leftControl: UInt64 = 0x7_0000_00E0
        // Set aside while a key is chosen: only from an offered key, or to F13 to F20.
        try saveAside("lifted", [map(leftControl, escape), map(caps, escape), map(leftControl + 1, .f14)], chosen: [])
        let keyboard = FakeKeyboard()
        remapper(keyboard).apply()
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, escape), map(leftControl + 1, .f14)])

        // The earlier job of a chosen key: only of an offered key, and never F13 to F20 or the key itself.
        try saveAside("earlier", [map(leftControl, escape), map(caps, escape), map(rightCommand, .f14), map(rightOption, rightOption)],
                      chosen: [caps, 18])
        let other = FakeKeyboard()
        let remapper = remapper(other)
        remapper.apply()
        XCTAssertEqual(other.mapping, [map(caps, .f18)])
        XCTAssertTrue(remapper.release(.f18))
        XCTAssertEqual(other.mapping, [map(caps, escape)])
    }

    func testVersions() {
        XCTAssertLessThan(Version("0.1.9")!, Version("v0.1.10")!)
        XCTAssertEqual(Version("1.0"), Version("1"))
        XCTAssertNil(Version("beta"))
    }
}

/// What happens in the window, without a window.
final class AppModelTests: KeyTestCase {
    private func model(_ keyboard: FakeKeyboard, changedInSettings: [UInt64] = []) -> AppModel {
        AppModel(defaults: defaults, system: system([keyboard], changedInSettings: changedInSettings))
    }
    private func settle(_ model: AppModel) async {
        for _ in 0..<100 where model.waiting != nil { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testClickThenPress() async {
        let keyboard = FakeKeyboard()
        let model = model(keyboard)
        model.choose(.f18)
        XCTAssertEqual(model.waiting, .f18)
        model.pressed(57)
        await settle(model)
        XCTAssertNil(model.waiting)
        XCTAssertEqual(keyboard.mapping, [map(caps, .f18)])
        XCTAssertEqual(model.inUse, [.f18: [caps]])
    }

    func testAWrongKeyKeepsWaiting() {
        let model = model(FakeKeyboard())
        model.choose(.f18)
        model.pressed(0)
        XCTAssertEqual(model.waiting, .f18)
        XCTAssertNotNil(model.message)
        model.cancel()
        XCTAssertNil(model.message)
    }

    func testEscapeASecondClickAndClosingAllCancel() {
        let keyboard = FakeKeyboard([map(caps, escape)])
        let model = model(keyboard)
        let ways: [() -> Void] = [{ model.pressed(53) }, { model.choose(.f18) }, { model.closed() }]
        for cancel in ways {
            model.choose(.f18)
            XCTAssertEqual(keyboard.mapping, [])
            cancel()
            XCTAssertNil(model.waiting)
            XCTAssertEqual(keyboard.mapping, [map(caps, escape)])
        }
    }

    func testClosingWhileTheKeyIsStillDownChangesNothing() async {
        let keyboard = FakeKeyboard()
        let model = model(keyboard)
        model.choose(.f18)
        model.pressed(57)
        model.closed()
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(keyboard.mapping, [])
        XCTAssertEqual(model.inUse, [:])
    }

    func testARefreshWhileWaitingDoesNotDisturb() {
        let keyboard = FakeKeyboard([map(caps, escape)])
        let model = model(keyboard)
        model.choose(.f18)
        model.refresh()
        XCTAssertEqual(model.waiting, .f18)
        XCTAssertEqual(keyboard.mapping, [])
        model.cancel()
    }

    func testARefusalIsShownUntilItWorks() {
        let keyboard = FakeKeyboard([map(caps, .f18)])
        let model = model(keyboard)
        model.refresh()
        keyboard.refuses = true
        model.release(.f18)
        XCTAssertNotNil(model.message)
        XCTAssertEqual(model.inUse, [.f18: [caps]])
        keyboard.refuses = false
        model.release(.f18)
        XCTAssertNil(model.message)
        XCTAssertEqual(model.inUse, [:])
    }

    func testAKeyChangedInSystemSettingsIsNamed() {
        let model = model(FakeKeyboard(), changedInSettings: [caps])
        model.choose(.f18)
        XCTAssertEqual(model.message, "First reset Caps Lock in Settings → Modifier Keys.")
        model.cancel()
    }

    func testAutoLaunchShowsWhatMacOSSays() {
        struct Refused: Error {}
        var status = SMAppService.Status.notRegistered, refuses = false
        let item = LoginItem(status: { status }, register: { if refuses { throw Refused() }; status = .enabled },
                             unregister: { if refuses { throw Refused() }; status = .notRegistered })
        let model = AppModel(defaults: defaults, system: system([]), loginItem: item)
        model.setAutoLaunch(true)
        XCTAssertTrue(model.autoLaunch)
        XCTAssertNil(model.message)

        // Turned off in System Settings: only the user can allow it again, there.
        (status, refuses) = (.requiresApproval, true)
        model.opened()
        XCTAssertFalse(model.autoLaunch)
        XCTAssertNil(model.message)
        model.setAutoLaunch(true)
        XCTAssertFalse(model.autoLaunch)
        XCTAssertEqual(model.message, "Allow F13 in System Settings → General → Login Items.")
        model.closed()
        XCTAssertNil(model.message)

        status = .enabled
        model.opened()
        model.setAutoLaunch(false)
        XCTAssertTrue(model.autoLaunch)
        XCTAssertEqual(model.message, "Could not change Auto-launch.")
        refuses = false
        model.setAutoLaunch(false)
        XCTAssertFalse(model.autoLaunch)
        XCTAssertNil(model.message)
    }

    func testAnUpdateWaitsUntilF13IsNotInUse() {
        let model = model(FakeKeyboard())
        XCTAssertTrue(model.isUnused)
        model.opened()
        XCTAssertFalse(model.isUnused)
        XCTAssertFalse(model.isUnused(at: .now + .seconds(290)))
        XCTAssertTrue(model.isUnused(at: .now + .seconds(310)), "an open window that nobody touches")
        model.choose(.f18)
        XCTAssertFalse(model.isUnused(at: .now + .seconds(310)), "still waits for a key")
        model.closed()
        XCTAssertTrue(model.isUnused)
    }

    func testNothingIsInstalledIfF13IsUsedOrTurnedOffDuringTheLastCheck() async throws {
        let updater = Updater(repository: "example/example", team: "ABCDE12345")
        var isOn = true, isUnused = true, checks = 0, installs = 0
        updater.allow(isEnabled: { isOn }, canRestart: { isUnused })

        // The window opens during the check and closes a moment later: checked again, then installed.
        try await updater.whenUnused(check: {
            checks += 1
            if checks == 1 {
                isUnused = false
                Task { try? await Task.sleep(for: .milliseconds(200)); isUnused = true }
            }
        }, install: {
            XCTAssertTrue(isUnused)
            installs += 1
        })
        XCTAssertEqual([checks, installs], [2, 1])

        try await updater.whenUnused(check: { isOn = false }, install: { installs += 1 })
        XCTAssertEqual(installs, 1, "turned off during the check")
    }

    func testAnUpdateSignedBySomeoneElseIsRejected() async {
        let updater = Updater(repository: "example/example", team: "ABCDE12345")
        for path in ["/System/Applications/Calculator.app", "/nowhere/F13.app"] {
            do {
                try await updater.verify(URL(filePath: path), version: Version("1")!)
                XCTFail("\(path) was accepted")
            } catch {}
        }
    }
}

final class ReleaseTests: XCTestCase {
    private func release(tag: String = "v0.2.0", name: String = "F13.zip", size: Int = 900_000,
                         url: String = "https://github.com/a/b/F13.zip") throws -> Release {
        try Release(json: Data(#"{"tag_name":"\#(tag)","assets":[{"name":"\#(name)","size":\#(size),"browser_download_url":"\#(url)"}]}"#.utf8))
    }

    func testReadsARelease() throws {
        let good = try release()
        XCTAssertEqual(good.version, Version("0.2.0"))
        XCTAssertEqual(good.size, 900_000)
    }

    func testRefusesWhatIsNotF13() {
        XCTAssertThrowsError(try release(tag: "latest"))
        XCTAssertThrowsError(try release(name: "Other.zip"))
        XCTAssertThrowsError(try release(url: "http://github.com/a/b/F13.zip"))
        XCTAssertThrowsError(try release(size: 0))
        XCTAssertThrowsError(try release(size: Release.maxSize + 1))
        XCTAssertThrowsError(try Release(json: Data("<html>".utf8)))
    }

    func testStopsReadingAnAnswerThatIsTooLong() async throws {
        let exact = AsyncStream<UInt8> { for byte in 1...3 { $0.yield(UInt8(byte)) }; $0.finish() }
        let data = try await Data(exact, limit: 3)
        XCTAssertEqual(data, Data([1, 2, 3]))

        // Without the limit, this would never end.
        let endless = AsyncStream<UInt8> { 0 }
        do {
            _ = try await Data(endless, limit: 3)
            XCTFail("It must stop")
        } catch is UpdateError {}
    }

    func testReadsTheVersionFromTheDiskEveryTime() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "F13Tests-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        XCTAssertNil(Release.version(of: app))
        for version in ["0.2.0", "0.1.0"] {
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version, "CFBundleIdentifier": "id" + version], format: .xml, options: 0)
            try info.write(to: app.appending(path: "Contents/Info.plist"))
            XCTAssertEqual(Release.version(of: app), Version(version))
            XCTAssertEqual(Release.identifier(of: app), "id" + version)
        }
    }
}

/// F13 got a new identifier. Nothing the user chose may be lost on the way.
final class MoveTests: KeyTestCase {
    private var old = ""
    override func setUp() async throws {
        try await super.setUp()
        old = folder.appending(path: "old").path
    }

    func testKeysAreRecognisedAsOwnAndNeverStopWorking() {
        let keyboard = FakeKeyboard([map(rightOption, escape)])
        let before = Remapper(defaults: UserDefaults(suiteName: old)!, system: system([keyboard]))
        _ = before.assign(caps, to: .f18)
        let mapping = keyboard.mapping, writes = keyboard.writes

        Move.settings(from: old, to: defaults)
        let after = remapper(keyboard)
        after.apply()
        XCTAssertEqual(after.inUse, [.f18: [caps]])
        XCTAssertEqual(keyboard.mapping, mapping)
        XCTAssertEqual(keyboard.writes, writes, "the keyboard is not touched at all")
        XCTAssertTrue(after.release(.f18))
        XCTAssertEqual(keyboard.mapping, [map(rightOption, escape)], "only its own key is taken back")

        let restarted = FakeKeyboard(id: "restarted")
        remapper(restarted).apply()
        XCTAssertEqual(restarted.mapping, [])
    }

    func testSwitchesComeAlongOnceAndOldSettingsGo() {
        UserDefaults(suiteName: old)!.set(false, forKey: "autoUpdate")
        UserDefaults(suiteName: old)!.set(false, forKey: "autoLaunch")
        Move.settings(from: old, to: defaults)
        XCTAssertEqual(defaults.object(forKey: "autoUpdate") as? Bool, false)
        XCTAssertTrue(defaults.bool(forKey: "started"), "Auto-launch that was off is not turned on")
        XCTAssertFalse(defaults.bool(forKey: "askAutoLaunch"))
        XCTAssertNil(defaults.persistentDomain(forName: old)?["autoUpdate"])

        // Settings of an old copy that was opened again do not win over the new ones.
        UserDefaults(suiteName: old)!.set(true, forKey: "autoUpdate")
        Move.settings(from: old, to: defaults)
        XCTAssertEqual(defaults.object(forKey: "autoUpdate") as? Bool, false)
    }

    func testAutoLaunchThatWasOnIsTurnedOnAgain() {
        UserDefaults(suiteName: old)!.set(true, forKey: "autoLaunch")
        UserDefaults(suiteName: old)!.set(true, forKey: "started")
        Move.settings(from: old, to: defaults)
        XCTAssertFalse(defaults.bool(forKey: "started"))
    }

    func testAMoveThatWasCutOffIsDoneAgain() {
        UserDefaults(suiteName: old)!.set(false, forKey: "autoUpdate")
        defaults.set(true, forKey: "autoUpdate")   // half done: "moved" is missing
        Move.settings(from: old, to: defaults)
        XCTAssertEqual(defaults.object(forKey: "autoUpdate") as? Bool, false)
        XCTAssertTrue(defaults.bool(forKey: "askAutoLaunch"), "the old version did not say")
    }

    func testWithoutOldSettingsNothingHappens() {
        Move.settings(from: old, to: defaults)
        XCTAssertNil(defaults.object(forKey: "moved"))
        XCTAssertNil(defaults.object(forKey: "started"))
    }
}

final class ReopenTests: XCTestCase {
    /// Runs the script with a stand-in for `open` that starts F13 only at the given try, and returns the tries made.
    private func tries(startsAt start: Int) throws -> (count: Int, arguments: String, status: Int32) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "F13Tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let open = folder.appending(path: "open"), log = folder.appending(path: "log"), running = folder.appending(path: "running")
        try """
        #!/bin/sh
        echo "$@" >> '\(log.path)'
        [ "$(wc -l < '\(log.path)')" -lt \(start) ] || touch '\(running.path)'
        """.write(to: open, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: open.path)

        let ending = Process()
        ending.executableURL = URL(filePath: "/bin/sleep")
        ending.arguments = ["0.3"]
        try ending.run()
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", Reopen.script(open: "'\(open.path)'", isRunning: "test -e '\(running.path)'"),
                           "/My Apps/F13.app", String(ending.processIdentifier), "--quietly"]
        try shell.run()
        shell.waitUntilExit()
        XCTAssertFalse(ending.isRunning, "The old copy must be gone first")
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        return (lines.count, String(lines[0]), shell.terminationStatus)
    }

    func testOpensTheNewCopyOnceIfItStarts() throws {
        let result = try tries(startsAt: 1)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.arguments, "-g /My Apps/F13.app --args --quietly")
        XCTAssertEqual(result.status, 0)
    }

    func testTriesAgainIfMacOSStartedNothing() throws {
        let result = try tries(startsAt: 2)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.status, 0)
    }
}
