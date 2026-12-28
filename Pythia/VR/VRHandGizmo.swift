//
//  VRHandGizmo.swift
//  Pythia
//
//  The gizmo on the wearer's own hand, inside the VR space: three rings, three
//  arrows and the held thing itself, in glass, around the fist of the hand being
//  set. It shows what the numbers do where they act, and it can be worked there:
//  the other hand pinches a ring and turns it, an arrow and pulls it, or the held
//  thing and moves it.
//
//  How it is touched matters. The first version asked the system for drags on
//  the rings; inside the system's VR space those came through wildly or not at
//  all, so for a time the rings were only shown and the dragging was done on a
//  flat picture (VRHoldRings, still there). Now nothing is asked of the system:
//  Pythia follows both hands already, so it sees for itself where the other
//  hand's thumb and first finger are, whether they are closed, and what they are
//  closed on. The game gets nothing from the hands while this page is open.
//

import ARKit
import RealityKit
import SwiftUI

/// One hand's gizmo. `root` is the middle of the fist, with the axes of a pistol held upright
/// (VRHandFrame): x outward for the right hand, y toward the thumb, z toward the wrist.
@MainActor
final class VRHandGizmoRig {
    let side: Float
    let root = Entity()
    /// Where the words about the part in hand stand: above the gizmo.
    let wordsPlace = Entity()
    private let shift = Entity()
    private let yawNode = Entity()
    private let pitchNode = Entity()
    private let rollNode = Entity()
    private var models: [VRGizmoPart: [ModelEntity]] = [:]
    private(set) var values = VRHandValues()

    /// This is the hand being adjusted, and the wearer wants the gizmo on it.
    var wanted = false { didSet { enable() } }
    /// The hand is in view.
    var tracked = false { didSet { enable() } }

    private func enable() {
        root.isEnabled = wanted && tracked
        if !root.isEnabled { letGo() }
    }

    // The measures, in metres. By axis: red, green, blue; nested so the rings can be told apart
    // (the same as in the flat picture).
    static let ringRadius: [Float] = [0.088, 0.095, 0.081]
    private static let ringTube: Float = 0.0026
    /// An arrow stands clear of the rings: its rod, then its head.
    private static let arrowFrom: Float = 0.112
    private static let arrowRod: Float = 0.040
    private static let arrowHead: Float = 0.020
    /// The held thing, in its own frame: a barrel along -z over a grip along y.
    private static let barrel: (from: SIMD3<Float>, to: SIMD3<Float>, radius: Float) = ([0, 0.030, 0.014], [0, 0.030, -0.124], 0.0058)
    private static let grip: (from: SIMD3<Float>, to: SIMD3<Float>, radius: Float) = ([0, -0.044, 0.012], [0, 0.030, 0.012], 0.0088)

    init(side: Float) {
        self.side = side
        root.isEnabled = false
        root.addChild(shift)
        shift.addChild(yawNode)
        yawNode.addChild(pitchNode)
        pitchNode.addChild(rollNode)
        // Clear of the arrow that points toward the thumb.
        wordsPlace.position = [0, 0.205, 0]
        root.addChild(wordsPlace)

        // Gimbal rings: green is fixed, red turns with green, blue with both, so that each ring is
        // exactly one of the three numbers.
        add(.ring(1), to: shift, Self.ring(axis: 1))
        add(.ring(0), to: yawNode, Self.ring(axis: 0))
        add(.ring(2), to: pitchNode, Self.ring(axis: 2))
        for axis in 0..<3 {
            for piece in arrow(axis: axis) { add(.arrow(axis), to: shift, piece) }
        }
        for piece in Self.held() { add(.body, to: rollNode, piece) }
        // One group, drawn nearest first: glass seen through glass stays clean, with no part
        // showing its own far side through itself.
        let group = ModelSortGroup(depthPass: .prePass)
        for (part, pieces) in models {
            for piece in pieces {
                piece.model?.materials = [VRGizmoParts.glass(part, .rest)]
                piece.components.set(ModelSortGroupComponent(group: group, order: 0))
            }
        }
        Task { await VRGizmoParts.light(root) }
    }

    private func add(_ part: VRGizmoPart, to parent: Entity, _ piece: ModelEntity) {
        parent.addChild(piece)
        models[part, default: []].append(piece)
    }

    func show(_ values: VRHandValues) {
        self.values = values
        shift.position = Self.shifted(values, side)
        yawNode.orientation = simd_quatf(angle: Self.yaw(values, side), axis: [0, 1, 0])
        pitchNode.orientation = simd_quatf(angle: Self.pitch(values), axis: [1, 0, 0])
        rollNode.orientation = simd_quatf(angle: Self.roll(values, side), axis: [0, 0, 1])
    }

    private static let degrees = Float.pi / 180
    private static func shifted(_ v: VRHandValues, _ side: Float) -> SIMD3<Float> {
        [Float(v.x) / 100 * side, Float(v.y) / 100, Float(v.z) / 100]
    }
    private static func yaw(_ v: VRHandValues, _ side: Float) -> Float { Float(v.yaw) * degrees * side }
    private static func pitch(_ v: VRHandValues) -> Float { Float(v.pitch) * degrees }
    private static func roll(_ v: VRHandValues, _ side: Float) -> Float { Float(v.roll) * degrees * side }

    // MARK: Parts

    private static func ring(axis: Int) -> ModelEntity {
        let ring = ModelEntity(mesh: VRGizmoParts.ring(radius: ringRadius[axis], tube: ringTube), materials: [])
        // The mesh lies around y.
        switch axis {
        case 0: ring.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        case 2: ring.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        default: break
        }
        return ring
    }

    /// Which way an arrow points: outward (the other way on the left hand), toward the thumb, and
    /// along the barrel. (Toward the wrist it would stand in the wearer's own arm; the number it
    /// moves is the same, counted the other way.)
    private func arrowWay(_ axis: Int) -> SIMD3<Float> {
        switch axis {
        case 0: return [side, 0, 0]
        case 1: return [0, 1, 0]
        default: return [0, 0, -1]
        }
    }

    private func arrow(axis: Int) -> [ModelEntity] {
        let way = arrowWay(axis)
        let turn = simd_quatf(from: [0, 1, 0], to: way)
        let rod = ModelEntity(mesh: VRGizmoParts.capsule(radius: 0.0020, length: Self.arrowRod), materials: [])
        rod.position = way * (Self.arrowFrom + Self.arrowRod / 2)
        rod.orientation = turn
        let head = ModelEntity(mesh: VRGizmoParts.head(radius: 0.0068, length: Self.arrowHead), materials: [])
        head.position = way * (Self.arrowFrom + Self.arrowRod - 0.002)
        head.orientation = turn
        return [rod, head]
    }

    /// The held thing, as plainly as it can be said in glass: where it points and where it is
    /// gripped. A slim grip, widening a little to the hand; a barrel that narrows to a bead at the
    /// muzzle, so that which end is the front is never in doubt.
    private static func held() -> [ModelEntity] {
        /// A rod from one point to another that goes from one width to another, round at both ends.
        func rod(from: SIMD3<Float>, to: SIMD3<Float>, radius start: Float, to end: Float) -> ModelEntity {
            let length = simd_length(to - from)
            var profile: [SIMD2<Float>] = []
            let steps = 10
            for s in 0...steps {
                let a = Float(s) / Float(steps) * .pi / 2
                profile.append([start * sin(a), -start * cos(a)])
            }
            for s in 1..<steps {
                let t = Float(s) / Float(steps)
                // Eased, so the narrowing has no corner at either end.
                let eased = t * t * (3 - 2 * t)
                profile.append([start + (end - start) * eased, length * t])
            }
            for s in 0...steps {
                let a = Float(s) / Float(steps) * .pi / 2
                profile.append([end * cos(a), length + end * sin(a)])
            }
            let rod = ModelEntity(mesh: VRGizmoParts.lathe(profile, around: 48), materials: [])
            rod.position = from
            rod.orientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(to - from))
            return rod
        }
        let bead = ModelEntity(mesh: .generateSphere(radius: 0.0082), materials: [])
        bead.position = barrel.to
        return [rod(from: grip.from, to: grip.to, radius: grip.radius * 0.86, to: grip.radius * 1.08),
                rod(from: barrel.from, to: barrel.to, radius: barrel.radius * 1.18, to: barrel.radius * 0.72),
                bead]
    }

    // MARK: The other hand

    /// The part the other hand's fingers are near, and the part they have closed on.
    private(set) var near: VRGizmoPart?
    private(set) var heldPart: VRGizmoPart?
    private var grab: (values: VRHandValues, point: SIMD3<Float>, angle: Float, turned: Float)?
    private var fingersWereOpen = false
    private var smoothed: SIMD3<Float>?

    /// How near a part the fingers have to be to light it and to take it.
    private static let reach: Float = 0.024
    /// Thumb and first finger closer than this have closed; further apart than the second, let go.
    private static let closed: Float = 0.016
    private static let open: Float = 0.032

    /// What to say beside the gizmo: the part near the fingers, or the part in them with its number.
    var words: String? {
        if let part = heldPart {
            switch part {
            case .ring(0): return "\(part.title) \(Self.number(values.pitch))°"
            case .ring(1): return "\(part.title) \(Self.number(values.yaw))°"
            case .ring: return "\(part.title) \(Self.number(values.roll))°"
            case .arrow(0): return "\(part.title) \(Self.number(values.x)) cm"
            case .arrow(1): return "\(part.title) \(Self.number(values.y)) cm"
            case .arrow: return "\(part.title) \(Self.number(values.z)) cm"
            case .body: return "Move"
            }
        }
        return near?.title
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    func letGo() {
        guard near != nil || heldPart != nil || grab != nil else { return }
        near = nil
        heldPart = nil
        grab = nil
        smoothed = nil
        fingersWereOpen = false
        restyle()
    }

    /// The other hand, as it now is: `point` is the middle between its thumb's tip and its first
    /// finger's tip, in this gizmo's own frame (nil when that hand is not seen), `gap` how far
    /// apart the two tips are. Answers with new numbers while a part is being moved.
    ///
    /// A part is taken by closing the fingers on it, having come to it open: a hand that passes
    /// through already closed takes nothing.
    func reach(at point: SIMD3<Float>?, gap: Float) -> VRHandValues? {
        guard wanted, tracked, let point else {
            letGo()
            return nil
        }
        // The tips shake a little, more so when one hand is close to the other.
        let p = smoothed.map { $0 + (point - $0) * 0.55 } ?? point
        smoothed = p

        if let part = heldPart, var held = grab {
            guard gap < Self.open else {
                heldPart = nil
                grab = nil
                fingersWereOpen = true
                near = nearest(to: p, among: values)?.part
                restyle()
                return nil
            }
            var next = held.values
            switch part {
            case .ring(let axis):
                let now = Self.angle(Self.inRing(p, axis, held.values, side), axis)
                held.turned += Self.wrapped(now - held.angle)
                held.angle = now
                grab = held
                let turned = Double(held.turned / Self.degrees)
                switch axis {
                case 0: next.pitch += turned
                case 1: next.yaw += turned * Double(side)
                default: next.roll += turned * Double(side)
                }
            case .arrow(let axis):
                let moved = Double(simd_dot(p - held.point, arrowWay(axis))) * 100
                switch axis {
                case 0: next.x += moved
                case 1: next.y += moved
                default: next.z -= moved          // its arrow points along the barrel, the number toward the wrist
                }
            case .body:
                let moved = p - held.point
                next.x += Double(moved.x * side) * 100
                next.y += Double(moved.y) * 100
                next.z += Double(moved.z) * 100
            }
            next.tidy()
            guard next != values else { return nil }
            show(next)
            return next
        }

        let found = nearest(to: p, among: values)
        let was = near
        near = found?.part
        if gap < Self.closed {
            if fingersWereOpen, let part = near {
                heldPart = part
                var angle: Float = 0
                if case .ring(let axis) = part { angle = Self.angle(Self.inRing(p, axis, values, side), axis) }
                grab = (values, p, angle, 0)
            }
            fingersWereOpen = false
        } else if gap > Self.closed * 1.25 {
            fingersWereOpen = true
        }
        if near != was || heldPart != nil { restyle() }
        return nil
    }

    private func restyle() {
        for (part, pieces) in models {
            let state: VRGizmoState = part == heldPart ? .held : part == near && heldPart == nil ? .near : .rest
            let glass = VRGizmoParts.glass(part, state)
            for piece in pieces {
                piece.model?.materials = [glass]
            }
        }
    }

    // MARK: Where things are (the sums)

    private static func wrapped(_ angle: Float) -> Float {
        var a = angle
        while a > .pi { a -= 2 * .pi }
        while a < -.pi { a += 2 * .pi }
        return a
    }

    /// A point of the gizmo's frame, seen from the frame a ring lies in: the fixed one for the
    /// green ring, turned with green for the red, with both for the blue.
    static func inRing(_ p: SIMD3<Float>, _ axis: Int, _ v: VRHandValues, _ side: Float) -> SIMD3<Float> {
        var q = p - shifted(v, side)
        if axis != 1 { q = simd_quatf(angle: -yaw(v, side), axis: [0, 1, 0]).act(q) }
        if axis == 2 { q = simd_quatf(angle: -pitch(v), axis: [1, 0, 0]).act(q) }
        return q
    }

    /// How far round its ring a point is, counted the way the ring's own number turns it.
    static func angle(_ q: SIMD3<Float>, _ axis: Int) -> Float {
        switch axis {
        case 0: return atan2(q.z, q.y)
        case 1: return atan2(q.x, q.z)
        default: return atan2(q.y, q.x)
        }
    }

    private static func distance(_ p: SIMD3<Float>, toLineFrom a: SIMD3<Float>, to b: SIMD3<Float>) -> Float {
        let ab = b - a
        let t = max(0, min(1, simd_dot(p - a, ab) / max(simd_length_squared(ab), 1e-12)))
        return simd_length(p - (a + ab * t))
    }

    /// How far a point is from each part's surface, and which is nearest within reach.
    func nearest(to p: SIMD3<Float>, among v: VRHandValues) -> (part: VRGizmoPart, distance: Float)? {
        var best: (part: VRGizmoPart, distance: Float)?
        func offer(_ part: VRGizmoPart, _ distance: Float) {
            if distance < (best?.distance ?? Self.reach) { best = (part, distance) }
        }
        for axis in 0..<3 {
            let q = Self.inRing(p, axis, v, side)
            let out = q[axis]
            var flat = q
            flat[axis] = 0
            offer(.ring(axis), hypot(simd_length(flat) - Self.ringRadius[axis], out) - Self.ringTube)
            let way = arrowWay(axis)
            let from = Self.shifted(v, side) + way * Self.arrowFrom
            offer(.arrow(axis), Self.distance(p, toLineFrom: from, to: from + way * (Self.arrowRod + Self.arrowHead)) - 0.006)
        }
        // The held thing turns with all three rings.
        var q = Self.inRing(p, 2, v, side)
        q = simd_quatf(angle: -Self.roll(v, side), axis: [0, 0, 1]).act(q)
        offer(.body, min(Self.distance(q, toLineFrom: Self.barrel.from, to: Self.barrel.to) - Self.barrel.radius,
                         Self.distance(q, toLineFrom: Self.grip.from, to: Self.grip.to) - Self.grip.radius))
        return best
    }

    /// A point on a part, in the gizmo's frame: where a hand would take it. For trying the sums
    /// without hands (`-pythia.debug.gizmo3D`).
    func handhold(on part: VRGizmoPart, turnedBy angle: Float = 0, movedBy metres: Float = 0) -> SIMD3<Float> {
        let v = values
        let at = Self.shifted(v, side)
        switch part {
        case .ring(let axis):
            let r = Self.ringRadius[axis]
            // A point on the ring in its own frame, a little round from where it starts, then out
            // into the gizmo's frame.
            let a = angle + 0.6
            var q: SIMD3<Float>
            switch axis {
            case 0: q = [0, r * cos(a), r * sin(a)]
            case 1: q = [r * sin(a), 0, r * cos(a)]
            default: q = [r * cos(a), r * sin(a), 0]
            }
            if axis == 2 { q = simd_quatf(angle: Self.pitch(v), axis: [1, 0, 0]).act(q) }
            if axis != 1 { q = simd_quatf(angle: Self.yaw(v, side), axis: [0, 1, 0]).act(q) }
            return q + at
        case .arrow(let axis):
            return at + arrowWay(axis) * (Self.arrowFrom + Self.arrowRod + metres)
        case .body:
            let turn = simd_quatf(angle: Self.yaw(v, side), axis: [0, 1, 0]) * simd_quatf(angle: Self.pitch(v), axis: [1, 0, 0])
                * simd_quatf(angle: Self.roll(v, side), axis: [0, 0, 1])
            return at + turn.act((Self.barrel.from + Self.barrel.to) / 2) + SIMD3<Float>(metres, metres / 2, 0)
        }
    }
}

/// The thumbstick pad on the back of one hand, made visible: a ring where the stick's reach ends, and a
/// knob that follows the other hand's index finger while it drags there. The PC works the stick out for
/// itself from the same hands (the driver's "pad on the back of the hand"); this is only the picture of
/// it, with the same measures, so the wearer can see where to put the finger and how far it has gone.
@MainActor
final class VRStickPad {
    /// Lies on the back of the hand: x to the right as the wearer sees it, y away from the skin, -z
    /// toward the fingers.
    let root = Entity()
    private let knob: ModelEntity

    var wanted = false { didSet { root.isEnabled = wanted && tracked } }
    var tracked = false { didSet { root.isEnabled = wanted && tracked } }

    // The driver's measures (metres).
    private static let touch: Float = 0.02
    private static let lift: Float = 0.045
    private static let pad: Float = 0.06
    private static let full: Float = 0.03
    private static let palmRadius: Float = 0.018
    private static let fingerRadius: Float = 0.007

    private var held = false
    private var start = SIMD2<Float>(0, 0)

    init() {
        let white = VRGizmoParts.flat(UIColor(white: 1, alpha: 0.55))
        let mesh = VRGizmoParts.ring(radius: Self.full, tube: 0.0012, around: 96, across: 8)
        root.addChild(ModelEntity(mesh: mesh, materials: [white]))
        root.addChild(ModelEntity(mesh: .generateSphere(radius: 0.0022), materials: [white]))
        knob = ModelEntity(mesh: .generateSphere(radius: 0.006),
                           materials: [VRGizmoParts.flat(UIColor(white: 1, alpha: 1))])
        knob.isEnabled = false
        root.addChild(knob)
        root.isEnabled = false
    }

    /// Puts the pad on this hand and the knob under the other hand's fingertip, if it is touching.
    func place(on hand: VRHandPoints, isLeft: Bool, finger: SIMD3<Float>?) {
        let up = hand.middleKnuckle - hand.wrist
        var out = cross(up, hand.indexKnuckle - hand.littleKnuckle)
        if isLeft { out = -out }
        guard length(up) > 0.01, length(out) > 1e-6 else {
            tracked = false
            return
        }
        let y = normalize(out)
        let z = -normalize(up)
        let x = cross(y, z)
        let middle = hand.palm + y * Self.palmRadius
        root.setTransformMatrix(simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(middle, 1))),
                                relativeTo: nil)
        tracked = true

        var touching = false
        var at = SIMD2<Float>(0, 0)
        if let finger {
            let reach = finger - hand.palm
            let height = dot(reach, y) - Self.palmRadius - Self.fingerRadius
            at = [dot(reach, x), dot(reach, -z)]
            let away = length(at)
            touching = held ? height < Self.lift && away < Self.pad + 0.03
                            : height < Self.touch && height > -0.04 && away < Self.pad
        }
        if touching && !held { start = at }
        held = touching
        knob.isEnabled = held
        if held {
            var dragged = at - start
            let far = length(dragged)
            if far > Self.full { dragged *= Self.full / far }
            knob.position = [dragged.x, 0.004, -dragged.y]
        }
    }
}

/// Where the joints that matter are, for one hand, in the room.
struct VRHandPoints {
    var wrist: SIMD3<Float>
    var middleKnuckle: SIMD3<Float>
    var indexKnuckle: SIMD3<Float>
    var littleKnuckle: SIMD3<Float>
    /// The middle of the palm's bones (ARKit has no such joint: halfway along the middle finger's
    /// hand bone, which is where the PC's "palm" joint is).
    var palm: SIMD3<Float>
    var indexTip: SIMD3<Float>
    var thumbTip: SIMD3<Float>
}

/// Both hands' rigs and pads, and the hand tracking that keeps them on the hands.
@MainActor
final class VRHandGizmoRigs {
    /// The ones in the VR space. Made once: an entity can only be in one place.
    static let inSpace = VRHandGizmoRigs()

    let right = VRHandGizmoRig(side: 1)
    let left = VRHandGizmoRig(side: -1)
    let rightPad = VRStickPad()
    let leftPad = VRStickPad()
    /// What Pythia's glance strip and panel hang on: the wearer's head, so they go where it goes.
    let hud: Entity = AnchorEntity(.head, trackingMode: .continuous)
    private var points: [HandAnchor.Chirality: VRHandPoints] = [:]

    /// Tells the panel which way the head faces, ten times a second, until the task is cancelled.
    /// It is the head that brings its button up, by looking up: an app is never told about the eyes.
    func watchHead() async {
        guard WorldTrackingProvider.isSupported else {
            VRHud.shared.headCannotBeFollowed()
            return
        }
        let session = ARKitSession()
        let world = WorldTrackingProvider()
        do {
            try await session.run([world])
        } catch {
            VRHud.shared.headCannotBeFollowed()
            TestLog.send("VR PANEL\nThe head cannot be followed: \(error.localizedDescription)", toHostAt: VRHandAdjust.address, always: true)
            return
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            guard let device = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), device.isTracked else { continue }
            let pose = device.originFromAnchorTransform
            // The device looks along its own -z.
            VRHud.shared.head(facing: -SIMD3<Float>(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z))
        }
        session.stop()
    }

    /// The words beside the gizmo (one view, moved to the hand that has the gizmo).
    var words: Entity?

    /// Each hand shows its own numbers; only the hand being adjusted is drawn.
    func show(right rightValues: VRHandValues, left leftValues: VRHandValues, on hand: VRHand?, pads: Bool) {
        right.show(rightValues)
        left.show(leftValues)
        right.wanted = hand == .right
        left.wanted = hand == .left
        if let words {
            let place = hand == .left ? left.wordsPlace : right.wordsPlace
            if words.parent != place { place.addChild(words) }
        }
        rightPad.wanted = pads
        leftPad.wanted = pads
    }

    /// The other hand at the gizmo: what its thumb and first finger are near, whether they have
    /// closed on it, and where they have taken it since. A change goes to the PC as any other does.
    private func work(_ hands: VRHandAdjust) {
        let setting: VRHand? = hands.isAdjusting && hands.showsRingsOnHand ? hands.hand : nil
        for hand in VRHand.allCases where hand != setting {
            (hand == .right ? right : left).letGo()
        }
        guard let setting else {
            if hands.gizmoWords != nil { hands.gizmoWords = nil }
            return
        }
        let rig = setting == .right ? right : left
        if rig.tracked, let other = points[setting == .right ? .left : .right] {
            let between = (other.indexTip + other.thumbTip) / 2
            let here = rig.root.convert(position: between, from: nil)
            if let next = rig.reach(at: here, gap: simd_distance(other.indexTip, other.thumbTip)) {
                hands.change { $0 = next }
            }
        } else {
            _ = rig.reach(at: nil, gap: 1)
        }
        let words = rig.words
        if hands.gizmoWords != words { hands.gizmoWords = words }
    }

    /// Keeps the rigs and pads on the hands until the task is cancelled.
    func followHands() async {
        let all = [right, left]
        let pads = [rightPad, leftPad]
        func lost() {
            all.forEach { $0.tracked = false }
            pads.forEach { $0.tracked = false }
            points = [:]
            VRHandAdjust.shared.gizmoWords = nil
        }
        lost()
        let hands = VRHandAdjust.shared
        func say(_ words: String, problem: Bool) {
            hands.ringsNote = problem ? words : nil
            TestLog.send("VR RINGS\n" + words, toHostAt: VRHandAdjust.address, always: true)
        }
        guard HandTrackingProvider.isSupported else {
            return say("Hand tracking is not there for the rings on this device.", problem: true)
        }
        let session = ARKitSession()
        let provider = HandTrackingProvider()
        do {
            try await session.run([provider])
        } catch {
            return say("Pythia may not follow your hands. Allow it in Settings, Apps, Pythia.", problem: true)
        }
        say("Following hands for the rings and pads.", problem: false)
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            let isLeft = anchor.chirality == .left
            let rig = isLeft ? left : right
            let pad = isLeft ? leftPad : rightPad
            guard anchor.isTracked, let skeleton = anchor.handSkeleton else {
                rig.tracked = false
                pad.tracked = false
                points[anchor.chirality] = nil
                continue
            }
            func position(_ name: HandSkeleton.JointName) -> SIMD3<Float> {
                let joint = anchor.originFromAnchorTransform * skeleton.joint(name).anchorFromJointTransform
                return [joint.columns.3.x, joint.columns.3.y, joint.columns.3.z]
            }
            let here = VRHandPoints(wrist: position(.wrist),
                                    middleKnuckle: position(.middleFingerKnuckle),
                                    indexKnuckle: position(.indexFingerKnuckle),
                                    littleKnuckle: position(.littleFingerKnuckle),
                                    palm: (position(.middleFingerMetacarpal) + position(.middleFingerKnuckle)) / 2,
                                    indexTip: position(.indexFingerTip),
                                    thumbTip: position(.thumbTip))
            points[anchor.chirality] = here

            if let wrist = VRHandFrame.wrist(at: here.wrist, middleKnuckle: here.middleKnuckle,
                                             indexKnuckle: here.indexKnuckle, littleKnuckle: here.littleKnuckle,
                                             isLeft: isLeft) {
                rig.root.setTransformMatrix(wrist * VRHandFrame.fist(side: rig.side), relativeTo: nil)
                rig.tracked = true
            }
            work(hands)
            // Each pad is worked by the other hand's index finger.
            pad.place(on: here, isLeft: isLeft, finger: points[isLeft ? .right : .left]?.indexTip)
            if let other = points[isLeft ? .right : .left] {
                (isLeft ? rightPad : leftPad).place(on: other, isLeft: !isLeft, finger: here.indexTip)
            }
        }
        session.stop()
        lost()
    }
}

/// What Pythia draws inside the VR space: the rings on the hand being adjusted (nothing unless the
/// hold page is open and asks for them), the stick pads on the backs of the hands, and, on the
/// wearer's head, its glance strip and panel (VRHud).
struct VRHandGizmoView: View {
    let rigs: VRHandGizmoRigs
    /// Ends the VR session. Nil where there is none to end.
    var leave: (() -> Void)?

    /// Whether the panel is wanted at all (VR settings).
    @AppStorage(VRTest.showBarKey) private var showsBar = true
    /// Whether the thumbstick pads are drawn on the backs of the hands.
    @AppStorage(VRTest.showPadsKey) private var showsPads = true
    private let hands = VRHandAdjust.shared
    private let hud = VRHud.shared

    var body: some View {
        let right = hands.right
        let left = hands.left
        let wanted = hands.isAdjusting && hands.showsRingsOnHand
        let hand = wanted ? hands.hand : nil
        // The pads are a bare hand's thumbstick: with controllers in the hands there is nothing to draw.
        let pads = showsPads && !VRControllers.shared.inUse
        RealityView { content, attachments in
            content.add(rigs.right.root)
            content.add(rigs.left.root)
            content.add(rigs.rightPad.root)
            content.add(rigs.leftPad.root)
            // The rigs outlive this view; what was drawn for the VR space before this one does not.
            rigs.hud.children.removeAll()
            content.add(rigs.hud)
            if let glance = attachments.entity(for: "glance") {
                glance.name = "glance"
                glance.transform = VRHud.facingEyes(at: VRHud.glancePlace)
                rigs.hud.addChild(glance)
            }
            if let panel = attachments.entity(for: "panel") {
                panel.name = "panel"
                panel.transform = VRHud.facingEyes(at: VRHud.panelPlace)
                rigs.hud.addChild(panel)
            }
            if let words = attachments.entity(for: "words") {
                words.name = "words"
                // Turned to the eyes wherever the hand is.
                words.components.set(BillboardComponent())
                rigs.words = words
            }
            rigs.show(right: right, left: left, on: hand, pads: pads)
        } update: { _, _ in
            rigs.show(right: right, left: left, on: hand, pads: pads)
        } attachments: {
            Attachment(id: "glance") {
                if showsBar && !hud.isOpen {
                    VRHudGlance()
                }
            }
            Attachment(id: "panel") {
                if showsBar && hud.isOpen {
                    VRHudPanel(leave: leave)
                }
            }
            Attachment(id: "words") {
                VRGizmoWords(words: hands.gizmoWords)
            }
        }
        .onAppear { hud.showButton(for: 8) }
        .onDisappear { hud.close("VR closed") }
        .task(id: wanted || pads) {
            if wanted || pads { await rigs.followHands() }
        }
        .task(id: showsBar) {
            if showsBar { await rigs.watchHead() }
        }
        // Switched off in the library with the panel open: closed, or the game would go on getting
        // nothing from the hands with no panel to be seen.
        .onChange(of: showsBar) { _, shows in
            if !shows { hud.close("the HUD was switched off") }
        }
        // With controllers in the hands, the fingers are read here and sent to the PC, which gets
        // none for a hand that holds one (VRFingers).
        #if canImport(FoveatedStreaming)
        .task(id: VRControllers.shared.inUse) {
            if #available(visionOS 26.4, *), VRControllers.shared.inUse { await VRFingers.shared.run() }
        }
        #endif
    }
}

/// What the fingers are on, said beside the gizmo in the system's own glass: "Turn", and while a
/// part is being moved, "Turn 12.5°".
struct VRGizmoWords: View {
    let words: String?

    var body: some View {
        if let words {
            Text(words)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .glassBackgroundEffect(in: .capsule)
                .transition(.opacity)
        }
    }
}

#if DEBUG
/// `-pythia.debug.gizmo3D rest|near:ring1|held:ring0:40|held:arrow1:3|held:body:2`: the gizmo by
/// itself over the library window, for a look at it in the simulator, which has no hands. A part is
/// come to and taken through the same sums a hand goes through (`reach`), then turned by that many
/// degrees or moved by that many centimetres; the numbers it ends on are logged. `-pythia.debug.gizmoHand
/// left` shows the left hand's. Nothing is sent to a PC.
struct VRGizmoDebugView: View {
    let spec: String
    @State private var rig = VRHandGizmoRig(side: UserDefaults.standard.string(forKey: "pythia.debug.gizmoHand") == "left" ? -1 : 1)
    @State private var words: String?

    var body: some View {
        RealityView { content, attachments in
            rig.wanted = true
            rig.tracked = true
            var start = VRHandValues()
            start.pitch = 12
            start.yaw = -18
            start.roll = 8
            rig.show(start)
            // Seen from behind the hand, a little above and from the body's side, as in the flat picture.
            let stand = Entity()
            // Small and near the window: what stands far out of a window is cut off by the system.
            stand.scale = .init(repeating: 1.15)
            stand.orientation = simd_quatf(angle: 0.42, axis: [1, 0, 0]) * simd_quatf(angle: -0.55 * rig.side, axis: [0, 1, 0])
            stand.position = [0, -0.02, 0.07]
            stand.addChild(rig.root)
            content.add(stand)
            if let said = attachments.entity(for: "words") {
                said.components.set(BillboardComponent())
                rig.wordsPlace.addChild(said)
            }
            play()
        } attachments: {
            Attachment(id: "words") { VRGizmoWords(words: words) }
        }
        .frame(width: 640, height: 640)
        .allowsHitTesting(false)
    }

    private func play() {
        let asked = spec.split(separator: ":").map(String.init)
        guard asked.count >= 2 else { return }
        let part: VRGizmoPart
        switch asked[1] {
        case "ring0": part = .ring(0)
        case "ring1": part = .ring(1)
        case "ring2": part = .ring(2)
        case "arrow0": part = .arrow(0)
        case "arrow1": part = .arrow(1)
        case "arrow2": part = .arrow(2)
        default: part = .body
        }
        let amount = asked.count > 2 ? Float(asked[2]) ?? 0 : 0
        // The whole way is laid out before the first step: the numbers change as it is gone along.
        let steps = 16
        var way: [SIMD3<Float>] = []
        for step in 0...steps {
            let share = Float(step) / Float(steps)
            if case .ring = part {
                way.append(rig.handhold(on: part, turnedBy: amount * share * .pi / 180))
            } else {
                way.append(rig.handhold(on: part, movedBy: amount * share / 100))
            }
        }
        // Come to it with open fingers (several looks, as a hand gives many a second).
        for _ in 0..<8 { _ = rig.reach(at: way[0], gap: 0.05) }
        if asked[0] == "held" {
            for _ in 0..<4 { _ = rig.reach(at: way[0], gap: 0.008) }
            for point in way.dropFirst() {
                for _ in 0..<6 { _ = rig.reach(at: point, gap: 0.008) }
            }
        }
        words = rig.words
        let v = rig.values
        NSLog("[Pythia debug] gizmo3D %@: near %@, held %@, now pitch %.1f yaw %.1f roll %.1f x %.1f y %.1f z %.1f",
              spec, String(describing: rig.near), String(describing: rig.heldPart), v.pitch, v.yaw, v.roll, v.x, v.y, v.z)
    }
}
#endif
