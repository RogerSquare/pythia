//
//  PlaceWayBack.swift
//  Pythia
//
//  The way back into Pythia from inside a place.
//
//  A place stays up when Pythia's window is closed: sitting in one with nothing in front is
//  a fine thing to do. But then nothing of Pythia's was left to press, and the only way to
//  the window again was the Digital Crown, which takes the place down with it.
//
//  So while a place is up and no window of Pythia's is showing, the place has one small
//  control of its own: a glass capsule a little below the line of sight, an arm's length
//  and a bit away, with "Open Pythia" and a way to leave the place. It is not fixed to the
//  head (that is tiring, and Apple's own controls are not): it stands where it was put, and
//  when the wearer has turned or walked away from it for a moment it comes round to the
//  front again, as the system's own floating controls do.
//

import ARKit
import RealityKit
import SwiftUI

/// The capsule itself.
struct PlaceWayBack: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    private let player = PlacePlayer.shared

    var body: some View {
        HStack(spacing: 8) {
            Button {
                open()
            } label: {
                Label("Open Pythia", systemImage: "gamecontroller.fill")
                    .padding(.horizontal, 4)
            }
            .buttonBorderShape(.capsule)

            Button {
                Task { await player.leave(using: dismissImmersiveSpace) }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonBorderShape(.circle)
            .help("Leave this place")
            .accessibilityLabel("Leave this place")
        }
        .padding(10)
        .glassBackgroundEffect(in: .capsule)
        .task {
            #if DEBUG
            // `-pythia.debug.wayBackPress <seconds>`: that long after the capsule is there, do
            // what a press on "Open Pythia" does (nothing can press in the simulator).
            let wait = UserDefaults.standard.double(forKey: "pythia.debug.wayBackPress")
            guard wait > 0, (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
            open()
            #endif
        }
    }

    private func open() {
        openWindow(id: SceneID.library)
    }
}

/// Where the capsule stands, and when it comes round to the front again.
@MainActor
final class PlaceWayBackRig {
    /// Holds the capsule. In the space's own coordinates, not the place's: a place is moved
    /// round the wearer's head, and this must not go with it.
    let root = Entity()

    private let head = HeadPose()
    private var standing = false
    /// How long the wearer has had it out of comfortable sight, in seconds.
    private var away = 0.0

    /// How far ahead of the eyes, how far below them, and how far it is tipped back to face them.
    private static let ahead: Float = 0.95
    private static let below: Float = 0.30
    private static let tippedBack: Float = 0.30

    init() {
        root.name = "way back"
        root.isEnabled = false
    }

    /// Where it belongs for a head at this pose: straight ahead of it on the level, below the
    /// line of sight, facing the eyes. Without a pose (the simulator gives none worth having):
    /// in front of where the space begins.
    static func spot(for pose: simd_float4x4?) -> Transform {
        var eye: SIMD3<Float> = [0, 1.5, 0]
        var forward: SIMD3<Float> = [0, 0, -1]
        if let pose {
            eye = [pose.columns.3.x, pose.columns.3.y, pose.columns.3.z]
            // A head looks along its own -z. Flat: where it faces, not how far it nods.
            let flat = SIMD3<Float>(-pose.columns.2.x, 0, -pose.columns.2.z)
            if simd_length(flat) > 0.2 { forward = simd_normalize(flat) }
        }
        let position = eye + forward * ahead + [0, -below, 0]
        // An attachment shows its face along its own +z: turned to look back at the wearer,
        // then tipped back so that it is square to eyes that look down on it.
        let turn = simd_quatf(angle: atan2(-forward.x, -forward.z), axis: [0, 1, 0])
        let tip = simd_quatf(angle: -tippedBack, axis: [1, 0, 0])
        return Transform(scale: .one, rotation: turn * tip, translation: position)
    }

    /// Whether a capsule at `position` is out of comfortable sight or reach for a head at `pose`:
    /// more than 50 degrees to the side of where the head faces, nearer than 45 cm or further
    /// than 1.7 m.
    static func isAway(_ position: SIMD3<Float>, from pose: simd_float4x4) -> Bool {
        let eye = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
        let to = position - eye
        let far = simd_length(to)
        guard far > 0.45, far < 1.7 else { return true }
        let facing = SIMD3<Float>(-pose.columns.2.x, 0, -pose.columns.2.z)
        let level = SIMD3<Float>(to.x, 0, to.z)
        guard simd_length(facing) > 0.2, simd_length(level) > 0.05 else { return false }
        return simd_dot(simd_normalize(facing), simd_normalize(level)) < cos(50 * Float.pi / 180)
    }

    /// Shows it in front of the wearer, or takes it away.
    func show(_ wanted: Bool) async {
        guard wanted != standing else { return }
        standing = wanted
        away = 0
        if wanted {
            root.transform = Self.spot(for: await head.start())
            root.isEnabled = true
        } else {
            root.isEnabled = false
            head.stop()
        }
    }

    /// Called twice a second while it shows: once it has been out of comfortable sight for a
    /// second, it comes round to the front.
    func keepInReach(every seconds: Double) {
        guard standing, let pose = head.now() else { return }
        away = Self.isAway(root.position(relativeTo: nil), from: pose) ? away + seconds : 0
        guard away >= 1.0 else { return }
        away = 0
        root.move(to: Self.spot(for: pose), relativeTo: nil, duration: 0.45, timingFunction: .easeInOut)
    }
}

/// Where the wearer's head is and which way it faces.
@MainActor
final class HeadPose {
    private let session = ARKitSession()
    private let world = WorldTrackingProvider()
    private var running = false

    /// Starts following the head and gives its pose, or nil where that cannot be had.
    func start() async -> simd_float4x4? {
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
        for _ in 0..<20 {
            if let pose = now() { return pose }
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return nil }
        }
        return nil
    }

    func now() -> simd_float4x4? {
        guard running, let anchor = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), anchor.isTracked else { return nil }
        let pose = anchor.originFromAnchorTransform
        // The simulator answers with the floor's own origin while drawing from head height
        // (seen 2026-12-25). A head on the floor is no answer.
        return pose.columns.3.y > 0.3 ? pose : nil
    }

    func stop() {
        guard running else { return }
        session.stop()
        running = false
    }
}
