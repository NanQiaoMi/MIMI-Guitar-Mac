import AppKit
import SwiftUI

/// Cold-launch overlay: "流光丝带" (flowing ribbons).
///
/// Five brushed ribbons in the logo's pigments drift in from both sides and converge on the
/// center. Their advance is driven only by the real bootstrap steps reported by `AppModel`
/// (`bootstrapCompletedSteps`); each completed step throws a few gold sparks / notes. When all
/// steps finish, the logo resolves from blur, a light sweep crosses it, the wordmark rises letter
/// by letter, and the overlay fades into the already-rendered home page.
///
/// - Plays at most once per process (`LaunchOverlayGate`), never under runtime diagnostics.
/// - Click or any key skips it (except while showing a bootstrap error).
/// - `MIMIMotionPolicy.gentle` keeps only a logo fade; `.off` never shows the overlay.
/// - The `TimelineView` exists only while the overlay is mounted; the parent removes the whole
///   view on finish, so no timer or display link outlives the launch.
enum LaunchOverlayGate {
    /// Main-thread only.
    static var hasPlayed = false

    static var shouldPresent: Bool {
#if MIMI_RUNTIME_DIAGNOSTICS
        return false
#else
        return !hasPlayed && ProcessInfo.processInfo.environment["MIMI_DISABLE_LAUNCH_ANIMATION"] == nil
#endif
    }
}

struct LaunchOverlayView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    let motionPolicy: MIMIMotionPolicy
    let onFinished: () -> Void

    @State private var startDate = Date()
    @State private var stepDates: [Date?] = Array(repeating: nil, count: AppModel.bootstrapStepCount)
    @State private var revealDate: Date?
    @State private var didScheduleReveal = false
    @State private var logoRevealed = false
    @State private var wordRevealed = false
    @State private var shineDone = false
    @State private var isExiting = false
    @State private var overlayOpacity: Double = 1
    @State private var showSlowHint = false
    @State private var keyMonitor: Any?

    private static let wordmark = Array("MIMI Guitar")
    private static let logoSize: CGFloat = 150

    private var isGentle: Bool { motionPolicy != .full }
    private var isFailed: Bool { model.bootstrapMessage != nil && model.bootstrapFailedStep != nil }

    var body: some View {
        ZStack {
            MIMITheme.paper

            backdrop
                .opacity(isFailed ? 0.45 : 1)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                logo
                wordmarkView
            }

            VStack(spacing: 12) {
                Spacer()
                if isFailed {
                    if model.isBootstrapCorruptedPersonalDatabase {
                        VStack(spacing: 8) {
                            HStack(spacing: 10) {
                                Button("隔离损坏库并使用新库启动") { recoverCorruptedDatabase() }
                                    .buttonStyle(LaunchCapsuleButtonStyle(tint: MIMITheme.terracotta, filled: false))
                                    .disabled(model.isRecoveringPersonalDatabase)
                                Button("打开数据目录") { model.revealPersonalDataDirectory() }
                                    .buttonStyle(LaunchCapsuleButtonStyle(tint: MIMITheme.darkGold, filled: false))
                            }
                            HStack(spacing: 10) {
                                Button("重试") { retry() }
                                    .buttonStyle(LaunchCapsuleButtonStyle(tint: MIMITheme.mutedInk, filled: false))
                                    .disabled(model.isRecoveringPersonalDatabase)
                                Button("仍然进入") { finish() }
                                    .buttonStyle(LaunchCapsuleButtonStyle(tint: MIMITheme.mutedInk, filled: false))
                                    .disabled(model.isRecoveringPersonalDatabase)
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            Button("重新加载") { retry() }
                                .buttonStyle(LaunchCapsuleButtonStyle(tint: MIMITheme.terracotta, filled: false))
                            Button("仍然进入") { finish() }
                                .buttonStyle(LaunchCapsuleButtonStyle(tint: MIMITheme.mutedInk, filled: false))
                        }
                    }
                }
                Text(statusText)
                    .font(MIMITheme.bodyFont(size: 13))
                    .foregroundStyle(isFailed ? MIMITheme.terracotta : MIMITheme.mutedInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(isFailed ? 4 : 3)
                    .monospacedDigit()
                    .frame(minHeight: 20)
                    .padding(.horizontal, 40)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            .padding(.bottom, 34)
        }
        .ignoresSafeArea()
        .opacity(overlayOpacity)
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "跳过开场") { skip() }
        .onAppear {
            startDate = Date()
            syncSteps()
            installKeyMonitor()
            scheduleSlowHint()
        }
        .onDisappear(perform: removeKeyMonitor)
        .onChange(of: model.bootstrapCompletedSteps) { _ in syncSteps() }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var backdrop: some View {
        if isGentle {
            Canvas { context, size in
                LaunchRibbonScene.drawAmbient(in: &context, size: size, gold: MIMITheme.warmGold, dark: colorScheme == .dark)
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: isFailed)) { timeline in
                Canvas { context, size in
                    let scene = LaunchRibbonScene(
                        size: size,
                        now: timeline.date,
                        start: startDate,
                        stepDates: stepDates,
                        revealDate: revealDate,
                        dark: colorScheme == .dark
                    )
                    LaunchRibbonScene.drawAmbient(in: &context, size: size, gold: MIMITheme.warmGold, dark: scene.dark)
                    scene.draw(in: &context, gold: MIMITheme.warmGold)
                }
            }
        }
    }

    private var logo: some View {
        MIMILogoView(size: Self.logoSize)
            .overlay {
                if !isGentle {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, Color(hex: 0xFFF4D6).opacity(0.78), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.55, height: proxy.size.height * 1.4)
                        .rotationEffect(.degrees(15))
                        .offset(x: shineDone ? proxy.size.width * 1.15 : -proxy.size.width * 0.75, y: -proxy.size.height * 0.2)
                    }
                    .mask(MIMILogoView(size: Self.logoSize))
                    .allowsHitTesting(false)
                }
            }
            .opacity(logoRevealed ? 1 : 0)
            .scaleEffect(logoRevealed || isGentle ? 1 : 0.88)
            .blur(radius: logoRevealed || isGentle ? 0 : 10)
            .accessibilityLabel("MIMI Guitar 标志")
    }

    private var wordmarkView: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.wordmark.enumerated()), id: \.offset) { index, character in
                Text(String(character))
                    .opacity(wordRevealed ? 1 : 0)
                    .offset(y: wordRevealed || isGentle ? 0 : 6)
                    .animation(letterAnimation(index), value: wordRevealed)
            }
        }
        .font(MIMITheme.displayFont(size: 28, weight: .medium))
        .foregroundStyle(MIMITheme.ink)
        .frame(height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MIMI Guitar")
    }

    private func letterAnimation(_ index: Int) -> Animation {
        if isGentle { return .easeOut(duration: 0.3) }
        return .timingCurve(0.16, 1, 0.3, 1, duration: 0.42).delay(0.26 + Double(index) * 0.035)
    }

    private var statusText: String {
        let names = AppModel.bootstrapStepNames
        if model.isRecoveringPersonalDatabase {
            return "正在隔离损坏的个人资料库并使用新库重新启动…"
        }
        if isFailed {
            let index = min(max(model.bootstrapFailedStep ?? 0, 0), names.count - 1)
            return "\(names[index])失败：\(model.bootstrapMessage ?? "")"
        }
        if model.isBootstrapComplete, logoRevealed {
            return "\(model.catalogCount.formatted()) 首曲谱已就绪"
        }
        if showSlowHint, model.bootstrapCompletedSteps < names.count {
            return "正在\(names[model.bootstrapCompletedSteps])…"
        }
        return ""
    }

    // MARK: - Orchestration

    private func syncSteps() {
        let completed = model.bootstrapCompletedSteps
        let now = Date()
        var next = stepDates
        var stagger: TimeInterval = 0
        for index in next.indices {
            if index < completed {
                if next[index] == nil {
                    // Steps that land in the same runloop turn get a small stagger so each ribbon still reads.
                    next[index] = now.addingTimeInterval(stagger)
                    stagger += 0.06
                }
            } else {
                next[index] = nil
            }
        }
        stepDates = next
        if model.isBootstrapComplete, !didScheduleReveal {
            scheduleReveal(extraDelay: stagger)
        }
    }

    private func scheduleReveal(extraDelay: TimeInterval) {
        didScheduleReveal = true
        let elapsed = Date().timeIntervalSince(startDate)
        let wait = isGentle ? 0 : max(0, 0.7 - elapsed) + extraDelay
        after(wait) { reveal() }
    }

    private func reveal() {
        guard !isExiting else { return }
        revealDate = Date()
        withAnimation(isGentle ? .easeOut(duration: 0.3) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.75)) {
            logoRevealed = true
        }
        wordRevealed = true
        if !isGentle {
            after(0.38) {
                withAnimation(.easeInOut(duration: 0.9)) { shineDone = true }
            }
        }
        after(isGentle ? 0.65 : 1.25) { exit(duration: 0.34) }
    }

    private func skip() {
        guard !isFailed else { return }
        exit(duration: 0.18)
    }

    private func exit(duration: TimeInterval) {
        guard !isExiting else { return }
        isExiting = true
        withAnimation(.easeOut(duration: duration)) { overlayOpacity = 0 }
        after(duration + 0.02) { finish() }
    }

    private func finish() {
        LaunchOverlayGate.hasPlayed = true
        removeKeyMonitor()
        onFinished()
    }

    private func retry() {
        showSlowHint = false
        didScheduleReveal = false
        model.retryBootstrap()
        scheduleSlowHint()
    }

    private func recoverCorruptedDatabase() {
        showSlowHint = false
        didScheduleReveal = false
        model.quarantineCorruptedPersonalDatabaseAndRetry()
        scheduleSlowHint()
    }

    private func scheduleSlowHint() {
        after(2.5) {
            if !model.isBootstrapComplete { showSlowHint = true }
        }
    }

    private func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            if seconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            action()
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !isFailed, !isExiting else { return event }
            skip()
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }
}

private struct LaunchCapsuleButtonStyle: ButtonStyle {
    let tint: Color
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MIMITheme.bodyFont(size: 13, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Capsule().fill(MIMITheme.paper))
            .overlay(Capsule().stroke(tint, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Ribbon scene (pure drawing, no state)

struct LaunchRibbonScene {
    let size: CGSize
    let now: Date
    let start: Date
    let stepDates: [Date?]
    let revealDate: Date?
    let dark: Bool

    private struct Ribbon {
        let color: Color
        let side: CGFloat
        let yOffset: CGFloat
        let amplitude: CGFloat
        let frequency: CGFloat
        let phase: CGFloat
        let width: CGFloat
        let speed: CGFloat
    }

    // Logo pigments: tan, slate teal, cream, umber, gold.
    private static let ribbons: [Ribbon] = [
        Ribbon(color: Color(hex: 0xE2A877), side: -1, yOffset: -0.30, amplitude: 0.10, frequency: 1.3, phase: 0.0, width: 26, speed: 1.0),
        Ribbon(color: Color(hex: 0x2C4A57), side: 1, yOffset: -0.18, amplitude: 0.12, frequency: 1.1, phase: 1.7, width: 22, speed: 0.8),
        Ribbon(color: Color(hex: 0xEBD3A8), side: -1, yOffset: 0.24, amplitude: 0.09, frequency: 1.6, phase: 3.1, width: 20, speed: 1.2),
        Ribbon(color: Color(hex: 0x7A3E22), side: 1, yOffset: 0.30, amplitude: 0.11, frequency: 1.2, phase: 4.2, width: 24, speed: 0.9),
        Ribbon(color: Color(hex: 0xC49A45), side: -1, yOffset: 0.04, amplitude: 0.14, frequency: 0.9, phase: 5.3, width: 14, speed: 1.1),
    ]

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2 - 24) }
    private var widthScale: CGFloat { min(max(min(size.width, size.height) / 560, 0.8), 1.6) }

    // MARK: Easing

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
    private static func easeOut(_ t: Double) -> Double { let c = clamp(t); return 1 - pow(1 - c, 3) }
    private static func easeInOut(_ t: Double) -> Double {
        let c = clamp(t)
        return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
    }
    private static func hash(_ n: Double) -> Double {
        let v = sin(n * 12.9898) * 43758.5453
        return v - floor(v)
    }

    // MARK: Timeline values

    private func progress(at date: Date) -> Double {
        let sum = stepDates.reduce(0.0) { partial, stepDate in
            guard let stepDate else { return partial }
            return partial + Self.easeOut(date.timeIntervalSince(stepDate) / 0.35)
        }
        return sum / Double(max(stepDates.count, 1))
    }

    private func reveal(at date: Date) -> Double {
        guard let revealDate else { return 0 }
        return Self.clamp(date.timeIntervalSince(revealDate) / 0.9)
    }

    private func head(at date: Date) -> Double {
        let r = reveal(at: date)
        if r > 0 { return 0.82 + 0.18 * Self.easeOut(r) }
        let elapsed = date.timeIntervalSince(start)
        return max(Self.easeOut(elapsed / 0.9) * 0.42, 0.42 + 0.4 * progress(at: date))
    }

    private func point(_ ribbon: Ribbon, s: Double, time: Double) -> CGPoint {
        let startX = ribbon.side < 0 ? -0.12 * size.width : 1.12 * size.width
        let x = startX + (center.x - startX) * Self.easeInOut(s)
        let envelope = pow(1 - s, 1.15)
        let wave = sin(s * Double(ribbon.frequency) * 2 * .pi + Double(ribbon.phase) + time * 1.1 * Double(ribbon.speed))
        let y = center.y + ribbon.yOffset * size.height * envelope + ribbon.amplitude * size.height * wave * envelope
        return CGPoint(x: x, y: y)
    }

    // MARK: Drawing

    static func drawAmbient(in context: inout GraphicsContext, size: CGSize, gold: Color, dark: Bool) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2 - 24)
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [gold.opacity(dark ? 0.10 : 0.08), gold.opacity(0)]),
                center: c,
                startRadius: 10,
                endRadius: max(size.width, size.height) * 0.55
            )
        )
    }

    func draw(in context: inout GraphicsContext, gold: Color) {
        let time = now.timeIntervalSince(start)
        let h = head(at: now)
        let tail = max(0, h - 0.62)
        let fade = 1 - Self.easeOut(reveal(at: now) * 1.25)

        if fade > 0 {
            for ribbon in Self.ribbons {
                drawRibbon(ribbon, head: h, tail: tail, time: time, fade: fade, in: &context)
            }
        }
        drawSparks(in: &context, gold: gold)
    }

    private func drawRibbon(_ ribbon: Ribbon, head h: Double, tail: Double, time: Double, fade: Double, in context: inout GraphicsContext) {
        let samples = 64
        var centers: [CGPoint] = []
        centers.reserveCapacity(samples + 1)
        for n in 0...samples {
            let s = tail + (h - tail) * Double(n) / Double(samples)
            centers.append(point(ribbon, s: s, time: time))
        }

        var left: [CGPoint] = []
        var right: [CGPoint] = []
        left.reserveCapacity(samples + 1)
        right.reserveCapacity(samples + 1)
        for n in 0...samples {
            let a = centers[max(0, n - 1)]
            let b = centers[min(samples, n + 1)]
            var dx = b.x - a.x
            var dy = b.y - a.y
            let length = max(hypot(dx, dy), 0.0001)
            dx /= length
            dy /= length
            let u = Double(n) / Double(samples)
            let s = tail + (h - tail) * u
            let taper = sin(.pi * pow(u, 0.8))
            let narrowing = 0.35 + 0.65 * (1 - s)
            let shimmer = 1 + 0.15 * sin(u * 9 + time * 3)
            let w = ribbon.width * widthScale * CGFloat(taper * narrowing * shimmer)
            left.append(CGPoint(x: centers[n].x - dy * w / 2, y: centers[n].y + dx * w / 2))
            right.append(CGPoint(x: centers[n].x + dy * w / 2, y: centers[n].y - dx * w / 2))
        }

        var body = Path()
        body.move(to: left[0])
        for p in left.dropFirst() { body.addLine(to: p) }
        for p in right.reversed() { body.addLine(to: p) }
        body.closeSubpath()

        let gradient = Gradient(stops: [
            .init(color: ribbon.color.opacity(0), location: 0),
            .init(color: ribbon.color.opacity(0.55 * fade), location: 0.55),
            .init(color: ribbon.color.opacity(0.92 * fade), location: 1),
        ])
        context.fill(body, with: .linearGradient(gradient, startPoint: centers[0], endPoint: centers[samples]))

        // Brushed highlight along the upper edge.
        var highlight = Path()
        for (index, edge) in left.enumerated() {
            let c = centers[index]
            let q = CGPoint(x: (edge.x * 2 + c.x) / 3, y: (edge.y * 2 + c.y) / 3)
            if index == 0 { highlight.move(to: q) } else { highlight.addLine(to: q) }
        }
        context.stroke(highlight, with: .color(Color(hex: 0xFFF6E4).opacity((dark ? 0.22 : 0.35) * fade)), lineWidth: 1.2)
    }

    private func drawSparks(in context: inout GraphicsContext, gold: Color) {
        let note = context.resolve(Text("♪").font(.system(size: 14, design: .serif)).foregroundColor(gold))

        func spark(seed: Double, origin: CGPoint, born: Date, velocity: Double) {
            let age = now.timeIntervalSince(born)
            let life = 1.1 + 0.7 * Self.hash(seed + 3)
            guard age >= 0, age <= life else { return }
            let angle = Self.hash(seed) * 2 * .pi
            let speed = (20 + Self.hash(seed + 1) * 50) * velocity
            let x = origin.x + CGFloat(cos(angle) * speed * age)
            let y = origin.y + CGFloat((sin(angle) * speed - 30) * age + sin(age * 6) * 3)
            var layer = context
            layer.opacity = 1 - age / life
            if Self.hash(seed + 5) < 0.25 {
                layer.draw(note, at: CGPoint(x: x, y: y))
            } else {
                let r = 1 + 2.2 * Self.hash(seed + 4)
                layer.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(gold))
            }
        }

        let time = now.timeIntervalSince(start)
        for (index, stepDate) in stepDates.enumerated() {
            guard let stepDate, now >= stepDate else { continue }
            let ribbon = Self.ribbons[index % Self.ribbons.count]
            let origin = point(ribbon, s: head(at: stepDate), time: min(time, stepDate.timeIntervalSince(start)))
            for k in 0..<7 {
                spark(seed: Double(index * 31 + k) + 0.5, origin: origin, born: stepDate, velocity: 1)
            }
        }
        if let revealDate, now >= revealDate {
            for k in 0..<26 {
                spark(seed: Double(400 + k) + 0.25, origin: center, born: revealDate, velocity: 2.2)
            }
        }
    }
}
