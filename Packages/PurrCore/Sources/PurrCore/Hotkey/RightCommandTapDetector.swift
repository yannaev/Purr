import Foundation

/// Input events fed into `RightCommandTapDetector`.
public enum HotkeyInputEvent: Equatable, Sendable {
    /// A modifier flags change event (from `CGEventType.flagsChanged`).
    /// - Parameters:
    ///   - keyCode: macOS virtual keycode (Right Command is `54` / `0x36`).
    ///   - isRightCommandDown: True when the Right Command device-dependent flag is currently active.
    ///   - hasOtherModifiers: True when Shift, Control, Option, Left Command, or Fn is active.
    ///   - timestamp: Monotonic timestamp in seconds.
    case flagsChanged(keyCode: UInt16, isRightCommandDown: Bool, hasOtherModifiers: Bool, timestamp: TimeInterval)

    /// Any non-modifier key press while monitoring.
    /// - Parameters:
    ///   - keyCode: macOS virtual keycode (`36` = Return, `76` = Keypad Enter).
    ///   - isShiftOrOptionDown: True when Shift or Option is held (e.g., Shift+Enter inserts a newline instead of sending).
    ///   - timestamp: Monotonic timestamp in seconds.
    case keyDown(keyCode: UInt16, isShiftOrOptionDown: Bool = false, timestamp: TimeInterval)

    /// Any mouse button click or drag while monitoring.
    case mouseEvent(timestamp: TimeInterval)
}

public enum HotkeyAction: Equatable, Sendable {
    case none
    case toggleDictation
    case stopOnEnter
}

/// Pure, deterministic state machine that:
/// 1. Fires `.toggleDictation` ONLY on a short solo press-and-release of Right Command
///    (`kVK_RightCommand`, keycode 54) without any intervening key press, mouse click,
///    or concurrent modifier.
/// 2. Fires `.stopOnEnter` when the user presses Return (`36`) or Keypad Enter (`76`)
///    without Shift or Option (so submitting a chat message stops active dictation while
///    Shift+Enter / Option+Enter line breaks keep dictation running).
public struct RightCommandTapDetector: Sendable {
    public static let rightCommandKeyCode: UInt16 = 54
    public static let returnKeyCode: UInt16 = 36
    public static let keypadEnterKeyCode: UInt16 = 76

    public let maxTapDuration: TimeInterval

    private enum Phase: Sendable {
        case idle
        case rightCommandDown(startedAt: TimeInterval)
        case invalidatedUntilRelease
    }

    private var phase: Phase = .idle

    public init(maxTapDuration: TimeInterval = 0.35) {
        self.maxTapDuration = maxTapDuration
    }

    public mutating func reset() {
        phase = .idle
    }

    public mutating func handle(_ event: HotkeyInputEvent) -> HotkeyAction {
        switch event {
        case .mouseEvent:
            if case .rightCommandDown = phase {
                phase = .invalidatedUntilRelease
            }
            return .none

        case let .keyDown(keyCode, isShiftOrOptionDown, _):
            if case .rightCommandDown = phase {
                phase = .invalidatedUntilRelease
            }
            let isEnter = (keyCode == Self.returnKeyCode || keyCode == Self.keypadEnterKeyCode)
            if isEnter && !isShiftOrOptionDown {
                return .stopOnEnter
            }
            return .none

        case let .flagsChanged(keyCode, isRightCommandDown, hasOtherModifiers, timestamp):
            switch phase {
            case .idle:
                if keyCode == Self.rightCommandKeyCode && isRightCommandDown && !hasOtherModifiers {
                    phase = .rightCommandDown(startedAt: timestamp)
                } else if isRightCommandDown {
                    // Right Command pressed alongside another modifier -> never fire on release.
                    phase = .invalidatedUntilRelease
                }
                return .none

            case .rightCommandDown(let startedAt):
                if hasOtherModifiers {
                    // User turned Right Command into a chord (e.g., Right ⌘ + Shift).
                    phase = isRightCommandDown ? .invalidatedUntilRelease : .idle
                    return .none
                }

                if !isRightCommandDown {
                    phase = .idle
                    let elapsed = timestamp - startedAt
                    if elapsed >= 0 && elapsed <= maxTapDuration {
                        return .toggleDictation
                    }
                } else if keyCode != Self.rightCommandKeyCode {
                    // Another modifier key changed while Right Command was held.
                    phase = .invalidatedUntilRelease
                }
                return .none

            case .invalidatedUntilRelease:
                if !isRightCommandDown && !hasOtherModifiers {
                    phase = .idle
                }
                return .none
            }
        }
    }
}
