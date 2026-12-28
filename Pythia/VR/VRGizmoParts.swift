//
//  VRGizmoParts.swift
//  Pythia
//
//  What the gizmo on a hand is made of: its shapes, its glass, and the light the
//  glass is seen in. The gizmo is VRHandGizmoRig; this is the workshop behind it.
//
//  The look is the system's own: clear glass with a soft colour in it, round
//  everywhere, lit from above, brighter under the fingers. Inside a VR game there
//  is no room to light it (the game fills the view), so it brings its own light:
//  a small made-up studio, the same wherever it is shown.
//

import RealityKit
import UIKit
import simd

/// A part of the gizmo that the other hand can take hold of.
enum VRGizmoPart: Hashable {
    /// A ring: 0 red (tilt), 1 green (turn), 2 blue (lean). Turns what is held about that axis.
    case ring(Int)
    /// An arrow: 0 outward, 1 toward the thumb, 2 along the barrel. Moves it along that line.
    case arrow(Int)
    /// The held thing itself: moves freely.
    case body

    /// What it changes, in the words of the panel's own steps.
    var title: String {
        switch self {
        case .ring(0): return "Tilt"
        case .ring(1): return "Turn"
        case .ring: return "Lean"
        case .arrow(0): return "Outward"
        case .arrow(1): return "Up"
        case .arrow: return "Back"
        case .body: return "Move"
        }
    }
}

/// How a part is shown: by itself, with the other hand's fingers near, or in them.
enum VRGizmoState: Hashable {
    case rest, near, held
}

@MainActor
enum VRGizmoParts {
    // MARK: Colour

    /// Red, green and blue for x, y and z, as 3D editors have them, in the softer tones the
    /// system uses for its own coloured glass. The held thing is clear.
    static func tint(_ part: VRGizmoPart) -> UIColor {
        switch part {
        case .ring(0), .arrow(0): return UIColor(red: 1.00, green: 0.42, blue: 0.46, alpha: 1)
        case .ring(1), .arrow(1): return UIColor(red: 0.42, green: 0.92, blue: 0.62, alpha: 1)
        case .ring, .arrow: return UIColor(red: 0.40, green: 0.72, blue: 1.00, alpha: 1)
        case .body: return UIColor(white: 0.97, alpha: 1)
        }
    }

    private static var glasses: [String: PhysicallyBasedMaterial] = [:]

    /// Glass with that colour in it. At rest it is mostly clear; near the fingers it fills with its
    /// colour and lights from inside, and in the fingers more so. It always gives a little light of
    /// its own, so that it can be seen in front of a dark game.
    static func glass(_ part: VRGizmoPart, _ state: VRGizmoState) -> PhysicallyBasedMaterial {
        let key = "\(part)-\(state)"
        if let made = glasses[key] { return made }
        let tint = tint(part)
        let (clear, glow): (Float, Float)
        switch state {
        case .rest: (clear, glow) = (part == .body ? 0.30 : 0.52, part == .body ? 0.06 : 0.24)
        case .near: (clear, glow) = (part == .body ? 0.55 : 0.80, part == .body ? 0.30 : 0.62)
        case .held: (clear, glow) = (part == .body ? 0.78 : 0.95, part == .body ? 0.55 : 1.05)
        }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint)
        material.roughness = 0.10
        material.metallic = 0.0
        material.specular = .init(floatLiteral: 1.0)
        material.clearcoat = .init(floatLiteral: 1.0)
        material.clearcoatRoughness = .init(floatLiteral: 0.03)
        material.emissiveColor = .init(color: tint)
        material.emissiveIntensity = glow
        material.blending = .transparent(opacity: .init(floatLiteral: clear))
        material.faceCulling = .back
        glasses[key] = material
        return material
    }

    /// One flat colour that takes no light: the stick pads' thin lines.
    static func flat(_ colour: UIColor) -> UnlitMaterial {
        var material = UnlitMaterial(color: colour)
        material.faceCulling = .none
        return material
    }

    // MARK: Shape

    /// A ring around the y axis, round in section.
    static func ring(radius: Float, tube: Float, around: Int = 144, across: Int = 20) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<around {
            let a = Float(i) / Float(around) * 2 * .pi
            let outward = SIMD3<Float>(cos(a), 0, sin(a))
            for j in 0..<across {
                let b = Float(j) / Float(across) * 2 * .pi
                let normal = outward * cos(b) + SIMD3<Float>(0, 1, 0) * sin(b)
                positions.append(outward * radius + normal * tube)
                normals.append(normal)
            }
        }
        for i in 0..<around {
            for j in 0..<across {
                let a = UInt32(i * across + j)
                let b = UInt32(((i + 1) % around) * across + j)
                let c = UInt32(((i + 1) % around) * across + (j + 1) % across)
                let d = UInt32(i * across + (j + 1) % across)
                // Outward faces: across the tube first, then along the ring.
                indices += [a, d, c, a, c, b]
            }
        }
        return mesh("ring", positions, normals, indices) ?? .generateSphere(radius: tube * 3)
    }

    /// A shape turned on a lathe about the y axis. `profile` runs from its foot to its head: each
    /// point is how far out, and how high. It starts and ends on the axis.
    static func lathe(_ profile: [SIMD2<Float>], around: Int = 40) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let count = profile.count
        for k in 0..<count {
            let before = profile[max(k - 1, 0)], after = profile[min(k + 1, count - 1)]
            let along = after - before
            // Outward of a line that climbs is to its right.
            var out = SIMD2<Float>(along.y, -along.x)
            if k == 0 { out = [0, -1] }
            if k == count - 1 { out = [0, 1] }
            out = simd_length(out) > 1e-9 ? simd_normalize(out) : [1, 0]
            for i in 0..<around {
                let a = Float(i) / Float(around) * 2 * .pi
                positions.append([profile[k].x * cos(a), profile[k].y, profile[k].x * sin(a)])
                normals.append(simd_normalize([out.x * cos(a), out.y, out.x * sin(a)]))
            }
        }
        for k in 0..<(count - 1) {
            for i in 0..<around {
                let a = UInt32(k * around + i)
                let b = UInt32(k * around + (i + 1) % around)
                let c = UInt32((k + 1) * around + (i + 1) % around)
                let d = UInt32((k + 1) * around + i)
                indices += [a, d, c, a, c, b]
            }
        }
        return mesh("turned", positions, normals, indices) ?? .generateSphere(radius: 0.01)
    }

    /// A rod with round ends along y, its middle at the origin. `length` is from end to end.
    static func capsule(radius: Float, length: Float) -> MeshResource {
        let half = max(length / 2 - radius, 0)
        var profile: [SIMD2<Float>] = []
        let steps = 10
        for s in 0...steps {
            let a = Float(s) / Float(steps) * .pi / 2
            profile.append([radius * sin(a), -half - radius * cos(a)])
        }
        for s in 0...steps {
            let a = Float(s) / Float(steps) * .pi / 2
            profile.append([radius * cos(a), half + radius * sin(a)])
        }
        return lathe(profile)
    }

    /// An arrow's head along +y: a cone with a round tip and a round shoulder, its foot at the origin.
    static func head(radius: Float, length: Float) -> MeshResource {
        let tip = radius * 0.34, shoulder = radius * 0.5
        var profile: [SIMD2<Float>] = [[0, 0]]
        let steps = 8
        // The shoulder: a quarter round at the foot's rim.
        for s in 0...steps {
            let a = Float(s) / Float(steps) * .pi / 2
            profile.append([radius - shoulder + shoulder * sin(a), shoulder - shoulder * cos(a)])
        }
        // The flank runs straight to where the tip's round begins.
        let slope = atan2(radius - tip, length - shoulder - tip)       // how far the flank leans in
        for s in 0...steps {
            let a = slope + (Float.pi / 2 - slope) * Float(s) / Float(steps)
            profile.append([tip * cos(a), length - tip + tip * sin(a)])
        }
        return lathe(profile)
    }

    private static func mesh(_ name: String, _ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>], _ indices: [UInt32]) -> MeshResource? {
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    // MARK: Light

    private static var studio: EnvironmentResource?
    private static var studioTried = false

    /// The light the glass is seen in: bright above, dim below, and two long lamps for the lines of
    /// light along a rod. Made once. Nil where it cannot be made; the glass then takes the room's.
    static func light() async -> EnvironmentResource? {
        if studioTried { return studio }
        studioTried = true
        let size = CGSize(width: 512, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let space = CGColorSpaceCreateDeviceRGB()
            let greys: [CGFloat] = [0.92, 0.92, 0.95, 1, 0.42, 0.44, 0.48, 1, 0.07, 0.07, 0.08, 1]
            if let sky = CGGradient(colorSpace: space, colorComponents: greys, locations: [0, 0.5, 1], count: 3) {
                context.cgContext.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            // Two lamps, high and to either side of where the wearer looks.
            UIColor.white.setFill()
            for x in [size.width * 0.16, size.width * 0.66] {
                UIBezierPath(roundedRect: CGRect(x: x, y: size.height * 0.10, width: size.width * 0.17, height: size.height * 0.16),
                             cornerRadius: 12).fill()
            }
        }
        guard let image = picture.cgImage else { return nil }
        studio = try? await EnvironmentResource(equirectangular: image)
        return studio
    }

    /// Has everything under `root` take the studio's light in place of the room's.
    static func light(_ root: Entity) async {
        guard let studio = await light() else { return }
        root.components.set(ImageBasedLightComponent(source: .single(studio), intensityExponent: 0.6))
        func take(_ entity: Entity) {
            if entity is ModelEntity {
                entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: root))
            }
            entity.children.forEach(take)
        }
        take(root)
    }
}
