import Foundation
import Testing
@testable import PurrCore

@Suite("RightCommandTapDetector")
struct RightCommandTapDetectorTests {
    @Test("Short solo press and release of Right Command fires toggle")
    func soloTapFiresToggle() {
        var detector = RightCommandTapDetector(maxTapDuration: 0.35)

        let down = detector.handle(.flagsChanged(
            keyCode: RightCommandTapDetector.rightCommandKeyCode,
            isRightCommandDown: true,
            hasOtherModifiers: false,
            timestamp: 10.0
        ))
        #expect(down == .none)

        let up = detector.handle(.flagsChanged(
            keyCode: RightCommandTapDetector.rightCommandKeyCode,
            isRightCommandDown: false,
            hasOtherModifiers: false,
            timestamp: 10.18
        ))
        #expect(up == .toggleDictation)
    }

    @Test("Holding Right Command longer than maxTapDuration does not fire")
    func longHoldDoesNotFire() {
        var detector = RightCommandTapDetector(maxTapDuration: 0.35)

        _ = detector.handle(.flagsChanged(
            keyCode: 54,
            isRightCommandDown: true,
            hasOtherModifiers: false,
            timestamp: 1.0
        ))
        let up = detector.handle(.flagsChanged(
            keyCode: 54,
            isRightCommandDown: false,
            hasOtherModifiers: false,
            timestamp: 1.50
        ))
        #expect(up == .none)
    }

    @Test("Right Command + another key (e.g. ⌘C) never fires")
    func shortcutChordDoesNotFire() {
        var detector = RightCommandTapDetector(maxTapDuration: 0.35)

        _ = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: true, hasOtherModifiers: false, timestamp: 1.0))
        _ = detector.handle(.keyDown(keyCode: 8, timestamp: 1.05)) // 'C'
        let up = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: false, hasOtherModifiers: false, timestamp: 1.15))
        #expect(up == .none)

        // Subsequent clean solo tap works again.
        _ = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: true, hasOtherModifiers: false, timestamp: 2.0))
        let secondUp = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: false, hasOtherModifiers: false, timestamp: 2.1))
        #expect(secondUp == .toggleDictation)
    }

    @Test("Right Command + mouse click does not fire")
    func mouseClickInvalidatesTap() {
        var detector = RightCommandTapDetector(maxTapDuration: 0.35)

        _ = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: true, hasOtherModifiers: false, timestamp: 1.0))
        _ = detector.handle(.mouseEvent(timestamp: 1.05))
        let up = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: false, hasOtherModifiers: false, timestamp: 1.12))
        #expect(up == .none)
    }

    @Test("Left Command alone is ignored")
    func leftCommandIgnored() {
        var detector = RightCommandTapDetector(maxTapDuration: 0.35)

        let down = detector.handle(.flagsChanged(keyCode: 55, isRightCommandDown: false, hasOtherModifiers: true, timestamp: 1.0))
        let up = detector.handle(.flagsChanged(keyCode: 55, isRightCommandDown: false, hasOtherModifiers: false, timestamp: 1.1))
        #expect(down == .none)
        #expect(up == .none)
    }

    @Test("Right Command + Shift modifier chord does not fire")
    func modifierChordIgnored() {
        var detector = RightCommandTapDetector(maxTapDuration: 0.35)

        _ = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: true, hasOtherModifiers: false, timestamp: 1.0))
        _ = detector.handle(.flagsChanged(keyCode: 56, isRightCommandDown: true, hasOtherModifiers: true, timestamp: 1.05))
        _ = detector.handle(.flagsChanged(keyCode: 56, isRightCommandDown: true, hasOtherModifiers: false, timestamp: 1.10))
        let up = detector.handle(.flagsChanged(keyCode: 54, isRightCommandDown: false, hasOtherModifiers: false, timestamp: 1.15))
        #expect(up == .none)
    }

    @Test("Plain Return and Keypad Enter emit stopOnEnter")
    func enterEmitsStop() {
        var detector = RightCommandTapDetector()

        let ret = detector.handle(.keyDown(keyCode: RightCommandTapDetector.returnKeyCode, isShiftOrOptionDown: false, timestamp: 1.0))
        let kp = detector.handle(.keyDown(keyCode: RightCommandTapDetector.keypadEnterKeyCode, isShiftOrOptionDown: false, timestamp: 2.0))
        #expect(ret == .stopOnEnter)
        #expect(kp == .stopOnEnter)
    }

    @Test("Shift+Enter / Option+Enter do not stop dictation")
    func shiftEnterDoesNotStop() {
        var detector = RightCommandTapDetector()

        let shiftEnter = detector.handle(.keyDown(keyCode: RightCommandTapDetector.returnKeyCode, isShiftOrOptionDown: true, timestamp: 1.0))
        #expect(shiftEnter == .none)
    }
}
