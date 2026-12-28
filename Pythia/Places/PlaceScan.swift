//
//  PlaceScan.swift
//  Pythia
//
//  A place as a solid model: one surface, with a picture laid over it, that is right from
//  anywhere inside it. A picture with its distances (PlaceDepth) is a shell seen from one
//  point, and smears at every edge as soon as the wearer steps away from that point. The
//  model is made on the PC from the place taken in from a grid of positions wider than the
//  headset lets its wearer walk (tools/environments/pythia_env/scan.py).
//
//  The model's file, little-endian: "PYSC", version 2, the number of pieces, the height of
//  the floor under the model's centre (a 32-bit float, metres, negative), how far from the
//  centre the model reaches (a 32-bit float: what is further is not in it), the number of
//  pictures; then for each piece the number of corners, the number of triangle corners, which
//  picture it wears, the corners (x, y, z in metres from the centre in the headset's own
//  axes, then across and up in the picture: five 32-bit floats) and the triangle corners
//  (32-bit unsigned integers into this piece's corners). Version 1 is the same without the
//  number of pictures and without each piece's picture: there is one picture.
//  Pieces are a few metres across, so that what is behind the wearer need not be drawn.
//
//  More than one picture, because one of 8,192 pixels each way is not enough: what the
//  wearer can walk up to wants a pixel every millimetre or two, and the whole of a hall has
//  to be somewhere too. The first picture is for what is near the centre.
//
//  A picture can have a mask beside it ("scan-mask-3.png" beside "scan-picture-3.jpg"): white
//  where the picture is solid, black where it is looked through. A game draws a fence or a
//  grille as a flat panel with a pattern cut out of it; the pieces that wear such a picture
//  are cut out by its mask, and drawn from both sides.
//

import Foundation
import ImageIO
import RealityKit
import UIKit

@MainActor
final class PlaceScan {
    /// The pieces hang from this, which hangs from the place.
    let root = Entity()
    private var pieces: [(entity: ModelEntity, picture: Int)] = []
    private var pictures: [MaterialParameters.Texture] = []
    /// For each picture, whether it is cut out by a mask.
    private var cutOut: [Bool] = []
    private var brightness: Float = 1
    /// How far below the model's centre its floor is (metres, a positive number), once read.
    private(set) var centreAboveFloor: Float?
    /// How far from its centre the model reaches (metres), once read. What is further away
    /// than this is not in the model and has to come from the place's picture.
    private(set) var reach: Float?

    init() {
        root.name = "place scan"
    }

    func clear() {
        for piece in pieces { piece.entity.removeFromParent() }
        pieces = []
        pictures = []
        cutOut = []
        centreAboveFloor = nil
        reach = nil
    }

    func setBrightness(_ value: Float) {
        brightness = value
        // One material to a picture, shared by the hundreds of pieces drawn with it.
        let materials = pictures.indices.map { material($0) }
        for piece in pieces where piece.picture < materials.count {
            piece.entity.model?.materials = [materials[piece.picture]]
        }
    }

    private func material(_ picture: Int) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: UIColor(white: CGFloat(brightness), alpha: 1), texture: pictures[picture])
        // From both sides: a game's thin things (a banner, a leaf, a rail) are single sheets
        // drawn from both, and one seen from behind would be a hole.
        material.faceCulling = .none
        if picture < cutOut.count, cutOut[picture] {
            // Drawn or not, pixel by pixel, by the picture's own see-through channel: no
            // blending, so what is behind shows sharply through the holes.
            material.blending = .transparent(opacity: 1.0)
            material.opacityThreshold = 0.5
        }
        return material
    }

    /// A picture with its mask as one image: the picture where the mask is white, nothing
    /// where it is black. Nil if either cannot be read or they differ in size.
    private nonisolated static func cutOutImage(picture: URL, mask: URL) -> CGImage? {
        guard let pictureSource = CGImageSourceCreateWithURL(picture as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(pictureSource, 0, nil),
              let maskSource = CGImageSourceCreateWithURL(mask as CFURL, nil),
              let holes = CGImageSourceCreateImageAtIndex(maskSource, 0, nil),
              holes.width == image.width, holes.height == image.height else { return nil }
        // The mask as plain grey, whatever the file made of it.
        guard let grey = CGContext(data: nil, width: holes.width, height: holes.height, bitsPerComponent: 8,
                                   bytesPerRow: holes.width, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        grey.draw(holes, in: whole)
        guard let stencil = grey.makeImage(),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.clip(to: whole, mask: stencil)          // white lets the picture through
        context.draw(image, in: whole)
        return context.makeImage()
    }

    /// One piece of the surface, as read from the file.
    private struct Piece: Sendable {
        var positions: [SIMD3<Float>]
        var coordinates: [SIMD2<Float>]
        var indices: [UInt32]
        var picture = 0
    }

    private struct Model: Sendable {
        var floor: Float
        var reach: Float
        var pictures: Int
        var pieces: [Piece]
    }

    /// Reads the model's file. Nil if it is not one, or is cut short.
    private nonisolated static func read(_ url: URL) -> Model? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 20 else { return nil }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Model? in
            guard raw[0] == 0x50, raw[1] == 0x59, raw[2] == 0x53, raw[3] == 0x43 else { return nil }      // "PYSC"
            func number(_ at: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian }
            let version = number(4)
            guard version == 1 || (version == 2 && raw.count >= 24) else { return nil }
            let count = Int(number(8))
            let floor = Float(bitPattern: number(12))
            let reach = Float(bitPattern: number(16))
            let pictures = version == 1 ? 1 : Int(number(20))
            guard pictures >= 1, pictures <= 16 else { return nil }
            var at = version == 1 ? 20 : 24
            let lead = version == 1 ? 8 : 12
            var pieces: [Piece] = []
            pieces.reserveCapacity(count)
            for _ in 0..<count {
                guard at + lead <= raw.count else { return nil }
                let corners = Int(number(at)), indices = Int(number(at + 4))
                let picture = version == 1 ? 0 : Int(number(at + 8))
                at += lead
                guard corners > 0, indices % 3 == 0, picture < pictures,
                      at + corners * 20 + indices * 4 <= raw.count else { return nil }
                var piece = Piece(positions: [], coordinates: [], indices: [], picture: picture)
                piece.positions.reserveCapacity(corners)
                piece.coordinates.reserveCapacity(corners)
                for corner in 0..<corners {
                    let base = at + corner * 20
                    func value(_ index: Int) -> Float { Float(bitPattern: number(base + index * 4)) }
                    piece.positions.append(SIMD3(value(0), value(1), value(2)))
                    piece.coordinates.append(SIMD2(value(3), value(4)))
                }
                at += corners * 20
                piece.indices = (0..<indices).map { number(at + $0 * 4) }
                at += indices * 4
                guard piece.indices.allSatisfy({ $0 < UInt32(corners) }) else { return nil }
                pieces.append(piece)
            }
            return Model(floor: floor, reach: reach, pictures: pictures, pieces: pieces)
        }
    }

    /// Puts the model up. Returns a line for the test log, and whether it is up.
    func show(model modelURL: URL, pictures pictureURLs: [URL], brightness: Float) async -> (line: String, up: Bool) {
        clear()
        self.brightness = brightness
        let clock = ContinuousClock()
        let started = clock.now
        guard let model = await Task.detached(priority: .userInitiated, operation: { Self.read(modelURL) }).value else {
            return ("scan: the model could not be read", false)
        }
        guard !Task.isCancelled else { return ("scan: stopped", false) }
        guard pictureURLs.count >= model.pictures else {
            return ("scan: the model wants \(model.pictures) pictures and has \(pictureURLs.count)", false)
        }
        // Each picture as it is, with its reduced versions for what is far or seen aslant.
        var sizes: [String] = []
        let options = TextureResource.CreateOptions(semantic: .color, compression: .none, mipmapsMode: .allocateAndGenerateAll)
        for url in pictureURLs.prefix(model.pictures) {
            let mask = PlaceStore.scanMask(beside: url)
            var texture: TextureResource?
            var holes = false
            if FileManager.default.fileExists(atPath: mask.path) {
                let image = await Task.detached(priority: .userInitiated) { Self.cutOutImage(picture: url, mask: mask) }.value
                if let image, let made = try? await TextureResource(image: image, options: options) {
                    texture = made
                    holes = true
                }
            }
            if texture == nil {
                texture = try? await TextureResource(contentsOf: url, options: options)
            }
            guard let texture else {
                pictures = []
                cutOut = []
                return ("scan: one of the model's pictures could not be read", false)
            }
            guard !Task.isCancelled else { return ("scan: stopped", false) }
            pictures.append(MaterialParameters.Texture(texture))
            cutOut.append(holes)
            sizes.append("\(texture.width)x\(texture.height)" + (holes ? " cut out" : ""))
        }
        centreAboveFloor = -model.floor
        reach = model.reach > 0 ? model.reach : nil
        var triangles = 0
        for piece in model.pieces {
            var descriptor = MeshDescriptor(name: "place scan")
            descriptor.positions = MeshBuffer(piece.positions)
            descriptor.textureCoordinates = MeshBuffer(piece.coordinates)
            descriptor.primitives = .triangles(piece.indices)
            guard let mesh = try? await MeshResource(from: [descriptor]) else { continue }
            guard !Task.isCancelled else { return ("scan: stopped", false) }
            let entity = ModelEntity(mesh: mesh, materials: [material(piece.picture)])
            root.addChild(entity)
            pieces.append((entity, piece.picture))
            triangles += piece.indices.count / 3
        }
        let seconds = (clock.now - started) / .seconds(1)
        return (String(format: "scan: %d pieces, %d triangles, pictures %@, centre %.2f m above its floor, reaches %.1f m, up after %.1f s",
                       pieces.count, triangles, sizes.joined(separator: " and "), -model.floor, model.reach, seconds), !pieces.isEmpty)
    }
}
