import AppKit
import MIMICore
import SwiftUI

/// Visits the main pages once in light, dark and minimum-size windows and saves what the window
/// shows, so that a visual change can be reviewed in one launch. Runs only as a `PerfProbe` scenario.
@MainActor
enum PageTourProbe {
    private struct Stop {
        let name: String
        let route: NativeRoute
        /// How many screens to capture, scrolling down by one each time.
        var screens = 1
        var wait = 1.2
    }

    static func run(outputDirectory: URL, model: AppModel) async throws {
        try? FileManager.default.removeItem(at: outputDirectory)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.styleMask.contains(.titled) }) else { return }

        func capture(_ name: String) {
            guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .nominalResolution]),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            PerfProbe.shared.trace("\(name) visible=\(window.occlusionState.contains(.visible)) frame=\(window.frame) windows=\(NSApp.windows.filter(\.isVisible).count)")
            try? png.write(to: outputDirectory.appendingPathComponent("\(name).png"))
        }
        func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func appearance(_ value: String) {
            UserDefaults.standard.set(value, forKey: "mimi.appearance")
            window.appearance = NSAppearance(named: value == "dark" ? .darkAqua : .aqua)
        }
        func resize(_ size: CGSize) { window.setContentSize(size); window.center() }

        appearance("light")
        resize(CGSize(width: 1320, height: 860))
        await sleep(1)

        // Something to show on the personal pages.
        let songs = Array(model.homeMasterpieces.prefix(3))
        for song in songs { model.toggleFavorite(for: song); model.toggleQueue(for: song); await sleep(0.4) }

        guard let first = model.homeMasterpieces.first else { return }
        let pages = [
            Stop(name: "home", route: .home, screens: 2, wait: 2),
            Stop(name: "catalog", route: .catalog(.all), screens: 1, wait: 2),
            Stop(name: "score", route: .score(id: first.id), screens: 2, wait: 7),
            Stop(name: "practice", route: .practice(scoreID: nil), screens: 3, wait: 7),
            Stop(name: "library", route: .library),
            Stop(name: "articles", route: .articles, screens: 3),
            Stop(name: "article", route: .article(id: "art-tab"), screens: 2),
            Stop(name: "studio", route: .studio, screens: 1, wait: 6),
            Stop(name: "motion", route: .motion, screens: 2),
            Stop(name: "backup", route: .dataSettings),
            Stop(name: "login", route: .login),
            Stop(name: "help", route: .document(.help)),
        ]
        func visit(_ stops: [Stop], suffix: String) async {
            for stop in stops {
                if case .score = stop.route { model.openCatalogItem(first) } else { model.navigate(stop.route) }
                await sleep(stop.wait)
                for screen in 1...stop.screens {
                    capture("\(stop.name)-\(screen)-\(suffix)")
                    guard screen < stop.screens, let scroll = pageScrollView(in: window.contentView), let document = scroll.documentView else { break }
                    let step = scroll.contentView.bounds.height * 0.9
                    let target = min(scroll.contentView.bounds.minY + step, max(0, document.bounds.height - scroll.contentView.bounds.height))
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: target))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    await sleep(0.6)
                }
            }
        }
        await visit(pages, suffix: "light")

        model.navigate(.home)
        await sleep(1)
        model.auditionController.toggle(item: first)
        for index in 1...6 { await sleep(index == 1 ? 0.25 : 1.5); capture("home-playing-\(index)-light")
            PerfProbe.shared.trace("audition playing=\(model.auditionController.isPlaying)") }
        model.auditionController.pause()
        model.navigate(.catalog(.all))
        await sleep(1)
        model.presentCommandPalette()
        await sleep(1)
        if let sheet = window.attachedSheet,
           let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(sheet.windowNumber), [.boundsIgnoreFraming, .nominalResolution]) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: outputDirectory.appendingPathComponent("palette-light.png"))
        }
        model.isCommandPalettePresented = false
        await sleep(1)

        appearance("dark")
        await sleep(1)
        await visit(pages.filter { !["backup", "login", "help"].contains($0.name) }.map { Stop(name: $0.name, route: $0.route, screens: min(2, $0.screens), wait: $0.wait) }, suffix: "dark")

        appearance("light")
        await sleep(1)
        resize(CGSize(width: 980, height: 620))
        await sleep(1)
        await visit(pages.map { Stop(name: $0.name, route: $0.route, wait: $0.wait) }, suffix: "min")
    }

    /// The tallest vertical scroll view is the page itself.
    private static func pageScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var found = (view as? NSScrollView).map { [$0] } ?? []
        found += view.subviews.compactMap { pageScrollView(in: $0) }
        return found.max { $0.frame.height * $0.frame.width < $1.frame.height * $1.frame.width }
    }
}
