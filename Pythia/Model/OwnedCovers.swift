//
//  OwnedCovers.swift
//  Pythia
//
//  Covers for the games that are not installed, fetched ahead of time and kept on the device.
//
//  The PC has no art for a game it has not installed, so those covers come from Steam's own
//  picture server. Each tile used to ask for its own as it came into view, every time, and
//  keep nothing: a grid of two hundred games filled in slowly, a screenful asking at once,
//  and games whose pictures Steam keeps under a folder with a made-up name got no cover at
//  all, and a grid of covers all asked for at once was slow to fill.
//
//  So: as soon as the list of games is known, every cover not yet kept is fetched in the
//  background, a few at a time, the list's first games first, and a tile that comes into view
//  goes to the front of the line. Each is kept as a small picture file, the size a tile draws
//  it at, and the next start of the app has them all in hand without asking the network
//  anything. Steam's store is asked what each game's cover is called (one question for a dozen
//  games), which is how the games with made-up folder names get theirs. Nothing is fetched
//  while a game is streaming: it would share the Wi-Fi the game's picture arrives on.
//
//  Only upright art is a cover. A game's wide header was the fallback at first, set across
//  the middle of the tile, and looked out of place there. So: the library's own upright cover, by
//  the name the store gives it; failing that the store's other upright picture of the game;
//  failing that the game's name on a plain tile. Never the header.
//
//  Used by the iPhone app. The Vision Pro app's tiles still ask for themselves (GameRow.swift).
//

import CoreImage
import ImageIO
import Observation
import UIKit

@MainActor
final class OwnedCovers {
    static let shared = OwnedCovers()

    /// One game's cover as a tile sees it. A tile that reads `image` is drawn again when the
    /// cover arrives, and only that tile: the library is not drawn again for every arrival.
    @MainActor @Observable
    final class Box {
        fileprivate(set) var image: UIImage?
    }

    /// Nothing is fetched while this says so.
    var holdsOff: () -> Bool = { false }
    /// Told once the line has been worked off, with what was done: for the test log.
    var finished: ((String) -> Void)?

    private var boxes: [Int: Box] = [:]
    /// Still to be fetched, the next first.
    private var line: [Int] = []
    private var inLine: Set<Int> = []
    private var pump: Task<Void, Never>?
    private var kept = 0
    private var fetched = 0
    private var none = 0

    /// Games asked of the store in one question, and fetched before the line is looked at again.
    private static let together = 12

    func box(for id: Int) -> Box {
        if let box = boxes[id] { return box }
        let box = Box()
        boxes[id] = box
        return box
    }

    /// Every cover already kept as a file is taken in hand, whatever list it belongs to: at
    /// the app's start, before a PC has said which games there are.
    func takeInHand() {
        Task {
            let found = await OwnedCoverFiles.everythingKept()
            for (id, image) in found where box(for: id).image == nil {
                box(for: id).image = image
                kept += 1
            }
            NSLog("[Pythia] covers of games not installed: %d in hand from the phone's own files at the start", found.count)
        }
    }

    /// The list is known, or has changed: covers kept as files are taken in hand and the rest
    /// join the line. `first` puts them at its front (a tile is waiting on them).
    func prepare(_ ids: [Int], first: Bool = false) {
        let missing = ids.filter { box(for: $0).image == nil && !inLine.contains($0) }
        guard !missing.isEmpty else { return }
        Task {
            let found = await OwnedCoverFiles.sorted(missing)
            for (id, image) in found.pictures where box(for: id).image == nil {
                box(for: id).image = image
                kept += 1
            }
            let new = found.toFetch.filter { inLine.insert($0).inserted }
            guard !new.isEmpty else { return }
            line = first ? new + line : line + new
            if pump == nil { pump = Task { await self.work() } }
        }
    }

    /// A tile is on show with no cover yet: its game goes to the front of the line.
    func want(_ id: Int) {
        guard box(for: id).image == nil else { return }
        if let at = line.firstIndex(of: id) {
            line.remove(at: at)
            line.insert(id, at: 0)
        } else if !inLine.contains(id) {
            prepare([id], first: true)
        }
    }

    private func work() async {
        while !line.isEmpty {
            if holdsOff() {
                try? await Task.sleep(for: .seconds(3))
                continue
            }
            let some = Array(line.prefix(Self.together))
            line.removeFirst(some.count)
            var answered: Set<Int> = []
            for await (id, image) in OwnedCoverFiles.fetching(some) {
                // A game has begun streaming: the rest of these wait their turn again. (Leaving
                // the loop ends the fetching, the requests on their way with it.)
                if holdsOff() { break }
                answered.insert(id)
                inLine.remove(id)
                if let image {
                    box(for: id).image = image
                    fetched += 1
                } else {
                    none += 1
                }
            }
            line = some.filter { !answered.contains($0) } + line
        }
        pump = nil
        let words = "covers of games not installed: \(kept) from the phone's own files, \(fetched) fetched, \(none) with no picture to be had"
        NSLog("[Pythia] %@", words)
        finished?(words)
    }
}

/// The files, and the fetching of them: none of it on the main thread.
enum OwnedCoverFiles {
    /// A game with no picture anywhere is asked about again after this long.
    private static let askAgainAfter: TimeInterval = 3 * 24 * 3600
    /// The longest side of a kept cover, in pixels: a tile's height at three to the point.
    private static let longestSide = 600

    private static let folder: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches.appendingPathComponent("owned-covers")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static func file(_ id: Int) -> URL? { folder?.appendingPathComponent("\(id).jpg") }
    private static func noneMark(_ id: Int) -> URL? { folder?.appendingPathComponent("\(id).none") }

    /// Every cover kept, by the game's number.
    static func everythingKept() async -> [(Int, UIImage)] {
        await Task.detached(priority: .utility) {
            guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
            return names.compactMap { name -> (Int, UIImage)? in
                guard name.hasSuffix(".jpg"), let id = Int(name.dropLast(4)),
                      let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { return nil }
                return (id, image)
            }
        }.value
    }

    /// Of these games: the covers that are kept, and the games whose cover is to be fetched
    /// (not the ones found to have no picture a little while ago).
    static func sorted(_ ids: [Int]) async -> (pictures: [(Int, UIImage)], toFetch: [Int]) {
        await Task.detached(priority: .utility) {
            var pictures: [(Int, UIImage)] = []
            var toFetch: [Int] = []
            for id in ids {
                if let file = file(id), let image = UIImage(contentsOfFile: file.path) {
                    pictures.append((id, image))
                } else if let mark = noneMark(id),
                          let made = (try? FileManager.default.attributesOfItem(atPath: mark.path))?[.modificationDate] as? Date,
                          Date().timeIntervalSince(made) < askAgainAfter {
                    continue
                } else {
                    toFetch.append(id)
                }
            }
            return (pictures, toFetch)
        }.value
    }

    /// Fetches these games' covers, four at a time, and hands each over as it is kept (or nil
    /// for a game with no picture to be had).
    static func fetching(_ ids: [Int]) -> AsyncStream<(Int, UIImage?)> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                #if DEBUG
                // Made-up games are not the store's to answer for: their covers are drawn.
                let named = await addresses(for: ids.filter { !SampleLibrary.isStandIn($0) })
                #else
                let named = await addresses(for: ids)
                #endif
                await withTaskGroup(of: (Int, UIImage?).self) { group in
                    var waiting = ids[...]
                    var running = 0
                    while running < 4, let id = waiting.popFirst() {
                        running += 1
                        group.addTask { (id, await one(id, named[id] ?? [])) }
                    }
                    while let done = await group.next() {
                        continuation.yield(done)
                        if let id = waiting.popFirst() {
                            group.addTask { (id, await one(id, named[id] ?? [])) }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpMaximumConnectionsPerHost = 4
        // Kept as files of the app's own making; nothing is gained by the system keeping the originals too.
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private static let pictures = "https://shared.steamstatic.com/store_item_assets/"

    /// Where each game's cover is, as Steam's store says: the library's upright cover (600 by
    /// 900) first, then the store's other upright picture of the game (its "hero capsule",
    /// 374 by 448, which is drawn whole with a soft band over and under it). One question for
    /// all of them. A game the store does not answer for is left out, and gets the plain name
    /// every game's cover once had.
    private static func addresses(for ids: [Int]) async -> [Int: [URL]] {
        let question: [String: Any] = [
            "ids": ids.map { ["appid": $0] },
            "context": ["language": "english", "country_code": Locale.current.region?.identifier ?? "US"],
            "data_request": ["include_assets": true],
        ]
        guard let asked = try? JSONSerialization.data(withJSONObject: question),
              var parts = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1") else { return [:] }
        parts.queryItems = [URLQueryItem(name: "input_json", value: String(decoding: asked, as: UTF8.self))]
        guard let url = parts.url else { return [:] }
        said("the store, for \(ids.count) games")
        guard let (data, answer) = try? await session.data(from: url),
              (answer as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = (root["response"] as? [String: Any])?["store_items"] as? [[String: Any]] else { return [:] }
        var found: [Int: [URL]] = [:]
        for item in items {
            guard let id = (item["appid"] as? NSNumber)?.intValue,
                  let assets = item["assets"] as? [String: Any],
                  let form = assets["asset_url_format"] as? String else { continue }
            found[id] = (onlySecond ? ["hero_capsule"] : ["library_capsule", "hero_capsule"]).compactMap { kind in
                guard let name = assets[kind] as? String, !name.isEmpty else { return nil }
                return URL(string: pictures + form.replacingOccurrences(of: "${FILENAME}", with: name))
            }
        }
        return found
    }

    #if DEBUG
    /// A made-up game's cover (`-pythia.debug.sampleSize`): drawn, and kept as a fetched one is.
    private static func standIn(_ id: Int) -> UIImage? {
        let wide = longestSide * 2 / 3, tall = longestSide
        guard let colours = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: colours, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let file = file(id) else { return nil }
        // A colour of its own for each, lighter at the top, and a pale disc somewhere in it.
        let turn = Double((id * 47) % 360) / 60
        let rise = CGFloat(turn.truncatingRemainder(dividingBy: 1))
        let parts: [(CGFloat, CGFloat, CGFloat)] = [(1, rise, 0), (1 - rise, 1, 0), (0, 1, rise), (0, 1 - rise, 1), (rise, 0, 1), (1, 0, 1 - rise)]
        let (red, green, blue) = parts[Int(turn) % 6]
        let top = CGColor(colorSpace: colours, components: [0.25 + red * 0.55, 0.25 + green * 0.55, 0.25 + blue * 0.55, 1])
        let foot = CGColor(colorSpace: colours, components: [0.05 + red * 0.2, 0.05 + green * 0.2, 0.05 + blue * 0.2, 1])
        if let top, let foot, let fade = CGGradient(colorsSpace: colours, colors: [foot, top] as CFArray, locations: [0, 1]) {
            page.drawLinearGradient(fade, start: .zero, end: CGPoint(x: wide, y: tall), options: [])
        }
        page.setFillColor(CGColor(gray: 1, alpha: 0.14))
        page.fillEllipse(in: CGRect(x: (id * 23) % 200 - 80, y: (id * 31) % 240, width: 380, height: 380))
        guard let made = page.makeImage(), let data = UIImage(cgImage: made).jpegData(compressionQuality: 0.82),
              (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return UIImage(contentsOfFile: file.path)
    }
    #endif

    /// One game's cover: the first of its addresses that gives a picture, made small and kept.
    private static func one(_ id: Int, _ named: [URL]) async -> UIImage? {
        #if DEBUG
        if SampleLibrary.isStandIn(id) { return standIn(id) }
        #endif
        let plain = (onlySecond ? [] : ["library_600x900.jpg"])
            .compactMap { URL(string: pictures + "steam/apps/\(id)/\($0)") }
        var tried: Set<URL> = []
        for url in named + plain where tried.insert(url).inserted {
            guard !Task.isCancelled else { break }
            said(url.path)
            guard let (data, answer) = try? await session.data(from: url),
                  (answer as? HTTPURLResponse)?.statusCode == 200,
                  let small = cover(from: data),
                  let file = file(id) else { continue }
            guard (try? small.write(to: file, options: .atomic)) != nil else { continue }
            if let mark = noneMark(id) { try? FileManager.default.removeItem(at: mark) }
            return UIImage(contentsOfFile: file.path)
        }
        // Nowhere: remembered, so that it is not asked for at every start of the app.
        if !Task.isCancelled, let mark = noneMark(id) {
            FileManager.default.createFile(atPath: mark.path, contents: nil)
        }
        return nil
    }

    /// `-pythia.debug.coversSecond YES`: only the second choice is asked for, as for a game
    /// with no library cover, so that what is made of one can be looked at.
    private static let onlySecond: Bool = {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "pythia.debug.coversSecond")
        #else
        return false
        #endif
    }()

    /// In a debug build, every question put to the network is said in the log, so that a start
    /// of the app that should ask nothing can be seen to ask nothing.
    private static func said(_ what: String) {
        #if DEBUG
        NSLog("[Pythia debug] covers: asking the network for %@", what)
        #endif
    }

    /// For the soft copy behind a picture less upright than a cover. Worked on the processor, not the graphics
    /// chip: the pictures are small, and the app may be on its way to the background.
    private static let softener = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    /// A fetched picture as it is kept: an upright cover made small; a picture less upright
    /// than a cover set whole on a soft, darkened copy of itself that fills the cover's shape.
    /// JPEG data, or nil for data that is no picture. A picture wider than it is tall is no
    /// cover and is not kept at all.
    static func cover(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let width = CGFloat(small.width), height = CGFloat(small.height)
        guard width > 0, height > 0 else { return nil }
        if height >= width * 1.2 {
            return UIImage(cgImage: small).jpegData(compressionQuality: 0.82)
        }
        // Wider than tall: a banner, whatever it was asked for as.
        guard height > width else { return nil }

        // The soft copy is Core Image's blur of the picture grown to fill the shape; the page is
        // put together in a Core Graphics context. (Neither of two shorter ways held: UIKit's
        // image renderer, used here off the main thread, left the soft copy blank, and a very
        // small copy drawn large again came out in squares.)
        let wide = longestSide * 2 / 3, tall = longestSide
        let whole = CGRect(x: 0, y: 0, width: wide, height: tall)
        let filling = max(CGFloat(wide) / width, CGFloat(tall) / height)
        let grown = CIImage(cgImage: small)
            .transformed(by: CGAffineTransform(scaleX: filling, y: filling))
            .transformed(by: CGAffineTransform(translationX: (CGFloat(wide) - width * filling) / 2,
                                               y: (CGFloat(tall) - height * filling) / 2))
        guard let soft = softener.createCGImage(grown.clampedToExtent().applyingGaussianBlur(sigma: 22).cropped(to: whole), from: whole),
              let colours = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: colours, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        page.interpolationQuality = .high
        page.draw(soft, in: whole)
        page.setFillColor(CGColor(gray: 0, alpha: 0.3))
        page.fill(whole)
        // And the picture itself, all of it, across the middle.
        let fitted = CGFloat(wide) / width
        page.draw(small, in: CGRect(x: 0, y: (CGFloat(tall) - height * fitted) / 2, width: CGFloat(wide), height: height * fitted))
        guard let made = page.makeImage() else { return nil }
        return UIImage(cgImage: made).jpegData(compressionQuality: 0.82)
    }
}
