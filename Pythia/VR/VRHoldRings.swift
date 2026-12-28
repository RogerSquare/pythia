//
//  VRHoldRings.swift
//  Pythia
//
//  Setting how a bare hand holds the game's gun or tool, one hand at a time: a
//  picture of the hand with three rings to turn the held thing (red, green and
//  blue, as in a 3D editor) and three arrows to move it, and fine steps beside
//  it. A change goes to the PC at once, and the game's own gun follows in the
//  wearer's real hand. It is a page of Pythia's panel in VR (VRHud); it was a
//  window of its own before that.
//
//  The picture is flat and the drag is an ordinary one on an ordinary view: the
//  first try put rings that could be dragged on the hands themselves, inside the
//  VR space, and there the drags came through wildly or not at all.
//

import SwiftUI
import simd

/// What a drag in the picture took hold of. Axes: 0 x, 1 y, 2 z.
enum VRGizmoHandle: Equatable {
    /// A ring: 0 red (tilt), 1 green (turn), 2 blue (lean).
    case turn(Int)
    /// An arrow: 0 outward, 1 toward the thumb, 2 toward the wrist.
    case shift(Int)
}

/// The picture of one hand's rings at a given size: where everything is, what a point is over, and
/// what a drag does. No drawing state in here, so the sums can be followed (and tried) by themselves.
///
/// Drawn in the fist's own frame: x outward for the right hand, y toward the thumb, z toward the
/// wrist, metres. The rings are gimbal rings: the green one is fixed, the red one turns with green,
/// the blue one with both, so each ring is exactly one of the three numbers.
struct VRGizmoSketch {
    let side: Float
    let values: VRHandValues
    let size: CGSize

    /// By axis: red, green, blue. Nested so they can be told apart.
    static let ringRadius: [Float] = [0.088, 0.095, 0.081]
    /// How near a ring or an arrow a drag has to start, in points.
    static let reach: CGFloat = 28

    // MARK: The view: from behind the hand, a little above and from the body's side.

    private var view: simd_quatf {
        simd_quatf(angle: -.pi / 6 * side, axis: [0, 1, 0]) * simd_quatf(angle: -25 * .pi / 180, axis: [1, 0, 0])
    }
    private var rightward: SIMD3<Float> { view.act([1, 0, 0]) }
    private var upward: SIMD3<Float> { view.act([0, 1, 0]) }
    private var nearward: SIMD3<Float> { view.act([0, 0, 1]) }

    /// Points to a metre.
    var scale: CGFloat { min(size.width, size.height) / 0.39 }
    private var centre: CGPoint { CGPoint(x: size.width / 2, y: size.height * 0.46) }

    func point(_ p: SIMD3<Float>) -> CGPoint {
        CGPoint(x: centre.x + CGFloat(dot(p, rightward)) * scale, y: centre.y - CGFloat(dot(p, upward)) * scale)
    }

    /// A direction on the page, in points for each metre (or each radian) of it.
    func onPage(_ v: SIMD3<Float>) -> SIMD2<Float> {
        [dot(v, rightward) * Float(scale), -dot(v, upward) * Float(scale)]
    }

    func nearness(_ p: SIMD3<Float>) -> Float { dot(p, nearward) }

    // MARK: The parts

    var shift: SIMD3<Float> {
        [Float(values.x) / 100 * side, Float(values.y) / 100, Float(values.z) / 100]
    }
    private var yawTurn: simd_quatf { simd_quatf(angle: Float(values.yaw) * .pi / 180 * side, axis: [0, 1, 0]) }
    private var pitchTurn: simd_quatf { simd_quatf(angle: Float(values.pitch) * .pi / 180, axis: [1, 0, 0]) }
    private var rollTurn: simd_quatf { simd_quatf(angle: Float(values.roll) * .pi / 180 * side, axis: [0, 0, 1]) }

    /// The frame a ring's own turn starts from: dragging a ring never moves its own frame.
    private func ringFrame(_ axis: Int) -> simd_quatf {
        switch axis {
        case 1: return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        case 0: return yawTurn
        default: return yawTurn * pitchTurn
        }
    }

    /// A point of a ring, by how far round it is; and which way that point goes as the turn grows.
    private func around(_ axis: Int, _ angle: Float) -> (place: SIMD3<Float>, going: SIMD3<Float>) {
        let c = cos(angle), s = sin(angle)
        switch axis {
        case 0: return ([0, c, s], [0, -s, c])
        case 1: return ([s, 0, c], [c, 0, -s])
        default: return ([c, s, 0], [-s, c, 0])
        }
    }

    func ringPoint(_ axis: Int, _ angle: Float) -> SIMD3<Float> {
        shift + ringFrame(axis).act(around(axis, angle).place * Self.ringRadius[axis])
    }

    /// Which way an arrow points. "Outward" is the other way on the left hand.
    func direction(_ axis: Int) -> SIMD3<Float> {
        var d = SIMD3<Float>(0, 0, 0)
        d[axis] = axis == 0 ? side : 1
        return d
    }

    func arrow(_ axis: Int) -> (from: SIMD3<Float>, to: SIMD3<Float>) {
        (shift + direction(axis) * 0.105, shift + direction(axis) * 0.155)
    }

    /// A point of the held thing (the pistol outline), which takes all three turns and the shift.
    func held(_ p: SIMD3<Float>) -> SIMD3<Float> {
        shift + (yawTurn * pitchTurn * rollTurn).act(p)
    }

    // MARK: Drags

    /// The ring or arrow nearest a point, if one is within reach; for a ring, also where on it.
    func handle(at location: CGPoint) -> (handle: VRGizmoHandle, angle: Float)? {
        var best: (handle: VRGizmoHandle, angle: Float, distance: CGFloat)?
        func offer(_ handle: VRGizmoHandle, _ angle: Float, _ distance: CGFloat) {
            if distance < (best?.distance ?? Self.reach) { best = (handle, angle, distance) }
        }
        for axis in 0..<3 {
            for step in 0..<120 {
                let angle = Float(step) / 120 * 2 * .pi
                let p = point(ringPoint(axis, angle))
                offer(.turn(axis), angle, hypot(p.x - location.x, p.y - location.y))
            }
            let (from, to) = arrow(axis)
            offer(.shift(axis), 0, Self.distance(location, toLineFrom: point(from), to: point(to)))
        }
        return best.map { ($0.handle, $0.angle) }
    }

    /// The numbers after a drag from `start` to `now` that took hold of `handle` (a ring at `angle`).
    /// `values` here are the numbers the drag started from.
    ///
    /// A ring turns by how far the drag goes along the ring at the point it was taken (as 3D
    /// editors do), an arrow moves by how far the drag goes along the arrow.
    func values(after handle: VRGizmoHandle, takenAt angle: Float, from start: CGPoint, to now: CGPoint) -> VRHandValues {
        let move = SIMD2<Float>(Float(now.x - start.x), Float(now.y - start.y))
        var next = values
        switch handle {
        case .turn(let axis):
            let radius = Self.ringRadius[axis]
            let going = onPage(ringFrame(axis).act(around(axis, angle).going * radius))    // points a radian
            // A ring seen edge-on hardly moves on the page where it comes toward the eye: never let a
            // small drag there become a large turn.
            let least = Float(scale) * radius * 0.5
            let turned = Double(dot(move, going) / max(length_squared(going), least * least)) * 180 / .pi
            switch axis {
            case 0: next.pitch += turned
            case 1: next.yaw += turned * Double(side)
            default: next.roll += turned * Double(side)
            }
        case .shift(let axis):
            let along = onPage(direction(axis))                                             // points a metre
            let least = Float(scale) * 0.5
            let moved = Double(dot(move, along) / max(length_squared(along), least * least)) * 100
            switch axis {
            case 0: next.x += moved
            case 1: next.y += moved
            default: next.z += moved
            }
        }
        return next
    }

    static func distance(_ p: CGPoint, toLineFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let lengthSquared = ab.x * ab.x + ab.y * ab.y
        let t = lengthSquared > 0 ? max(0, min(1, ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lengthSquared)) : 0
        return hypot(p.x - (a.x + t * ab.x), p.y - (a.y + t * ab.y))
    }
}

// MARK: Drawing

extension VRGizmoSketch {
    /// Red, green, blue for x, y, z, as 3D editors have them.
    static func colour(_ axis: Int) -> Color {
        switch axis {
        case 0: return Color(red: 1.0, green: 0.2, blue: 0.32)
        case 1: return Color(red: 0.55, green: 0.86, blue: 0.0)
        default: return Color(red: 0.16, green: 0.56, blue: 1.0)
        }
    }

    func draw(in context: inout GraphicsContext, active: VRGizmoHandle?) {
        let round = StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
        func stroke(_ width: CGFloat) -> StrokeStyle {
            var style = round
            style.lineWidth = width
            return style
        }

        // The far halves of the rings, behind everything.
        for axis in 0..<3 {
            context.stroke(ringPath(axis, near: false), with: .color(Self.colour(axis).opacity(0.32)),
                           style: stroke(active == .turn(axis) ? 5 : 3))
        }

        // The hand itself, as it is: forearm, fist and thumb. It does not move with the numbers.
        let skin = Color(white: 0.78)
        var forearm = Path()
        forearm.move(to: point([0, -0.004, 0.075]))
        forearm.addLine(to: point([0, -0.012, 0.30]))
        context.stroke(forearm, with: .color(skin.opacity(0.30)), style: stroke(scale * 0.058))
        let middle = point([0, 0, 0])
        let fist = scale * 0.044
        context.fill(Path(ellipseIn: CGRect(x: middle.x - fist, y: middle.y - fist, width: fist * 2, height: fist * 2)),
                     with: .color(skin.opacity(0.38)))
        var thumb = Path()
        thumb.move(to: point([0, 0.02, -0.005]))
        thumb.addLine(to: point([0, 0.062, -0.03]))
        context.stroke(thumb, with: .color(skin.opacity(0.38)), style: stroke(scale * 0.022))

        // The held thing: a pistol in outline, where the numbers put it.
        var pistol = Path()
        pistol.move(to: point(held([0, -0.045, 0.022])))
        pistol.addLine(to: point(held([0, 0.03, 0.012])))
        pistol.addLine(to: point(held([0, 0.03, -0.125])))
        context.stroke(pistol, with: .color(.white), style: stroke(5))
        context.fill(head(at: held([0, 0.03, -0.15]), from: held([0, 0.03, -0.125]), width: 9), with: .color(.white))

        // The near halves of the rings, and the arrows, on top.
        for axis in 0..<3 {
            context.stroke(ringPath(axis, near: true), with: .color(Self.colour(axis)),
                           style: stroke(active == .turn(axis) ? 6 : 3.5))
        }
        for axis in 0..<3 {
            let (from, to) = arrow(axis)
            var shaft = Path()
            shaft.move(to: point(from))
            shaft.addLine(to: point(to))
            let bold = active == .shift(axis)
            context.stroke(shaft, with: .color(Self.colour(axis)), style: stroke(bold ? 6 : 3.5))
            context.fill(head(at: to + direction(axis) * 0.022, from: to, width: bold ? 12 : 9), with: .color(Self.colour(axis)))
        }
    }

    /// Half of a ring: the part nearer the eye than its middle, or the part farther.
    private func ringPath(_ axis: Int, near: Bool) -> Path {
        var path = Path()
        let steps = 120
        let middle = nearness(shift)
        for step in 0..<steps {
            let a = Float(step) / Float(steps) * 2 * .pi
            let b = Float(step + 1) / Float(steps) * 2 * .pi
            let from = ringPoint(axis, a), to = ringPoint(axis, b)
            guard (nearness((from + to) / 2) >= middle) == near else { continue }
            path.move(to: point(from))
            path.addLine(to: point(to))
        }
        return path
    }

    /// An arrowhead on the page, pointing from `base` to `tip`.
    private func head(at tip: SIMD3<Float>, from base: SIMD3<Float>, width: CGFloat) -> Path {
        let t = point(tip), b = point(base)
        let length = max(hypot(t.x - b.x, t.y - b.y), 0.001)
        let across = CGPoint(x: -(t.y - b.y) / length * width, y: (t.x - b.x) / length * width)
        var path = Path()
        path.move(to: t)
        path.addLine(to: CGPoint(x: b.x + across.x, y: b.y + across.y))
        path.addLine(to: CGPoint(x: b.x - across.x, y: b.y - across.y))
        path.closeSubpath()
        return path
    }
}

// MARK: The page

/// The rings and the fine steps, one hand at a time: a page of Pythia's panel in VR (VRHud), which
/// starts and ends the adjusting as the page is opened and left.
struct VRHoldRings: View {
    private let hands = VRHandAdjust.shared
    @State private var grab: Grab?

    private struct Grab {
        let handle: VRGizmoHandle
        let angle: Float
        /// The numbers the drag started from.
        let values: VRHandValues
    }

    private static let picture = CGSize(width: 300, height: 300)

    var body: some View {
        @Bindable var hands = hands
        VStack(alignment: .leading, spacing: 14) {
            Picker("Hand", selection: $hands.hand) {
                ForEach(VRHand.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            HStack(alignment: .center, spacing: 22) {
                picture
                VStack(spacing: 10) {
                    fine("Tilt up", "pitch", step: 1, unit: "°")
                    fine("Turn in", "yaw", step: 1, unit: "°")
                    fine("Lean in", "roll", step: 1, unit: "°")
                    Divider()
                    fine("Outward", "x", step: 0.5, unit: " cm")
                    fine("Up", "y", step: 0.5, unit: " cm")
                    fine("Back", "z", step: 0.5, unit: " cm")
                }
            }

            HStack(spacing: 10) {
                Button("Reset") { hands.reset() }
                Button("Copy to the \(hands.hand.other == .left ? "left" : "right") hand") { hands.copyToOtherHand() }
                Spacer(minLength: 12)
                Toggle(isOn: $hands.showsRingsOnHand) {
                    Label("On my hand", systemImage: "circle.dashed")
                }
                .toggleStyle(.button)
            }
            .lineLimit(1)

            Text(hands.ringsNote ?? (hands.showsRingsOnHand
                ? "On your hand: pinch a ring with the other hand and turn it, an arrow and pull it, or the middle and move it. Or drag here, or use the steps. The game gets nothing from your hands meanwhile."
                : "Drag a ring to turn what you hold, an arrow to move it, or use the steps. The game gets nothing from your hands meanwhile."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        #if DEBUG
        .onAppear { playDebugDrags() }
        #endif
    }

    private var picture: some View {
        let hand = hands.hand
        let values = hands.values
        let held = grab?.handle
        return Canvas { context, size in
            VRGizmoSketch(side: hand.side, values: values, size: size).draw(in: &context, active: held)
        }
        .frame(width: Self.picture.width, height: Self.picture.height)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 24))
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if grab == nil {
                        let sketch = VRGizmoSketch(side: hand.side, values: values, size: Self.picture)
                        guard let hit = sketch.handle(at: drag.startLocation) else { return }
                        grab = Grab(handle: hit.handle, angle: hit.angle, values: values)
                    }
                    guard let grab else { return }
                    let start = VRGizmoSketch(side: hand.side, values: grab.values, size: Self.picture)
                    let next = start.values(after: grab.handle, takenAt: grab.angle,
                                            from: drag.startLocation, to: drag.location)
                    hands.change { $0 = next }
                }
                .onEnded { _ in grab = nil }
        )
    }

    private func fine(_ title: String, _ name: String, step: Double, unit: String) -> some View {
        let value = hands.values[name]
        return HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            Text((value > 0 ? "+" : "") + value.formatted(.number.precision(.fractionLength(0...1))) + unit)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            Stepper(title) {
                hands.change { $0[name] += step }
            } onDecrement: {
                hands.change { $0[name] -= step }
            }
            .labelsHidden()
        }
    }

    #if DEBUG
    /// `-pythia.debug.gizmoDrag "turn:0:60:-30;shift:1:0:-40"`: plays those drags through the same sums a
    /// finger's drag goes through (take hold of that ring or arrow where it is nearest the eye, move
    /// by that many points right and down), for pictures in the simulator, where nothing can drag.
    /// `-pythia.debug.gizmoHand left` starts on the left hand.
    private func playDebugDrags() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "pythia.debug.gizmoHand") == "left" { hands.hand = .left }
        guard let script = defaults.string(forKey: "pythia.debug.gizmoDrag") else { return }
        for step in script.split(separator: ";") {
            let parts = step.split(separator: ":")
            guard parts.count == 4, let axis = Int(parts[1]), (0..<3).contains(axis),
                  let dx = Double(parts[2]), let dy = Double(parts[3]) else { continue }
            let sketch = VRGizmoSketch(side: hands.hand.side, values: hands.values, size: Self.picture)
            let from: CGPoint
            if parts[0] == "turn" {
                let nearest = (0..<120).map { Float($0) / 120 * 2 * .pi }
                    .max { sketch.nearness(sketch.ringPoint(axis, $0)) < sketch.nearness(sketch.ringPoint(axis, $1)) } ?? 0
                from = sketch.point(sketch.ringPoint(axis, nearest))
            } else {
                from = sketch.point(sketch.arrow(axis).to)
            }
            guard let hit = sketch.handle(at: from) else { continue }
            let next = sketch.values(after: hit.handle, takenAt: hit.angle, from: from,
                                     to: CGPoint(x: from.x + dx, y: from.y + dy))
            hands.change { $0 = next }
            TestLog.send("VR GIZMO\nDebug drag \(step): took \(hit.handle), now \(hands.values)", toHostAt: VRHandAdjust.address, always: true)
        }
    }
    #endif
}
