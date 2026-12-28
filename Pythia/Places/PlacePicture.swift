//
//  PlacePicture.swift
//  Pythia
//
//  A place's picture read into memory once, and the pieces it is cut into for drawing.
//
//  Why pieces: the picture that matches the headset's sharpness is 14,400 by 7,200, larger
//  than one texture should be, so it becomes a grid of tiles of about 2,000 pixels a side,
//  each drawn on its own part of the sphere. Each tile carries a border of its neighbours'
//  pixels (the gutter), so that the smoothing a texture gets when drawn reads across a join
//  what the whole picture has there, and no join shows.
//

import CoreGraphics
import Foundation
import ImageIO
import RealityKit

final class PlacePicture: @unchecked Sendable {
    /// Wider pictures are reduced to this as they are read.
    static let widest = 16384
    /// The most a tile is across, without its gutter.
    static let tileSide = 2048
    /// The border of neighbouring pixels round each tile. It covers the first four reduced
    /// versions of the tile (16, 8, 4, 2, 1), which is as far down as the tiles are drawn from.
    static let gutter = 16
    static let deepestLevel: Float = 4

    let width: Int
    let height: Int
    private let space: CGColorSpace
    /// Red, green, blue and an unused byte for each pixel, top row first. Written once, here.
    private let pixels: UnsafeMutablePointer<UInt8>

    struct Tile: Sendable {
        let column: Int
        let row: Int
        /// The tile's pixels in the picture: x0 ..< x1, y0 ..< y1.
        let x0: Int, x1: Int, y0: Int, y1: Int
    }

    init(contentsOf url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sourceWidth = properties[kCGImagePropertyPixelWidth] as? Int else {
            throw PlaceError.unreadable
        }
        let read: CGImage?
        if sourceWidth > Self.widest {
            read = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: Self.widest,
            ] as CFDictionary)
        } else {
            read = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        }
        guard let image = read else { throw PlaceError.unreadable }

        let width = image.width, height = image.height
        // The picture's own colours where they are ones a screen can show; plain sRGB otherwise.
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height * 4)
        guard let context = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            pixels.deallocate()
            throw PlaceError.unreadable
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.width = width
        self.height = height
        self.space = space
        self.pixels = pixels
    }

    deinit { pixels.deallocate() }

    /// The grid a picture of this size is cut into, row by row from the top.
    static func grid(width: Int, height: Int) -> [Tile] {
        let columns = max(1, (width + tileSide - 1) / tileSide)
        let rows = max(1, (height + tileSide - 1) / tileSide)
        var tiles: [Tile] = []
        for row in 0..<rows {
            for column in 0..<columns {
                tiles.append(Tile(column: column, row: row,
                                  x0: column * width / columns, x1: (column + 1) * width / columns,
                                  y0: row * height / rows, y1: (row + 1) * height / rows))
            }
        }
        return tiles
    }

    /// One tile with its gutter. Sideways the picture goes round, so the gutter at its left
    /// edge comes from its right edge; at the top and bottom the last row is repeated.
    ///
    /// `fadeRows`: for a picture that is a strip round the horizon, how many rows at its top
    /// and bottom go smoothly to black, so that it does not end in a hard line.
    func image(for tile: Tile, fadeRows: Int = 0) -> CGImage? {
        let gutter = Self.gutter
        let tileWidth = tile.x1 - tile.x0 + 2 * gutter
        let tileHeight = tile.y1 - tile.y0 + 2 * gutter
        let rowBytes = tileWidth * 4
        var data = Data(count: rowBytes * tileHeight)
        data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let out = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let firstColumn = ((tile.x0 - gutter) % width + width) % width
            for row in 0..<tileHeight {
                let sourceRow = min(max(tile.y0 - gutter + row, 0), height - 1)
                let from = pixels + sourceRow * width * 4
                let to = out + row * rowBytes
                var written = 0
                var column = firstColumn
                while written < tileWidth {
                    let run = min(tileWidth - written, width - column)
                    memcpy(to + written * 4, from + column * 4, run * 4)
                    written += run
                    column = 0
                }
                if fadeRows > 0 {
                    let fromEdge = min(sourceRow, height - 1 - sourceRow)
                    if fromEdge < fadeRows {
                        let t = Float(fromEdge) / Float(fadeRows)
                        let keep = t * t * (3 - 2 * t)
                        for byte in 0..<rowBytes {
                            to[byte] = UInt8(Float(to[byte]) * keep)
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: tileWidth, height: tileHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: rowBytes, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Parts of a sphere, seen from inside.
enum PlaceMesh {
    /// Texture coordinates at a patch's edges. RealityKit counts `v` from the bottom of a picture.
    struct Corners {
        var left: Float, right: Float, top: Float, bottom: Float
        static let whole = Corners(left: 0, right: 1, top: 1, bottom: 0)
    }

    /// The part of a sphere between two longitudes and two latitudes (radians; longitude grows
    /// to the right of straight ahead, latitude upwards), facing its centre.
    ///
    /// With `depth`, each corner of the mesh is put as far away as that direction really is
    /// (never further than `radius`), and the mesh is six times as fine each way to follow
    /// the shape. A patch and its neighbour work their shared edge out from the same numbers,
    /// so the edges meet exactly.
    ///
    /// `beyond`: with depth, only what is further away than this is made. (What is nearer is
    /// drawn by the place's solid model.) Nil if nothing of the patch is that far.
    @MainActor
    static func patch(left: Float, right: Float, top: Float, bottom: Float,
                      corners: Corners, radius: Float, depth: PlaceDepth? = nil, beyond: Float = 0) throws -> MeshResource? {
        if let depth {
            return try shaped(left: left, right: right, top: top, bottom: bottom, corners: corners,
                              radius: radius, depth: depth, beyond: beyond)
        }
        // Flat pieces of three degrees: the picture is off by less than a hundredth of a pixel
        // in the middle of one.
        let step = Float.pi / 60
        let across = max(1, Int(((right - left) / step).rounded(.up)))
        var stops: [Float] = []        // 0 at the top edge, 1 at the bottom
        let down = max(1, Int(((top - bottom) / step).rounded(.up)))
        for index in 0...down { stops.append(Float(index) / Float(down)) }
        // At a pole every piece of the last ring is a sliver with its point on the pole, and the
        // picture is pinched across it. Finer rings there keep that to a spot a few pixels wide.
        let fine: [Float] = [0.5, 0.75, 0.9]
        if top > .pi / 2 - 0.001, stops.count > 1 {
            stops.insert(contentsOf: fine.reversed().map { stops[1] * (1 - $0) }, at: 1)
        }
        if bottom < -.pi / 2 + 0.001, stops.count > 1 {
            let last = stops[stops.count - 2]
            stops.insert(contentsOf: fine.map { last + (1 - last) * $0 }, at: stops.count - 1)
        }

        var positions: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        for stop in stops {
            let latitude = top + (bottom - top) * stop
            let v = corners.top + (corners.bottom - corners.top) * stop
            for index in 0...across {
                let share = Float(index) / Float(across)
                let longitude = left + (right - left) * share
                // Straight ahead is -z, right is +x, up is +y.
                positions.append(SIMD3(sin(longitude) * cos(latitude), sin(latitude), -cos(longitude) * cos(latitude)) * radius)
                coordinates.append(SIMD2(corners.left + (corners.right - corners.left) * share, v))
            }
        }
        var indices: [UInt32] = []
        let perRow = UInt32(across + 1)
        for row in 0..<UInt32(stops.count - 1) {
            for column in 0..<UInt32(across) {
                let topLeft = row * perRow + column
                let bottomLeft = topLeft + perRow
                // Anticlockwise as seen from the centre, which is the side that is drawn.
                indices += [topLeft, bottomLeft, bottomLeft + 1, topLeft, bottomLeft + 1, topLeft + 1]
            }
        }
        var descriptor = MeshDescriptor(name: "place")
        descriptor.positions = MeshBuffer(positions)
        descriptor.textureCoordinates = MeshBuffer(coordinates)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }

    /// The same part of the sphere at its true shape: a corner every half degree, each as far
    /// away as that direction really is (never further than `radius`).
    ///
    /// Where something near stands in front of something far, half a degree is coarse: the
    /// outline of the near thing comes out as a saw's edge as soon as the head is off the
    /// centre. Those pieces are cut four times finer each way, which is as fine as the depth
    /// picture itself. A fine piece's edge beside a coarse one is kept straight between its
    /// two corners, so that the two meet without a gap; so is every edge on the patch's own
    /// border, where the neighbour is another patch.
    @MainActor
    private static func shaped(left: Float, right: Float, top: Float, bottom: Float,
                               corners: Corners, radius: Float, depth: PlaceDepth, beyond: Float) throws -> MeshResource? {
        let step = Float.pi / 360
        let across = max(1, Int(((right - left) / step).rounded(.up)))
        let down = max(1, Int(((top - bottom) / step).rounded(.up)))
        let finer = 4
        /// One over the distance varying by more than this (per metre) inside a piece: at a
        /// hand's breadth off the centre that is a third of a degree of smear.
        let edge: Float = 0.03

        func longitude(_ column: Float) -> Float { left + (right - left) * column / Float(across) }
        func latitude(_ row: Float) -> Float { top + (bottom - top) * row / Float(down) }
        func corner(_ row: Float, _ column: Float) -> (SIMD3<Float>, SIMD2<Float>) {
            let lon = longitude(column), lat = latitude(row)
            let far = depth.distance(longitude: lon, latitude: lat, farthest: radius)
            // Straight ahead is -z, right is +x, up is +y.
            return (SIMD3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat)) * far,
                    SIMD2(corners.left + (corners.right - corners.left) * column / Float(across),
                          corners.top + (corners.bottom - corners.top) * row / Float(down)))
        }

        var positions: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        positions.reserveCapacity((across + 1) * (down + 1) * 2)
        coordinates.reserveCapacity((across + 1) * (down + 1) * 2)
        for row in 0...down {
            for column in 0...across {
                let (position, coordinate) = corner(Float(row), Float(column))
                positions.append(position)
                coordinates.append(coordinate)
            }
        }
        var isFine = [Bool](repeating: false, count: across * down)
        for row in 0..<down {
            for column in 0..<across {
                isFine[row * across + column] = depth.spread(left: longitude(Float(column)), right: longitude(Float(column + 1)),
                                                             top: latitude(Float(row)), bottom: latitude(Float(row + 1))) > edge
            }
        }
        func fine(_ row: Int, _ column: Int) -> Bool {
            row >= 0 && row < down && column >= 0 && column < across && isFine[row * across + column]
        }

        var indices: [UInt32] = []
        indices.reserveCapacity(across * down * 8)
        let perRow = across + 1
        for row in 0..<down {
            for column in 0..<across {
                let topLeft = UInt32(row * perRow + column)
                let bottomLeft = topLeft + UInt32(perRow)
                // A piece wholly nearer than `beyond` belongs to the solid model, not to this.
                if beyond > 0, [topLeft, topLeft + 1, bottomLeft, bottomLeft + 1]
                    .allSatisfy({ simd_length(positions[Int($0)]) < beyond }) {
                    continue
                }
                guard isFine[row * across + column] else {
                    // Anticlockwise as seen from the centre, which is the side that is drawn.
                    indices += [topLeft, bottomLeft, bottomLeft + 1, topLeft, bottomLeft + 1, topLeft + 1]
                    continue
                }
                // The piece's own grid of corners. Its four outer corners are the coarse ones.
                var own = [UInt32](repeating: 0, count: (finer + 1) * (finer + 1))
                for j in 0...finer {
                    for i in 0...finer {
                        let atTop = j == 0, atBottom = j == finer, atLeft = i == 0, atRight = i == finer
                        if (atTop || atBottom) && (atLeft || atRight) {
                            own[j * (finer + 1) + i] = (atTop ? topLeft : bottomLeft) + (atRight ? 1 : 0)
                            continue
                        }
                        let s = Float(i) / Float(finer), t = Float(j) / Float(finer)
                        // On an edge shared with a coarse piece (or with another patch): on the
                        // straight line between that edge's corners.
                        var ends: (UInt32, UInt32, Float)?
                        if atTop, !fine(row - 1, column) { ends = (topLeft, topLeft + 1, s) }
                        if atBottom, !fine(row + 1, column) { ends = (bottomLeft, bottomLeft + 1, s) }
                        if atLeft, !fine(row, column - 1) { ends = (topLeft, bottomLeft, t) }
                        if atRight, !fine(row, column + 1) { ends = (topLeft + 1, bottomLeft + 1, t) }
                        if let (from, to, share) = ends {
                            positions.append(positions[Int(from)] + (positions[Int(to)] - positions[Int(from)]) * share)
                            coordinates.append(coordinates[Int(from)] + (coordinates[Int(to)] - coordinates[Int(from)]) * share)
                        } else {
                            let (position, coordinate) = corner(Float(row) + t, Float(column) + s)
                            positions.append(position)
                            coordinates.append(coordinate)
                        }
                        own[j * (finer + 1) + i] = UInt32(positions.count - 1)
                    }
                }
                for j in 0..<finer {
                    for i in 0..<finer {
                        let a = own[j * (finer + 1) + i], b = own[(j + 1) * (finer + 1) + i]
                        let c = own[(j + 1) * (finer + 1) + i + 1], d = own[j * (finer + 1) + i + 1]
                        indices += [a, b, c, a, c, d]
                    }
                }
            }
        }
        guard !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "place")
        descriptor.positions = MeshBuffer(positions)
        descriptor.textureCoordinates = MeshBuffer(coordinates)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
