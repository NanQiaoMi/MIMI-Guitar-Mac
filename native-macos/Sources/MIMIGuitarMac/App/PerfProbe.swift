import AppKit
import Combine
import Darwin
import Foundation

/// Opt-in performance probe for reproducible baselines (see native-macos/PERF-BASELINE.zh-CN.md).
///
/// Disabled unless `MIMI_PERF_OUTPUT` names a JSON file to write. When enabled it:
/// 1. activates the app so the main window appears and SwiftUI runs its `.task` bootstrap;
/// 2. records startup milestones relative to the kernel's process start time;
/// 3. drives one scripted scenario (`MIMI_PERF_SCENARIO`) through real `AppModel` APIs;
/// 4. samples main-thread responsiveness with a 50 ms heartbeat and process CPU time during the
///    scenario window, writes one JSON object, and terminates the app.
///
/// Metrics describe this process only (not WebKit helpers, GPU or WindowServer). They are not
/// frame rates or energy figures. Runs where the window was occluded are flagged invalid,
/// because the app's occlusion sleep throttles work while hidden.
@MainActor
final class PerfProbe: NSObject {
    enum Scenario: String, CaseIterable {
        /// Startup milestones, then the home page left idle.
        case launch
        /// Type a query into the catalog search field one character at a time.
        case searchTyping = "search-typing"
        /// Type a query, wait for its results, clear it: the cost of replacing the visible rows.
        case searchResults = "search-results"
        /// Cycle through the main routes.
        case routeCycle = "route-cycle"
        /// Enter Home repeatedly and stay until the whole page is built.
        case homeRevisit = "home-revisit"
        /// Not a timing run: record the exact pixels of fixed scores (see `ScoreSnapshotProbe`).
        case scoreSnapshot = "score-snapshot"
        /// Not a timing run: save pictures of the main pages (see `PageTourProbe`).
        case pageTour = "page-tour"
    }

    static let shared = PerfProbe()

    private static let heartbeatInterval: TimeInterval = 0.05
    private static let timeout: TimeInterval = 90

    let outputURL: URL?
    let scenario: Scenario?
    private let scenarioName: String
    private weak var model: AppModel?
    private var didStart = false
    private var milestones: [String: Double] = [:]
    private var heartbeatTimer: Timer?
    private var heartbeatExpected: CFAbsoluteTime = 0
    private var heartbeatLateness: [Double] = []
    private var windowStart: CFAbsoluteTime = 0
    private var windowCPUStart: Double = 0
    private var actionCount = 0
    private var occludedDuringWindow = false
    /// Per-action attribution: each heartbeat's lateness and CPU go to the action that ran last.
    private struct ActionStats {
        var count = 0
        var cpuSeconds = 0.0
        var instructions = 0.0
        var maxMs = 0.0
        var over100Ms = 0
        /// `AppModel.objectWillChange` emissions; each one invalidates every view observing the model.
        var modelChanges = 0
    }
    private var modelChangeSubscription: AnyCancellable?
    private var actionStats: [String: ActionStats] = [:]
    private var actionOrder: [String] = []
    private var currentAction: String?
    private var currentActionCPUStart = 0.0
    private var currentActionInstructionsStart: UInt64 = 0
    private var scoreSnapshots: [[String: Any]] = []
    private var activity: NSObjectProtocol?

    var isEnabled: Bool { outputURL != nil }

    private override init() {
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["MIMI_PERF_OUTPUT"], !path.isEmpty {
            outputURL = URL(fileURLWithPath: path)
        } else {
            outputURL = nil
        }
        scenarioName = environment["MIMI_PERF_SCENARIO"] ?? Scenario.launch.rawValue
        scenario = Scenario(rawValue: scenarioName)
        super.init()
    }

    // MARK: - Hooks

    /// Call from `applicationDidFinishLaunching`.
    func applicationDidFinishLaunching() {
        guard isEnabled else { return }
        trace("probe enabled, scenario \(scenarioName)")
        mark("didFinishLaunching")
        // Keep App Nap from deferring timers and tasks while a measurement runs behind other windows.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "MIMI performance baseline")
        armTimeout()
        // A process launched from a shell is not frontmost; without activation the window may stay
        // occluded and SwiftUI does not run the window's `.task`, so bootstrap never starts.
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Call once the main window's `.task` has started bootstrap.
    func start(model: AppModel) {
        guard isEnabled, !didStart else { return }
        didStart = true
        armTimeout()
        self.model = model
        modelChangeSubscription = model.objectWillChange.sink { [weak self] _ in
            guard let self, let action = self.currentAction else { return }
            self.actionStats[action]?.modelChanges += 1
        }
        mark("windowTask")
        guard let scenario else {
            finish(error: "未知场景 \(scenarioName)；可选：\(Scenario.allCases.map(\.rawValue).joined(separator: ", "))")
            return
        }
        Task { @MainActor in
            await self.run(scenario)
        }
    }

    private var didArmTimeout = false
    private var didFinish = false

    private func armTimeout() {
        guard !didArmTimeout else { return }
        didArmTimeout = true
        Task { @MainActor in
            let limit = self.scenario == .pageTour ? 240 : Self.timeout
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            let stage = self.didStart ? "场景" : "主窗口出现（应用可能未被激活）"
            self.finish(error: "超时：\(Int(limit)) 秒内未完成\(stage)")
        }
    }

    // MARK: - Scenarios

    private func run(_ scenario: Scenario) async {
        guard await waitUntil(timeout: 60, { $0.isBootstrapComplete }) else {
            finish(error: model?.bootstrapMessage ?? "启动未完成")
            return
        }
        mark("bootstrapComplete")
        guard await waitUntil(timeout: 30, { !$0.isLoadingHome && !$0.homeFeatured.isEmpty }) else {
            finish(error: "首页数据未就绪：\(model?.bootstrapMessage ?? "无错误信息")")
            return
        }
        mark("homeDataReady")
        // Let the first home render and layout settle before measuring.
        await sleep(1.5)

        switch scenario {
        case .launch:
            beginWindow()
            beginAction("静置")
            await sleep(5)
        case .searchTyping:
            model?.navigate(.catalog(.all))
            _ = await waitUntil(timeout: 15, { !$0.isLoading && !$0.items.isEmpty })
            await sleep(1.0)
            beginWindow()
            for character in "晴空山海" + "风月星河" {
                beginAction("输入")
                model?.searchText.append(character)
                actionCount += 1
                await sleep(0.15)
            }
            for _ in 0..<8 {
                beginAction("删除")
                if model?.searchText.isEmpty == false { model?.searchText.removeLast() }
                actionCount += 1
                await sleep(0.15)
            }
            beginAction("停顿")
            await sleep(1.0)
            // Without this, a click that leaves the catalog mid-run would look like a fast search.
            guard model?.route == .catalog(.all), model?.searchText.isEmpty == true else {
                finish(error: "测量中途离开了曲库（窗口可能被点到），本轮无效：\(String(describing: model?.route))")
                return
            }
        case .searchResults:
            model?.navigate(.catalog(.all))
            _ = await waitUntil(timeout: 15, { !$0.isLoading && !$0.items.isEmpty })
            await sleep(1.0)
            let allMatches = model?.totalMatches
            beginWindow()
            for query in ["晴", "山", "海", "风"] {
                beginAction("出结果")
                model?.searchText = query
                actionCount += 1
                await sleep(0.8)
                let narrowed = model?.totalMatches
                beginAction("清空")
                model?.searchText = ""
                actionCount += 1
                await sleep(0.8)
                guard let narrowed, narrowed > 0, narrowed != allMatches, model?.totalMatches == allMatches else {
                    finish(error: "搜索“\(query)”没有按预期更新：全部 \(allMatches ?? -1)，输入后 \(narrowed ?? -1)，清空后 \(model?.totalMatches ?? -1)")
                    return
                }
            }
        case .homeRevisit:
            beginWindow()
            for _ in 0..<4 {
                beginAction("文章")
                model?.navigate(.articles)
                actionCount += 1
                await sleep(2.5)
                beginAction("首页")
                model?.navigate(.home)
                actionCount += 1
                await sleep(4)
            }
        case .pageTour:
            guard let model, let outputURL else { return }
            do {
                try await PageTourProbe.run(outputDirectory: outputURL.deletingPathExtension(), model: model)
            } catch {
                finish(error: error.localizedDescription)
                return
            }
        case .scoreSnapshot:
            guard let model, let outputURL,
                  let scores = ProcessInfo.processInfo.environment["MIMI_PERF_SCORES"], !scores.isEmpty else {
                finish(error: "缺少 MIMI_PERF_SCORES")
                return
            }
            do {
                scoreSnapshots = try await ScoreSnapshotProbe.run(
                    scoresDirectory: URL(fileURLWithPath: scores, isDirectory: true),
                    outputDirectory: outputURL.deletingPathExtension().appendingPathExtension("scores"),
                    model: model
                )
            } catch {
                finish(error: error.localizedDescription)
                return
            }
        case .routeCycle:
            beginWindow()
            let routes: [(String, NativeRoute)] = [
                ("曲库", .catalog(.all)), ("个人曲库", .library), ("文章", .articles),
                ("练习室", .practice(scoreID: nil)), ("首页", .home),
            ]
            for _ in 0..<3 {
                for (label, route) in routes {
                    beginAction(label)
                    model?.navigate(route)
                    actionCount += 1
                    await sleep(0.8)
                }
            }
        }
        finish(error: nil)
    }

    // MARK: - Measurement

    private func beginWindow() {
        occludedDuringWindow = model?.isWindowOccluded ?? false
        windowStart = CFAbsoluteTimeGetCurrent()
        windowCPUStart = Self.processCPUSeconds()
        heartbeatLateness.removeAll(keepingCapacity: true)
        heartbeatExpected = windowStart + Self.heartbeatInterval
        let timer = Timer(timeInterval: Self.heartbeatInterval, target: self, selector: #selector(heartbeat), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    @objc private func heartbeat() {
        let now = CFAbsoluteTimeGetCurrent()
        heartbeatLateness.append(max(0, now - heartbeatExpected) * 1000)
        // Re-anchor on the actual fire so one long stall counts once, not as a cascade.
        heartbeatExpected = now + Self.heartbeatInterval
        if model?.isWindowOccluded == true { occludedDuringWindow = true }
        if let currentAction {
            let lateness = heartbeatLateness[heartbeatLateness.count - 1]
            actionStats[currentAction, default: ActionStats()].maxMs = max(actionStats[currentAction]?.maxMs ?? 0, lateness)
            if lateness > 100 { actionStats[currentAction]?.over100Ms += 1 }
        }
    }

    private func beginAction(_ label: String) {
        endAction()
        currentAction = label
        currentActionCPUStart = Self.processCPUSeconds()
        currentActionInstructionsStart = Self.processInstructions()
        if actionStats[label] == nil { actionOrder.append(label) }
        actionStats[label, default: ActionStats()].count += 1
    }

    private func endAction() {
        guard let currentAction else { return }
        actionStats[currentAction]?.cpuSeconds += Self.processCPUSeconds() - currentActionCPUStart
        actionStats[currentAction]?.instructions += Double(Self.processInstructions() - currentActionInstructionsStart)
        self.currentAction = nil
    }

    private func finish(error: String?) {
        guard let outputURL, !didFinish else { return }
        didFinish = true
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        endAction()
        mark("finished")

        var result: [String: Any] = [
            "schema": "mimi-perf-baseline/1",
            "scenario": scenarioName,
            "ok": error == nil,
            "milestonesMs": milestones,
            "environment": Self.environmentInfo(),
        ]
        if let error { result["error"] = error }
        if !scoreSnapshots.isEmpty { result["scores"] = scoreSnapshots }
        if windowStart > 0 {
            let duration = CFAbsoluteTimeGetCurrent() - windowStart
            let sorted = heartbeatLateness.sorted()
            // Typed explicitly: inside an `Any` literal, `sorted.last ?? 0` resolves to the
            // `last(where:)` method instead of a number.
            let maxLateness: Double = sorted.last ?? 0
            result["window"] = [
                "durationMs": duration * 1000,
                "cpuSeconds": Self.processCPUSeconds() - windowCPUStart,
                "actions": actionCount,
                "windowOccluded": occludedDuringWindow,
                "heartbeat": [
                    "intervalMs": Self.heartbeatInterval * 1000,
                    "samples": sorted.count,
                    "p50Ms": Self.percentile(sorted, 0.50),
                    "p95Ms": Self.percentile(sorted, 0.95),
                    "p99Ms": Self.percentile(sorted, 0.99),
                    "maxMs": maxLateness,
                    "over100Ms": sorted.filter { $0 > 100 }.count,
                ] as [String: Any],
            ] as [String: Any]
            var actions: [String: Any] = [:]
            for label in actionOrder {
                guard let stats = actionStats[label] else { continue }
                actions[label] = [
                    "count": stats.count,
                    "cpuSeconds": stats.cpuSeconds,
                    "gigaInstructions": stats.instructions / 1_000_000_000,
                    "maxMs": stats.maxMs,
                    "over100Ms": stats.over100Ms,
                    "modelChanges": stats.modelChanges,
                ] as [String: Any]
            }
            result["byAction"] = actions
            if occludedDuringWindow {
                result["ok"] = false
                result["error"] = error ?? "测量期间窗口被遮挡，应用会休眠节流，本轮无效"
            }
        }
        // JSONSerialization raises an Objective-C exception (which AppKit swallows on the main
        // run loop) for invalid objects, so validate first and fall back to a minimal result.
        trace("writing result")
        if !JSONSerialization.isValidJSONObject(result) {
            trace("result is not valid JSON: \(result)")
            result = ["schema": "mimi-perf-baseline/1", "scenario": scenarioName, "ok": false, "error": "结果无法序列化为 JSON"]
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: outputURL, options: .atomic)
            trace("result written")
        } catch {
            trace("写入结果失败：\(error)")
        }
        let succeeded = (result["ok"] as? Bool) == true
        trace("terminating")
        DispatchQueue.main.async {
            if succeeded { NSApp.terminate(nil) } else { Darwin.exit(2) }
        }
    }

    // MARK: - Helpers

    private func mark(_ name: String) {
        guard milestones[name] == nil else { return }
        let elapsed = (Date().timeIntervalSince1970 - Self.processStartTime) * 1000
        milestones[name] = elapsed
        trace("\(Int(elapsed)) ms \(name)")
    }

    /// Appends one progress line to `<output>.trace`, so a run that never writes its result
    /// still shows how far it got.
    func trace(_ line: String) {
        guard let outputURL else { return }
        let url = outputURL.appendingPathExtension("trace")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }

    private func waitUntil(timeout: TimeInterval, _ condition: (AppModel) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let model, condition(model) { return true }
            await sleep(0.05)
        }
        return false
    }

    private func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let index = min(sorted.count - 1, max(0, Int((Double(sorted.count) * fraction).rounded(.up)) - 1))
        return sorted[index]
    }

    private static func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private typealias ResourceUsageFunction = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32
    /// `proc_pid_rusage` has no Swift declaration.
    private static let resourceUsage: ResourceUsageFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pid_rusage") else { return nil }
        return unsafeBitCast(symbol, to: ResourceUsageFunction.self)
    }()

    /// CPU instructions executed so far. Unlike CPU seconds, barely affected by other programs.
    private static func processInstructions() -> UInt64 {
        var info = rusage_info_v4()
        guard let resourceUsage, resourceUsage(getpid(), RUSAGE_INFO_V4, &info) == 0 else { return 0 }
        return info.ri_instructions
    }

    /// Kernel process start time (seconds since 1970), so milestones include dyld and app init.
    private static let processStartTime: TimeInterval = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        if sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 {
            let start = info.kp_proc.p_starttime
            return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        }
        return Date().timeIntervalSince1970
    }()

    private static func environmentInfo() -> [String: Any] {
        var machine = utsname()
        uname(&machine)
        let arch = withUnsafeBytes(of: &machine.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return [
            "arch": arch,
            "macOS": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "logicalCPUs": ProcessInfo.processInfo.activeProcessorCount,
            "physicalMemoryGB": Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824,
            "lowPowerMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "launchAnimationDisabled": ProcessInfo.processInfo.environment["MIMI_DISABLE_LAUNCH_ANIMATION"] != nil,
        ]
    }
}
