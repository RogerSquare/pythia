//
//  ControllerDiagram.swift
//  Pythia
//
//  A line drawing of a controller that shows its input: what is pressed fills in,
//  sticks and trackpad touches move, triggers fill. The outline is the 2026 Steam
//  Controller seen from the front; a controller without trackpads gets the same
//  outline with the trackpad band taken out. Everything is placed in a box 1000
//  wide and scaled to whatever width the screen gives it.
//

import SwiftUI

struct ControllerDiagram: View {
    let state: PadState

    private var steam: Bool { state.kind == .steam }
    private var shell: Shell { steam ? .steam : .standard }

    var body: some View {
        Canvas { context, size in
            let scale = size.width / Shell.width
            context.scaleBy(x: scale, y: scale)
            draw(in: &context)
        }
        .aspectRatio(Shell.width / shell.height, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Controller input")
        .accessibilityValue(spoken)
    }

    private func on(_ button: PadButton) -> Bool { state.pressed.contains(button) }

    private var spoken: String {
        state.pressed.isEmpty ? "Nothing pressed" : "\(state.pressed.count) pressed"
    }

    // MARK: Drawing

    private static let line = Color.white.opacity(0.6)
    private static let faint = Color.white.opacity(0.28)
    private static let idle = Color.white.opacity(0.07)

    private func draw(in context: inout GraphicsContext) {
        let shell = shell

        context.fill(shell.body, with: .color(.white.opacity(0.05)))
        context.stroke(shell.seams, with: .color(Self.faint), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
        context.stroke(shell.body, with: .color(Self.line), style: StrokeStyle(lineWidth: 4, lineJoin: .round))

        // Triggers sit behind the bumpers, so they are drawn as gauges above them.
        trigger(&context, center: CGPoint(x: 228, y: 28), value: state.leftTrigger,
                clicked: on(.leftTriggerClick), label: "L2", fromLeft: true)
        trigger(&context, center: CGPoint(x: 772, y: 28), value: state.rightTrigger,
                clicked: on(.rightTriggerClick), label: "R2", fromLeft: false)

        part(&context, shell.leftBumper, active: on(.leftBumper))
        part(&context, shell.rightBumper, active: on(.rightBumper))
        label(&context, "L1", at: CGPoint(x: 118, y: 70), size: 22, color: on(.leftBumper) ? .white : Self.line)
        label(&context, "R1", at: CGPoint(x: 882, y: 70), size: 22, color: on(.rightBumper) ? .white : Self.line)

        dpad(&context, center: CGPoint(x: 207, y: 189))

        let face = CGPoint(x: 791, y: 190.5)
        letter(&context, "Y", at: CGPoint(x: face.x, y: face.y - 48.5), active: on(.y))
        letter(&context, "A", at: CGPoint(x: face.x, y: face.y + 48.5), active: on(.a))
        letter(&context, "X", at: CGPoint(x: face.x - 54.5, y: face.y), active: on(.x))
        letter(&context, "B", at: CGPoint(x: face.x + 54.5, y: face.y), active: on(.b))

        part(&context, Self.capsule(center: CGPoint(x: 331, y: 125), width: 65, height: 23), active: on(.view))
        part(&context, Self.capsule(center: CGPoint(x: 669, y: 125), width: 65, height: 23), active: on(.menu))
        part(&context, Self.circle(CGPoint(x: 500, y: 188.5), 31), active: on(.home))
        context.stroke(Self.circle(CGPoint(x: 500, y: 125), 5), with: .color(Self.faint), lineWidth: 2.6)

        stick(&context, center: CGPoint(x: 362, y: 255), value: state.leftStick, clicked: on(.leftStick))
        stick(&context, center: CGPoint(x: 638, y: 255), value: state.rightStick, clicked: on(.rightStick))

        guard steam else { return }

        if let left = state.leftPad, let right = state.rightPad {
            trackpad(&context, center: CGPoint(x: 318, y: 437), turn: 9.7, touch: left, clicked: on(.leftPadClick))
            trackpad(&context, center: CGPoint(x: 682, y: 437), turn: -9.7, touch: right, clicked: on(.rightPadClick))
        }

        let quick = on(.quickAccess)
        part(&context, Self.capsule(center: CGPoint(x: 500, y: 436), width: 83, height: 35), active: quick)
        for x in [486.0, 500.0, 514.0] {
            context.fill(Self.circle(CGPoint(x: x, y: 436), 3.6), with: .color(quick ? .black : Self.line))
        }

        // The back grips, drawn on the handles where the fingers find them.
        grip(&context, "L4", center: CGPoint(x: 98, y: 449), turn: 7.5, active: on(.l4))
        grip(&context, "L5", center: CGPoint(x: 83, y: 594), turn: 2, active: on(.l5))
        grip(&context, "R4", center: CGPoint(x: 902, y: 449), turn: -7.5, active: on(.r4))
        grip(&context, "R5", center: CGPoint(x: 917, y: 594), turn: -2, active: on(.r5))
    }

    /// One control: outlined, filled in white while it is held.
    private func part(_ context: inout GraphicsContext, _ path: Path, active: Bool) {
        context.fill(path, with: .color(active ? .white : Self.idle))
        context.stroke(path, with: .color(active ? .white : Self.line), style: StrokeStyle(lineWidth: 3.2, lineJoin: .round))
    }

    private func label(_ context: inout GraphicsContext, _ text: String, at point: CGPoint, size: CGFloat, color: Color) {
        context.draw(Text(text).font(.system(size: size, weight: .semibold)).foregroundStyle(color), at: point)
    }

    private func letter(_ context: inout GraphicsContext, _ text: String, at point: CGPoint, active: Bool) {
        part(&context, Self.circle(point, 28), active: active)
        label(&context, text, at: point, size: 27, color: active ? .black : .white.opacity(0.8))
    }

    private func grip(_ context: inout GraphicsContext, _ text: String, center: CGPoint, turn: CGFloat, active: Bool) {
        let placed = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: turn * .pi / 180)
        let shape = Path(roundedRect: CGRect(x: -23, y: -42, width: 46, height: 84), cornerRadius: 23,
                         style: .circular).applying(placed)
        part(&context, shape, active: active)
        label(&context, text, at: center, size: 20, color: active ? .black : .white.opacity(0.8))
    }

    private func trigger(_ context: inout GraphicsContext, center: CGPoint, value: CGFloat, clicked: Bool,
                         label text: String, fromLeft: Bool) {
        let size = CGSize(width: 136, height: 28)
        let shape = Self.capsule(center: center, width: size.width, height: size.height)
        let pull = max(0, min(1, value))
        context.fill(shape, with: .color(Self.idle))
        if pull > 0 {
            let filled = CGRect(x: fromLeft ? center.x - size.width / 2 : center.x + size.width / 2 - size.width * pull,
                                y: center.y - size.height / 2, width: size.width * pull, height: size.height)
            context.drawLayer { layer in
                layer.clip(to: shape)
                layer.fill(Path(filled), with: .color(.white))
            }
        }
        // The click at the end of the pull thickens the outline.
        context.stroke(shape, with: .color(clicked ? .white : Self.line), lineWidth: clicked ? 6 : 3.2)
        label(&context, text, at: center, size: 20, color: pull > 0.5 ? .black : .white.opacity(0.8))
    }

    private func dpad(_ context: inout GraphicsContext, center c: CGPoint) {
        let half: CGFloat = 22, reach: CGFloat = 68
        let cross = Self.cross(center: c, half: half, reach: reach, corner: 8)
        let arms: [(PadButton, CGRect)] = [
            (.up, CGRect(x: c.x - half, y: c.y - reach, width: half * 2, height: reach - half)),
            (.down, CGRect(x: c.x - half, y: c.y + half, width: half * 2, height: reach - half)),
            (.left, CGRect(x: c.x - reach, y: c.y - half, width: reach - half, height: half * 2)),
            (.right, CGRect(x: c.x + half, y: c.y - half, width: reach - half, height: half * 2)),
        ]
        context.fill(cross, with: .color(Self.idle))
        context.drawLayer { layer in
            layer.clip(to: cross)
            for (button, arm) in arms where on(button) {
                layer.fill(Path(arm), with: .color(.white))
            }
        }
        context.stroke(cross, with: .color(Self.line), style: StrokeStyle(lineWidth: 3.2, lineJoin: .round))
    }

    private func stick(_ context: inout GraphicsContext, center: CGPoint, value: CGPoint, clicked: Bool) {
        context.fill(Self.circle(center, 58.5), with: .color(.white.opacity(0.04)))
        context.stroke(Self.circle(center, 58.5), with: .color(Self.line), lineWidth: 3.2)

        // The cap leans further than the real one does, so a small push still shows.
        let lean: CGFloat = 20
        let top = CGPoint(x: center.x + max(-1, min(1, value.x)) * lean, y: center.y - max(-1, min(1, value.y)) * lean)
        let cap = Self.circle(top, 49)

        // Clear what is under the cap so the rim does not show through it.
        var eraser = context
        eraser.blendMode = .destinationOut
        eraser.fill(cap, with: .color(.black))

        let push = min(1, hypot(value.x, value.y))
        context.fill(cap, with: .color(clicked ? .white : .white.opacity(0.10 + 0.25 * push)))
        context.stroke(cap, with: .color(clicked ? .white : Self.line), lineWidth: 3.2)
        context.stroke(Self.circle(top, 35.5), with: .color(clicked ? .black.opacity(0.35) : Self.line), lineWidth: 2.6)
    }

    private func trackpad(_ context: inout GraphicsContext, center: CGPoint, turn: CGFloat,
                          touch: PadState.Touch, clicked: Bool) {
        let side: CGFloat = 204
        let placed = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: turn * .pi / 180)
        let shape = Path(roundedRect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side),
                         cornerRadius: 28, style: .continuous).applying(placed)
        context.fill(shape, with: .color(clicked ? .white.opacity(0.45) : Self.idle))
        context.stroke(shape, with: .color(clicked ? .white : Self.line), style: StrokeStyle(lineWidth: 3.2, lineJoin: .round))
        if touch.touched {
            let travel = side - 44
            let spot = CGPoint(x: (max(0, min(1, touch.x)) - 0.5) * travel, y: (max(0, min(1, touch.y)) - 0.5) * travel)
            context.fill(Self.circle(spot.applying(placed), 15), with: .color(.white))
        }
    }

    // MARK: Shapes

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func capsule(center: CGPoint, width: CGFloat, height: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height),
             cornerRadius: height / 2, style: .circular)
    }

    /// A plus with its eight outer corners rounded.
    private static func cross(center c: CGPoint, half h: CGFloat, reach r: CGFloat, corner: CGFloat) -> Path {
        let corners: [(CGFloat, CGFloat, Bool)] = [
            (h, -r, true), (h, -h, false), (r, -h, true), (r, h, true), (h, h, false), (h, r, true),
            (-h, r, true), (-h, h, false), (-r, h, true), (-r, -h, true), (-h, -h, false), (-h, -r, true),
        ]
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        for (index, vertex) in corners.enumerated() {
            let here = CGPoint(x: c.x + vertex.0, y: c.y + vertex.1)
            let next = corners[(index + 1) % corners.count]
            if vertex.2 {
                path.addArc(tangent1End: here, tangent2End: CGPoint(x: c.x + next.0, y: c.y + next.1), radius: corner)
            } else {
                path.addLine(to: here)
            }
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - The outline

/// The body of the controller: its silhouette, the bumpers along its top, and the
/// lines that part the grips from the face.
private struct Shell {
    static let width: CGFloat = 1000

    let body: Path
    let leftBumper: Path
    let rightBumper: Path
    let seams: Path
    let height: CGFloat

    static let steam = Shell(trackpadBand: 1)
    /// Without trackpads the band they sit in is mostly taken out, which leaves an ordinary gamepad.
    static let standard = Shell(trackpadBand: 0.4)

    // The left half, traced from the top edge round the grip to the bottom edge.
    private static let outline: [(CGFloat, CGFloat)] = [
        (300, 70), (266, 65), (236, 62), (207, 66), (184, 76), (168, 88), (155, 104), (146, 116),
        (131, 134), (116, 164), (103, 204), (85, 264), (68, 324), (54, 384), (42, 444), (35, 504),
        (31, 564), (33, 614), (40, 656), (54, 690), (75, 719), (100, 737), (130, 747), (158, 748),
        (180, 742), (196, 729), (209, 704), (217, 674), (229, 644), (243, 622), (263, 604), (290, 595.5),
    ]
    private static let outlineLead: (CGFloat, CGFloat) = (340, 70)
    private static let outlineTrail: (CGFloat, CGFloat) = (330, 595.5)
    /// How many of the outline's points make the top of the bumper.
    private static let bumperPoints = 7

    // Where the bumper meets the body, from its outer end back to the top edge.
    private static let bumperEdge: [(CGFloat, CGFloat)] = [
        (155, 104), (170, 100), (185, 95), (205, 90), (230, 85), (255, 80), (280, 75), (300, 70),
    ]
    private static let bumperEdgeLead: (CGFloat, CGFloat) = (146, 116)
    private static let bumperEdgeTrail: (CGFloat, CGFloat) = (340, 68)

    // The line between grip and face, from the grip's foot up to the stick.
    private static let gripLine: [(CGFloat, CGFloat)] = [
        (140, 747), (134, 714), (130, 679), (129, 644), (131, 594), (135, 544), (143, 484), (153, 424),
        (162, 376), (174, 340), (190, 314), (212, 298), (243, 287), (275, 282.5), (306, 277),
    ]
    private static let gripLineLead: (CGFloat, CGFloat) = (142, 759)
    private static let gripLineTrail: (CGFloat, CGFloat) = (330, 272)

    /// The trackpads sit between these two heights.
    private static let band: ClosedRange<CGFloat> = 300...595.5

    init(trackpadBand: CGFloat) {
        let band = Self.band
        func place(_ point: (CGFloat, CGFloat)) -> CGPoint {
            let y = point.1
            let squeezed = band.lowerBound + (min(y, band.upperBound) - band.lowerBound) * trackpadBand
            return CGPoint(x: point.0, y: y <= band.lowerBound ? y : squeezed + max(0, y - band.upperBound))
        }
        func mirrored(_ point: CGPoint) -> CGPoint { CGPoint(x: Self.width - point.x, y: point.y) }
        let flip = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: Self.width, ty: 0)

        let left = Self.outline.map(place)
        let lead = place(Self.outlineLead), trail = place(Self.outlineTrail)
        let right = Array(left.reversed().map(mirrored))

        var body = Path()
        body.move(to: left[0])
        body.addSmoothCurve(through: left, lead: lead, trail: trail)
        body.addLine(to: right[0])
        body.addSmoothCurve(through: right, lead: mirrored(trail), trail: mirrored(lead))
        body.closeSubpath()
        self.body = body

        var bumper = Path()
        bumper.move(to: left[0])
        bumper.addSmoothCurve(through: Array(left[..<Self.bumperPoints]), lead: lead, trail: left[Self.bumperPoints])
        bumper.addSmoothCurve(through: Self.bumperEdge.map(place), lead: place(Self.bumperEdgeLead),
                              trail: place(Self.bumperEdgeTrail))
        bumper.closeSubpath()
        leftBumper = bumper
        rightBumper = bumper.applying(flip)

        let grip = Self.gripLine.map(place)
        var seam = Path()
        seam.move(to: grip[0])
        seam.addSmoothCurve(through: grip, lead: place(Self.gripLineLead), trail: place(Self.gripLineTrail))
        var seams = seam
        seams.addPath(seam.applying(flip))
        // The line across the face between the two sticks.
        seams.move(to: CGPoint(x: 416, y: 277))
        seams.addLine(to: CGPoint(x: 584, y: 277))
        self.seams = seams

        height = place((0, 748)).y + 12
    }
}

private extension Path {
    /// Carries the path on in a smooth curve through `points`, the first of which is where the
    /// path already is. `lead` and `trail` are the points just before and just after, and set
    /// the direction the curve leaves and arrives in. (A centripetal Catmull-Rom spline.)
    mutating func addSmoothCurve(through points: [CGPoint], lead: CGPoint, trail: CGPoint) {
        let all = [lead] + points + [trail]
        func gap(_ a: CGPoint, _ b: CGPoint) -> CGFloat { max(0.001, sqrt(hypot(b.x - a.x, b.y - a.y))) }
        func control(_ before: CGPoint, _ at: CGPoint, _ after: CGPoint) -> CGPoint {
            let d1 = gap(before, at), d2 = gap(at, after)
            let weight = 2 * d1 * d1 + 3 * d1 * d2 + d2 * d2
            let scale = 3 * d1 * (d1 + d2)
            return CGPoint(x: (d1 * d1 * after.x - d2 * d2 * before.x + weight * at.x) / scale,
                           y: (d1 * d1 * after.y - d2 * d2 * before.y + weight * at.y) / scale)
        }
        for index in 1..<(all.count - 2) {
            let (p0, p1, p2, p3) = (all[index - 1], all[index], all[index + 1], all[index + 2])
            addCurve(to: p2, control1: control(p0, p1, p2), control2: control(p3, p2, p1))
        }
    }
}
