//
//  CurvedScreen.swift
//  Pythia
//
//  The game's picture on a surface bent around the player, as a curved monitor is. A window's
//  own layer is flat, so here the picture goes through a video renderer to a material on a
//  curved mesh, drawn in the same window: the bar, the readout and the window's handle stay
//  where they are.
//

import AVFoundation
import RealityKit
import SwiftUI

/// How far the screen bends. A curved monitor is rated by the radius of its arc; here the
/// radius is counted in screen heights, so a wider picture wraps further round, as it does on
/// monitors of one height and different widths.
enum ScreenCurve: String, CaseIterable, Identifiable {
    case flat
    case curved
    case deep

    var id: String { rawValue }

    var name: String {
        switch self {
        case .flat: return "Flat"
        case .curved: return "Curved"
        case .deep: return "Deeply curved"
        }
    }

    /// The arc's radius for a screen this tall, nil for a flat one. Five heights is about a
    /// 1800R desk monitor; three is about a 1000R one, and puts the arc's centre near where a
    /// player sits in front of a window at its usual distance.
    func radius(forHeight height: Float) -> Float? {
        switch self {
        case .flat: return nil
        case .curved: return height * 5
        case .deep: return height * 3
        }
    }
}

extension StreamSettings {
    static let curveKey = "pythia.stream.curve"
}

/// What a curved screen is drawn with: the renderer the decoder feeds and the material that
/// shows it. Made together, and the material first in every sense that matters: a renderer
/// handed a frame before it has a material throws, which took the app down on the headset
/// whenever a stream started with the curve already on (2026-12-19).
@MainActor
final class CurvedSurface {
    let renderer: AVSampleBufferVideoRenderer
    let material: VideoMaterial

    init() {
        renderer = AVSampleBufferVideoRenderer()
        material = VideoMaterial(videoRenderer: renderer)
    }

    /// A sheet `width` along its arc and `height` tall, bent about a vertical axis on the
    /// player's side. Its middle is on the window's plane and its edges come forward from
    /// there: a window cuts off what lies more than a hand's width behind its plane (seen in
    /// the simulator: the middle of a 32:9 screen was missing when it sat 14 cm back), while
    /// in front of it there is room.
    static func mesh(width: Float, height: Float, radius: Float, segments: Int = 72) throws -> MeshResource {
        let half = width / 2 / radius
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for step in 0...segments {
            let along = Float(step) / Float(segments)
            let angle = (along - 0.5) * 2 * half
            let x = radius * sin(angle)
            let z = radius * (1 - cos(angle))
            let normal = SIMD3<Float>(-sin(angle), 0, cos(angle))
            positions.append([x, -height / 2, z])
            positions.append([x, height / 2, z])
            normals.append(normal)
            normals.append(normal)
            coordinates.append([along, 0])
            coordinates.append([along, 1])
        }
        for step in 0..<UInt32(segments) {
            let bottomLeft = step * 2, topLeft = bottomLeft + 1, bottomRight = bottomLeft + 2, topRight = bottomLeft + 3
            indices += [bottomLeft, bottomRight, topRight, bottomLeft, topRight, topLeft]
        }
        var descriptor = MeshDescriptor(name: "curved screen")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}

/// One surface for each connection of a stream's window, made when first asked for: a new
/// connection is a new picture, of another size as likely as not, and starts on a clean one.
@MainActor
final class CurvedSurfaces {
    private var made: (connection: Int, surface: CurvedSurface)?

    func surface(for connection: Int) -> CurvedSurface {
        if let made, made.connection == connection { return made.surface }
        let surface = CurvedSurface()
        made = (connection, surface)
        return surface
    }
}

/// The curved picture, filling the view it is given at the picture's own shape.
struct CurvedScreen: View {
    let surface: CurvedSurface
    /// Width over height.
    let aspect: CGFloat
    let curve: ScreenCurve
    /// What this view's own screen was last built as, so that it is rebuilt only for a change.
    @State private var built = Built()

    @MainActor
    private final class Built {
        var mesh = ""
        weak var surface: CurvedSurface?
    }

    var body: some View {
        GeometryReader3D { proxy in
            RealityView { content in
                let screen = ModelEntity()
                screen.name = Self.name
                content.add(screen)
                fit(screen, in: content, proxy: proxy)
            } update: { content in
                guard let screen = content.entities.first(where: { $0.name == Self.name }) as? ModelEntity else { return }
                fit(screen, in: content, proxy: proxy)
            }
        }
    }

    private static let name = "screen"

    @MainActor
    private func fit(_ screen: ModelEntity, in content: RealityViewContent, proxy: GeometryProxy3D) {
        let box = content.convert(proxy.frame(in: .local), from: .local, to: content)
        var width = box.extents.x
        var height = box.extents.y
        guard width > 0, height > 0 else { return }
        if width / height > Float(aspect) {
            width = height * Float(aspect)
        } else {
            height = width / Float(aspect)
        }
        guard let radius = curve.radius(forHeight: height) else { return }
        // At the window's plane, which is the back of the room a window gives its content.
        screen.position = [box.center.x, box.center.y, box.min.z]
        let wanted = "\(width) \(height) \(radius)"
        guard built.mesh != wanted || built.surface !== surface || screen.model == nil else { return }
        do {
            screen.model = ModelComponent(mesh: try CurvedSurface.mesh(width: width, height: height, radius: radius),
                                          materials: [surface.material])
            built.mesh = wanted
            built.surface = surface
            #if DEBUG
            NSLog("[Pythia debug] curved screen %.3f x %.3f m, radius %.2f m, view box z %.3f to %.3f",
                  width, height, radius, box.min.z, box.max.z)
            #endif
        } catch {
            NSLog("[Pythia] the curved screen could not be built: %@", error.localizedDescription)
        }
    }
}

#if DEBUG
/// A made-up moving picture for looking at the curved screen without a PC: corners named, a
/// grid, and a bar that travels. Fed to the same renderer the decoder feeds.
@MainActor
final class CurvedTestPattern {
    private var timer: Timer?
    private var frame = 0
    private var refused = false

    func start(on renderer: AVSampleBufferVideoRenderer, aspect: CGFloat) {
        stop()
        let width = StandInPicture.image == nil ? 1280 : 1920
        let height = max(2, Int((CGFloat(width) / aspect).rounded()) / 2 * 2)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let sample = self.sample(width: width, height: height) else { return }
                if let refusal = VideoDecoderRenderer.enqueue(sample, on: renderer), !self.refused {
                    self.refused = true
                    NSLog("[Pythia debug] the surface renderer refused a frame: %@", refusal)
                }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func sample(width: Int, height: Int) -> CMSampleBuffer? {
        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &made) == kCVReturnSuccess,
              let buffer = made else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                   bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            // Drawn with the origin at the top left, as the picture is read.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            if let still = StandInPicture.image {
                // A game's picture (`-pythia.debug.picture`), filling the screen as it would.
                let scale = max(CGFloat(width) / still.size.width, CGFloat(height) / still.size.height)
                let size = CGSize(width: still.size.width * scale, height: still.size.height * scale)
                still.draw(in: CGRect(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
                                      width: size.width, height: size.height))
            } else {
            UIColor(red: 0.07, green: 0.10, blue: 0.16, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor(white: 1, alpha: 0.35).setFill()
            for x in stride(from: 0, through: width, by: 80) { UIRectFill(CGRect(x: x, y: 0, width: 2, height: height)) }
            for y in stride(from: 0, through: height, by: 80) { UIRectFill(CGRect(x: 0, y: y, width: width, height: 2)) }
            UIColor.systemOrange.setFill()
            UIRectFill(CGRect(x: (frame * 16) % width, y: 0, width: 12, height: height))
            UIColor.white.setStroke()
            let border = UIBezierPath(rect: CGRect(x: 4, y: 4, width: width - 8, height: height - 8))
            border.lineWidth = 8
            border.stroke()
            let text: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.white]
            ("TOP LEFT" as NSString).draw(at: CGPoint(x: 28, y: 22), withAttributes: text)
            let last = "BOTTOM RIGHT" as NSString
            let size = last.size(withAttributes: text)
            last.draw(at: CGPoint(x: CGFloat(width) - size.width - 28, y: CGFloat(height) - size.height - 22), withAttributes: text)
            ("frame \(frame)" as NSString).draw(at: CGPoint(x: CGFloat(width) / 2 - 90, y: CGFloat(height) / 2 - 26), withAttributes: text)
            }
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        frame += 1

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 10),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return sample
    }
}
#endif
