//
//  PythiaApp.swift
//  Pythia
//
//  Pythia is free software under the GNU General Public License v3.
//  It builds on Moonlight (moonlight-stream), the visionOS port by RikuKunMS2
//  and tht7, and NeoMoonlight by NeoVectorX. See LICENSE.txt and NOTICE.md.
//

import SwiftUI
#if canImport(FoveatedStreaming)
import FoveatedStreaming
#endif

/// Where the app starts. VR games need the system's VR streaming, which a headset has from
/// visionOS 26.4. A scene cannot be added to a running app, and the system's VR space needs its
/// session when it is declared, so which app this is gets decided here, once, at launch.
@main
enum PythiaMain {
    static func main() {
        #if canImport(FoveatedStreaming)
        if #available(visionOS 26.4, *) {
            PythiaWithVRApp.main()
            return
        }
        #endif
        PythiaApp.main()
    }
}

struct PythiaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = HostStore.shared

    var body: some Scene {
        PythiaWindows(store: store)
    }
}

#if canImport(FoveatedStreaming)
/// The same app with VR in it: the system draws a VR stream from the PC into the immersive
/// space, which is opened and closed through its session when a VR game is played.
@available(visionOS 26.4, *)
struct PythiaWithVRApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = HostStore.shared
    @AppStorage(VRTest.showHandsKey) private var showHands = true
    @AppStorage(VRTest.quietPalmKey) private var quietPalm = true
    /// The game all round from the start (the crown still turns it down to let the room in). The
    /// system's own start shows the game ahead only, with the room left at the sides.
    @State private var immersion: any ImmersionStyle = .progressive(0.1...1.0, initialAmount: 1.0)

    var body: some Scene {
        PythiaWindows(store: store)

        ImmersiveSpace(foveatedStreaming: VRSessionHolder.shared.session) {
            // Ours, drawn over the game: a small bar, and the rings on a hand being adjusted.
            VRSpaceContent()
        }
            .immersionStyle(selection: $immersion, in: .progressive(0.1...1.0, initialAmount: 1.0))
            // The wearer's own hands, cut out over the game, or not: as VR opens. While it is open
            // the space's own content says so (VRSpaceContent), which is what follows the switch.
            .upperLimbVisibility(showHands ? .visible : .hidden)
            // A hand turned palm-up is a game gesture here, and visionOS answers it with its Home
            // button and Control Centre. An app cannot remove those; it can ask that they wait for
            // a tap on the palm first.
            .persistentSystemOverlays(quietPalm ? .hidden : .automatic)
    }
}
#endif

/// The library window, the stream window, and the place the wearer sits in.
struct PythiaWindows: Scene {
    let store: HostStore
    /// All round from the start; the crown turns it down to let the room in.
    @State private var placeImmersion: any ImmersionStyle = .progressive(0.2...1.0, initialAmount: 1.0)

    var body: some Scene {
        WindowGroup(id: SceneID.library) {
            #if DEBUG
            // `-pythia.debug.hudPlace alone` (with `-pythia.debug.hud ...`): Pythia's parts from
            // VR in a window with nothing else in it.
            if UserDefaults.standard.string(forKey: "pythia.debug.hudPlace") == "alone",
               UserDefaults.standard.string(forKey: "pythia.debug.hud") != nil {
                VRHudBench()
                    .environment(store)
            } else {
                RootView()
                    .environment(store)
            }
            #else
            RootView()
                .environment(store)
            #endif
        }
        .defaultSize(width: 1280, height: 800)

        WindowGroup(id: SceneID.stream, for: String.self) { $sessionID in
            Group {
                if let sessionID, let config = store.streamConfiguration(forSession: sessionID) {
                    StreamScreen(config: config, sessionID: sessionID)
                } else {
                    // A window left over from an earlier run: nothing to play.
                    StaleStreamWindow(sessionID: sessionID)
                }
            }
            .environment(store)
        }
        // No glass of the system's own: a curved screen stands in the open, and the flat one
        // brings its own backing (see StreamScreen).
        .windowStyle(.plain)
        .defaultSize(width: 1600, height: 900)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        // A place of the wearer's own, round the library and a game on a screen (Pythia/Places).
        ImmersiveSpace(id: SceneID.place) {
            PlaceSpaceContent()
            #if DEBUG
            // `-pythia.debug.hudPlace space` (with `-pythia.debug.hud ...` and `-pythia.debug.place`):
            // what Pythia draws over a VR game, where it draws it, with the place as the game.
            if VRHud.standsInAPlace {
                VRHandGizmoView(rigs: .inSpace, leave: {})
            }
            #endif
        }
        .immersionStyle(selection: $placeImmersion, in: .progressive(0.2...1.0, initialAmount: 1.0))
    }
}

enum SceneID {
    static let library = "library"
    static let stream = "stream"
    static let place = "place"
}

/// VR's switches, readable from anywhere in the app, also where the VR framework is not.
enum VRTest {
    static let showHandsKey = "pythia.vr.showHands"
    /// Ask visionOS to hold back its palm Home button and Control Centre during a VR session.
    static let quietPalmKey = "pythia.vr.quietPalm"
    /// Close Pythia's window while the VR space is up, so nothing of ours hangs over the game.
    static let hideWindowKey = "pythia.vr.hideWindow"
    /// Keep the small Hands / Leave VR bar in the VR space.
    static let showBarKey = "pythia.vr.showBar"
    /// Draw the thumbstick pad on the back of each hand.
    static let showPadsKey = "pythia.vr.showPads"
    /// Keep a faint mark where the panel's numbers appear when looked at.
    static let hudMarkKey = "pythia.vr.hudMark"

    /// Whether this headset can play VR games at all.
    static var isOn: Bool {
        #if canImport(FoveatedStreaming)
        if #available(visionOS 26.4, *) { return true }
        #endif
        #if DEBUG
        // `-pythia.debug.vrOn YES`: as on a headset that can, for pictures from the simulator,
        // which cannot.
        if UserDefaults.standard.bool(forKey: "pythia.debug.vrOn") { return true }
        #endif
        return false
    }

    /// A VR game is being started or played, or a VR session is connecting, connected or paused.
    /// No game is started on a screen meanwhile.
    @MainActor
    static var sessionIsActive: Bool {
        #if DEBUG
        if VRHud.standsInAPlace { return false }
        #endif
        if VRPlay.shared.isBusy { return true }
        #if canImport(FoveatedStreaming)
        if #available(visionOS 26.4, *) {
            switch VRSessionHolder.shared.session.status {
            case .initialized, .disconnected: return false
            default: return true
            }
        }
        #endif
        return false
    }
}
