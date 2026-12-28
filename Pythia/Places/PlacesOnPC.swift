//
//  PlacesOnPC.swift
//  Pythia
//
//  Places made on the PC, fetched over the pairing the headset already has. A PC with Pythia
//  Host offers the pictures its owner has put in one folder (`GET /places`, `GET /places/file`
//  on the paired HTTPS port); here they are listed and, at a press, copied into Pythia as any
//  other place. A PC that does not know of places (an older Pythia Host, another streaming
//  program) is said to be one.
//

import SwiftUI

/// A picture the PC offers.
struct PCPlace: Identifiable, Equatable {
    /// The file's name on the PC, which is what it is asked for by.
    let id: String
    let name: String
    let bytes: Int
    /// Seconds since 1970.
    let modified: Int
    let hasCard: Bool
    /// The file beside it that says how far away everything is, and what marks that file:
    /// on a PC that does not list a place's parts, where the depth is found by its name.
    var depthID: String?
    var depthStamp = ""
    /// That file's size, where it is found by its name.
    var depthBytes = 0
    /// The place's parts as the PC lists them (depth, motion, motion-map), each with what
    /// marks its file. Empty on a PC that does not list parts.
    var parts: [String: String] = [:]

    var hasDepth: Bool { depthID != nil || parts["depth"] != nil }
    var hasMotion: Bool { parts["motion"] != nil && parts["motion-map"] != nil }
    var hasScan: Bool { parts["scan"] != nil && parts["scan-picture"] != nil }

    /// Tells this file from a later one of the same name. Kept with the place made from it.
    var origin: String {
        "\(id)|\(bytes)|\(modified)\(depthStamp)"
            + parts.keys.sorted().filter { $0 != "card" }.map { "|\($0) \(parts[$0] ?? "")" }.joined()
    }

    /// A place made from an earlier state of this same file on the PC?
    func isLaterVersion(of place: Place) -> Bool {
        guard let was = place.origin else { return false }
        return was != origin && was.hasPrefix(id + "|")
    }

    /// How many bytes a part's file is, as the PC listed it.
    func bytes(ofPart part: String) -> Int {
        parts[part].flatMap { Int($0.prefix { $0 != " " }) } ?? 0
    }

    /// Everything a download of this place brings: the picture and its parts, less the card.
    var bytesInAll: Int {
        bytes + depthBytes + parts.keys.filter { $0 != "card" }.reduce(0) { $0 + bytes(ofPart: $1) }
    }

    var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytesInAll), countStyle: .file) }

    /// "Walkable · moving": what kind of place it is, in a word or two.
    var kind: String { Place.kind(scan: hasScan, depth: hasDepth, motion: hasMotion) }
}

/// Says "stop" to a fetch that is under way on another thread.
private final class StopSign: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool {
        lock.lock()
        defer { lock.unlock() }
        return raised
    }

    func raise() {
        lock.lock()
        raised = true
        lock.unlock()
    }
}

@MainActor
@Observable
final class PlacesOnPC {
    /// One for the whole app: a fetch goes on when the panel that started it has closed, and
    /// the library's panel and the one under a game show the same thing.
    static let shared = PlacesOnPC()

    enum Answer: Equatable {
        case asking
        /// No answer at all: the PC is off, asleep or out of reach.
        case unreachable
        /// It answered, and knows nothing of places.
        case notOffered
        /// `folder` is where on the PC its owner puts pictures.
        case offered(folder: String, places: [PCPlace])
    }

    private(set) var answer: Answer = .asking
    /// The PC is being asked now. (The last answer stays up meanwhile.)
    private(set) var isAsking = false
    /// The places being fetched now, by id, each with how much of it is here: 0 to 1.
    private(set) var progress: [String: Double] = [:]
    private(set) var cards: [String: UIImage] = [:]
    /// The PC the answer and the cards are from.
    @ObservationIgnored private var answeredBy: String?
    @ObservationIgnored private var stops: [String: StopSign] = [:]
    /// Why the last fetch came to nothing, in words.
    var problem: String?

    /// The PC's places, where it has been heard from.
    var places: [PCPlace] {
        if case .offered(_, let places) = answer { return places }
        return []
    }

    func refresh(from host: TemporaryHost) async {
        // Another PC than last time: what the last one said is not this one's answer.
        if answeredBy != host.uuid {
            answeredBy = host.uuid
            answer = .asking
            cards = [:]
        }
        isAsking = true
        defer { isAsking = false }
        #if DEBUG
        // `-pythia.debug.placeAnswer unreachable|notOffered|empty`: as if the PC had said so.
        switch UserDefaults.standard.string(forKey: "pythia.debug.placeAnswer") {
        case "unreachable": answer = .unreachable; return
        case "notOffered": answer = .notOffered; return
        case "empty": answer = .offered(folder: "C:\\Users\\Public\\Pictures\\Pythia Places", places: []); return
        default: break
        }
        #endif
        guard host.pairState == .paired, let http = HttpManager(host: host) else {
            answer = .unreachable
            return
        }
        let response = AppAssetResponse()
        // (Built where it is sent from, away from the main thread: building a request asks the PC
        // which port it takes secure requests on when that is not yet known, and waits for the answer.)
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newPlacesRequest())) }.value
        guard let data = response.data, !data.isEmpty else {
            answer = .unreachable
            return
        }
        // Anything that is not the list (the "not found" page of a PC without places) means none.
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["places"] as? [[String: Any]] else {
            answer = .notOffered
            return
        }
        let files: [PCPlace] = list.compactMap { entry in
            guard let id = entry["id"] as? String, !id.isEmpty else { return nil }
            var place = PCPlace(id: id,
                                name: (entry["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
                                bytes: (entry["bytes"] as? NSNumber)?.intValue ?? 0,
                                modified: (entry["modified"] as? NSNumber)?.intValue ?? 0,
                                hasCard: (entry["card"] as? NSNumber)?.boolValue ?? false)
            for (part, facts) in entry["parts"] as? [String: [String: Any]] ?? [:] {
                place.parts[part] = "\((facts["bytes"] as? NSNumber)?.intValue ?? 0) \((facts["modified"] as? NSNumber)?.intValue ?? 0)"
            }
            return place
        }
        // "Crypt room.depth.png" is not a place of its own: it is the distances of "Crypt room".
        // (The PC lists every picture in its folder; which pictures belong together is read
        // from their names here.)
        let depths = Dictionary(files.filter { $0.name.hasSuffix(Self.depthEnding) }
                                     .map { (String($0.name.dropLast(Self.depthEnding.count)), $0) },
                                uniquingKeysWith: { first, _ in first })
        let places: [PCPlace] = files.filter { !$0.name.hasSuffix(Self.depthEnding) }.map { file in
            var place = file
            // Only where the PC does not say so itself.
            if place.parts["depth"] == nil, let depth = depths[file.name] {
                place.depthID = depth.id
                place.depthStamp = "|depth \(depth.bytes) \(depth.modified)"
                place.depthBytes = depth.bytes
            }
            return place
        }
        answer = .offered(folder: root["folder"] as? String ?? "", places: places)
        debugProgress(among: places)

        for place in places where place.hasCard && cards[place.id] == nil {
            if let data = await file(of: place, part: "card", from: host), let image = UIImage(data: data) {
                cards[place.id] = image
            }
        }
    }

    /// How a picture of distances is named beside its place on the PC: "<name>.depth.png".
    private static let depthEnding = ".depth"

    /// Fetches the picture (and its distances, if the PC has them) and makes a place of it,
    /// in the place of an earlier fetch of the same file if there is one. What goes wrong is
    /// left in `problem`.
    func download(_ place: PCPlace, from host: TemporaryHost) async {
        guard progress[place.id] == nil else { return }
        let stop = StopSign()
        stops[place.id] = stop
        progress[place.id] = 0
        defer {
            progress[place.id] = nil
            stops[place.id] = nil
        }

        // The ring is the share of the place's bytes that are here. The last little of it is
        // kept for making the place out of them, which takes a moment of its own.
        let all = Double(max(place.bytesInAll, 1))
        var before = 0
        func file(_ id: String, part: String, from host: TemporaryHost) async -> Data? {
            let whole = before
            let found = await self.file(id, part: part, from: host, stop: stop) { [weak self] bytes in
                self?.fetched(Double(whole + bytes) / all, of: place.id)
            }
            before += found?.count ?? 0
            fetched(Double(before) / all, of: place.id)
            return found
        }

        guard let data = await file(place.id, part: "picture", from: host), !data.isEmpty else {
            if !stop.isRaised {
                problem = "\(host.name) did not send \(place.name). Check that the PC is on and try again."
            }
            return
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "place-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ending = (place.id as NSString).pathExtension
        let picture = folder.appending(path: "picture.\(ending.isEmpty ? "jpg" : ending)")
        var depth: URL?
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: picture)
            // Without its distances the place is still a place: flat, as before.
            var found: Data?
            if place.parts["depth"] != nil {
                found = await file(place.id, part: "depth", from: host)
            } else if let depthID = place.depthID {
                found = await file(depthID, part: "picture", from: host)
            }
            if let found, !found.isEmpty {
                let file = folder.appending(path: "depth.png")
                try found.write(to: file)
                depth = file
            }
            // And without its film it is still: both of the film's files, or neither.
            var motion: (map: URL, film: URL)?
            if place.hasMotion, let film = await file(place.id, part: "motion", from: host), !film.isEmpty,
               let map = await file(place.id, part: "motion-map", from: host), !map.isEmpty {
                let files = (map: folder.appending(path: "motion.json"), film: folder.appending(path: "motion.mp4"))
                try film.write(to: files.film)
                try map.write(to: files.map)
                motion = files
            }
            // And without its solid model it is a shell: the model and its picture, or neither.
            var scan: (model: URL, pictures: [URL])?
            if place.hasScan, let model = await file(place.id, part: "scan", from: host), !model.isEmpty {
                let modelFile = folder.appending(path: "scan.bin")
                try model.write(to: modelFile)
                // Its pictures: "scan-picture", then "scan-picture-2" and so on, as many as the PC has.
                var pictures: [URL] = []
                for number in 0..<PlaceStore.mostScanPictures {
                    let part = number == 0 ? "scan-picture" : "scan-picture-\(number + 1)"
                    guard place.parts[part] != nil else { break }
                    guard let skin = await file(place.id, part: part, from: host), !skin.isEmpty else {
                        pictures = []
                        break
                    }
                    let pictureFile = folder.appending(path: PlaceStore.scanPicture(number))
                    try skin.write(to: pictureFile)
                    pictures.append(pictureFile)
                    // Where the picture is see-through in places, the PC has a mask for it too.
                    let maskPart = number == 0 ? "scan-mask" : "scan-mask-\(number + 1)"
                    if place.parts[maskPart] != nil {
                        guard let mask = await file(place.id, part: maskPart, from: host), !mask.isEmpty else {
                            pictures = []
                            break
                        }
                        try mask.write(to: PlaceStore.scanMask(beside: pictureFile))
                    }
                }
                if !pictures.isEmpty { scan = (modelFile, pictures) }
            }
            // Stopped part way: nothing is made of what did arrive.
            guard !stop.isRaised else { return }
            let store = PlaceStore.shared
            try await store.add(pictureAt: picture, named: place.name, origin: place.origin, depthAt: depth,
                                motion: motion, scan: scan, replacing: store.places.first { place.isLaterVersion(of: $0) })
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Gives up the fetch of a place. What has arrived of it is thrown away.
    func stop(_ place: PCPlace) {
        stops[place.id]?.raise()
    }

    /// The ring only ever fills, and keeps its last sliver until the place is made.
    private func fetched(_ share: Double, of id: String) {
        guard let now = progress[id] else { return }
        progress[id] = max(now, min(share, 1) * 0.97)
    }

    private func file(of place: PCPlace, part: String, from host: TemporaryHost) async -> Data? {
        await file(place.id, part: part, from: host)
    }

    /// `arrived` is told, on the main thread, how many of the file's bytes are here so far.
    private func file(_ id: String, part: String, from host: TemporaryHost, stop: StopSign? = nil,
                      arrived: (@MainActor @Sendable (Int) -> Void)? = nil) async -> Data? {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return nil }
        return await Task.detached { () -> Data? in
            let response = AppAssetResponse()
            let request = HttpRequest(for: response, with: http.newPlaceFileRequest(id, part: part))
            guard stop != nil || arrived != nil else {
                http.executeRequestSynchronously(request)
                return response.data
            }
            http.executeRequestSynchronously(request) { bytes in
                if stop?.isRaised == true { return false }
                if let arrived { Task { @MainActor in arrived(Int(bytes)) } }
                return true
            }
            return stop?.isRaised == true ? nil : response.data
        }.value
    }

    /// `-pythia.debug.placeProgress "Crypt room=0.4"` shows that place's ring at four tenths,
    /// for pictures from the simulator: no fetch is that slow there.
    private func debugProgress(among places: [PCPlace]) {
        #if DEBUG
        guard let words = UserDefaults.standard.string(forKey: "pythia.debug.placeProgress") else { return }
        let parts = words.split(separator: "=")
        guard parts.count == 2, let share = Double(parts[1]),
              let place = places.first(where: { $0.name == String(parts[0]) }) else { return }
        progress[place.id] = share
        #endif
    }
}
