//
//  Place.swift
//  Pythia
//
//  A place is a picture of everything round one point (a 360-degree picture), which the
//  headset draws all round the wearer while a game plays in its window. Places are the
//  wearer's own: the app comes with none. Each lives in a folder of its own with the
//  picture as it was added, a small version of it that can be shown at once, and a card
//  picture for lists.
//
//  How the picture is drawn is in PlaceDome.swift; the plan this is a stage of is
//  docs/ENVIRONMENTS.md.
//

import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct Place: Codable, Identifiable, Equatable {
    /// The format of a place's folder. A later one may add depth, motion and sound.
    var format = 1
    /// Also the name of the place's folder.
    var id: String
    var name: String
    /// The picture's file in the folder, as it was added.
    var picture: String
    var width: Int
    var height: Int
    /// How far up and down from eye level the picture reaches, in degrees. 90 is everything.
    var reach: Double
    /// Which way in the picture is ahead of the wearer, in degrees to the right of its middle.
    var turn: Double
    var added: Date
    /// For a place fetched from a PC: which of the PC's files it was (PCPlace.origin).
    var origin: String?
    /// The file in the folder that says how far away everything is (PlaceDepth), if there is one.
    var depth: String?
    /// The file in the folder that says where each part of the place's film of moving things
    /// belongs (PlaceMotion), if there is one. The film itself is beside it.
    var motion: String?
    /// The file in the folder that holds the place as a solid model (PlaceScan), if there is
    /// one. The model's picture is beside it.
    var scan: String?

    var coversEverything: Bool { reach >= 89.5 }

    /// The picture's sharpness along the horizon. The headset shows about 40 at its centre.
    var pixelsPerDegree: Double { Double(width) / 360 }

    /// "14400 × 7200 · 40 pixels per degree · all round"
    var summary: String {
        let cover = coversEverything ? "all round" : "\(Int((reach * 2).rounded()))° top to bottom"
        return "\(String(width)) × \(String(height)) · \(Int(pixelsPerDegree.rounded())) pixels per degree · \(cover)"
            + (scan != nil ? " · walkable" : depth != nil ? " · with depth" : "") + (motion == nil ? "" : " · moving")
    }

    /// "Walkable · moving": what kind of place it is, in a word or two.
    var kind: String { Self.kind(scan: scan != nil, depth: depth != nil, motion: motion != nil) }

    static func kind(scan: Bool, depth: Bool, motion: Bool) -> String {
        (scan ? "Walkable" : depth ? "With depth" : "Picture") + (motion ? " · moving" : "")
    }
}

enum PlaceError: LocalizedError {
    case unreadable
    case notWide(width: Int, height: Int)
    case tooSmall(width: Int)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "That file could not be read as a picture."
        case .notWide(let width, let height):
            return "That picture is \(String(width)) × \(String(height)). A place needs a 360-degree picture: twice as wide as it is tall, or wider."
        case .tooSmall(let width):
            return "That picture is only \(String(width)) wide, too small to surround you. A place needs at least \(String(PlaceStore.narrowest)) across; 14400 is as sharp as the headset shows."
        }
    }
}

@MainActor
@Observable
final class PlaceStore {
    static let shared = PlaceStore()

    /// The least a picture may be across to be taken.
    nonisolated static let narrowest = 2048

    /// Newest last.
    private(set) var places: [Place] = []

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let cards = NSCache<NSString, UIImage>()

    private init() {
        root = URL.applicationSupportDirectory.appending(path: "Places", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        places = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: Self.manifest)),
                  let place = try? decoder.decode(Place.self, from: data),
                  place.id == folder.lastPathComponent else { return nil }
            return place
        }
        .sorted { $0.added < $1.added }
    }

    private nonisolated static let manifest = "place.json"
    private nonisolated static let preview = "preview.jpg"
    private nonisolated static let card = "card.jpg"
    private nonisolated static let depth = "depth.png"
    private nonisolated static let film = "motion.mp4"
    private nonisolated static let motionMap = "motion.json"
    private nonisolated static let scanModel = "scan.bin"
    /// The model's pictures: the first, then "-2", "-3" for the others.
    nonisolated static func scanPicture(_ number: Int) -> String {
        number == 0 ? "scan-picture.jpg" : "scan-picture-\(number + 1).jpg"
    }
    /// At most this many pictures to a model.
    nonisolated static let mostScanPictures = 8
    /// Beside a picture that is see-through in places (a fence drawn on a flat panel), the
    /// picture of where: white where it is solid, black where it is looked through.
    nonisolated static func scanMask(_ number: Int) -> String {
        number == 0 ? "scan-mask.png" : "scan-mask-\(number + 1).png"
    }
    /// Where the mask of a model's picture is, if it has one: beside it, under the mask's name.
    nonisolated static func scanMask(beside picture: URL) -> URL {
        let name = picture.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "scan-picture", with: "scan-mask")
        return picture.deletingLastPathComponent().appending(path: name + ".png")
    }

    func place(id: String?) -> Place? {
        guard let id else { return nil }
        return places.first { $0.id == id }
    }

    func folder(for place: Place) -> URL { root.appending(path: place.id, directoryHint: .isDirectory) }
    func pictureURL(for place: Place) -> URL { folder(for: place).appending(path: place.picture) }
    /// The whole picture at 2048 across: on screen in a moment, while the sharp one is read.
    func previewURL(for place: Place) -> URL { folder(for: place).appending(path: Self.preview) }
    func depthURL(for place: Place) -> URL? { place.depth.map { folder(for: place).appending(path: $0) } }
    /// The solid model and its pictures, where the place has them.
    func scanURLs(for place: Place) -> (model: URL, pictures: [URL])? {
        place.scan.map { (folder(for: place).appending(path: $0), Self.scanPictures(in: folder(for: place))) }
    }
    /// A model's pictures in a folder, in order, as far as they are there.
    nonisolated static func scanPictures(in folder: URL) -> [URL] {
        var found: [URL] = []
        for number in 0..<mostScanPictures {
            let url = folder.appending(path: scanPicture(number))
            guard FileManager.default.fileExists(atPath: url.path) else { break }
            found.append(url)
        }
        return found
    }
    /// The film of what moves and its map, where the place has them.
    func motionURLs(for place: Place) -> (map: URL, film: URL)? {
        place.motion.map { (folder(for: place).appending(path: $0), folder(for: place).appending(path: Self.film)) }
    }

    /// What is ahead in the place, for a list.
    func card(for place: Place) -> UIImage? {
        if let held = cards.object(forKey: place.id as NSString) { return held }
        guard let image = UIImage(contentsOfFile: folder(for: place).appending(path: Self.card).path) else { return nil }
        cards.setObject(image, forKey: place.id as NSString)
        return image
    }

    // MARK: Adding

    /// Takes a copy of the picture at `url` and makes a place of it. Throws a `PlaceError` in
    /// words the wearer can be shown.
    /// `depthAt`: the picture of distances that goes with it, where there is one.
    /// `motion`: the film of what moves in it and that film's map, where there are those.
    /// `scan`: the place as a solid model and that model's pictures, where there are those.
    /// `replacing`: an earlier fetch of the same place, which this one takes the place of:
    /// its name, the way it is turned and its position in the list are kept.
    @discardableResult
    func add(pictureAt url: URL, named name: String? = nil, origin: String? = nil,
             depthAt depth: URL? = nil, motion: (map: URL, film: URL)? = nil,
             scan: (model: URL, pictures: [URL])? = nil, replacing old: Place? = nil) async throws -> Place {
        let wanted = name ?? url.deletingPathExtension().lastPathComponent
        let taken = Set(places.filter { $0.id != old?.id }.map(\.name))
        var title = wanted.isEmpty ? "Place" : wanted
        var number = 2
        while taken.contains(title) {
            title = "\(wanted) \(number)"
            number += 1
        }
        let root = root
        var place = try await Task.detached(priority: .userInitiated) {
            try Self.makePlace(from: url, named: title, in: root)
        }.value
        place.origin = origin
        if let depth, PlaceDepth(contentsOf: depth) != nil,
           (try? FileManager.default.copyItem(at: depth, to: folder(for: place).appending(path: Self.depth))) != nil {
            place.depth = Self.depth
        }
        if let motion,
           (try? FileManager.default.copyItem(at: motion.film, to: folder(for: place).appending(path: Self.film))) != nil,
           (try? FileManager.default.copyItem(at: motion.map, to: folder(for: place).appending(path: Self.motionMap))) != nil {
            place.motion = Self.motionMap
        }
        if let scan, !scan.pictures.isEmpty,
           (try? FileManager.default.copyItem(at: scan.model, to: folder(for: place).appending(path: Self.scanModel))) != nil {
            let copied = scan.pictures.prefix(Self.mostScanPictures).enumerated().allSatisfy { number, picture in
                // A picture's mask, where it has one, comes along under the same number.
                let mask = Self.scanMask(beside: picture)
                if FileManager.default.fileExists(atPath: mask.path) {
                    try? FileManager.default.copyItem(at: mask, to: folder(for: place).appending(path: Self.scanMask(number)))
                }
                return (try? FileManager.default.copyItem(at: picture, to: folder(for: place).appending(path: Self.scanPicture(number)))) != nil
            }
            if copied { place.scan = Self.scanModel }
        }
        if let old, let index = places.firstIndex(where: { $0.id == old.id }) {
            place.name = old.name
            place.turn = old.turn
            place.added = old.added         // the list is kept in the order places were added
            places[index] = place
            PlacePlayer.shared.replaced(old, with: place)
            cards.removeObject(forKey: old.id as NSString)
            try? FileManager.default.removeItem(at: folder(for: old))
        } else {
            places.append(place)
        }
        try? Self.save(place, in: folder(for: place))
        return place
    }

    /// The work of adding, off the main thread: copy, measure, and make the two small pictures.
    private nonisolated static func makePlace(from url: URL, named name: String, in root: URL) throws -> Place {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // Read through the file coordinator: for a picture in iCloud Drive that is not on the
        // headset yet, this is what fetches it, and it waits until it is here.
        var refused: NSError?
        var outcome: Result<Place, Error> = .failure(PlaceError.unreadable)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &refused) { readable in
            outcome = Result { try makePlace(reading: readable, named: name, in: root) }
        }
        if let refused { throw refused }
        return try outcome.get()
    }

    private nonisolated static func makePlace(reading url: URL, named name: String, in root: URL) throws -> Place {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else {
            throw PlaceError.unreadable
        }
        // Twice as wide as tall is the whole sphere; two parts in a hundred of slack for
        // pictures cut a few rows short. Anything wider is a strip round the horizon.
        let ratio = Double(width) / Double(height)
        guard ratio >= 1.96 else { throw PlaceError.notWide(width: width, height: height) }
        guard width >= narrowest else { throw PlaceError.tooSmall(width: width) }
        let reach = ratio <= 2.04 ? 90 : 180 / ratio

        let id = UUID().uuidString
        let folder = root.appending(path: id, directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
            let ending = type?.preferredFilenameExtension ?? (url.pathExtension.isEmpty ? "jpg" : url.pathExtension)
            let picture = "picture." + ending
            try files.copyItem(at: url, to: folder.appending(path: picture))

            // Both small pictures come from one reduced reading of the file, which for a JPEG
            // never holds the full picture in memory.
            guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
            ] as CFDictionary) else { throw PlaceError.unreadable }
            try write(small, to: folder.appending(path: preview), quality: 0.85)
            if let card = cardPicture(from: small) {
                try write(card, to: folder.appending(path: self.card), quality: 0.8)
            }

            let place = Place(id: id, name: name, picture: picture, width: width, height: height,
                              reach: reach, turn: 0, added: Date())
            try save(place, in: folder)
            return place
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    /// The middle third of the picture, which is what is ahead, at 16:9.
    private nonisolated static func cardPicture(from small: CGImage) -> CGImage? {
        let width = small.width / 3
        let height = min(small.height, width * 9 / 16)
        let crop = CGRect(x: (small.width - width) / 2, y: (small.height - height) / 2, width: width, height: height)
        return small.cropping(to: crop)
    }

    private nonisolated static func write(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw PlaceError.unreadable
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PlaceError.unreadable }
    }

    private nonisolated static func save(_ place: Place, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(place).write(to: folder.appending(path: manifest), options: .atomic)
    }

    // MARK: Changing

    func rename(_ place: Place, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        change(place) { $0.name = name }
    }

    /// `keep` false while a slider is being dragged: the place turns, the file waits.
    func turn(_ place: Place, to degrees: Double, keep: Bool = true) {
        change(place, keep: keep) { $0.turn = degrees }
    }

    private func change(_ place: Place, keep: Bool = true, _ edit: (inout Place) -> Void) {
        guard let index = places.firstIndex(where: { $0.id == place.id }) else { return }
        edit(&places[index])
        if keep { try? Self.save(places[index], in: folder(for: place)) }
    }

    func remove(_ place: Place) {
        places.removeAll { $0.id == place.id }
        cards.removeObject(forKey: place.id as NSString)
        try? FileManager.default.removeItem(at: folder(for: place))
    }
}
