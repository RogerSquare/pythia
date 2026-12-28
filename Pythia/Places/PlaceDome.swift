//
//  PlaceDome.swift
//  Pythia
//
//  Draws a place all round the wearer, seen from inside, with the picture on it unlit (the
//  picture's own light is the light). A place that knows how far away its parts are
//  (PlaceDepth) is drawn at its true shape, round where the wearer's head is. One that does
//  not is drawn on a sphere far enough away that nothing on it shifts as the head moves.
//
//  A place is built whole before any of it is shown (`prepare`), black and out of sight: a
//  small version of the whole picture, the solid model where there is one, the full picture
//  cut into tiles, and what moves. Then all of it comes up from black at once (`reveal`).
//

import Metal
import RealityKit
import SwiftUI

@MainActor
final class PlaceDome {
    /// Everything of the place hangs from this.
    let root = Entity()

    /// Far, so that leaning or stepping about moves nothing, and both eyes see the same. With
    /// depth it is the furthest anything is put: past it nothing is seen to shift anyway.
    private static let radius: Float = 80
    /// Where the centre goes when the head cannot be found: about eye height. For a place
    /// without depth a hand's breadth either way is a few hundredths of a degree at the horizon.
    #if targetEnvironment(simulator)
    /// The simulator draws from about this height (found by trying a place with depth at
    /// several, 2026-12-25) and cannot say so.
    private static let eyeHeight: Float = 1.5
    #else
    private static let eyeHeight: Float = 1.3
    #endif
    /// Tiles being cut and made into textures at once. Each holds a few tens of megabytes
    /// while it is worked on.
    private static let atOnce = 3

    private struct Piece {
        let entity: ModelEntity
        let texture: MaterialParameters.Texture
    }

    private var pieces: [Piece] = []
    private var small: Piece?
    /// The brightness drawn now, and the task taking it somewhere else.
    private var brightness: Float = 0
    private var fade: Task<Void, Never>?
    private let head = HeadFinder()
    /// What moves in the place, where it has a film of that.
    private let motion = PlaceMotion()
    /// The place as a solid model, where it has one.
    private let scan = PlaceScan()
    /// With a solid model up: how high its centre is above its floor. The model is walked in,
    /// so its floor goes on the room's floor.
    private var centreAboveFloor: Float?
    /// Moves the whole place, for seeing it from somewhere other than its centre in the
    /// simulator, where nothing can lean (see PlaceDebug).
    var shift: SIMD3<Float> = .zero

    init() {
        root.name = "place"
        root.position = [0, Self.eyeHeight, 0]
        root.addChild(motion.root)
        root.addChild(scan.root)
    }

    /// Puts the place's centre where the wearer's head is now. A place with depth is right
    /// from the point it was taken at: there, near things are their true size and distance.
    /// A place with a solid model is right from anywhere: it is put round where the wearer
    /// stands, with its floor on the floor.
    @discardableResult
    func centreOnHead() async -> Bool {
        let found = await head.position()
        var centre = found ?? [0, Self.eyeHeight, 0]
        if let centreAboveFloor { centre.y = centreAboveFloor }
        root.position = centre + shift
        return found != nil
    }

    /// The space has closed.
    func close() {
        clear()
        head.stop()
    }

    func clear() {
        fade?.cancel()
        motion.stop()
        scan.clear()
        centreAboveFloor = nil
        for piece in pieces { piece.entity.removeFromParent() }
        pieces = []
        small?.entity.removeFromParent()
        small = nil
        brightness = 0
    }

    /// Which way in the picture is ahead: `turn` degrees to the right of its middle. `tilt`
    /// tips the whole place towards the wearer, bringing its top down in front of them for a
    /// positive angle (for looking at its top and bottom in the simulator, where nothing can
    /// look up).
    func face(turn: Double, tilt: Double = 0) {
        let aboutUp = simd_quatf(angle: Float(turn * .pi / 180), axis: [0, 1, 0])
        let aboutRight = simd_quatf(angle: Float(-tilt * .pi / 180), axis: [1, 0, 0])
        root.orientation = aboutRight * aboutUp
    }

    /// Takes the place to a brightness (1 as the picture is, 0 black) over some seconds.
    func setBrightness(_ wanted: Float, over seconds: Double = 0.4) {
        fade?.cancel()
        let from = brightness
        guard seconds > 0, abs(wanted - from) > 0.001 else {
            apply(wanted)
            return
        }
        fade = Task {
            // By the clock, not by a count of steps: a whole place comes up from black at once,
            // and a busy moment then costs the fade a step, not its end.
            let clock = ContinuousClock()
            let started = clock.now
            while true {
                guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
                let share = min(1, Float((clock.now - started) / .seconds(seconds)))
                apply(from + (wanted - from) * share, settled: share >= 1)
                if share >= 1 { return }
            }
        }
    }

    /// `settled` false for a step on the way to a brightness: what is costly to change (the
    /// sparks in the air start over) waits for the last step.
    private func apply(_ value: Float, settled: Bool = true) {
        brightness = value
        motion.setBrightness(value, sparksToo: settled)
        scan.setBrightness(value)
        for piece in pieces { piece.entity.model?.materials = [material(piece.texture)] }
        if let small { small.entity.model?.materials = [material(small.texture)] }
    }

    /// The picture as it is, times the brightness. Not lit, and not put through the tone curve
    /// the system applies to lit things: a picture already has its own.
    private func material(_ texture: MaterialParameters.Texture) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: UIColor(white: CGFloat(brightness), alpha: 1), texture: texture)
        return material
    }

    private static func sampler(deepest: Float?, around: Bool) -> MaterialParameters.Texture.Sampler {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        // The small picture is one piece all the way round, so its left edge meets its right.
        descriptor.sAddressMode = around ? .repeat : .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        if let deepest { descriptor.lodMaxClamp = deepest }
        return .init(descriptor)
    }

    /// What a showing came to, for the test log.
    struct Report {
        var lines: [String] = []
        var text: String { lines.joined(separator: "\n") }
    }

    /// Shows what `prepare` built, all of it at once: put round where the wearer's head is
    /// now, and brought up from black. For when the space is up. Returns a line for the test log.
    func reveal(brightness wanted: Float) async -> String {
        let headFound = await centreOnHead()
        setBrightness(wanted, over: 0.8)
        return String(format: "centre at %.2f, %.2f, %.2f (%@)", root.position.x, root.position.y, root.position.z,
                      headFound ? "the head" : "the head was not found")
    }

    /// Builds `place`, whole and black: nothing of it shows until `reveal`. The space need
    /// not be up, and for the wearer's sake is not: they are in their room meanwhile.
    /// `progress` is told how much is done, 0 to 1. Returns when every part is built, or
    /// early if the task is cancelled (another place was chosen).
    func prepare(_ place: Place, from store: PlaceStore, tilt: Double = 0, progress: (Double) -> Void = { _ in }) async -> Report {
        clear()
        face(turn: place.turn, tilt: tilt)
        // Where the head is cannot be asked before the space is up: about eye height until then.
        root.position = SIMD3<Float>(0, Self.eyeHeight, 0) + shift
        var report = Report()
        let clock = ContinuousClock()
        let started = clock.now
        let memoryBefore = Memory.footprintMB
        func seconds() -> String { String(format: "%.1f s", (clock.now - started) / .seconds(1)) }
        // How the work divides: the small picture, the model where there is one, the tiles,
        // and what moves.
        let hasScan = store.scanURLs(for: place) != nil
        let hasMotion = store.motionURLs(for: place) != nil
        let tilesFrom = hasScan ? 0.5 : 0.08
        let tilesTo = hasMotion ? 0.94 : 1.0

        let reach = Float(place.reach * .pi / 180)
        report.lines.append("\(place.width)x\(place.height), reach \(Int(place.reach)) degrees")

        // The small picture, a little further out so the tiles are drawn in front of it.
        if let texture = try? await TextureResource(contentsOf: store.previewURL(for: place),
                                                    options: .init(semantic: .color)),
           !Task.isCancelled,
           let mesh = try? PlaceMesh.patch(left: -.pi, right: .pi, top: reach, bottom: -reach,
                                           corners: .whole, radius: Self.radius * 1.02) {
            let parameter = MaterialParameters.Texture(texture, sampler: Self.sampler(deepest: nil, around: true))
            let entity = ModelEntity(mesh: mesh, materials: [material(parameter)])
            root.addChild(entity)
            small = Piece(entity: entity, texture: parameter)
            report.lines.append("small picture ready after \(seconds())")
        }
        guard !Task.isCancelled else { return report }
        progress(0.05)

        // The solid model, where the place has one. It is what is near, and the picture's own
        // tiles then draw only what is beyond it.
        var beyond: Float = 0
        if let files = store.scanURLs(for: place) {
            let shown = await scan.show(model: files.model, pictures: files.pictures, brightness: brightness)
            report.lines.append(shown.line)
            guard !Task.isCancelled else { return report }
            if shown.up {
                // Walked in, so its floor goes on the room's floor (when it is shown).
                centreAboveFloor = scan.centreAboveFloor
                // A little short of the model's edge, so the two overlap and no gap shows.
                beyond = max(0, (scan.reach ?? 0) - 0.3)
            }
            progress(tilesFrom)
        }

        // The sharp picture, tile by tile: in a function of its own, so that the picture as read
        // (hundreds of megabytes) is let go before the memory is measured.
        let raised = await raiseTiles(of: place, from: store, reach: reach, beyond: beyond, seconds: seconds) { done, total in
            progress(tilesFrom + (tilesTo - tilesFrom) * Double(done) / Double(max(total, 1)))
        }
        report.lines += raised.lines
        guard raised.read else { return report }
        guard !Task.isCancelled else { return report }
        let total = raised.total, failed = raised.failed
        var format = ""

        // What moves, over the picture.
        if let files = store.motionURLs(for: place) {
            let head = head
            report.lines.append(await motion.start(map: files.map, film: files.film, depth: raised.depth,
                                                   radius: Self.radius, brightness: brightness, head: { head.now() }))
            guard !Task.isCancelled else { return report }
        }

        if let texture = pieces.first?.texture.resource {
            format = "format \(texture.pixelFormat.rawValue), \(texture.width)x\(texture.height), \(texture.mipmapLevelCount) levels"
        }
        // With every tile up the small picture is hidden behind them: let it go. Not with a
        // solid model up: there the tiles draw only what is far, and where the model has a
        // hole the small picture is better than black.
        if failed == 0, centreAboveFloor == nil {
            small?.entity.removeFromParent()
            small = nil
        }
        report.lines.append("\(total - failed) of \(total) tiles ready after \(seconds()) (\(format))")
        report.lines.append("memory \(Memory.footprintMB) MB, was \(memoryBefore) MB before")
        progress(1)
        return report
    }

    private struct Raised {
        var lines: [String] = []
        /// The full picture was read, so there were tiles to put up.
        var read = false
        /// How far away everything is, where the place knows.
        var depth: PlaceDepth?
        var total = 0
        var failed = 0
    }

    /// Reads the full picture (and its depth, if it has one), cuts it into tiles and builds
    /// each. `tileDone` is told how many of how many are built.
    private func raiseTiles(of place: Place, from store: PlaceStore, reach: Float, beyond: Float,
                            seconds: () -> String, tileDone: (Int, Int) -> Void = { _, _ in }) async -> Raised {
        var raised = Raised()
        // The full picture, read off the main thread.
        let url = store.pictureURL(for: place)
        let picture: PlacePicture
        do {
            picture = try await Task.detached(priority: .userInitiated) { try PlacePicture(contentsOf: url) }.value
        } catch {
            raised.lines.append("the full picture could not be read: \(error.localizedDescription)")
            return raised
        }
        guard !Task.isCancelled else { return raised }
        raised.lines.append("full picture read after \(seconds()): \(picture.width)x\(picture.height)")

        // How far away everything is, where the place knows.
        let depthURL = store.depthURL(for: place)
        let depth = await Task.detached(priority: .userInitiated) { depthURL.flatMap { PlaceDepth(contentsOf: $0) } }.value
        guard !Task.isCancelled else { return raised }
        raised.depth = depth
        if let depth {
            raised.lines.append(String(format: "depth %dx%d read after %@: taken %.2f m above its ground",
                                       depth.width, depth.height, seconds(), depth.heightAboveGround))
        } else if depthURL != nil {
            raised.lines.append("the depth picture could not be read: drawn without")
        }

        // Ahead first, then outwards.
        let width = Float(picture.width), height = Float(picture.height)
        let ahead = Float(place.turn / 360 + 0.5)
        func farFromAhead(_ tile: PlacePicture.Tile) -> Float {
            var across = abs((Float(tile.x0 + tile.x1) / 2) / width - ahead)
            across = min(across, 1 - across) * 2                      // 0 ahead ... 1 behind
            let down = abs((Float(tile.y0 + tile.y1) / 2) / height - 0.5) * 2 * reach / (.pi / 2)
            return across * 2 + down
        }
        var waiting = PlacePicture.grid(width: picture.width, height: picture.height)
            .sorted { farFromAhead($0) < farFromAhead($1) }
        if beyond > 0, let depth {
            // With a solid model up, a tile that shows nothing beyond it is not needed at all.
            let all = waiting.count
            waiting = waiting.filter { tile in
                depth.reachesBeyond(beyond, left: (Float(tile.x0) / width - 0.5) * 2 * .pi, right: (Float(tile.x1) / width - 0.5) * 2 * .pi,
                                    top: (1 - 2 * Float(tile.y0) / height) * reach, bottom: (1 - 2 * Float(tile.y1) / height) * reach)
            }
            raised.lines.append(String(format: "%d of %d tiles show something beyond the model (%.1f m)", waiting.count, all, beyond))
        }
        waiting.reverse()       // taken from the end
        raised.read = true
        raised.total = waiting.count
        // A strip's top and bottom three degrees go to black.
        let fadeRows = place.coversEverything ? 0 : Int(3 / (place.reach * 2) * Double(picture.height))
        var failed = 0

        func start(_ tile: PlacePicture.Tile, in group: inout TaskGroup<Bool>) {
            group.addTask { [weak self] in
                // Cut here, off the main thread; the texture is made by RealityKit on its own.
                guard !Task.isCancelled, let image = picture.image(for: tile, fadeRows: fadeRows),
                      let texture = try? await TextureResource(image: image, options: Self.tileOptions) else { return false }
                return await self?.put(texture, for: tile, width: picture.width, height: picture.height,
                                       reach: reach, depth: depth, beyond: beyond) ?? false
            }
        }
        await withTaskGroup(of: Bool.self) { group in
            var running = 0
            while running < Self.atOnce, let tile = waiting.popLast() {
                start(tile, in: &group)
                running += 1
            }
            var done = 0
            while running > 0, let ok = await group.next() {
                running -= 1
                done += 1
                tileDone(done, raised.total)
                if !ok { failed += 1 }
                if Task.isCancelled {
                    group.cancelAll()
                } else if let tile = waiting.popLast() {
                    start(tile, in: &group)
                    running += 1
                }
            }
        }
        guard !Task.isCancelled else { return raised }
        raised.failed = failed
        return raised
    }

    /// Tiles are held as they are, four bytes a pixel, with their reduced versions for the
    /// edge of sight, where the headset draws coarsely. RealityKit will not make compressed
    /// textures on the headset (its ASTC option is for the Mac), so a 14,400-wide place is
    /// about 570 MB of textures. Tiles compressed on the PC are the way to bring that down.
    private nonisolated static let tileOptions = TextureResource.CreateOptions(
        semantic: .color, compression: .none, mipmapsMode: .allocateAndGenerateAll)

    private func put(_ texture: TextureResource, for tile: PlacePicture.Tile, width: Int, height: Int,
                     reach: Float, depth: PlaceDepth?, beyond: Float) -> Bool {
        guard !Task.isCancelled else { return false }
        let width = Float(width), height = Float(height)
        let gutter = Float(PlacePicture.gutter)
        let across = Float(tile.x1 - tile.x0) + 2 * gutter
        let down = Float(tile.y1 - tile.y0) + 2 * gutter
        // The tile's own pixels sit inside its gutter.
        let corners = PlaceMesh.Corners(left: gutter / across, right: 1 - gutter / across,
                                        top: 1 - gutter / down, bottom: gutter / down)
        let made: MeshResource?
        do {
            made = try PlaceMesh.patch(left: (Float(tile.x0) / width - 0.5) * 2 * .pi,
                                       right: (Float(tile.x1) / width - 0.5) * 2 * .pi,
                                       top: (1 - 2 * Float(tile.y0) / height) * reach,
                                       bottom: (1 - 2 * Float(tile.y1) / height) * reach,
                                       corners: corners, radius: Self.radius, depth: depth, beyond: beyond)
        } catch {
            return false
        }
        // Nothing of this tile lies beyond the solid model: nothing to draw, and nothing wrong.
        guard let mesh = made else { return true }
        let parameter = MaterialParameters.Texture(texture, sampler: Self.sampler(deepest: PlacePicture.deepestLevel, around: false))
        let entity = ModelEntity(mesh: mesh, materials: [material(parameter)])
        entity.name = "tile \(tile.column),\(tile.row)"
        root.addChild(entity)
        pieces.append(Piece(entity: entity, texture: parameter))
        return true
    }
}

/// How much memory the app holds, as the system counts it against the app's limit.
enum Memory {
    static var footprintMB: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
