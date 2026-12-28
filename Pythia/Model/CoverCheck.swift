//
//  CoverCheck.swift
//  Pythia
//
//  A check of one thing, for a simulator: whether the covers the library has in hand are still
//  in hand after the app has gone to the background. The phone app was stopped by iOS every
//  time it was left (2026-12-27; the system's report: "scene-update watchdog transgression",
//  the main thread ten seconds in the library's drawing, reading a cover's file). The covers
//  were kept in an NSCache, which the system empties when an app goes to the background; the
//  library is drawn once more on the way there, and then had every cover to read again.
//
//  `-pythia.debug.coverCheck 300` makes that many cover files for a PC that does not exist,
//  asks for each cover, and asks again after the app has been sent to the background (by
//  opening another app in the simulator). The log says how many came back as the very same
//  pictures and how long the asking took. Debug builds only.
//

#if DEBUG
import UIKit

extension HostStore {
    func runCoverCheck() async {
        let count = UserDefaults.standard.integer(forKey: "pythia.debug.coverCheck")
        guard count > 0, let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let host = TemporaryHost()
        host.uuid = "pythia-cover-check"
        let folder = caches.appendingPathComponent(host.uuid)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // One small picture, written once for each stand-in game under the name the core gives a cover.
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 300)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        }
        guard let data = picture.pngData() else { return }
        let apps: [TemporaryApp] = (0..<count).map { index in
            let app = TemporaryApp(id: "check-\(index)", name: "Check \(index)")
            app.maybeHost = host
            try? data.write(to: folder.appendingPathComponent("check-\(index).png"))
            return app
        }

        func ask() -> (pictures: [UIImage?], milliseconds: Double) {
            let began = CFAbsoluteTimeGetCurrent()
            let pictures = apps.map { coverImage(for: $0) }
            return (pictures, (CFAbsoluteTimeGetCurrent() - began) * 1000)
        }
        func same(_ a: [UIImage?], _ b: [UIImage?]) -> Int {
            zip(a, b).filter { $0.0 != nil && $0.0 === $0.1 }.count
        }

        let first = ask()
        NSLog("[Pythia debug] cover check: %d covers asked for the first time in %.1f ms, %d found",
              count, first.milliseconds, first.pictures.compactMap { $0 }.count)
        let again = ask()
        NSLog("[Pythia debug] cover check: asked again in front in %.1f ms, %d the same pictures",
              again.milliseconds, same(first.pictures, again.pictures))

        // Until the app is sent to the background, and a moment more for the system to do what
        // it does then. (Time is asked for beforehand: left to itself the system puts the app
        // to sleep before the moment is up.)
        let time = UIApplication.shared.beginBackgroundTask(withName: "cover check")
        defer { UIApplication.shared.endBackgroundTask(time) }
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification) { break }
        try? await Task.sleep(for: .milliseconds(400))
        let after = ask()
        NSLog("[Pythia debug] cover check: asked in the background in %.1f ms, %d of %d the same pictures as before",
              after.milliseconds, same(first.pictures, after.pictures), count)
        let once = ask()
        NSLog("[Pythia debug] cover check: and once more in the background in %.1f ms, %d the same as a moment ago",
              once.milliseconds, same(after.pictures, once.pictures))
    }
}
#endif
