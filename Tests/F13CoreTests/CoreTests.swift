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

private extension Process {
    /// Not `waitUntilExit`, which could hang the tests.
    func finish() {
        for _ in 0..<6000 where isRunning { usleep(10_000) }
        if isRunning {
            kill(processIdentifier, SIGKILL)
            XCTFail("\(executableURL?.path ?? "") takes longer than a minute")
        }
    }
}

final class WindowPlaceTests: XCTestCase {
    private let size = NSSize(width: 320, height: 200)
    private let main = WindowPlace.Screen(frame: NSRect(x: 0, y: 0, width: 1440, height: 900), visible: NSRect(x: 0, y: 70, width: 1440, height: 805))
    private let left = WindowPlace.Screen(frame: NSRect(x: -1000, y: 100, width: 1000, height: 700), visible: NSRect(x: -1000, y: 100, width: 1000, height: 675))
    private func place(_ icon: NSRect?, _ screens: WindowPlace.Screen...) -> NSRect? { WindowPlace.frame(for: size, icon: icon, screens: screens) }

    func testUnderTheIcon() {
        XCTAssertEqual(place(NSRect(x: 700, y: 876, width: 40, height: 24), main, left), NSRect(x: 560, y: 669, width: 320, height: 200))
        XCTAssertEqual(place(NSRect(x: 1400, y: 876, width: 40, height: 24), main, left)?.maxX, 1432, "not over the edge")
        XCTAssertEqual(place(NSRect(x: -990, y: 776, width: 40, height: 24), main, left)?.minX, -992, "on the icon's own screen")
    }

    func testInTheCornerWithoutTheIcon() {
        let corner = NSRect(x: 1112, y: 669, width: 320, height: 200)
        let hidden = [nil, NSRect.zero, NSRect(x: 0, y: 0, width: 40, height: 24), NSRect(x: 700, y: 900, width: 40, height: 24),
                      NSRect(x: -3000, y: 876, width: 40, height: 24), NSRect(x: 700, y: 876, width: 0, height: 24)]
        for icon in hidden { XCTAssertEqual(place(icon, main, left), corner, "\(String(describing: icon))") }
        XCTAssertNil(place(nil))
    }

    func testAlwaysWholeOnTheScreen() {
        for screen in [main, left] {
            for x in stride(from: screen.frame.minX - 50, through: screen.frame.maxX + 50, by: 25) {
                for y in [screen.frame.minY, screen.visible.maxY, screen.frame.maxY - 24, screen.frame.maxY] {
                    let frame = place(NSRect(x: x, y: y, width: 40, height: 24), screen)!
                    XCTAssertTrue(screen.visible.contains(frame), "\(x) \(y)")
                }
            }
        }
        let low = WindowPlace.Screen(frame: NSRect(x: 0, y: 0, width: 800, height: 230), visible: NSRect(x: 0, y: 0, width: 800, height: 205))
        XCTAssertTrue(low.visible.contains(place(nil, low)!))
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

    func testNoOfferedKeyIsNeededForTyping() {
        for code in UInt16(0)...127 { if let key = SourceKey(keyCode: code) { XCTAssertFalse(SourceKey.isTyping(key.usage), key.name) } }
        XCTAssertTrue([letterA, 0x7_0000_0027, 0x7_0000_0059].allSatisfy(SourceKey.isTyping))
        XCTAssertFalse(SourceKey.isTyping(escape) || SourceKey.isTyping(0x1_0000_0004))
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
        // Encoded only once: the order inside may be another one the next time.
        let both = [Data("{".utf8), try JSONEncoder().encode(bad)]
        for damaged in both {
            defaults.set(damaged, forKey: "assignments")
            let first = remapper(FakeKeyboard())
            XCTAssertTrue(first.foundDamage)
            XCTAssertTrue(first.assign(caps, to: .f18))
            XCTAssertFalse(remapper(FakeKeyboard()).foundDamage, "said once")
        }
        XCTAssertEqual(defaults.data(forKey: "damagedAssignments1"), both[0], "not overwritten by the next one")
        XCTAssertEqual(defaults.data(forKey: "damagedAssignments2"), both[1])
        XCTAssertNil(defaults.object(forKey: "damagedAssignments3"))
    }

    func testSettingsThatAreFineOrMissingAreNotCalledDamaged() {
        XCTAssertFalse(remapper(FakeKeyboard()).foundDamage)
        _ = remapper(FakeKeyboard()).assign(caps, to: .f18)
        XCTAssertFalse(remapper(FakeKeyboard()).foundDamage)
        XCTAssertNil(defaults.object(forKey: "damagedAssignments1"))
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

    func testALetterChangedByAnotherAppIsNamed() async {
        let keyboard = FakeKeyboard([map(letterA, letterB)])
        let model = model(keyboard)
        model.choose(.f18)
        model.pressed(57)
        await settle(model)
        XCTAssertEqual(model.message, AppModel.blocked)
        XCTAssertEqual(keyboard.mapping, [map(letterA, letterB)])
        keyboard.mapping = []
        model.refresh()
        XCTAssertNil(model.message)

        keyboard.refuses = true
        model.choose(.f18)
        model.pressed(57)
        await settle(model)
        XCTAssertEqual(model.message, AppModel.refused, "no letter is to blame here")
    }

    func testOnlyCommandQAndCommandWPassWhileWaiting() throws {
        func passes(_ characters: String, _ flags: NSEvent.ModifierFlags, _ type: NSEvent.EventType = .keyDown) throws -> Bool {
            KeyCapture.isWindowShortcut(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)))
        }
        XCTAssertTrue(try passes("q", .command))
        XCTAssertTrue(try passes("w", .command))
        XCTAssertTrue(try passes("Q", [.command, .capsLock]))
        XCTAssertFalse(try passes("q", []))
        XCTAssertFalse(try passes("a", .command))
        XCTAssertFalse(try passes("q", [.command, .shift]))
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

    func testInTheDiskImageF13AsksToBeMovedAndLeavesAutoLaunchAlone() {
        var status = SMAppService.Status.notRegistered, asked = 0
        let item = LoginItem(status: { status }, register: { asked += 1; status = .enabled }, unregister: { status = .notRegistered })
        let keyboard = FakeKeyboard()
        func start(inImage: Bool) -> AppModel {
            let model = AppModel(defaults: defaults, system: system([keyboard]), loginItem: item, isOnReadOnlyDisk: inImage)
            model.start()
            return model
        }
        let image = start(inImage: true)
        XCTAssertNil(image.message, "only once the window opens")
        for _ in 0..<2 {
            image.opened()
            XCTAssertEqual(image.message, "Move F13 to Applications.")
            image.closed()
            XCTAssertNil(image.message)
        }
        XCTAssertFalse(image.autoLaunch)
        XCTAssertEqual(asked, 0)

        let moved = start(inImage: false)
        XCTAssertTrue(moved.autoLaunch, "this is the first start")
        XCTAssertEqual(asked, 1)
        moved.opened()
        XCTAssertNil(moved.message)

        // Turned off by the person, wherever that was.
        defaults.removeObject(forKey: "started")
        let second = start(inImage: true)
        second.setAutoLaunch(false)
        XCTAssertFalse(start(inImage: false).autoLaunch)
        XCTAssertEqual(asked, 1)
    }

    func testAutoLaunchTurnedOnInTheDiskImageIsMadeAnewAfterMoving() {
        var status = SMAppService.Status.notRegistered, calls: [String] = []
        let item = LoginItem(status: { status }, register: { calls.append("register"); status = .enabled },
                             unregister: { calls.append("unregister"); status = .notRegistered })
        func start(inImage: Bool) -> AppModel {
            let model = AppModel(defaults: defaults, system: system([]), loginItem: item, isOnReadOnlyDisk: inImage)
            model.start()
            return model
        }
        start(inImage: true).setAutoLaunch(true)
        XCTAssertEqual(calls, ["register"])
        let moved = start(inImage: false)
        XCTAssertEqual(calls, ["register", "unregister", "register"], "the old one leads to the image")
        XCTAssertTrue(moved.autoLaunch)
        XCTAssertNil(moved.message)
        _ = start(inImage: false)
        XCTAssertEqual(calls.count, 3, "only at the first start")
    }

    func testVoiceOverIsToldEverythingOnce() {
        let model = model(FakeKeyboard())
        model.message = AppModel.refused
        XCTAssertNil(model.news(), "nothing while the window is closed")
        model.message = nil
        model.opened()
        XCTAssertNil(model.news())

        model.choose(.f18)
        XCTAssertEqual(model.news(), "Press a key for F18")
        XCTAssertNil(model.news())
        model.pressed(0)
        XCTAssertEqual(model.news(), "You need that key. Try Caps Lock, right ⌘ or right ⌥.")
        model.pressed(1)
        XCTAssertNil(model.news(), "the same message")
        model.cancel()
        XCTAssertNil(model.news())
        model.choose(.f18)
        XCTAssertEqual(model.news(), "Press a key for F18", "waits anew")
        model.closed()
        XCTAssertNil(model.news())

        // A message that stays is not repeated with every opening.
        model.message = AppModel.refused
        model.opened()
        model.message = AppModel.refused
        XCTAssertEqual(model.news(), AppModel.refused)
        model.closed()
        XCTAssertNil(model.news())
    }

    func testEveryNameFitsOnItsKeyWithoutShrinking() {
        // The window is 320 wide with 14 at each side, four keys in a row 8 apart, and 4 inside each key.
        let row: CGFloat = 320 - 2 * 14 - 3 * 8
        let room: CGFloat = row / 4 - 2 * 4
        let names = (0...127).compactMap { SourceKey(keyCode: $0)?.name } + ["Press…", "10 keys", "Key FFFF"]
        for name in names {
            let width = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]).size().width
            XCTAssertLessThanOrEqual(width, room, name)
        }
    }

    func testAnErrorIsMoreImportantThanMoving() {
        defaults.set(Data("{".utf8), forKey: "assignments")
        let item = LoginItem(status: { .notRegistered }, register: {}, unregister: {})
        let model = AppModel(defaults: defaults, system: system([FakeKeyboard()]), loginItem: item, isOnReadOnlyDisk: true)
        model.start()
        model.opened()
        XCTAssertEqual(model.message, AppModel.damaged)
        model.closed()
        model.opened()
        XCTAssertEqual(model.message, AppModel.move)
    }

    func testKnowsAReadOnlyDisk() throws {
        func hdiutil(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/hdiutil")
            process.arguments = arguments + ["-quiet"]
            try process.run()
            process.finish()
            XCTAssertEqual(process.terminationStatus, 0, arguments[0])
        }
        // A real image. macOS does not call its own system disk read-only, so that cannot stand in for one.
        let content = folder.appending(path: "content"), place = folder.appending(path: "place"), image = folder.appending(path: "test.dmg")
        try FileManager.default.createDirectory(at: content.appending(path: "Some.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try hdiutil("create", "-srcfolder", content.path, "-volname", "F13Test", "-format", "UDZO", image.path)
        try hdiutil("attach", image.path, "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", place.path)
        defer { try? hdiutil("detach", place.path, "-force") }
        XCTAssertTrue(AppModel.isOnReadOnlyDisk(place.appending(path: "Some.app")))
        XCTAssertFalse(AppModel.isOnReadOnlyDisk(folder))
        XCTAssertFalse(AppModel.isOnReadOnlyDisk(folder.appending(path: "nowhere")))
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

        // F13 started again before anyone opened the window.
        let second = AppModel(defaults: defaults, system: system([]), loginItem: item)
        second.start()
        XCTAssertEqual(second.message, AppModel.askLogin)
        second.opened()
        XCTAssertEqual(second.message, AppModel.askLogin, "seen now")
        let third = AppModel(defaults: defaults, system: system([]), loginItem: item)
        third.start()
        XCTAssertNil(third.message)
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
                try await updater.verify(URL(filePath: path), version: Version("1")!, over: Build(version: "0.1.0", number: "1")!)
                XCTFail("\(path) was accepted")
            } catch {}
        }
    }
}

final class ReleaseTests: XCTestCase {
    private let page = "https://github.com/a/b/releases/"

    func testReadsTheNewestRelease() throws {
        XCTAssertEqual(Release.latest(of: "a/b")?.absoluteString, page + "latest")
        let release = try Release(location: page + "tag/v0.2.10", repository: "a/b")
        XCTAssertEqual(release.version, Version("0.2.10"))
        XCTAssertEqual(release.zip.absoluteString, page + "download/v0.2.10/F13.zip")
    }

    func testRefusesAnyOtherAddress() {
        let addresses = [
            "", "/a/b/releases/tag/v0.2.0", page, page + "latest",
            "http://github.com/a/b/releases/tag/v0.2.0",
            "https://github.com.example.com/a/b/releases/tag/v0.2.0", "https://example.com/a/b/releases/tag/v0.2.0",
            "https://github.com@example.com/a/b/releases/tag/v0.2.0", "https://github.com:444/a/b/releases/tag/v0.2.0",
            "https://github.com/x/b/releases/tag/v0.2.0", "https://github.com/a/x/releases/tag/v0.2.0",
            "https://github.com/x/../a/b/releases/tag/v0.2.0",
        ]
        let versions = ["", "0.2.0", "v", "vv0.2.0", "v0.2", "v0.2.0.1", "v0.2.x", "v0.2.+1", "v0.2.-1", "v0.02.0", "v0.2.0-beta", "v0.2.0/",
                        "v0.2.0/more", "v0.2.0?x=1", "v0.2.0#x", "v0.2.0 ", "v0.2.0\n", "v0.2.0/../v0.3.0", "v0.2.0, " + page + "tag/v0.3.0"]
        for address in addresses + versions.map({ page + "tag/" + $0 }) {
            XCTAssertThrowsError(try Release(location: address, repository: "a/b"), address)
        }
    }

    func testRefusesAWrongSize() throws {
        XCTAssertEqual(try Release.size(promised: 1), 1)
        XCTAssertEqual(try Release.size(promised: Int64(Release.maxSize)), Release.maxSize)
        for size in [-1, 0, Int64(Release.maxSize) + 1, .max] { XCTAssertThrowsError(try Release.size(promised: size)) }
    }

    /// Any address either names a version of this repository or is refused.
    func testRandomAddressesAreReadOrRefused() {
        var random = Random.fresh()
        for _ in 0..<5000 {
            let address = String(decoding: random.damage(Data((page + "tag/v0.12.3").utf8)), as: UTF8.self)
            guard let release = try? Release(location: address, repository: "a/b") else { continue }
            XCTAssertEqual(address, page + "tag/v\(release.version)", random.note)
            XCTAssertEqual(release.zip.absoluteString, page + "download/v\(release.version)/F13.zip", random.note)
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
        XCTAssertNil(Release.build(of: app))
        for (version, number) in [("0.2.0", "4"), ("0.1.0", "3")] {
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version, "CFBundleVersion": number, "CFBundleIdentifier": "id" + version], format: .xml, options: 0)
            try info.write(to: app.appending(path: "Contents/Info.plist"))
            XCTAssertEqual(Release.build(of: app)?.description, "\(version) (\(number))")
        }
        // A build number is what the release process writes; an app without one is not an F13 release.
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "0.2.0"], format: .xml, options: 0)
        try info.write(to: app.appending(path: "Contents/Info.plist"))
        XCTAssertNil(Release.build(of: app))
    }

    func testBuildsAreWrittenLikeApplesAndOnlyANewerBuildReplacesAnother() {
        XCTAssertEqual(Build(version: "1.0.2", number: "12")?.description, "1.0.2 (12)")
        for (version, number) in [("1.0", "9"), ("v1.0.0", "9"), ("1.0.0 ", "9"), ("1.0.0", "0"), ("1.0.0", "-1"), ("1.0.0", "09"),
                                  ("1.0.0", "9.1"), ("1.0.0", " 9"), ("1.0.0", "+9"), ("1.0.0", ""), ("1.0.0", "٩")] {
            XCTAssertNil(Build(version: version, number: number), "\(version) (\(number))")
        }
        XCTAssertNil(Build(version: "1.0.0", number: nil))
        let installed = Build(version: "1.0.0", number: "9")!
        XCTAssertTrue(Build(version: "1.0.1", number: "10")!.replaces(installed))
        XCTAssertTrue(Build(version: "2.0.0", number: "30")!.replaces(installed))
        // An old build under a new version, a new build under an old version, the same build, an older one.
        for (version, number) in [("1.0.1", "9"), ("1.0.1", "8"), ("1.0.0", "10"), ("0.1.5", "10"), ("1.0.0", "9"), ("0.1.5", "8")] {
            XCTAssertFalse(Build(version: version, number: number)!.replaces(installed), "\(version) (\(number))")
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
    enum Answer {
        case offline
        case moved(String, status: Int = 302)
        case file(Data, length: Int?, isCutOff: Bool = false, status: Int = 200)
        /// Sends the data at once and the end only three seconds later, unless the app has left by then.
        case slow(Data, length: Int)
        case status(Int)
    }
    nonisolated(unsafe) static var answers: [String: Answer] = [:]
    nonisolated(unsafe) static var asked: [String] = []
    nonisolated(unsafe) static var wasHeardToTheEnd = false
    nonisolated(unsafe) private var isStopped = false

    static var network: URLSessionConfiguration {
        let configuration = Updater.network
        configuration.protocolClasses = [FakeGitHub.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { isStopped = true }
    override func startLoading() {
        let url = request.url!
        Self.asked.append("\(request.httpMethod!) \(url.absoluteString)")
        func answer(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        switch Self.answers[url.absoluteString] ?? .offline {
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        case .moved(let address, let status):
            let response = answer(status, ["Location": address])
            if (300..<400).contains(status), let next = URL(string: address) {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: response)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .file(let data, let length, let isCutOff, let status):
            client?.urlProtocol(self, didReceive: answer(status, length.map { ["Content-Length": String($0)] } ?? [:]), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            if isCutOff {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        case .slow(let data, let length):
            client?.urlProtocol(self, didReceive: answer(200, ["Content-Length": String(length)]), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            nonisolated(unsafe) let me = self
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                guard !me.isStopped else { return }
                Self.wasHeardToTheEnd = true
                me.client?.urlProtocolDidFinishLoading(me)
            }
        case .status(let status):
            client?.urlProtocol(self, didReceive: answer(status), cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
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
        forget.finish()
        try FileManager.default.removeItem(at: folder)
    }

    private func makeApp(_ app: URL, version: String, build: String = "1") throws {
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: contents.appending(path: "MacOS/Example"))
        let info = ["CFBundleIdentifier": "com.example.f13", "CFBundleShortVersionString": version, "CFBundleVersion": build, "CFBundleExecutable": "Example", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    }
    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.finish()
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
        let updater = Updater(repository: "example/example", team: "ABCDE12345", bundleID: "com.example.f13",
                              installed: installed, lock: folder.appending(path: "update.lock"), network: FakeGitHub.network)
        updater.allow(isEnabled: { true }, canRestart: { true })
        return updater
    }
    private let page = "https://github.com/example/example/releases/"
    private func notes() async -> [String] {
        FakeGitHub.asked = []
        let updater = updater()
        var notes: [String] = []
        updater.onNote = { if let note = $0 { notes.append(note) } }
        await updater.check()
        return notes
    }

    func testOnlyANewerReleaseIsLoaded() async throws {
        for version in ["0.1.0", "0.0.9"] {
            FakeGitHub.answers = [page + "latest": .moved(page + "tag/v\(version)")]
            let notes = await notes()
            XCTAssertEqual(notes, ["Checking…", "Up to date · 0.1.0 (1)"])
            XCTAssertEqual(FakeGitHub.asked, ["HEAD \(page)latest"], "the redirect is read, not followed")
        }
    }

    func testComparesWithTheCopyOnTheDisk() async throws {
        FakeGitHub.answers = [page + "latest": .moved(page + "tag/v0.2.0")]
        try FileManager.default.removeItem(at: installed)
        try makeApp(installed, version: "0.2.0")
        let replaced = await notes()
        XCTAssertEqual(replaced, ["Checking…", "Up to date · 0.2.0 (1)"])
        try FileManager.default.removeItem(at: installed)
        let gone = await notes()
        XCTAssertEqual(gone, ["Checking…", "Could not update"])
        XCTAssertEqual(FakeGitHub.asked, ["HEAD \(page)latest"])
    }

    func testAnythingBesideTheAppIsRefused() async throws {
        _ = try makeZip(version: "0.2.0")
        let new = folder.appending(path: "new"), zip = folder.appending(path: "more.zip")
        XCTAssertTrue(Release.isAlone("F13.app", in: new))
        try run("/usr/bin/ditto", "-c", "-k", "--norsrc", new.path, zip.path)
        let release = try Release(location: page + "tag/v0.2.0", repository: "example/example"), updater = updater()
        func load() async throws -> URL {
            let data = try Data(contentsOf: zip)
            FakeGitHub.answers = [release.zip.absoluteString: .file(data, length: data.count)]
            return try await updater.download(release, to: folder.appending(path: "load-" + UUID().uuidString))
        }
        _ = try await load()
        try Data("x".utf8).write(to: new.appending(path: "more"))
        XCTAssertFalse(Release.isAlone("F13.app", in: new))
        try FileManager.default.removeItem(at: zip)
        try run("/usr/bin/ditto", "-c", "-k", "--norsrc", new.path, zip.path)
        do {
            _ = try await load()
            XCTFail("something lies beside the app")
        } catch {}
        // `FileManager` does not tell about this one.
        try FileManager.default.moveItem(at: new.appending(path: "more"), to: new.appending(path: "._more"))
        XCTAssertFalse(Release.isAlone("F13.app", in: new))
        XCTAssertFalse(Release.isAlone("F13.app", in: folder.appending(path: "nowhere")))
    }

    func testAWrongAnswerLoadsNothing() async throws {
        let newer = page + "tag/v0.2.0"
        let answers: [FakeGitHub.Answer] = [
            .offline, .status(404), .status(302), .file(Data("<html>".utf8), length: 6), .moved(newer, status: 200), .moved(newer, status: 301),
            .moved("http://github.com/example/example/releases/tag/v0.2.0"), .moved("https://github.com/someone/else/releases/tag/v0.2.0"),
            .moved(newer + "/more"), .moved(page + "tag/latest"),
        ]
        for answer in answers {
            FakeGitHub.answers = [page + "latest": answer]
            let notes = await notes()
            XCTAssertEqual(notes, ["Checking…", "Could not update"], "\(answer)")
            XCTAssertEqual(FakeGitHub.asked, ["HEAD \(page)latest"], "\(answer)")
        }
    }

    /// The signature would refuse all of these later. Here the download itself has to.
    func testOnlyExactlyWhatWasPromisedIsLoaded() async throws {
        let zip = try makeZip(version: "0.2.0"), size = zip.count
        let release = try Release(location: page + "tag/v0.2.0", repository: "example/example")
        let address = release.zip.absoluteString, http = "http://assets.example.com/1"
        let updater = updater()
        func load(_ answers: [String: FakeGitHub.Answer]) async throws -> URL {
            FakeGitHub.answers = answers
            return try await updater.download(release, to: folder.appending(path: "load-" + UUID().uuidString))
        }
        let app = try await load([address: .file(zip, length: size)])
        XCTAssertEqual(Release.build(of: app)?.version, Version("0.2.0"))
        let bad: [(String, [String: FakeGitHub.Answer])] = [
            ("shorter than promised", [address: .file(zip, length: size + 1)]),
            ("longer than promised", [address: .file(zip + [0], length: size)]),
            ("no size", [address: .file(zip, length: nil)]),
            ("over http", [address: .moved(http), http: .file(zip, length: size)]),
            ("404 with a file", [address: .file(zip, length: size, status: 404)]),
            ("500 with a file", [address: .file(zip, length: size, status: 500)]),
            ("longer, and it goes on", [address: .slow(zip + [0], length: size)]),
        ]
        FakeGitHub.wasHeardToTheEnd = false
        for (name, answers) in bad {
            do {
                _ = try await load(answers)
                XCTFail(name)
            } catch {}
        }
        XCTAssertFalse(FakeGitHub.wasHeardToTheEnd, "stops right after the promised size")
    }

    func testABadUpdateLeavesTheInstalledCopy() async throws {
        let zip = try makeZip(version: "0.2.0"), size = zip.count
        let address = page + "download/v0.2.0/F13.zip", asset = "https://assets.example.com/1"
        let cases: [(String, [String: FakeGitHub.Answer], [String])] = [
            ("offline during the download", [:], []),
            ("no such file", [address: .status(404)], []),
            ("moved to http", [address: .moved("http://assets.example.com/1"), "http://assets.example.com/1": .file(zip, length: size)], []),
            ("no size", [address: .moved(asset), asset: .file(zip, length: nil)], [asset]),
            ("no bytes", [address: .moved(asset), asset: .file(Data(), length: 0)], [asset]),
            ("too large", [address: .moved(asset), asset: .file(zip, length: Release.maxSize + 1)], [asset]),
            ("cut off", [address: .moved(asset), asset: .file(zip.prefix(200), length: size, isCutOff: true)], [asset]),
            ("too short", [address: .moved(asset), asset: .file(zip.dropLast(), length: size)], [asset]),
            ("longer than promised", [address: .moved(asset), asset: .file(zip + [0], length: size)], [asset]),
            ("not a zip", [address: .moved(asset), asset: .file(Data("no zip".utf8), length: 6)], [asset]),
            ("not signed by the developer", [address: .moved(asset), asset: .file(zip, length: size)], [asset]),
        ]
        for (name, answers, followed) in cases {
            FakeGitHub.answers = answers.merging([page + "latest": .moved(page + "tag/v0.2.0")]) { a, _ in a }
            let notes = await notes()
            XCTAssertEqual(notes, ["Checking…", "Updating…", "Could not update"], name)
            XCTAssertEqual(FakeGitHub.asked, ["HEAD \(page)latest", "GET \(address)"] + followed.map { "GET \($0)" }, name)
            XCTAssertEqual(Release.build(of: installed)?.version, Version("0.1.0"), name)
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
        XCTAssertEqual(Release.build(of: installed)?.version, Version("0.1.0"))
        try run("/usr/bin/codesign", "--verify", "--strict", installed.path)
    }

    /// Asked by Claude, the open app checks even with Auto-update off, and only while Claude access is on.
    func testClaudesRequestIsFollowedWithAutoUpdateOff() async {
        FakeGitHub.answers = [page + "latest": .moved(page + "tag/v0.1.0")]
        let updater = updater()
        updater.allow(isEnabled: { false }, canRestart: { true })
        var notes: [String] = []
        updater.onNote = { if let note = $0 { notes.append(note) } }
        await updater.check()
        XCTAssertEqual(notes, [], "Auto-update is off")
        await updater.check(asked: { false })
        XCTAssertEqual(notes, [], "Claude access is off")
        await updater.check(asked: { true })
        XCTAssertEqual(notes, ["Checking…", "Up to date · 0.1.0 (1)"])
    }

    /// The main thing for F13: the program that Claude starts sets no keys, writes no settings and leaves the login item
    /// alone. It is given nothing that could: no model, no keyboards, no login item. Here it talks the protocol through
    /// every tool, and afterwards its settings and the test's own are as they were.
    func testClaudesProgramSetsNoKeysWritesNoSettingsAndLeavesLoginAlone() async throws {
        let domain = "co.example.f13-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: ClaudeAccess.key)
        func keys() -> [String] {
            CFPreferencesAppSynchronize(domain as CFString)
            return (CFPreferencesCopyKeyList(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []).sorted()
        }
        XCTAssertEqual(keys(), [ClaudeAccess.key])
        let ownBefore = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") as NSDictionary?
        let zip = try makeZip(version: "0.2.0"), address = page + "download/v0.2.0/F13.zip"
        FakeGitHub.answers = [page + "latest": .moved(page + "tag/v0.2.0"), address: .file(zip, length: zip.count)]

        let server = MCPServer(ClaudeMode.app(updater: updater(), bundleID: domain, appIDs: []))
        server.log = { _ in }
        func ask(_ id: Int, _ method: String, _ params: [String: Any]) async throws -> [String: Any] {
            let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            let given = await server.answer(.text(data))
            let answer = try XCTUnwrap(given)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: answer) as? [String: Any])
        }
        func content(_ answer: [String: Any]) -> [String: Any] {
            ((answer["result"] as? [String: Any])?["structuredContent"] as? [String: Any]) ?? [:]
        }
        _ = try await ask(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [:], "clientInfo": ["name": "test", "version": "1"]])
        let list = try await ask(2, "tools/list", [:])
        XCTAssertEqual(((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }, ["check_for_update", "update"])
        let check = content(try await ask(3, "tools/call", ["name": "check_for_update"]))
        XCTAssertEqual(check["state"] as? String, "available")
        XCTAssertEqual(check["installed"] as? String, "0.1.0 (1)")
        XCTAssertEqual(check["latest"] as? String, "0.2.0")
        // Not signed by F13's developer, so nothing is installed.
        let update = content(try await ask(4, "tools/call", ["name": "update"]))
        XCTAssertEqual(update["state"] as? String, "failed")
        XCTAssertEqual(Release.build(of: installed)?.description, "0.1.0 (1)")
        let wrong = content(try await ask(5, "tools/call", ["name": "update", "arguments": ["version": "9.9.9"]]))
        XCTAssertNotNil(wrong["message"], "no arguments are taken")
        // Turned off in the window: nothing works, not even the check.
        defaults.set(false, forKey: ClaudeAccess.key)
        let off = content(try await ask(6, "tools/call", ["name": "check_for_update"]))
        XCTAssertEqual(off["message"] as? String, F13Tools.whereToAllow)

        XCTAssertEqual(keys(), [ClaudeAccess.key], "no setting was written: no keys, no \"started\", no Auto-launch")
        XCTAssertEqual(UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") as NSDictionary?, ownBefore)
        try run("/usr/bin/codesign", "--verify", "--strict", installed.path)
    }

    /// What Claude's program may run is fixed in its source: it is decided before anything else, and its file names none of
    /// the parts that set keys, write settings or change the login item.
    func testClaudesProgramStartsFirstAndKnowsNothingThatChangesTheMac() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/F13")
        let main = try String(contentsOf: sources.appending(path: "F13App.swift"), encoding: .utf8)
        let start = try XCTUnwrap(main.range(of: "static func main() {"))
        let body = main[start.upperBound...]
        let mode = try XCTUnwrap(body.range(of: "MCPMode.asked(CommandLine.arguments)"))
        for later in ["OneCopy.keep", "Move.settings", "NSApplication.shared", "AppModel"] {
            let found = try XCTUnwrap(body.range(of: later), later)
            XCTAssertLessThan(mode.lowerBound, found.lowerBound, "\(later) comes after the check for --mcp")
        }
        XCTAssertNotNil(body.range(of: "case .yes: MCPMode.run { ClaudeMode.app() }"))
        let claude = try String(contentsOf: sources.appending(path: "ClaudeMode.swift"), encoding: .utf8)
        for word in ["AppModel", "Remapper", "KeyboardSystem", "KeyMapping", "LoginItem", "SMAppService", "UserDefaults", "Move.settings",
                     "OneCopy", "NSApplication", "NSStatusBar", "NSWindow", "Reopen", "install(", "NSWorkspace", "Process("] {
            XCTAssertNil(claude.range(of: word), "ClaudeMode uses \(word)")
        }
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
        try run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent", source.path, zip.path)
        return zip
    }
    private func run(_ tool: String, _ arguments: String..., in place: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = place
        try process.run()
        process.finish()
        XCTAssertEqual(process.terminationStatus, 0, tool)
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

    func testEverythingInTheArchiveCountsAndCanBeRemoved() async throws {
        let inner = folder.appending(path: "inner"), file = inner.appending(path: "file"), zip = folder.appending(path: "all.zip"), out = folder.appending(path: "out")
        defer { try? run("/bin/chmod", "-R", "-N", folder.path) }
        try FileManager.default.createDirectory(at: inner.appending(path: "kept"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        try Data("x".utf8).write(to: inner.appending(path: "kept/file"))
        try Data(count: 3_000_000).write(to: file.appending(path: "..namedfork/rsrc"))
        try run("/bin/chmod", "+a", "everyone deny delete,delete_child,writesecurity", inner.appending(path: "kept").path)
        try run("/usr/bin/ditto", "-c", "-k", "--rsrc", "--acl", "--sequesterRsrc", inner.path, zip.path)
        await fails(.tooLarge) { try await Unpack.zip(zip, to: out, maxSize: 1_000_000) }
        Unpack.remove(out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        // Now the limit does not end it early.
        try await Unpack.zip(zip, to: out, maxSize: 10_000_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appending(path: "kept/file").path))
        Unpack.remove(out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testFilesThatMacOSDoesNotShowCountToo() async throws {
        let inner = folder.appending(path: "inner"), out = folder.appending(path: "out")
        let large = folder.appending(path: "large.zip"), locked = folder.appending(path: "locked.zip")
        try FileManager.default.createDirectory(at: inner.appending(path: "._locked"), withIntermediateDirectories: true)
        try Data(count: 3_000_000).write(to: inner.appending(path: "._large"))
        try Data("x".utf8).write(to: inner.appending(path: "._locked/file"))
        try run("/usr/bin/zip", "-q", large.path, "._large", in: inner)
        await fails(.tooLarge) { try await Unpack.zip(large, to: out, maxSize: 1_000_000) }
        try await Unpack.zip(large, to: out, maxSize: 3_000_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: inner.appending(path: "._locked").path)
        try run("/usr/bin/zip", "-q", locked.path, "._locked", "._locked/file", in: inner)
        await fails(.damaged) { try await Unpack.zip(locked, to: out, maxSize: 3_000_000) }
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

final class CopyTests: XCTestCase {
    private func start(_ script: String) throws -> (process: Process, copy: Copy) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script + "; echo ready; while :; do /bin/sleep 0.1; done"]
        process.standardOutput = output
        try process.run()
        addTeardownBlock { kill(process.processIdentifier, SIGKILL) }
        XCTAssertEqual(output.fileHandleForReading.readData(ofLength: 5), Data("ready".utf8))
        return (process, try XCTUnwrap(Copy(pid: process.processIdentifier)))
    }

    func testTheCopyStartedLastStays() {
        let first = Copy(pid: 900, started: 1), second = Copy(pid: 50, started: 2), third = Copy(pid: 60, started: 2)
        XCTAssertEqual(first.toQuit(among: []), [])
        XCTAssertEqual(first.toQuit(among: [first]), [], "macOS lists this copy too")
        XCTAssertEqual(second.toQuit(among: [first, second]), [first])
        XCTAssertNil(first.toQuit(among: [first, second]))
        // Whatever they see of each other, in any order, exactly one stays.
        let all = [first, second, third]
        for copies in [all, all.reversed(), [second, third, first]] {
            XCTAssertEqual(copies.filter { $0.toQuit(among: copies) != nil }, [third])
        }
        XCTAssertEqual(third.toQuit(among: all), [first, second])
    }

    func testReadsWhenAProcessWasStarted() throws {
        let first = try start(":").copy, second = try start(":").copy
        XCTAssertEqual(second.toQuit(among: [first, second]), [first])
        XCTAssertNil(first.toQuit(among: [first, second]))
        XCTAssertTrue(first.isRunning)
        XCTAssertFalse(Copy(pid: first.pid, started: first.started - 1).isRunning, "another process with the same number")
        XCTAssertNil(Copy(pid: 1), "not of this person")
    }

    func testAsksFirstAndForcesOnlyWhatStays() throws {
        let polite = try start(":").copy, stubborn = try start("trap '' TERM").copy
        var forced: [Copy] = []
        XCTAssertTrue(Copy.quit([polite, stubborn], patience: .milliseconds(500), ask: { kill($0.pid, SIGTERM) }, force: {
            forced.append($0)
            kill($0.pid, SIGKILL)
        }))
        XCTAssertEqual(forced, [stubborn])
        XCTAssertFalse(polite.isRunning || stubborn.isRunning)
        XCTAssertTrue(Copy.quit([], ask: { _ in XCTFail() }, force: { _ in XCTFail() }))
    }

    func testDoesNotWaitForever() throws {
        let copy = try start(":").copy, begin = ContinuousClock.now
        XCTAssertFalse(Copy.quit([copy], patience: .milliseconds(200), ask: { _ in }, force: { _ in }))
        XCTAssertLessThan(ContinuousClock.now - begin, .seconds(4))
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
        shell.finish()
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

    /// A program that Claude started has the app's name. After an update it must not count as the new copy.
    func testDoesNotTakeClaudesProgramForTheApp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "F13Tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A short name of its own, so that a real F13 on this Mac does not count.
        let name = "F13T\(Int.random(in: 1000...9999))", program = folder.appending(path: name)
        // A small program of its own, never a copy of one of macOS's: macOS stops such copies, and may say they are damaged.
        let source = folder.appending(path: "wait.c")
        try "#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
        let build = Process()
        build.executableURL = URL(filePath: "/usr/bin/xcrun")
        build.arguments = ["clang", "-o", program.path, source.path]
        try build.run()
        build.finish()
        XCTAssertEqual(build.terminationStatus, 0, "the program was built")
        func isRunning() throws -> Bool {
            let shell = Process()
            shell.executableURL = URL(filePath: "/bin/sh")
            shell.arguments = ["-c", Reopen.isRunning(named: name)]
            (shell.standardOutput, shell.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            try shell.run()
            shell.finish()
            return shell.terminationStatus == 0
        }
        func start(_ arguments: [String]) throws -> Process {
            let process = Process()
            process.executableURL = program
            process.arguments = arguments
            try process.run()
            return process
        }
        XCTAssertFalse(try isRunning())
        let claude = try start(["--mcp"])
        defer { claude.terminate() }
        usleep(200_000)
        XCTAssertTrue(claude.isRunning, "the program still runs, so the check means something")
        XCTAssertFalse(try isRunning(), "Claude's program is not the app")
        let app = try start(["--quietly"])
        defer { app.terminate() }
        usleep(200_000)
        XCTAssertTrue(try isRunning())
        XCTAssertTrue(claude.isRunning && app.isRunning)
    }
}
