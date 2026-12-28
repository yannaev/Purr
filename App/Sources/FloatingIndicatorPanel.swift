import AppKit
import Observation
import SwiftUI

/// Strictly non-activating borderless floating panel anchored flush to the top bezel
/// (above the menu bar) so it integrates seamlessly into the MacBook hardware notch
/// without stealing focus or overlapping user windows.
final class NonActivatingIndicatorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Allow the panel to sit flush against `screen.frame.maxY` inside the notch/menu-bar area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
        animationBehavior = .none
    }
}

struct NotchGeometry: Equatable {
    let hasNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    static let noNotch = NotchGeometry(hasNotch: false, notchWidth: 0, notchHeight: 32)
}

@MainActor
@Observable
final class FloatingIndicatorState {
    var languageBadge: String = "RU"
    var audioLevel: Float = 0
    var statusText: String?
    var previewText: String = ""
    var geometry: NotchGeometry = .noNotch
    var isExpanded: Bool = false
}

@MainActor
final class FloatingIndicatorController {
    private static let wingWidth: CGFloat = 74
    private static let topEarWidth: CGFloat = 12
    private static let previewExtraHeight: CGFloat = 32

    private let indicatorState = FloatingIndicatorState()
    private var panel: NonActivatingIndicatorPanel?
    private var hideTask: Task<Void, Never>?

    func show(languageBadge: String, audioLevel: Float, statusText: String?, previewText: String) {
        hideTask?.cancel()
        hideTask = nil

        let screen = activeScreen()
        let geometry = detectNotchGeometry(for: screen)

        indicatorState.languageBadge = languageBadge
        indicatorState.audioLevel = audioLevel
        indicatorState.statusText = statusText
        indicatorState.previewText = previewText
        indicatorState.geometry = geometry

        let panel = ensurePanel()
        let wasVisible = panel.isVisible
        reposition(panel: panel, on: screen, geometry: geometry, hasPreview: !previewText.isEmpty)

        if !wasVisible {
            indicatorState.isExpanded = false
            panel.orderFrontRegardless()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                guard let self else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                    self.indicatorState.isExpanded = true
                }
            }
        } else if !indicatorState.isExpanded {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                indicatorState.isExpanded = true
            }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        hideTask?.cancel()

        withAnimation(.easeIn(duration: 0.16)) {
            indicatorState.isExpanded = false
        }

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(190))
            guard let self, !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func ensurePanel() -> NonActivatingIndicatorPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = NonActivatingIndicatorPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 38)
        )
        let hostingView = NSHostingView(rootView: NotchDynamicIslandView(state: indicatorState))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        newPanel.contentView = hostingView
        self.panel = newPanel
        return newPanel
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func detectNotchGeometry(for screen: NSScreen?) -> NotchGeometry {
        guard let screen else { return .noNotch }
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0 else { return .noNotch }

        let measuredHeight = max(topInset, screen.frame.maxY - screen.visibleFrame.maxY)
        let notchHeight = min(max(measuredHeight, 30), 44)

        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let gap = right.minX - left.maxX
            if gap > 80 && gap < 320 {
                return NotchGeometry(hasNotch: true, notchWidth: gap, notchHeight: notchHeight)
            }
        }

        return NotchGeometry(hasNotch: true, notchWidth: 188, notchHeight: notchHeight)
    }

    private func reposition(
        panel: NonActivatingIndicatorPanel,
        on screen: NSScreen?,
        geometry: NotchGeometry,
        hasPreview: Bool
    ) {
        guard let screen else { return }

        let frame = screen.frame
        let width: CGFloat
        let height: CGFloat
        let y: CGFloat

        if geometry.hasNotch {
            width = geometry.notchWidth + (Self.wingWidth * 2) + (Self.topEarWidth * 2)
            height = geometry.notchHeight + (hasPreview ? Self.previewExtraHeight : 0)
            y = frame.maxY - height
        } else {
            width = hasPreview ? 340 : 168
            height = hasPreview ? 64 : 32
            y = frame.maxY - height - 4
        }

        let x = frame.midX - width / 2
        let targetFrame = NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
        }
    }
}

/// Concave-eared top bezel silhouette matching the MacBook hardware notch.
private struct NotchIslandShape: Shape {
    let topEarRadius: CGFloat
    let bottomCornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let topR = min(topEarRadius, rect.width / 4, rect.height / 2)
        let botR = min(bottomCornerRadius, (rect.width - topR * 2) / 2, rect.height - topR)
        let w = rect.width
        let h = rect.height

        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        // Concave left ear curving smoothly from the top screen bezel down into the island edge.
        path.addQuadCurve(
            to: CGPoint(x: topR, y: topR),
            control: CGPoint(x: topR, y: 0)
        )
        path.addLine(to: CGPoint(x: topR, y: h - botR))
        // Convex bottom-left corner.
        path.addQuadCurve(
            to: CGPoint(x: topR + botR, y: h),
            control: CGPoint(x: topR, y: h)
        )
        path.addLine(to: CGPoint(x: w - topR - botR, y: h))
        // Convex bottom-right corner.
        path.addQuadCurve(
            to: CGPoint(x: w - topR, y: h - botR),
            control: CGPoint(x: w - topR, y: h)
        )
        path.addLine(to: CGPoint(x: w - topR, y: topR))
        // Concave right ear blending back into the top bezel.
        path.addQuadCurve(
            to: CGPoint(x: w, y: 0),
            control: CGPoint(x: w - topR, y: 0)
        )
        path.closeSubpath()
        return path
    }
}

struct NotchDynamicIslandView: View {
    let state: FloatingIndicatorState

    var body: some View {
        Group {
            if state.geometry.hasNotch {
                notchAttachedLayout
            } else {
                floatingTopPillLayout
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var notchAttachedLayout: some View {
        let hasPreview = !state.previewText.isEmpty
        let notchW = state.geometry.notchWidth
        let notchH = state.geometry.notchHeight

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left wing: pulsing recording dot + live waveform bars.
                HStack(spacing: 7) {
                    RecordingDot(level: state.audioLevel)
                    AudioLevelBars(level: state.audioLevel)
                }
                .frame(width: 74, height: notchH)
                .opacity(state.isExpanded ? 1 : 0)

                // Center gap: exact hardware camera housing width (stays empty behind the notch).
                Color.clear
                    .frame(width: notchW, height: notchH)

                // Right wing: language badge or brief finalizing indicator.
                HStack(spacing: 5) {
                    if let status = state.statusText {
                        Text(status)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    } else {
                        Text(state.languageBadge)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                }
                .frame(width: 74, height: notchH)
                .opacity(state.isExpanded ? 1 : 0)
            }
            .padding(.horizontal, 12)

            if hasPreview {
                Text(state.previewText)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .opacity(state.isExpanded ? 1 : 0)
            }
        }
        .background(
            NotchIslandShape(topEarRadius: 12, bottomCornerRadius: hasPreview ? 16 : 13)
                .fill(Color.black)
        )
        .scaleEffect(x: state.isExpanded ? 1.0 : 0.62, y: 1.0, anchor: .top)
        .opacity(state.isExpanded ? 1.0 : 0.0)
    }

    private var floatingTopPillLayout: some View {
        let hasPreview = !state.previewText.isEmpty

        return VStack(spacing: 5) {
            HStack(spacing: 10) {
                RecordingDot(level: state.audioLevel)

                if let status = state.statusText {
                    Text(status)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                } else {
                    AudioLevelBars(level: state.audioLevel)
                }

                Text(state.languageBadge)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }

            if hasPreview {
                Text(state.previewText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
        )
        .scaleEffect(x: state.isExpanded ? 1.0 : 0.72, y: state.isExpanded ? 1.0 : 0.85, anchor: .top)
        .opacity(state.isExpanded ? 1.0 : 0.0)
    }
}

private struct RecordingDot: View {
    let level: Float

    var body: some View {
        Circle()
            .fill(Color(red: 1.0, green: 0.27, blue: 0.23))
            .frame(width: 8, height: 8)
            .shadow(color: Color.red.opacity(0.7), radius: 3)
            .scaleEffect(1.0 + CGFloat(min(level, 1.0)) * 0.4)
            .animation(.easeOut(duration: 0.08), value: level)
    }
}

private struct AudioLevelBars: View {
    let level: Float
    private let multipliers: [CGFloat] = [0.45, 0.85, 1.0, 0.72, 0.50]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<multipliers.count, id: \.self) { index in
                let barHeight = max(4, min(16, 4 + CGFloat(level) * 14 * multipliers[index]))
                Capsule()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: 2.5, height: barHeight)
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
        .frame(height: 16)
    }
}
