import ApplicationServices
import CoreGraphics
import Foundation
import OSLog
import PurrCore

/// Passive global `CGEventTap` monitor that feeds Right Command modifier events
/// into `RightCommandTapDetector` without blocking or delaying macOS keyboard input.
public final class GlobalHotkeyMonitor: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.purr.dictation", category: "HotkeyMonitor")

    // Device-dependent Right Command bit from IOKit/hidsystem/IOLLEvent.h (`NX_DEVICERCMDKEYMASK`).
    private static let rightCommandDeviceMask: UInt64 = 0x0000_0010
    // Device-dependent Left Command bit (`NX_DEVICELCMDKEYMASK`).
    private static let leftCommandDeviceMask: UInt64 = 0x0000_0008
    // Marker placed on synthetic CGEvents posted by Purr so we never react to our own keystrokes.
    public static let syntheticEventMarker: Int64 = 0x5055_5252

    private let lock = NSLock()
    private var detector: RightCommandTapDetector
    private var onToggle: (@Sendable () -> Void)?
    private var onStopOnEnter: (@Sendable () -> Void)?
    private var onUserInputActivity: (@Sendable () -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?

    public init(maxTapDuration: TimeInterval = 0.35) {
        self.detector = RightCommandTapDetector(maxTapDuration: maxTapDuration)
    }

    deinit {
        stop()
    }

    public func start(
        onToggle: @escaping @Sendable () -> Void,
        onStopOnEnter: @escaping @Sendable () -> Void = {},
        onUserInputActivity: @escaping @Sendable () -> Void = {}
    ) throws {
        stop()

        lock.withLock {
            self.onToggle = onToggle
            self.onStopOnEnter = onStopOnEnter
            self.onUserInputActivity = onUserInputActivity
            self.detector.reset()
        }

        let eventMask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<GlobalHotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
            monitor.handleTapEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        // Prefer `.defaultTap` (returning every event untouched) because it works using only
        // the Accessibility permission Purr already requires, without needing a separate
        // Input Monitoring entry. Fall back to `.listenOnly` if only Input Monitoring is granted.
        let createdTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: tapCallback,
            userInfo: userInfo
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: tapCallback,
            userInfo: userInfo
        )

        guard let tap = createdTap else {
            throw PurrError.missingPermission(
                "Accessibility permission is required to detect Right Command globally."
            )
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        eventTap = tap
        runLoopSource = source

        let readySemaphore = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self, let source = self.runLoopSource, let activeTap = self.eventTap else {
                readySemaphore.signal()
                return
            }
            let rl = CFRunLoopGetCurrent()
            self.lock.withLock {
                self.tapRunLoop = rl
            }
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: activeTap, enable: true)
            readySemaphore.signal()
            CFRunLoopRun()
        }
        thread.name = "com.purr.hotkey-monitor"
        thread.qualityOfService = .userInteractive
        tapThread = thread
        thread.start()
        readySemaphore.wait()

        Self.logger.info("Global Right Command hotkey monitor started.")
    }

    public func stop() {
        let rl: CFRunLoop? = lock.withLock {
            let current = tapRunLoop
            tapRunLoop = nil
            onToggle = nil
            onStopOnEnter = nil
            onUserInputActivity = nil
            detector.reset()
            return current
        }

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let rl {
            CFRunLoopStop(rl)
        }
        runLoopSource = nil
        tapThread = nil
    }

    private func handleTapEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                Self.logger.warning("CGEventTap was disabled by macOS; re-enabling.")
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        // Ignore synthetic keystrokes posted by Purr itself.
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let inputEvent: HotkeyInputEvent

        switch type {
        case .flagsChanged:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let rawFlags = event.flags.rawValue
            let isRightCmd = (rawFlags & Self.rightCommandDeviceMask) != 0
            let isLeftCmd = (rawFlags & Self.leftCommandDeviceMask) != 0

            let otherStandardFlags: CGEventFlags = [
                .maskShift,
                .maskControl,
                .maskAlternate,
                .maskSecondaryFn
            ]
            let hasOtherModifiers = isLeftCmd || !event.flags.intersection(otherStandardFlags).isEmpty

            inputEvent = .flagsChanged(
                keyCode: keyCode,
                isRightCommandDown: isRightCmd,
                hasOtherModifiers: hasOtherModifiers,
                timestamp: now
            )

        case .keyDown:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let isShiftOrOption = !event.flags.intersection([.maskShift, .maskAlternate]).isEmpty
            inputEvent = .keyDown(keyCode: keyCode, isShiftOrOptionDown: isShiftOrOption, timestamp: now)

        case .leftMouseDown, .rightMouseDown:
            inputEvent = .mouseEvent(timestamp: now)

        default:
            return
        }

        let (action, toggleCallback, enterCallback, activityCallback): (
            HotkeyAction,
            (@Sendable () -> Void)?,
            (@Sendable () -> Void)?,
            (@Sendable () -> Void)?
        ) = lock.withLock {
            (detector.handle(inputEvent), onToggle, onStopOnEnter, onUserInputActivity)
        }

        if type == .keyDown || type == .leftMouseDown || type == .rightMouseDown {
            activityCallback?()
        }

        switch action {
        case .none:
            break
        case .toggleDictation:
            toggleCallback?()
        case .stopOnEnter:
            enterCallback?()
        }
    }
}
