import XCTest
@testable import F13Core

private let caps = SourceKey.capsLock
private let rightCommand: UInt64 = 0x7_0000_00E7
private let rightOption: UInt64 = 0x7_0000_00E6
private let escape: UInt64 = 0x7_0000_0029

private func map(_ source: UInt64, _ target: UInt64) -> KeyMapping { KeyMapping(source: source, target: target) }
private func map(_ source: UInt64, _ key: FunctionKey) -> KeyMapping { map(source, key.usage) }

private final class FakeKeyboard: Keyboard {
    var mapping: [KeyMapping]
    var writes = 0
    var refuses = false
    init(_ mapping: [KeyMapping] = []) { self.mapping = mapping }
    func write(_ mapping: [KeyMapping]) -> Bool {
        writes += 1
        if !refuses { self.mapping = mapping }
        return !refuses
    }
}

@MainActor
final class CoreTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "F13Tests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func remapper(_ keyboards: FakeKeyboard...) -> Remapper { Remapper(defaults: defaults) { keyboards } }

    func testKeyCodesMatchTheUSBTable() {
        XCTAssertEqual(FunctionKey.allCases.map(\.usage), (0x68...0x6F).map { 0x7_0000_0000 + $0 })
        XCTAssertEqual(FunctionKey(usage: 0x7_0000_006D), .f18)
        XCTAssertNil(FunctionKey(usage: 0x7_0000_0070), "F21 never reaches apps")
        XCTAssertEqual(SourceKey(keyCode: 57)?.usage, caps)
        XCTAssertEqual(SourceKey(keyCode: 54)?.name, "Right ⌘")
        XCTAssertNil(SourceKey(keyCode: 0), "A is needed for typing")
        XCTAssertNil(SourceKey(keyCode: 55), "left Command is needed")
    }

    func testAssignAndRelease() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        XCTAssertTrue(remapper.assign(caps, to: .f18))
        XCTAssertEqual(keyboard.mapping, [map(caps, .f18)])
        XCTAssertEqual(remapper.assignments.sources(of: .f18), [caps])
        XCTAssertTrue(remapper.release(.f18))
        XCTAssertEqual(keyboard.mapping, [])
    }

    func testOtherToolsEntriesStay() {
        let keyboard = FakeKeyboard([map(rightOption, escape)])
        let remapper = remapper(keyboard)
        remapper.assign(caps, to: .f18)
        XCTAssertEqual(Set(keyboard.mapping), [map(rightOption, escape), map(caps, .f18)])
        remapper.release(.f18)
        XCTAssertEqual(keyboard.mapping, [map(rightOption, escape)])
    }

    func testAnExistingFunctionKeyIsTakenOverWithoutWriting() {
        let keyboard = FakeKeyboard([map(caps, .f18)])
        let remapper = remapper(keyboard)
        remapper.apply()
        XCTAssertEqual(remapper.assignments.sources(of: .f18), [caps])
        XCTAssertEqual(keyboard.writes, 0)
    }

    func testReleaseHoldsWhenALoginScriptMapsTheKeyAgain() {
        let keyboard = FakeKeyboard([map(caps, .f18)])
        let first = remapper(keyboard)
        first.apply()
        first.release(.f18)
        keyboard.mapping = [map(caps, .f18)]
        let second = remapper(keyboard)
        second.apply()
        XCTAssertEqual(keyboard.mapping, [])
        XCTAssertEqual(second.assignments.sources(of: .f18), [])
    }

    func testALoginScriptThatReplacesTheWholeMappingIsMerged() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        remapper.assign(caps, to: .f19)
        remapper.assign(rightCommand, to: .f13)
        keyboard.mapping = [map(caps, .f18)]
        remapper.apply()
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, .f19), map(rightCommand, .f13)])
    }

    func testEarlierJobComesBack() {
        let keyboard = FakeKeyboard([map(caps, escape)])
        let remapper = remapper(keyboard)
        remapper.assign(caps, to: .f18)
        remapper.assign(caps, to: .f19)
        XCTAssertEqual(keyboard.mapping, [map(caps, .f19)])
        remapper.release(.f19)
        XCTAssertEqual(keyboard.mapping, [map(caps, escape)])
    }

    func testEarlierJobSurvivesReleaseAndRestart() {
        let keyboard = FakeKeyboard([map(caps, escape)])
        let first = remapper(keyboard)
        first.assign(caps, to: .f18)
        first.release(.f18)
        keyboard.mapping = []
        let second = remapper(keyboard)
        second.assign(caps, to: .f18)
        second.release(.f18)
        XCTAssertEqual(keyboard.mapping, [map(caps, escape)])
    }

    func testANewKeyReplacesTheOldOne() {
        let keyboard = FakeKeyboard()
        let remapper = remapper(keyboard)
        remapper.assign(caps, to: .f18)
        remapper.assign(rightCommand, to: .f18)
        XCTAssertEqual(keyboard.mapping, [map(rightCommand, .f18)])
        XCTAssertEqual(remapper.assignments.sources(of: .f18), [rightCommand])
    }

    func testComesBackAfterRestartAndOnANewKeyboard() {
        remapper(FakeKeyboard()).assign(caps, to: .f18)
        let old = FakeKeyboard(), new = FakeKeyboard([map(rightOption, escape)])
        remapper(old, new).apply()
        XCTAssertEqual(old.mapping, [map(caps, .f18)])
        XCTAssertEqual(Set(new.mapping), [map(rightOption, escape), map(caps, .f18)])
    }

    func testPauseLetsKeysActAsThemselvesAndResumeRestores() {
        let keyboard = FakeKeyboard([map(caps, .f18), map(rightOption, escape)])
        let remapper = remapper(keyboard)
        remapper.pause()
        XCTAssertEqual(keyboard.mapping, [map(rightOption, escape)])
        remapper.apply()
        XCTAssertEqual(keyboard.mapping, [map(rightOption, escape)], "stays paused")
        remapper.resume()
        XCTAssertEqual(Set(keyboard.mapping), [map(caps, .f18), map(rightOption, escape)])
    }

    func testACrashWhilePausedLosesNothing() {
        let keyboard = FakeKeyboard([map(caps, .f18)])
        remapper(keyboard).pause()
        XCTAssertEqual(keyboard.mapping, [])
        remapper(keyboard).apply()
        XCTAssertEqual(keyboard.mapping, [map(caps, .f18)])
    }

    func testARefusedChangeIsReported() {
        let keyboard = FakeKeyboard()
        keyboard.refuses = true
        XCTAssertFalse(remapper(keyboard).assign(caps, to: .f18))
    }

    func testVersions() {
        XCTAssertLessThan(Version("0.1.9")!, Version("v0.1.10")!)
        XCTAssertEqual(Version("1.0"), Version("1"))
        XCTAssertNil(Version("beta"))
    }
}
