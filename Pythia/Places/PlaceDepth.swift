//
//  PlaceDepth.swift
//  Pythia
//
//  How far away each part of a place is: a second picture of the whole sphere, lined up with
//  the first, holding one over the distance in metres. With it the place is drawn at its true
//  shape, so what is near is near, each eye sees it from its own side, and it shifts against
//  what is far when the head moves. Without it a place is a picture on a far sphere.
//
//  The capture tools on the PC make it by taking every view from two more positions a known
//  step apart and matching them (tools/environments/pythia_env/depth.py). It is a PNG that
//  holds 16 bits a place: red is the high byte and green the low byte of
//  (nearest / distance) x 65535, with `nearest` half a metre.
//

import ARKit
import CoreGraphics
import Foundation
import ImageIO
import QuartzCore

final class PlaceDepth: @unchecked Sendable {
    /// Nothing is stored nearer than this (metres).
    static let nearest: Float = 0.5

    let width: Int
    let height: Int
    /// One over the distance, row by row from the top. Written once, here.
    private let values: [Float]

    init?(contentsOf url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerComponent == 8, image.bitsPerPixel == 24 || image.bitsPerPixel == 32,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        // The bytes as the file has them: no colour management may touch these numbers.
        let width = image.width, height = image.height
        let step = image.bitsPerPixel / 8
        let rowBytes = image.bytesPerRow
        guard width >= 64, height >= 32, CFDataGetLength(data) >= rowBytes * (height - 1) + width * step else { return nil }
        // Red first, unless the picture says its bytes run the other way or lead with alpha.
        var red = 0, green = 1
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        let alpha = image.alphaInfo
        if order == .byteOrder32Little {
            (red, green) = alpha == .first || alpha == .premultipliedFirst || alpha == .noneSkipFirst ? (2, 1) : (3, 2)
        } else if step == 4, alpha == .first || alpha == .premultipliedFirst || alpha == .noneSkipFirst {
            (red, green) = (1, 2)
        }
        var values = [Float](repeating: 0, count: width * height)
        let scale = 1 / (65535 * Self.nearest)
        for row in 0..<height {
            let line = bytes + row * rowBytes
            for column in 0..<width {
                let pixel = line + column * step
                values[row * width + column] = (Float(pixel[red]) * 256 + Float(pixel[green])) * scale
            }
        }
        self.width = width
        self.height = height
        self.values = values
    }

    /// The distance in metres in a direction: longitude to the right of the picture's middle,
    /// latitude upwards, both in radians. Between places it is one over the distance that is
    /// blended, so a far value does not swamp a near one.
    func distance(longitude: Float, latitude: Float, farthest: Float) -> Float {
        var x = (longitude / (2 * .pi) + 0.5) * Float(width) - 0.5
        let y = min(max((0.5 - latitude / .pi) * Float(height) - 0.5, 0), Float(height - 1))
        x = x - (x / Float(width)).rounded(.down) * Float(width)          // round and round
        let x0 = Int(x), y0 = Int(y)
        let x1 = (x0 + 1) % width, y1 = min(y0 + 1, height - 1)
        let fx = x - Float(x0), fy = y - Float(y0)
        let top = values[y0 * width + x0] * (1 - fx) + values[y0 * width + x1] * fx
        let bottom = values[y1 * width + x0] * (1 - fx) + values[y1 * width + x1] * fx
        let oneOver = top * (1 - fy) + bottom * fy
        return oneOver <= 1 / farthest ? farthest : max(Self.nearest, 1 / oneOver)
    }

    /// Whether anything in a piece of the sphere is further away than `distance`.
    func reachesBeyond(_ distance: Float, left: Float, right: Float, top: Float, bottom: Float) -> Bool {
        let x0 = Int(((left / (2 * .pi) + 0.5) * Float(width)).rounded(.down))
        let x1 = Int(((right / (2 * .pi) + 0.5) * Float(width)).rounded(.up))
        let y0 = max(0, Int(((0.5 - top / .pi) * Float(height)).rounded(.down)))
        let y1 = min(height - 1, Int(((0.5 - bottom / .pi) * Float(height)).rounded(.up)))
        guard y1 >= y0, x1 >= x0 else { return false }
        let limit = 1 / distance
        for y in y0...y1 {
            for x in x0...x1 where values[y * width + ((x % width) + width) % width] < limit {
                return true
            }
        }
        return false
    }

    /// How much one over the distance varies inside a piece of the sphere (and one place of
    /// the picture beyond it each way): large where something near stands in front of
    /// something far.
    func spread(left: Float, right: Float, top: Float, bottom: Float) -> Float {
        let x0 = Int(((left / (2 * .pi) + 0.5) * Float(width)).rounded(.down)) - 1
        let x1 = Int(((right / (2 * .pi) + 0.5) * Float(width)).rounded(.up)) + 1
        let y0 = max(0, Int(((0.5 - top / .pi) * Float(height)).rounded(.down)) - 1)
        let y1 = min(height - 1, Int(((0.5 - bottom / .pi) * Float(height)).rounded(.up)) + 1)
        guard y1 >= y0, x1 >= x0 else { return 0 }
        var least = Float.greatestFiniteMagnitude, most: Float = 0
        for y in y0...y1 {
            for x in x0...x1 {
                let value = values[y * width + ((x % width) + width) % width]
                least = min(least, value)
                most = max(most, value)
            }
        }
        return most - least
    }

    /// How far it is straight down, which is how high above its ground the place was taken.
    var heightAboveGround: Float {
        let rows = max(1, height / 60)                  // the bottom three degrees
        let slice = values[(height - rows) * width ..< height * width].sorted()
        let middle = slice[slice.count / 2]
        return middle > 0 ? 1 / middle : 0
    }
}

/// Where the wearer's head is, so that a place with depth can be put round it.
@MainActor
final class HeadFinder {
    private let session = ARKitSession()
    private let world = WorldTrackingProvider()
    private var running = false

    /// The head's position in the space, or nil where that cannot be had (it cannot, for one,
    /// before the space is up).
    func position() async -> SIMD3<Float>? {
        guard WorldTrackingProvider.isSupported else { return nil }
        if !running {
            do {
                try await session.run([world])
                running = true
            } catch {
                return nil
            }
        }
        // The first answers can take a moment to come.
        for _ in 0..<30 {
            if let anchor = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), anchor.isTracked {
                let place = anchor.originFromAnchorTransform.columns.3
                // The simulator answers with the floor's own origin while drawing from head
                // height (seen 2026-12-25). A head on the floor is no answer.
                return place.y > 0.3 ? [place.x, place.y, place.z] : nil
            }
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return nil }
        }
        return nil
    }

    /// The head's position this moment, or nil if it is not being followed (`position` starts
    /// that) or cannot be had.
    func now() -> SIMD3<Float>? {
        guard running, let anchor = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), anchor.isTracked else { return nil }
        let place = anchor.originFromAnchorTransform.columns.3
        return place.y > 0.3 ? [place.x, place.y, place.z] : nil
    }

    func stop() {
        session.stop()
        running = false
    }
}
