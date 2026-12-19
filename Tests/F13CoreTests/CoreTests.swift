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
        for broken in ["beta", "", "v", "1.", ".1", "1..2", "1.2.3.4.5", "-1", "1.x", "99999999999999999999"] { XCTAssertNil(Version(broken), broken) }
        for (older, newer) in [("0.1.3", "0.1.4"), ("0.1.3", "0.2"), ("0.9.9", "1")] {
            XCTAssertTrue(Version(older)! < Version(newer)!)
            XCTAssertFalse(Version(newer)! < Version(older)!)
        }
        XCTAssertFalse(Version("0.1.3")! < Version("v0.1.3.0")!, "the same version is not newer")
    }

    func testDamagedSettingsAreKeptAside() throws {
        var bad = Assignments()
        bad.choose(letterA, as: .f13)
        for damaged in [Data("{".utf8), try JSONEncoder().encode(bad)] {
            defaults.set(damaged, forKey: "assignments")
            let first = remapper(FakeKeyboard())
            XCTAssertTrue(first.foundDamage)
            XCTAssertTrue(first.assign(caps, to: .f18))
            XCTAssertEqual(defaults.data(forKey: "damagedAssignments"), damaged)
            XCTAssertFalse(remapper(FakeKeyboard()).foundDamage, "said once")
            XCTAssertEqual(defaults.data(forKey: "damagedAssignments"), damaged, "still there")
        }
    }

    func testSettingsThatAreFineOrMissingAreNotCalledDamaged() {
        XCTAssertFalse(remapper(FakeKeyboard()).foundDamage)
        _ = remapper(FakeKeyboard()).assign(caps, to: .f18)
        XCTAssertFalse(remapper(FakeKeyboard()).foundDamage)
        XCTAssertNil(defaults.object(forKey: "damagedAssignments"))
    }

    func testSettingsOfVersion010AreRead() {
        defaults.set(Data(#"{"chosen":[30064771129,18],"released":[30064771303],"lifted":{},"earlier":{}}"#.utf8), forKey: "assignments")
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        remapper.apply()
        XCTAssertEqual(keyboard.mapping, [map(caps, .f18)])
        XCTAssertEqual(remapper.inUse, [.f18: [caps]])
    }

    /// Whatever the saved settings hold, F13 neither crashes nor changes keys that it does not offer.
    func testRandomSettingsNeverTouchOtherKeys() {
        let leftControl = map(0x7_0000_00E0, escape)
        let good = Data(#"{"chosen":[30064771129,18],"released":[30064771303],"lifted":{"one":[30064771302,30064771113]},"earlier":{"one":[30064771129,30064771113]}}"#.utf8)
        var random = Random.fresh()
        for _ in 0..<500 {
            defaults.set(random.damage(good), forKey: "assignments")
            let keyboard = FakeKeyboard([leftControl])
            remapper(keyboard).apply()
            XCTAssertTrue(keyboard.mapping.contains(leftControl), random.note)
            XCTAssertTrue(keyboard.mapping.allSatisfy { $0 == leftControl || $0.key != nil || SourceKey.isOffered($0.source) }, random.note)
        }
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

    func testAutoLaunchIsTurnedOnOnceAndThenLeftAlone() {
        var status = SMAppService.Status.notRegistered, asked = 0
        let item = LoginItem(status: { status }, register: { asked += 1; status = .enabled }, unregister: { status = .notRegistered })
        func start() -> AppModel {
            let model = AppModel(defaults: defaults, system: system([]), loginItem: item)
            model.start()
            return model
        }
        let first = start()
        XCTAssertTrue(first.autoLaunch)
        XCTAssertEqual(asked, 1)

        // An update starts F13 again, just as a restart does.
        first.setAutoLaunch(false)
        XCTAssertFalse(start().autoLaunch)
        // Turned off in System Settings.
        status = .requiresApproval
        XCTAssertFalse(start().autoLaunch)
        XCTAssertEqual(asked, 1)
    }

    func testAutoLaunchIsOnlyAskedAboutIfItIsNotKnown() {
        defaults.set(true, forKey: "started")
        defaults.set(true, forKey: "askAutoLaunch")
        var asked = 0
        let item = LoginItem(status: { .notRegistered }, register: { asked += 1 }, unregister: {})
        let model = AppModel(defaults: defaults, system: system([]), loginItem: item)
        model.start()
        XCTAssertEqual(asked, 0)
        XCTAssertFalse(model.autoLaunch)
        XCTAssertEqual(model.message, AppModel.askLogin)
    }

    func testDamagedKeysAreMentionedOnce() {
        defaults.set(true, forKey: "started")
        defaults.set(Data("{".utf8), forKey: "assignments")
        let item = LoginItem(status: { .enabled }, register: {}, unregister: {})
        func start() -> AppModel {
            let model = AppModel(defaults: defaults, system: system([FakeKeyboard()]), loginItem: item)
            model.start()
            return model
        }
        let model = start()
        model.opened()
        XCTAssertEqual(model.message, AppModel.damaged, "still there when the window opens")
        model.closed()
        XCTAssertNil(model.message)
        XCTAssertNil(start().message)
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

    /// Any answer is either a release within the limits or refused.
    func testRandomAnswersAreReadOrRefused() {
        let good = Data(#"{"tag_name":"v0.2.0","assets":[{"name":"F13.zip","size":900000,"browser_download_url":"https://github.com/a/b/F13.zip"}]}"#.utf8)
        var random = Random.fresh()
        for _ in 0..<5000 {
            guard let release = try? Release(json: random.damage(good)) else { continue }
            XCTAssertTrue((1...Release.maxSize).contains(release.size), random.note)
            XCTAssertEqual(release.zip.scheme, "https", random.note)
        }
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

/// Damages data in a way that can be repeated: the note in a failure names the first number.
private struct Random: RandomNumberGenerator {
    private let start: UInt64
    private var state: UInt64
    var note: String { "Random(start: \(start))" }

    init(start: UInt64) { (self.start, state) = (start, start) }
    static func fresh() -> Random { Random(start: .random(in: 0 ... .max)) }

    /// SplitMix64.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func damage(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        for _ in 0..<Int.random(in: 1...4, using: &self) where !bytes.isEmpty {
            let place = Int.random(in: 0..<bytes.count, using: &self)
            switch Int.random(in: 0..<4, using: &self) {
            case 0: bytes[place] = .random(in: 0 ... .max, using: &self)
            case 1: bytes[place] = UInt8.random(in: 0x30...0x39, using: &self)   // a digit, so that more stays readable
            case 2: bytes.remove(at: place)
            default: bytes.insert(bytes[place], at: place)
            }
        }
        return Data(bytes)
    }
}

/// GitHub, without the network.
private final class FakeGitHub: URLProtocol {
    enum Answer { case data(Data), cutOff(Data), offline }
    nonisolated(unsafe) static var answers: [String: Answer] = [:]

    static var network: URLSessionConfiguration {
        let configuration = Updater.network
        configuration.protocolClasses = [FakeGitHub.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        func send(_ data: Data) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
        }
        switch Self.answers[url.lastPathComponent] ?? .offline {
        case .data(let data):
            send(data)
            client?.urlProtocolDidFinishLoading(self)
        case .cutOff(let data):
            send(data)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }
}

/// Whatever goes wrong with an update, the installed copy stays. The apps here are made up and have another identifier.
@MainActor
final class UpdateTests: XCTestCase {
    private var folder = URL(filePath: "/")
    private var installed: URL { folder.appending(path: "Applications/F13.app") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "F13Tests-" + UUID().uuidString)
        try makeApp(installed, version: "0.1.0")
    }
    override func tearDown() async throws {
        FakeGitHub.answers = [:]
        // macOS notes the made-up apps when they are moved; it must not remember them.
        let forget = Process()
        forget.executableURL = URL(filePath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        forget.arguments = ["-u", installed.path, folder.appending(path: "new/F13.app").path]
        (forget.standardOutput, forget.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try forget.run()
        forget.waitUntilExit()
        try FileManager.default.removeItem(at: folder)
    }

    private func makeApp(_ app: URL, version: String) throws {
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: contents.appending(path: "MacOS/Example"))
        let info = ["CFBundleIdentifier": "com.example.f13", "CFBundleShortVersionString": version, "CFBundleExecutable": "Example", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    }
    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, tool)
    }
    /// An update that is fine in every way, except that Apple and F13's developer never signed it.
    private func makeZip(version: String) throws -> Data {
        let app = folder.appending(path: "new/F13.app"), zip = folder.appending(path: "new.zip")
        try makeApp(app, version: version)
        try run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", app.path, zip.path)
        return try Data(contentsOf: zip)
    }
    private func updater() -> Updater {
        let updater = Updater(repository: "example/example", team: "ABCDE12345", bundleID: "com.example.f13", current: Version("0.1.0"),
                              installed: installed, network: FakeGitHub.network)
        updater.allow(isEnabled: { true }, canRestart: { true })
        return updater
    }
    private func release(_ version: String, size: Int) -> FakeGitHub.Answer {
        .data(Data(#"{"tag_name":"v\#(version)","assets":[{"name":"F13.zip","size":\#(size),"browser_download_url":"https://example.com/F13.zip"}]}"#.utf8))
    }
    private func notes() async -> [String] {
        let updater = updater()
        var notes: [String] = []
        updater.onNote = { if let note = $0 { notes.append(note) } }
        await updater.check()
        return notes
    }

    func testOnlyANewerReleaseIsLoaded() async throws {
        for version in ["0.1.0", "0.0.9"] {
            FakeGitHub.answers = ["latest": release(version, size: 10)]
            let notes = await notes()
            XCTAssertEqual(notes, ["Checking…", "Up to date · 0.1.0"])
        }
    }

    func testABadUpdateLeavesTheInstalledCopy() async throws {
        let zip = try makeZip(version: "0.2.0")
        let newer = release("0.2.0", size: zip.count)
        let cases: [(String, [String: FakeGitHub.Answer], [String])] = [
            ("offline", [:], []),
            ("not a release", ["latest": .data(Data("<html>".utf8))], []),
            ("offline during the download", ["latest": newer], ["Updating to 0.2.0…"]),
            ("cut off", ["latest": newer, "F13.zip": .cutOff(zip.prefix(200))], ["Updating to 0.2.0…"]),
            ("too short", ["latest": newer, "F13.zip": .data(zip.dropLast())], ["Updating to 0.2.0…"]),
            ("longer than promised", ["latest": newer, "F13.zip": .data(zip + [0])], ["Updating to 0.2.0…"]),
            ("not a zip", ["latest": release("0.2.0", size: 6), "F13.zip": .data(Data("no zip".utf8))], ["Updating to 0.2.0…"]),
            ("not signed by the developer", ["latest": newer, "F13.zip": .data(zip)], ["Updating to 0.2.0…"]),
        ]
        for (name, answers, between) in cases {
            FakeGitHub.answers = answers
            let notes = await notes()
            XCTAssertEqual(notes, ["Checking…"] + between + ["Could not update"], name)
            XCTAssertEqual(Release.version(of: installed), Version("0.1.0"), name)
        }
        try run("/usr/bin/codesign", "--verify", "--strict", installed.path)
    }

    func testAFailedSwapLeavesTheInstalledCopy() throws {
        XCTAssertThrowsError(try updater().install(folder.appending(path: "nowhere/F13.app")))
        let app = folder.appending(path: "new/F13.app"), applications = installed.deletingLastPathComponent().path
        try makeApp(app, version: "0.2.0")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: applications)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: applications) }
        XCTAssertThrowsError(try updater().install(app))
        XCTAssertEqual(Release.version(of: installed), Version("0.1.0"))
        try run("/usr/bin/codesign", "--verify", "--strict", installed.path)
    }
}

final class UnpackTests: XCTestCase {
    private var folder = URL(filePath: "/")
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "F13Tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        Unpack.remove(folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    private func makeZip(bytes: Int) throws -> URL {
        let source = folder.appending(path: "Some.app"), zip = folder.appending(path: "Some.zip")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: source.appending(path: "big"))
        let pack = Process()
        pack.executableURL = URL(filePath: "/usr/bin/ditto")
        pack.arguments = ["-c", "-k", "--norsrc", "--keepParent", source.path, zip.path]
        try pack.run()
        pack.waitUntilExit()
        return zip
    }
    private func fails(_ expected: Unpack.Failure, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("\(expected) was not noticed")
        } catch { XCTAssertEqual(error as? Unpack.Failure, expected) }
    }

    func testUnpacksOnlyWithinItsLimits() async throws {
        let zip = try makeZip(bytes: 3_000_000)
        XCTAssertLessThan(try Data(contentsOf: zip).count, 100_000, "only its contents are large")
        try await Unpack.zip(zip, to: folder.appending(path: "good"), maxSize: 3_000_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "good/Some.app/big").path))
        await fails(.tooLarge) { try await Unpack.zip(zip, to: folder.appending(path: "large"), maxSize: 2_999_999) }
        // Nobody ever writes to this pipe, so reading it never ends by itself.
        let pipe = folder.appending(path: "Never.zip")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        // More than once, because stopping it used to hang now and then.
        for _ in 0..<30 {
            await fails(.tooSlow) { try await Unpack.zip(pipe, to: folder.appending(path: "slow"), maxSize: 3_000_000, timeout: .milliseconds(20)) }
        }
    }

    func testNothingIsWrittenOutsideTheFolder() async throws {
        let outside = folder.appending(path: "outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let archives = [
            "UEsDBBQAAAAAAChik12DFtyMAQAAAAEAAAAOAAAALi4vb3V0c2lkZS50eHR4UEsBAhQDFAAAAAAAKGKTXYMW3IwBAAAAAQAAAA4AAAAAAAAAAAAAAIABAAAAAC4uL291dHNpZGUudHh0UEsFBgAAAAABAAEAPAAAAC0AAAAAAA==",
            "UEsDBAoAAAAAAChik10GUP3wCgAAAAoAAAADAAAAb3V0Li4vb3V0c2lkZVBLAwQUAAAAAAAoYpNdgxbcjAEAAAABAAAADwAAAG91dC9vdXRzaWRlLnR4dHhQSwECHgMKAAAAAAAoYpNdBlD98AoAAAAKAAAAAwAAAAAAAAAAAAAA7aEAAAAAb3V0UEsBAhQDFAAAAAAAKGKTXYMW3IwBAAAAAQAAAA8AAAAAAAAAAAAAAIABKwAAAG91dC9vdXRzaWRlLnR4dFBLBQYAAAAAAgACAG4AAABZAAAAAAA=",
        ]
        for (number, text) in archives.enumerated() {
            let zip = folder.appending(path: "\(number).zip")
            try XCTUnwrap(Data(base64Encoded: text)).write(to: zip)
            do {
                try await Unpack.zip(zip, to: folder.appending(path: "in\(number)"), maxSize: 1000)
                XCTAssertEqual(number, 0, "the second one must be refused")
            } catch { XCTAssertEqual(error as? Unpack.Failure, .damaged) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "outside.txt").path))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
        }
    }

    func testAFolderThatCannotBeReadIsRefusedAndRemoved() async throws {
        let zip = folder.appending(path: "hidden.zip"), out = folder.appending(path: "out")
        try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAAAAIVwAAAAAAAAAAAAAAAAIAAAARjEzLmFwcC9QSwMEFAAAAAAAAAAhXAAAAAAAAAAAAAAAAA8AAABGMTMuYXBwL2hpZGRlbi9QSwMEFAAAAAgAAAAhXCWztxZBAAAAUMMAABIAAABGMTMuYXBwL2hpZGRlbi9iaWftwQENAAAAwqD3T20PBxQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABPBlBLAQIUAxQAAAAAAAAAIVwAAAAAAAAAAAAAAAAIAAAAAAAAAAAAAADtQQAAAABGMTMuYXBwL1BLAQIUAxQAAAAAAAAAIVwAAAAAAAAAAAAAAAAPAAAAAAAAAAAAAADAQCYAAABGMTMuYXBwL2hpZGRlbi9QSwECFAMUAAAACAAAACFcJbO3FkEAAABQwwAAEgAAAAAAAAAAAAAApIFTAAAARjEzLmFwcC9oaWRkZW4vYmlnUEsFBgAAAAADAAMAswAAAMQAAAAAAA==")).write(to: zip)
        await fails(.damaged) { try await Unpack.zip(zip, to: out, maxSize: 10_000) }
        Unpack.remove(out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testALinkIsNotAnApp() throws {
        let app = folder.appending(path: "F13.app")
        XCTAssertNil(Unpack.app(named: "F13.app", in: folder))
        try FileManager.default.createSymbolicLink(at: app, withDestinationURL: URL(filePath: "/System/Applications/Calculator.app"))
        XCTAssertNil(Unpack.app(named: "F13.app", in: folder))
        try FileManager.default.removeItem(at: app)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        XCTAssertEqual(Unpack.app(named: "F13.app", in: folder), app)
    }

    func testRandomArchivesAreUnpackedOrRefused() async throws {
        let good = try Data(contentsOf: makeZip(bytes: 5000)), zip = folder.appending(path: "random.zip")
        var random = Random.fresh()
        for number in 0..<25 {
            try random.damage(good).write(to: zip)
            do {
                try await Unpack.zip(zip, to: folder.appending(path: "random\(number)"), maxSize: 10_000, timeout: .seconds(10))
            } catch Unpack.Failure.tooSlow {
                XCTFail("hangs: \(random.note)")
            } catch {}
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
