import AppKit
import CryptoKit
import MIMICore
import SwiftUI
import WebKit

/// Renders fixed score files in a fixed-size window and records the exact pixels, so a UI change
/// can prove that it left the score itself untouched. Runs only as a `PerfProbe` scenario.
@MainActor
enum ScoreSnapshotProbe {
    private static let size = CGSize(width: 1040, height: 2200)

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// Returns one entry per score; PNG files go to `outputDirectory` for viewing.
    static func run(scoresDirectory: URL, outputDirectory: URL, model app: AppModel) async throws -> [[String: Any]] {
        guard let contentRoot = app.contentRoot, let store = app.personalStore else {
            throw Failure(errorDescription: "曲库或个人资料未就绪")
        }
        let files = try FileManager.default.contentsOfDirectory(at: scoresDirectory, includingPropertiesForKeys: nil)
            .filter { ["gp5", "ibe", "xhe"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { throw Failure(errorDescription: "没有测试曲谱：\(scoresDirectory.path)") }
        try? FileManager.default.removeItem(at: outputDirectory)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        // The player only opens files below the app's own Imports folder. Use a folder of our own in it.
        let imports = try AppPaths.userDataDirectory().appendingPathComponent("Imports/score-snapshot-probe", isDirectory: true)
        try? FileManager.default.removeItem(at: imports)
        defer { try? FileManager.default.removeItem(at: imports) }
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)

        var results: [[String: Any]] = []
        for original in files {
            let file = imports.appendingPathComponent(original.lastPathComponent)
            try FileManager.default.copyItem(at: original, to: file)
            for mode in file.pathExtension == "xhe" ? ["text"] : ["mixed", "tab"] {
                let name = "\(file.deletingPathExtension().lastPathComponent)-\(mode)"
                let player = NativePlayerModel(item: nil, personalScore: nil, contentRoot: contentRoot, personalStore: store, importedFileURL: file, mode: .player)
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: NativePlayerWebView(model: player).frame(width: size.width, height: size.height))
                window.orderFront(nil)
                player.setNativeViewVisible(true)
                defer {
                    player.setNativeViewVisible(false)
                    window.contentView = nil
                    window.close()
                }

                let deadline = Date().addingTimeInterval(40)
                while !player.canExport, Date() < deadline {
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
                guard window.occlusionState.contains(.visible) else {
                    throw Failure(errorDescription: "\(name) 截图时窗口不可见（显示器关闭或被遮挡），本轮无效")
                }
                guard player.canExport, let webView = player.webView else {
                    throw Failure(errorDescription: "\(name) 没有渲染完成：\(player.sourceError ?? player.playerError ?? player.statusMessage)")
                }
                if mode != "text" {
                    player.setDisplayMode(mode)
                    // The score is rebuilt asynchronously; do not mistake the old page for a settled one.
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                }
                let cursor = try await recordAndHideCursorLine(in: webView)
                let image = try await settledSnapshot(of: webView, name: name)
                try image.png.write(to: outputDirectory.appendingPathComponent("\(name).png"))
                results.append(["name": name, "sha256": image.hash, "width": image.width, "height": image.height, "tracks": player.tracks.count, "cursor": cursor])
            }
        }
        return results
    }

    /// The red cursor line lands on a different sub-pixel from run to run, so its antialiasing is
    /// never repeatable. Record its exact style instead and leave only the line out of the picture.
    private static func recordAndHideCursorLine(in webView: WKWebView) async throws -> String {
        let script = """
        const line = document.querySelector('.at-cursor-beat');
        if (!line) return 'none';
        const style = getComputedStyle(line);
        const names = ['background-color', 'opacity', 'width', 'border-top-width', 'border-radius', 'box-shadow', 'z-index', 'visibility', 'display'];
        const text = names.map((name) => name + ': ' + style.getPropertyValue(name)).join('; ');
        line.style.setProperty('visibility', 'hidden', 'important');
        return text;
        """
        return try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
                continuation.resume(with: result.map { $0 as? String ?? "" })
            }
        }
    }

    private struct Pixels {
        let hash: String
        let png: Data
        let width: Int
        let height: Int
    }

    /// Fonts and layout settle after the score reports ready: wait for three equal frames.
    private static func settledSnapshot(of webView: WKWebView, name: String) async throws -> Pixels {
        var previous = ""
        var equalFrames = 0
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 500_000_000)
            let pixels = try await snapshot(of: webView)
            equalFrames = pixels.hash == previous ? equalFrames + 1 : 0
            previous = pixels.hash
            if equalFrames == 2 { return pixels }
        }
        throw Failure(errorDescription: "\(name) 的画面一直在变化，无法比对")
    }

    private static func snapshot(of webView: WKWebView) async throws -> Pixels {
        let image: NSImage = try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: nil) { image, error in
                if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: error ?? Failure(errorDescription: "截图失败")) }
            }
        }
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw Failure(errorDescription: "截图没有像素数据")
        }
        // Draw into a known format, so the hash depends on the pixels only.
        let width = source.width, height = source.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
        guard let drawn, let png = NSBitmapImageRep(cgImage: drawn).representation(using: .png, properties: [:]) else {
            throw Failure(errorDescription: "无法读取截图像素")
        }
        let hash = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
        return Pixels(hash: hash, png: png, width: width, height: height)
    }
}
