import AppKit
import SwiftUI

// MARK: - Scroll wheel

extension View {
    /// Calls `action` with a normalised delta (positive = wheel/fingers up) when the
    /// user scrolls over this view. Clicks and drags pass through untouched.
    func onScrollWheel(_ action: @escaping (Double) -> Void) -> some View {
        background(ScrollWheelReader(action: action))
    }
}

private struct ScrollWheelReader: NSViewRepresentable {
    let action: (Double) -> Void

    func makeNSView(context: Context) -> ScrollWheelView {
        let view = ScrollWheelView()
        view.action = action
        return view
    }

    func updateNSView(_ view: ScrollWheelView, context: Context) {
        view.action = action
    }
}

/// Uses a local event monitor rather than overriding `scrollWheel`, so the
/// SwiftUI control on top keeps receiving every mouse event.
final class ScrollWheelView: NSView {
    var action: ((Double) -> Void)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let location = event.locationInWindow
            let sameWindow = event.window
            var delta = event.scrollingDeltaY
            if event.isDirectionInvertedFromDevice { delta = -delta }
            // Trackpads report pixels, mouse wheels report lines.
            let step = event.hasPreciseScrollingDeltas ? delta / 300 : delta * 0.03
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.window, sameWindow === window else { return false }
                guard self.bounds.contains(self.convert(location, from: nil)) else { return false }
                if step != 0 { self.action?(step) }
                return true
            }
            return consumed ? nil : event
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Vertical slider

/// A real vertical slider (a rotated `Slider` keeps responding to horizontal drags).
struct VerticalSlider: View {
    @Binding var value: Float
    var range: ClosedRange<Float> = -12...12
    var step: Float = 0.5
    var height: CGFloat = 170

    @Environment(\.isEnabled) private var isEnabled
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let knob: CGFloat = 16
            let usable = h - knob
            let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let zeroFraction = CGFloat((0 - range.lowerBound) / (range.upperBound - range.lowerBound))
            let knobY = knob / 2 + usable * (1 - fraction)
            let zeroY = knob / 2 + usable * (1 - zeroFraction)

            ZStack(alignment: .top) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 4)
                    .frame(maxHeight: .infinity)
                Rectangle()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: 12, height: 1)
                    .offset(y: zeroY)
                Capsule()
                    .fill(isEnabled ? Color.accentColor : Color.secondary)
                    .frame(width: 4, height: abs(knobY - zeroY))
                    .offset(y: min(knobY, zeroY))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: dragging ? 3 : 1.5, y: 0.5)
                    .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                    .frame(width: knob, height: knob)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(y: knobY - knob / 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let f = 1 - (g.location.y - knob / 2) / max(usable, 1)
                        set(range.lowerBound + Float(min(max(f, 0), 1)) * (range.upperBound - range.lowerBound))
                    }
                    .onEnded { _ in dragging = false }
            )
            .onTapGesture(count: 2) { set(0) }
            .onScrollWheel { delta in
                set(value + Float(delta) * (range.upperBound - range.lowerBound) / 2)
            }
            .animation(.easeOut(duration: 0.12), value: dragging)
        }
        .frame(width: 30, height: height)
    }

    private func set(_ v: Float) {
        let snapped = (v / step).rounded() * step
        value = min(max(snapped, range.lowerBound), range.upperBound)
    }
}
