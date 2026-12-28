//
//  VRProof.swift
//  Pythia
//
//  A test screen for the VR proof run: it connects Apple's Foveated Streaming
//  to a PC by address and shows what the session says. It is not the feature.
//  There is no library in it, no setup, and nothing a stranger could use; it
//  goes when VR sessions are built for real.
//
//  The framework is in the headset's system from visionOS 26.4 and is not in
//  the simulator at all, so everything here is left out of simulator builds.
//

import SwiftUI

#if canImport(FoveatedStreaming)
import FoveatedStreaming
import Network

/// Holds the system's VR streaming session. Kept untyped because the type only exists from
/// visionOS 26.4, and a stored property cannot be newer than the oldest system the app runs on.
@MainActor
final class VRSessionHolder {
    static let shared = VRSessionHolder()
    private var stored: Any?

    @available(visionOS 26.4, *)
    var session: FoveatedStreamingSession {
        if let session = stored as? FoveatedStreamingSession { return session }
        let session = FoveatedStreamingSession()
        stored = session
        return session
    }
}

/// What Pythia puts inside the VR space, and what happens around it: while the space is up Pythia's
/// own window is closed, so nothing of ours hangs over the game, and it comes back when VR ends.
@available(visionOS 26.4, *)
struct VRSpaceContent: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @AppStorage(VRTest.hideWindowKey) private var hidesWindow = true
    /// Whether the system draws the wearer's own hands over the game. Switched from the panel in VR.
    @AppStorage(VRTest.showHandsKey) private var showHands = true
    private let session = VRSessionHolder.shared.session

    var body: some View {
        let status = session.status
        VRHandGizmoView(rigs: .inSpace, leave: {
            // A game from the library is ended on the PC as well; the test screen's session only here.
            if VRPlay.shared.isBusy {
                VRPlay.shared.end()
            } else {
                Task { await session.disconnect() }
            }
        })
        .onAppear {
            // The PC keeps the hand numbers: start from its own.
            VRHandAdjust.shared.load()
            if hidesWindow { dismissWindow(id: SceneID.library) }
            say("Opened. Pythia's window \(hidesWindow ? "closed for the game" : "left open").")
        }
        // Said here, by what is in the space, so that it follows the switch while VR is open: said
        // only where the space is declared, it was read once, when the space opened.
        .upperLimbVisibility(showHands ? .visible : .hidden)
        .onDisappear {
            HostStore.shared.showLibrary(using: openWindow)
            say("Closed. Pythia's window brought back.")
        }
        .onChange(of: status) { _, now in
            VRPlay.shared.took(now)
            // The session closes this space itself when it stops or pauses, with actions that came
            // from a window that has since been closed. Should those no longer work, close it here.
            switch now {
            case .disconnected, .paused:
                Task { await dismissImmersiveSpace() }
            default:
                break
            }
        }
    }

    private func say(_ words: String) {
        TestLog.send("VR SPACE\n" + words, toHostAt: VRHandAdjust.address, always: true)
    }
}

@available(visionOS 26.4, *)
struct VRProofView: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.openWindow) private var openWindow
    @AppStorage("pythia.vrproof.address") private var address = ""
    @AppStorage("pythia.vrproof.port") private var port = "55000"
    /// What went wrong with the last thing asked for, in words.
    @State private var note: String?
    /// What the person answered when asked to share hands and controllers.
    @State private var inputs = "not asked yet"
    /// Whether the system draws the wearer's own hands over the game.
    @AppStorage(VRTest.showHandsKey) private var showHands = true
    /// Whether visionOS is asked to hold back its palm Home button during a session.
    @AppStorage(VRTest.quietPalmKey) private var quietPalm = true
    /// Whether this window goes away while the VR space is up.
    @AppStorage(VRTest.hideWindowKey) private var hidesWindow = true
    /// Whether the small bar stays in the VR space.
    @AppStorage(VRTest.showBarKey) private var showsBar = true
    /// Whether the thumbstick pads are drawn on the backs of the hands.
    @AppStorage(VRTest.showPadsKey) private var showsPads = true
    private let session = VRSessionHolder.shared.session

    var body: some View {
        let status = session.status
        Form {
            Section {
                TextField("PC address", text: $address)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
            } header: {
                Text("PC")
            } footer: {
                Text("The PC has to be running the test endpoint, with the same port typed into it. The first time, the PC shows a code to look at.")
            }

            Section("Session") {
                LabeledContent("State", value: Self.words(for: status))
                LabeledContent("Hands and controllers", value: inputs)
                if let note {
                    Text(note)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Show my real hands over the game", isOn: $showHands)
            } footer: {
                Text("Off, only what the game itself draws for your hands is seen.")
            }

            Section {
                Toggle("Hide this window while in VR", isOn: $hidesWindow)
                Toggle("Keep a small bar in VR", isOn: $showsBar)
            } footer: {
                Text("The bar sits low in front of you: Hands, Leave VR, and Hide, which puts it away until VR is next opened. Without the bar, press the Digital Crown to leave VR; this window then comes back.")
            }

            Section {
                Toggle("Show the stick on the backs of my hands", isOn: $showsPads)
            } footer: {
                Text("A thumbstick for each hand: lay the other hand's index finger on the ring on the back of the hand and drag. A short touch is a click.")
            }

            Section {
                Toggle("Hold back the palm Home button", isOn: $quietPalm)
            } footer: {
                Text("While playing, it then waits for a tap on your palm. visionOS does not let an app remove it.")
            }

            Section {
                switch status {
                case .initialized, .disconnected:
                    Button("Connect") { connect() }
                case .connecting, .disconnecting, .pausing, .resuming:
                    ProgressView()
                case .connected:
                    Button("Pause") { run { try await session.pause() } }
                    Button("Disconnect", role: .destructive) { run { await session.disconnect() } }
                case .paused:
                    Button("Resume") {
                        run {
                            adoptActions()
                            try await session.resume()
                        }
                    }
                    Button("Disconnect", role: .destructive) { run { await session.disconnect() } }
                @unknown default:
                    Button("Disconnect", role: .destructive) { run { await session.disconnect() } }
                }
            }
        }
        .navigationTitle("VR test")
        // The same wish from this window: the system may take it from whichever scene has the eyes.
        .persistentSystemOverlays(quietPalm && status == .connected ? .hidden : .automatic)
        .onAppear {
            // Start from the paired PC's address; a typed one is kept.
            if address.isEmpty, let host = HostStore.shared.currentHost {
                address = host.activeAddress ?? host.address ?? ""
            }
            report(status)
        }
        .onChange(of: status) { _, now in
            report(now)
        }
    }

    private func connect() {
        note = nil
        guard let ip = IPv4Address(address.trimmingCharacters(in: .whitespaces)),
              let port = NWEndpoint.Port(port.trimmingCharacters(in: .whitespaces)) else {
            note = "That is not an address and a port."
            return
        }
        run {
            adoptActions()
            if #available(visionOS 27.0, *) {
                let wanted: Set<FoveatedStreamingSession.InputCapability> = [.handTracking, .accessoryTracking]
                session.requestedInputCapabilities = wanted
                let answers = await session.requestAuthorization(for: wanted)
                inputs = answers
                    .map { "\($0.key) \($0.value.rawValue)" }
                    .sorted()
                    .joined(separator: ", ")
            } else {
                inputs = "sent as the system decides (before visionOS 27)"
            }
            try await session.connect(endpoint: .local(ipAddress: ip, port: port))
        }
    }

    /// The stream's space opens when the PC starts sending and closes when it stops. The session
    /// does that with this window's actions, and this window is a new one each time VR ends (it is
    /// closed for the game), so they are handed over afresh before every connect and resume.
    private func adoptActions() {
        session.immersivePresentationBehaviors = .automatic(openImmersiveSpace, dismissImmersiveSpace)
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await work()
            } catch {
                note = error.localizedDescription
                report(session.status)
            }
        }
    }

    /// For the test log on the PC: the proof run is read from there, since nobody but the wearer
    /// sees the headset.
    private func report(_ status: FoveatedStreamingSession.Status) {
        TestLog.send("VR TEST\nSession: \(Self.words(for: status))\nHands and controllers: \(inputs)"
                     + "\nReal hands shown: \(showHands ? "yes" : "no")"
                     + "\nPalm Home button held back: \(quietPalm ? "asked for" : "no")"
                     + (note.map { "\nNote: \($0)" } ?? ""),
                     toHostAt: address.isEmpty ? nil : address, always: true)
    }

    private static func words(for status: FoveatedStreamingSession.Status) -> String {
        switch status {
        case .initialized: return "Not connected"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        case .disconnected(let reason):
            switch reason {
            case .appInitiatedDisconnect: return "Disconnected from here"
            case .endpointInitiatedDisconnect: return "Disconnected by the PC"
            case .unauthorized: return "Not allowed: sharing was turned down"
            case .unavailable: return "Foveated streaming is not available right now"
            default: return "Disconnected: " + (reason.errorDescription ?? "no reason given")
            }
        case .disconnecting: return "Disconnecting"
        case .paused: return "Paused"
        case .pausing: return "Pausing"
        case .resuming: return "Resuming"
        @unknown default: return status.description
        }
    }
}
#endif
