import AppKit
import SwiftUI

/// One guitar string, drawn with Core Animation layers.
///
/// It is still unless plucked, and the pluck runs in the render server, so neither the idle
/// string nor its vibration makes SwiftUI do any work.
struct GuitarStringView: NSViewRepresentable {
    /// 1 is the thin high string, 6 the thick low one.
    let number: Int
    /// Fraction played so far; nil when this string is not the one sounding.
    var progress: Double?
    var isPlaying = false
    var allowsMotion = true

    /// Room for the vibration above and below the resting string.
    static let height: CGFloat = 18

    func makeNSView(context: Context) -> StringView { StringView() }

    func updateNSView(_ view: StringView, context: Context) {
        view.update(number: number, progress: progress, isPlaying: isPlaying, allowsMotion: allowsMotion)
    }

    final class StringView: NSView {
        /// Thickness in proportion to a light acoustic set: .012 .016 .024w .032w .042w .053w
        private static let thickness: [CGFloat] = [1.0, 1.35, 2.0, 2.7, 3.5, 4.4]
        private static let pluckDuration = 1.2

        private let string = CAShapeLayer()
        /// The winding of the bronze strings.
        private let winding = CAShapeLayer()
        private let played = CAShapeLayer()
        private var number = 1
        private var progress: Double?
        private var isPlaying = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            for line in [string, winding, played] {
                line.fillColor = nil
                line.actions = ["path": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull(), "hidden": NSNull()]
                layer?.addSublayer(line)
            }
            winding.lineDashPattern = [1, 1.4]
            played.strokeEnd = 0
            setAccessibilityElement(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(number: Int, progress: Double?, isPlaying: Bool, allowsMotion: Bool) {
            let starts = isPlaying && !self.isPlaying
            let restyle = number != self.number || (progress == nil) != (self.progress == nil)
            self.number = number
            self.progress = progress
            self.isPlaying = isPlaying
            if restyle || string.strokeColor == nil { applyStyle() }
            played.isHidden = progress == nil
            played.strokeEnd = CGFloat(min(1, max(0, progress ?? 0)))
            if starts && allowsMotion { pluck() }
        }

        override func layout() {
            super.layout()
            let rest = path(displacement: 0)
            for line in [string, winding, played] {
                line.frame = bounds
                line.path = rest
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyStyle()
        }

        private func applyStyle() {
            let width = Self.thickness[min(5, max(0, number - 1))]
            let isWound = number >= 3
            string.lineWidth = width
            winding.lineWidth = width
            played.lineWidth = width + 0.6
            winding.isHidden = !isWound
            effectiveAppearance.performAsCurrentDrawingAppearance {
                string.strokeColor = NSColor(isWound ? MIMIPalette.wound : MIMIPalette.plain).cgColor
                winding.strokeColor = NSColor(MIMIPalette.ground).withAlphaComponent(0.34).cgColor
                played.strokeColor = NSColor(MIMIPalette.sounding).cgColor
            }
        }

        private func path(displacement: CGFloat) -> CGPath {
            let y = bounds.midY
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: y))
            // A quadratic curve peaks at half its control point's distance.
            path.addQuadCurve(to: CGPoint(x: bounds.width, y: y), control: CGPoint(x: bounds.midX, y: y + displacement * 2))
            return path
        }

        /// A plucked string: wide at first, still after 1.2 s. Thicker strings swing slower.
        private func pluck() {
            guard bounds.width > 0 else { return }
            let frames = 72
            let swings = 15 - Double(number)
            let reach = (GuitarStringView.height - Self.thickness[min(5, max(0, number - 1))]) / 2 - 1
            let animation = CAKeyframeAnimation(keyPath: "path")
            animation.values = (0...frames).map { frame -> CGPath in
                let time = Double(frame) / Double(frames)
                return path(displacement: reach * CGFloat(exp(-4.2 * time) * cos(time * swings * 2 * .pi) * (1 - time)))
            }
            animation.duration = Self.pluckDuration
            for line in [string, winding, played] { line.add(animation, forKey: "pluck") }
        }
    }
}

/// Playback position as a string that can be dragged.
struct StringSeekBar: View {
    let progress: Double
    let isPlaying: Bool
    let isEnabled: Bool
    let allowsMotion: Bool
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            GuitarStringView(number: 4, progress: progress, isPlaying: isPlaying, allowsMotion: allowsMotion)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    guard isEnabled, geometry.size.width > 0 else { return }
                    onSeek(min(1, max(0, value.location.x / geometry.size.width)))
                })
        }
        .frame(height: GuitarStringView.height)
        .accessibilityElement()
        .accessibilityLabel("播放位置")
        .accessibilityValue("\(Int(progress * 100))%")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            onSeek(min(1, max(0, progress + (direction == .increment ? 0.05 : -0.05))))
        }
    }
}
