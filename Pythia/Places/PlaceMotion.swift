//
//  PlaceMotion.swift
//  Pythia
//
//  What moves in a place: flames, embers, glowing insects. The capture tools on the PC record
//  each patch of movement with the game's world running and take the still part out of it,
//  leaving a looping film of only what glows, black everywhere else
//  (tools/environments/pythia_env/motion.py). Here that film is played and its light added to
//  the place's picture, each part of it on a small mesh where it was seen. Black adds nothing,
//  so no edge of a patch can show; the picture underneath holds the still part.
//
//  All patches are in one film, side by side, so there is one film to decode and every patch
//  keeps time with the others.
//
//  Sparks drifting through the air are not in the film. A film lies on the surface behind
//  what it shows, and a spark two metres away that lies on a wall thirty metres off moves
//  with the wall when the wearer moves. The map can list them instead ("particles"): how
//  many, how big, what colour, in what box of air, and they are made here as real sparks
//  with their own places in the air.
//

import AVFoundation
import CoreVideo
import Metal
import RealityKit
import UIKit

/// Where each part of the film belongs, as `motion_layers.py` writes it.
struct PlaceMotionMap: Decodable {
    struct Patch: Decodable {
        /// In the film: x, y, width, height in pixels, from its top left.
        let film: [Int]
        /// The camera that saw it, in the place's axes: x to the right of the place's heading,
        /// y up, z ahead.
        let right: [Float]
        let up: [Float]
        let forward: [Float]
        /// The part's edges on that camera's picture plane, one unit in front of it.
        let leftEdge: Float
        let rightEdge: Float
        let topEdge: Float
        let bottomEdge: Float
        /// How far from the place's centre the thing that glows is, along the line of sight
        /// through the part's middle (metres). Nil in a map from before parts had one.
        let distance: Float?
        /// A flame: it stands upright and turns about its own upright line to whoever looks,
        /// never tipping towards them. Nil in a map from before flames said so.
        let upright: Bool?

        enum CodingKeys: String, CodingKey {
            case film, right, up, forward, distance, upright
            case leftEdge = "left_edge", rightEdge = "right_edge", topEdge = "top_edge", bottomEdge = "bottom_edge"
        }
    }

    /// Small glowing things adrift in the air (embers), made in the headset and not filmed.
    struct Particles: Decodable {
        /// What they are, for the test log.
        let kind: String
        /// The box of air they drift in: its middle, in metres from the place's centre
        /// (right, up, ahead), and its size (across, up, deep).
        let centre: [Float]
        let box: [Float]
        /// How many are born a second, and how many seconds one lasts.
        let rate: Float
        let life: Float
        /// How big one is (metres) and its colour at its brightest (red, green, blue, 0 to 255).
        let size: Float
        let colour: [Float]
        /// How fast they rise (metres a second), and how much they wander (0: straight up).
        let rise: Float
        let wander: Float
    }

    let format: Int
    let width: Int
    let height: Int
    let rate: Double
    let seconds: Double
    let patches: [Patch]
    let particles: [Particles]?
}

/// Copies the film's newest frame into the texture the patches are drawn with. Used from a
/// thread of its own (see `PlaceMotion.start`): what it holds may be used from any thread.
private final class FilmCopier: @unchecked Sendable {
    private let output: AVPlayerItemVideoOutput
    private let queue: TextureResource.DrawableQueue
    private let cache: CVMetalTextureCache
    private let commands: MTLCommandQueue

    init(output: AVPlayerItemVideoOutput, queue: TextureResource.DrawableQueue, cache: CVMetalTextureCache, commands: MTLCommandQueue) {
        self.output = output
        self.queue = queue
        self.cache = cache
        self.commands = commands
    }

    /// True if the film had a newer frame and it is in the texture now.
    func copyNewFrame() -> Bool {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return false }
        let width = CVPixelBufferGetWidth(frame), height = CVPixelBufferGetHeight(frame)
        guard width == queue.width, height == queue.height else { return false }
        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, frame, nil, .bgra8Unorm_srgb, width, height, 0, &wrapped)
        guard let wrapped, let source = CVMetalTextureGetTexture(wrapped),
              let drawable = try? queue.nextDrawable(),
              let buffer = commands.makeCommandBuffer(), let copy = buffer.makeBlitCommandEncoder() else { return false }
        copy.copy(from: source, to: drawable.texture)
        copy.endEncoding()
        buffer.commit()
        // The whole frame is there before it is shown. This is the wait that must not be the main thread's.
        buffer.waitUntilCompleted()
        drawable.present()
        return true
    }
}

@MainActor
final class PlaceMotion {
    /// The patches hang from this, which hangs from the place.
    let root = Entity()

    private var player: AVPlayer?
    private var output: AVPlayerItemVideoOutput?
    private var ended: NSObjectProtocol?
    private var pump: Task<Void, Never>?
    /// Copies the film's frames into the texture, away from the main thread.
    private var copier: Task<Void, Never>?

    private let device = MTLCreateSystemDefaultDevice()
    private var commands: MTLCommandQueue?
    private var cache: CVMetalTextureCache?
    private var queue: TextureResource.DrawableQueue?
    private var texture: TextureResource?
    private var program: UnlitMaterial.Program?
    private var patches: [ModelEntity] = []
    /// The flames that stand upright, turned each moment to the wearer.
    private var uprights: [ModelEntity] = []
    /// Where the wearer's head is (in the space's own axes), if that can be had.
    private var head: (() -> SIMD3<Float>?)?
    /// The sparks in the air, each kind with what the map says of it.
    private var drifts: [(entity: Entity, facts: PlaceMotionMap.Particles)] = []
    private var brightness: Float = 1
    /// Film frames put on screen so far.
    private(set) var framesShown = 0

    init() {
        root.name = "place motion"
    }

    /// Starts the film at `filmURL` on the patches `mapURL` lists. Each patch is put as far
    /// away as the place is in its direction (`depth`), or at `radius` where the place has no
    /// depth. Returns a line for the test log.
    func start(map mapURL: URL, film filmURL: URL, depth: PlaceDepth?, radius: Float, brightness: Float,
               head: (() -> SIMD3<Float>?)? = nil) async -> String {
        stop()
        self.brightness = brightness
        self.head = head
        guard let data = try? Data(contentsOf: mapURL), let map = try? JSONDecoder().decode(PlaceMotionMap.self, from: data),
              map.format == 1, map.width > 0, map.height > 0, !map.patches.isEmpty else {
            return "motion: the film's map could not be read"
        }
        guard let device, let commands = device.makeCommandQueue() else { return "motion: no graphics device" }
        var made: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &made)
        guard let cache = made else { return "motion: no texture cache" }

        // The texture the film's frames are copied into, and the material that adds its light.
        let queue: TextureResource.DrawableQueue
        let texture: TextureResource
        do {
            queue = try TextureResource.DrawableQueue(.init(pixelFormat: .bgra8Unorm_srgb, width: map.width, height: map.height,
                                                            usage: [.shaderRead, .shaderWrite, .renderTarget], mipmapsMode: .none))
            queue.allowsNextDrawableTimeout = true
            texture = try await TextureResource(image: Self.black, options: .init(semantic: .color, mipmapsMode: .none))
        } catch {
            return "motion: the film's texture could not be made: \(error.localizedDescription)"
        }
        texture.replace(withDrawables: queue)
        var descriptor = UnlitMaterial.Program.Descriptor()
        descriptor.applyPostProcessToneMap = false
        descriptor.blendMode = .add
        let program = await UnlitMaterial.Program(descriptor: descriptor)
        guard !Task.isCancelled else { return "motion: stopped" }

        self.commands = commands
        self.cache = cache
        self.queue = queue
        self.texture = texture
        self.program = program

        for patch in map.patches {
            let entity: ModelEntity
            if let card = try? Self.card(for: patch, in: map) {
                // A part that knows how far away it is: a flat card there, turned to whoever
                // looks at it, as a flame looks the same from every side.
                entity = ModelEntity(mesh: card.mesh, materials: [material()])
                entity.position = card.position
                if patch.upright == true {
                    uprights.append(entity)
                } else {
                    entity.components.set(BillboardComponent())
                }
            } else if let mesh = try? Self.mesh(for: patch, in: map, depth: depth, radius: radius) {
                entity = ModelEntity(mesh: mesh, materials: [material()])
            } else {
                continue
            }
            entity.isEnabled = false        // until the film's first frame is in the texture
            root.addChild(entity)
            patches.append(entity)
        }

        let item = AVPlayerItem(url: filmURL)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        // Round and round: the film is made so that its end runs into its start.
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
        self.player = player
        self.output = output
        player.play()

        turnUprights()
        // The film's frames go into the texture away from the main thread. Each copy waits for
        // the graphics card, twenty times a second, and done on the main thread that wait was
        // taken from the interface: from a window answering a look, for one.
        let film = FilmCopier(output: output, queue: queue, cache: cache, commands: commands)
        copier = Task.detached(priority: .userInitiated) { [weak self] in
            var first = true
            while !Task.isCancelled {
                if film.copyNewFrame(), first {
                    first = false
                    await self?.filmBegan()
                }
                guard (try? await Task.sleep(for: .milliseconds(12))) != nil else { return }
            }
        }
        // The upright flames turn to the wearer: light work, thirty times a second.
        pump = Task { [weak self] in
            while !Task.isCancelled {
                self?.turnUprights()
                guard (try? await Task.sleep(for: .milliseconds(33))) != nil else { return }
            }
        }
        for facts in map.particles ?? [] where facts.centre.count == 3 && facts.box.count == 3 && facts.colour.count == 3 {
            let entity = Entity()
            entity.name = "place " + facts.kind
            // Ahead is -z here; the map counts ahead as positive.
            entity.position = SIMD3(facts.centre[0], facts.centre[1], -facts.centre[2])
            entity.components.set(emitter(for: facts))
            root.addChild(entity)
            drifts.append((entity, facts))
        }
        let sparks = drifts.isEmpty ? "" : "; " + drifts.map { "\($0.facts.kind) at \(Int($0.facts.rate)) a second" }.joined(separator: ", ")
        let standing = uprights.isEmpty ? "" : ", \(uprights.count) upright"
        return "motion: \(patches.count) of \(map.patches.count) patches\(standing), film \(map.width)x\(map.height), "
            + "\(Int(map.seconds)) s at \(Int(map.rate)) a second" + sparks
    }

    /// Turns each upright flame about its own upright line to face the wearer. (A card that
    /// faces the wearer every way tips towards a wearer who stands over it, and a flame does not.)
    private func turnUprights() {
        guard !uprights.isEmpty else { return }
        // With no head to be had (the simulator): where the simulator looks from.
        let eye = root.convert(position: head?() ?? SIMD3<Float>(0, 1.5, 0), from: nil)
        for card in uprights {
            let towards = eye - card.position
            guard abs(towards.x) + abs(towards.z) > 0.001 else { continue }
            card.orientation = simd_quatf(angle: atan2(towards.x, towards.z), axis: [0, 1, 0])
        }
    }

    /// Sparks as the map describes them: born anywhere in their box of air, rising and
    /// wandering, each adding its light to what is behind it and fading as it dies.
    private func emitter(for facts: PlaceMotionMap.Particles) -> ParticleEmitterComponent {
        var emitter = ParticleEmitterComponent()
        emitter.emitterShape = .box
        emitter.emitterShapeSize = SIMD3(facts.box[0], facts.box[1], facts.box[2])
        emitter.birthLocation = .volume
        emitter.birthDirection = .world
        emitter.emissionDirection = SIMD3(0, 1, 0)
        emitter.speed = facts.rise
        emitter.speedVariation = facts.rise * 0.6
        // The air is already full of them when the place comes up.
        emitter.timing = .repeating(warmUp: Double(facts.life), emit: .init(duration: 3600))
        emitter.mainEmitter.birthRate = facts.rate
        emitter.mainEmitter.lifeSpan = Double(facts.life)
        emitter.mainEmitter.lifeSpanVariation = Double(facts.life) * 0.3
        emitter.mainEmitter.size = facts.size
        emitter.mainEmitter.sizeVariation = facts.size * 0.5
        emitter.mainEmitter.blendMode = .additive
        emitter.mainEmitter.isLightingEnabled = false
        emitter.mainEmitter.billboardMode = .billboard
        emitter.mainEmitter.opacityCurve = .gradualFadeInOut
        emitter.mainEmitter.noiseStrength = facts.wander
        emitter.mainEmitter.noiseScale = 0.6
        emitter.mainEmitter.noiseAnimationSpeed = 0.3
        let level = CGFloat(brightness) / 255
        let bright = UIColor(red: CGFloat(facts.colour[0]) * level, green: CGFloat(facts.colour[1]) * level,
                             blue: CGFloat(facts.colour[2]) * level, alpha: 1)
        // An ember reddens as it cools.
        let dim = UIColor(red: CGFloat(facts.colour[0]) * level * 0.8, green: CGFloat(facts.colour[1]) * level * 0.35,
                          blue: CGFloat(facts.colour[2]) * level * 0.2, alpha: 1)
        emitter.mainEmitter.color = .evolving(start: .single(bright), end: .single(dim))
        return emitter
    }

    func stop() {
        pump?.cancel()
        pump = nil
        copier?.cancel()
        copier = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        player?.pause()
        player = nil
        output = nil
        for patch in patches { patch.removeFromParent() }
        patches = []
        uprights = []
        head = nil
        for drift in drifts { drift.entity.removeFromParent() }
        drifts = []
        queue = nil
        texture = nil
        program = nil
        cache = nil
        commands = nil
        framesShown = 0
    }

    /// The film's light dims with the place.
    /// `sparksToo` false leaves the sparks in the air as they are: setting them makes them
    /// start over, which a fade's every step must not do.
    func setBrightness(_ value: Float, sparksToo: Bool = true) {
        brightness = value
        let shared = material()
        for patch in patches { patch.model?.materials = [shared] }
        if sparksToo {
            for drift in drifts { drift.entity.components.set(emitter(for: drift.facts)) }
        }
    }

    private func material() -> UnlitMaterial {
        guard let program, let texture else { return UnlitMaterial() }
        var material = UnlitMaterial(program: program)
        material.color = .init(tint: UIColor(white: CGFloat(brightness), alpha: 1), texture: .init(texture))
        // Light in the air writes no depth: nothing behind it should be cut out by it.
        material.writesDepth = false
        return material
    }

    /// The film's first frame is in the texture: the patches can be seen.
    private func filmBegan() {
        framesShown = 1
        for patch in patches { patch.isEnabled = true }
    }

    /// One black pixel: what the texture is until the film's frames take its place.
    private static let black: CGImage = {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return context.makeImage()!
    }()

    /// A part as a flat card at its own distance: where it is, and a mesh of its size that
    /// faces along its own +z (which the card's billboard turns towards the wearer). Nil for a
    /// part that does not know its distance.
    private static func card(for patch: PlaceMotionMap.Patch, in map: PlaceMotionMap) throws -> (mesh: MeshResource, position: SIMD3<Float>)? {
        guard let distance = patch.distance, distance > 0,
              patch.film.count == 4, patch.right.count == 3, patch.up.count == 3, patch.forward.count == 3 else { return nil }
        let right = SIMD3(patch.right[0], patch.right[1], patch.right[2])
        let up = SIMD3(patch.up[0], patch.up[1], patch.up[2])
        let forward = SIMD3(patch.forward[0], patch.forward[1], patch.forward[2])
        // The line of sight through the part's middle, and how big the part is where it stands.
        let middle = forward + right * ((patch.leftEdge + patch.rightEdge) / 2) + up * ((patch.topEdge + patch.bottomEdge) / 2)
        let stretch = simd_length(middle)
        let sight = middle / stretch
        let width = (patch.rightEdge - patch.leftEdge) * distance / stretch
        let height = (patch.topEdge - patch.bottomEdge) * distance / stretch
        let filmX = Float(patch.film[0]), filmY = Float(patch.film[1])
        let filmWidth = Float(patch.film[2]), filmHeight = Float(patch.film[3])
        let u0 = filmX / Float(map.width), u1 = (filmX + filmWidth) / Float(map.width)
        let v0 = 1 - filmY / Float(map.height), v1 = 1 - (filmY + filmHeight) / Float(map.height)
        // A hand's breadth towards whoever looks, so that the thing it sits on does not cut into it.
        let lift: Float = 0.06
        var descriptor = MeshDescriptor(name: "place motion card")
        descriptor.positions = MeshBuffer([SIMD3(-width / 2, height / 2, lift), SIMD3(-width / 2, -height / 2, lift),
                                           SIMD3(width / 2, -height / 2, lift), SIMD3(width / 2, height / 2, lift)])
        descriptor.textureCoordinates = MeshBuffer([SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3])
        // The place's axes have z ahead; RealityKit's have -z ahead.
        return (try MeshResource.generate(from: [descriptor]), SIMD3(sight.x, sight.y, -sight.z) * distance)
    }

    /// A patch's mesh: a grid over its part of the camera's picture plane, each corner pushed
    /// out along its line of sight to where the place is, and a little nearer so that it lies
    /// in front of the place's own surface.
    private static func mesh(for patch: PlaceMotionMap.Patch, in map: PlaceMotionMap,
                             depth: PlaceDepth?, radius: Float) throws -> MeshResource {
        guard patch.film.count == 4, patch.right.count == 3, patch.up.count == 3, patch.forward.count == 3 else {
            throw PlaceError.unreadable
        }
        let right = SIMD3(patch.right[0], patch.right[1], patch.right[2])
        let up = SIMD3(patch.up[0], patch.up[1], patch.up[2])
        let forward = SIMD3(patch.forward[0], patch.forward[1], patch.forward[2])
        // A corner every half degree or so, as the place's own mesh has.
        let step = Float.pi / 360
        let across = max(2, Int(((atan(patch.rightEdge) - atan(patch.leftEdge)) / step).rounded(.up)))
        let down = max(2, Int(((atan(patch.topEdge) - atan(patch.bottomEdge)) / step).rounded(.up)))
        let filmX = Float(patch.film[0]), filmY = Float(patch.film[1])
        let filmWidth = Float(patch.film[2]), filmHeight = Float(patch.film[3])

        var positions: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        for row in 0...down {
            let t = Float(row) / Float(down)                    // 0 at the top
            let y = patch.topEdge + (patch.bottomEdge - patch.topEdge) * t
            for column in 0...across {
                let s = Float(column) / Float(across)           // 0 at the left
                let x = patch.leftEdge + (patch.rightEdge - patch.leftEdge) * s
                let sight = simd_normalize(forward + right * x + up * y)
                let far = depth?.distance(longitude: atan2(sight.x, sight.z), latitude: asin(sight.y), farthest: radius) ?? radius
                // The place's axes have z ahead; RealityKit's have -z ahead.
                positions.append(SIMD3(sight.x, sight.y, -sight.z) * far * 0.97)
                coordinates.append(SIMD2((filmX + filmWidth * s) / Float(map.width),
                                         1 - (filmY + filmHeight * t) / Float(map.height)))
            }
        }
        var indices: [UInt32] = []
        let perRow = UInt32(across + 1)
        for row in 0..<UInt32(down) {
            for column in 0..<UInt32(across) {
                let topLeft = row * perRow + column
                let bottomLeft = topLeft + perRow
                indices += [topLeft, bottomLeft, bottomLeft + 1, topLeft, bottomLeft + 1, topLeft + 1]
            }
        }
        var descriptor = MeshDescriptor(name: "place motion")
        descriptor.positions = MeshBuffer(positions)
        descriptor.textureCoordinates = MeshBuffer(coordinates)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
