//
//  VRPlay.swift
//  Pythia
//
//  Playing a VR game from the library. The PC does the heavy part: Pythia Host
//  closes SteamVR, switches it to the headset, starts the endpoint, and starts
//  the game once the headset is connected. From here it is four requests to the
//  paired PC and the system's own VR streaming session:
//
//    ask the PC to start      /vr/start?appid=
//    ask where it has got to  /vr            until it says where to connect
//    connect                  the system's session, to that address
//    ask the PC to end        /vr/stop       the game is closed, SteamVR put back
//
//  The system's session only exists on a headset (visionOS 26.4 and later, not
//  the simulator), so that step is left out elsewhere and the rest still builds.
//

import SwiftUI
#if canImport(FoveatedStreaming)
import FoveatedStreaming
import Network
#endif

// MARK: - The PC's side

/// Where the PC says its VR session is.
struct VRHostState: Equatable {
    /// Pythia Host's tray app is running on the PC: it is the part that runs SteamVR.
    var companion = false
    /// A session could be started.
    var ready = false
    /// idle, preparing, waiting (connect now), starting, playing, ending or failed.
    var stage = "idle"
    var steamID = 0
    var ip = ""
    var port = 0
    var headset = false
    var game = false
    /// A code is on the PC's screen for a headset that has not met it.
    var pairing = false
    var message = ""
    /// Numbers about the stream, by name, when the PC sends any.
    var stats: [String: Double] = [:]

    init?(json data: Data?) {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stage = root["stage"] as? String else { return nil }
        func flag(_ key: String) -> Bool { (root[key] as? NSNumber)?.boolValue ?? false }
        self.stage = stage
        companion = flag("companion")
        ready = flag("ready")
        steamID = (root["appid"] as? NSNumber)?.intValue ?? 0
        ip = root["ip"] as? String ?? ""
        port = (root["port"] as? NSNumber)?.intValue ?? 0
        headset = flag("headset")
        game = flag("game")
        pairing = flag("pairing")
        message = root["message"] as? String ?? ""
        for (name, number) in root["stats"] as? [String: Any] ?? [:] {
            if let number = (number as? NSNumber)?.doubleValue { stats[name] = number }
        }
    }
}

extension HostStore {
    private func vrAnswer(_ verb: String?, query: String? = nil, on host: TemporaryHost) async -> Data? {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return nil }
        let response = AppAssetResponse()
        // (Built where it is sent from, away from the main thread: building a request asks the PC
        // which port it takes secure requests on when that is not yet known, and waits for the answer.)
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newVRRequest(verb, query: query))) }.value
        return response.data
    }

    /// Nil when the PC did not answer, or is not a Pythia Host that knows about VR.
    func vrState(on host: TemporaryHost) async -> VRHostState? {
        VRHostState(json: await vrAnswer(nil, on: host))
    }

    /// Asks the PC for a Steam game in VR. When it cannot, `message` says why, in the PC's words.
    func vrStart(steamID: Int, on host: TemporaryHost) async -> (ok: Bool, message: String?) {
        guard let data = await vrAnswer("start", query: "&appid=\(steamID)", on: host), !data.isEmpty else {
            return (false, "\(host.name) did not answer.")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = (root["ok"] as? NSNumber)?.boolValue else {
            // An answer that is not ours: a Pythia Host from before it could do this, or another program.
            return (false, "Pythia Host on \(host.name) is too old to start VR games. Update it on the PC.")
        }
        return (ok, root["message"] as? String)
    }

    func vrStop(on host: TemporaryHost) async {
        _ = await vrAnswer("stop", on: host)
    }

    /// The hand values the PC keeps, after changing those in `lines` ("name=value" each). Nil
    /// when the PC did not take them.
    ///
    /// They are the running game's, or with "appid=" those of the game it names (0: every game's).
    func vrHands(on host: TemporaryHost, sending lines: [String]) async -> String? {
        #if DEBUG
        if let pc = VRStandInPC.shared { return pc.answer(lines) }
        #endif
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._="))
        let query = lines.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }.map { "&" + $0 }.joined()
        guard let data = await vrAnswer("hands", query: query, on: host),
              let text = String(data: data, encoding: .utf8), text.contains("glove=") else { return nil }
        return text
    }
}

// MARK: - Playing

/// One VR game being played from the library, from asking the PC to the end.
@MainActor
@Observable
final class VRPlay {
    static let shared = VRPlay()

    enum Phase: Equatable {
        case idle
        /// The PC is getting ready, or the headset is connecting. `note` says which.
        case starting
        case playing
        /// The wearer stepped out of the game (the Digital Crown). The game goes on, on the PC.
        case paused
        case ending
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// What is being waited for, in words, for the wearer.
    private(set) var note = ""
    private(set) var title = ""
    /// SteamVR by itself, with no game: asked for by SteamVR's own number.
    private(set) var alone = false
    private(set) var host: TemporaryHost?
    /// Numbers about the stream as the PC last reported them, by name. Empty when it sends none.
    private(set) var stats: [String: Double] = [:]
    /// Which of them there are to show, in the order they are shown. Kept beside the numbers
    /// because it changes when the PC starts or stops sending one, and they change every second:
    /// what lays the numbers out reads this, and each number reads its own figure.
    private(set) var statNames: [String] = []
    /// Steam's number for the game being played: what it is started again by.
    private(set) var steamID = 0
    /// The game is being ended to be started again at once (`restart`).
    private(set) var restarting = false
    /// The game has been ended to be started again and the PC is ready for it: for the library,
    /// which has what opening the VR space takes, to start it (`takeRestart`).
    private(set) var restartWanted = false
    @ObservationIgnored private var again: (steamID: Int, title: String, host: TemporaryHost)?
    /// When the headset connected for the game being played.
    private(set) var startedAt: Date?

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// The system's session has been seen connecting for this game. It is one object for the
    /// life of the app, and until then its state is how the game before ended.
    @ObservationIgnored private var live = false

    private init() {
        #if DEBUG
        // `-pythia.debug.vrplay starting|playing|paused|failed` shows that state in the library,
        // for looking at it where there is no VR to play.
        if let sample = UserDefaults.standard.string(forKey: "pythia.debug.vrplay") {
            title = SampleLibrary.vrTitle
            switch sample {
            case "starting": phase = .starting; note = "Getting SteamVR ready on the PC"
            case "playing": phase = .playing; startedAt = Date().addingTimeInterval(-12 * 60)
            case "paused": phase = .paused
            case "failed": phase = .failed("The game did not start in VR on the PC.")
            default: break
            }
        }
        if UserDefaults.standard.string(forKey: "pythia.debug.hud") != nil {
            title = SampleLibrary.vrTitle
            phase = .playing
            startedAt = Date().addingTimeInterval(-12 * 60)
            // (`-pythia.debug.hudNoNumbers YES`: as with a PC that sends none.)
            if !UserDefaults.standard.bool(forKey: "pythia.debug.hudNoNumbers") {
                stats = ["fps": 90, "frame_ms": 8.4, "gpu": 46, "encoder": 31, "ping_ms": 2.6]
                statNames = VRStat.names(in: stats)
            }
        }
        #endif
        quietRadio()
        tellTestLog()
    }

    /// Each change of state as a line in the test log on the PC: nobody but the wearer sees the headset.
    private func tellTestLog() {
        withObservationTracking {
            _ = phase
            _ = note
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let address = self.host.flatMap { $0.activeAddress ?? $0.address }
                TestLog.send("VR PLAY\n\(self.title): \(self.phase)" + (self.note.isEmpty ? "" : "\n\(self.note)"),
                             toHostAt: address, always: true)
                self.quietRadio()
                self.tellTestLog()
            }
        }
    }

    /// Follows `keepsRadioQuiet`: discovery here, and any Bluetooth scan Pythia still has asked
    /// for (the library's own reader is stopped by the library, which watches the same thing).
    private func quietRadio() {
        let quiet = keepsRadioQuiet
        guard quiet != HostStore.shared.vrPlaying else { return }
        HostStore.shared.vrPlaying = quiet
        if quiet { ControllerProbe.shared.stopScanning() }
    }

    /// A game is being started, played or ended in VR: nothing else is started meanwhile.
    var isBusy: Bool {
        switch phase {
        case .idle, .failed: return false
        default: return true
        }
    }

    /// The headset's radios are the stream's: a game is being started or played. (Paused, the
    /// wearer is back in the library, which then needs its own again.) While this holds, the
    /// library asks for no Bluetooth scan, reads no controller, does not look for PCs, and sends
    /// one test report in ten.
    ///
    /// Found in a real session: with the library's window closed for the game,
    /// its Bluetooth scan stayed on for all nine minutes (no Steam Controller to find, so it was
    /// asked for again every fifteen seconds), its pad reader ran thirty times a second and a
    /// report went to the PC every second, while the stream broke down three times.
    var keepsRadioQuiet: Bool { phase == .starting || phase == .playing }

    /// A VR game is running on the PC for this headset: what the headset has to say about its
    /// controllers is about that game.
    var isPlayingOnPC: Bool { phase == .playing || phase == .paused }

    /// The PC to ask about hands: the one a VR game is being played from, else the one chosen.
    var handsHost: TemporaryHost? { host ?? HostStore.shared.currentHost }

    func start(steamID: Int, title: String, on host: TemporaryHost,
               open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) {
        guard !isBusy else { return }
        self.title = title
        self.steamID = steamID
        self.alone = steamID == HostStore.steamVRItself
        self.host = host
        take(stats: [:])
        startedAt = nil
        live = false
        phase = .starting
        note = "Asking \(host.name) to start VR"
        work = Task { await run(steamID: steamID, on: host, open: open, dismiss: dismiss) }
    }

    /// Back into a game that was stepped out of.
    func resume(open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) {
        guard phase == .paused else { return }
        #if canImport(FoveatedStreaming)
        if #available(visionOS 26.4, *) {
            let session = VRSessionHolder.shared.session
            session.immersivePresentationBehaviors = .automatic(open, dismiss)
            Task {
                do {
                    try await session.resume()
                } catch {
                    await self.stopOnPC()
                    self.fail(error.localizedDescription)
                }
            }
        }
        #endif
    }

    /// Ends it from here: the headset lets go, and the PC closes the game and puts SteamVR back.
    func end() {
        guard isBusy, phase != .ending else { return }
        work?.cancel()
        watch?.cancel()
        phase = .ending
        note = ""
        Task {
            #if canImport(FoveatedStreaming)
            if #available(visionOS 26.4, *) {
                await VRSessionHolder.shared.session.disconnect()
            }
            #endif
            await stopOnPC()
            phase = .idle
        }
    }

    /// Ends the game and starts it again, for a choice the PC's SteamVR only takes when it
    /// starts (what games are told the controllers are, whether they are given one to draw).
    /// The headset lets go, the PC closes the game and puts SteamVR back; once it says it has,
    /// the library starts the same game again, as from its own button. About half a minute.
    func restart() {
        guard phase == .playing || phase == .paused, let host, steamID != 0 else { return }
        again = (steamID, title, host)
        work?.cancel()
        watch?.cancel()
        restarting = true
        phase = .ending
        note = ""
        Task {
            #if canImport(FoveatedStreaming)
            if #available(visionOS 26.4, *) {
                await VRSessionHolder.shared.session.disconnect()
            }
            #endif
            await stopOnPC()
            // Until the PC has put SteamVR back. Asked sooner for the game it is still closing,
            // it takes the game for running and does nothing, and the headset would be sent to
            // the session that is on its way out.
            for _ in 0..<45 {
                try? await Task.sleep(for: .seconds(1))
                guard let state = await HostStore.shared.vrState(on: host) else { break }
                if state.stage == "idle" || state.stage == "failed" { break }
            }
            phase = .idle
            restarting = false
            restartWanted = true
        }
    }

    /// What `restart` left to start again, once: nil when there is nothing.
    func takeRestart() -> (steamID: Int, title: String, host: TemporaryHost)? {
        defer {
            again = nil
            if restartWanted { restartWanted = false }
        }
        return restartWanted ? again : nil
    }

    /// The PC's numbers, and with them which there are to show.
    private func take(stats new: [String: Double]) {
        stats = new
        let names = VRStat.names(in: new)
        if names != statNames { statNames = names }
    }

    /// The failure has been read.
    func clearFailure() {
        if case .failed = phase { phase = .idle }
    }

    private func fail(_ words: String) {
        watch?.cancel()
        note = ""
        phase = .failed(words)
    }

    private func stopOnPC() async {
        if let host { await HostStore.shared.vrStop(on: host) }
    }

    private func run(steamID: Int, on host: TemporaryHost,
                     open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) async {
        let store = HostStore.shared
        let asked = await store.vrStart(steamID: steamID, on: host)
        guard !Task.isCancelled else { return }
        guard asked.ok else {
            fail(asked.message ?? "\(host.name) could not start VR.")
            return
        }

        // The PC closes SteamVR, switches it over and starts its endpoint: some seconds as a rule,
        // a minute or more the first time NVIDIA's part starts after the PC was restarted.
        var endpoint: (ip: String, port: Int)?
        var unanswered = 0
        let giveUp = Date().addingTimeInterval(150)
        while endpoint == nil, Date() < giveUp {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            guard let state = await store.vrState(on: host) else {
                unanswered += 1
                if unanswered >= 8 { break }
                continue
            }
            unanswered = 0
            switch state.stage {
            case "failed":
                fail(state.message.isEmpty ? "VR could not be started on \(host.name)." : state.message)
                return
            case "waiting", "starting", "playing":
                if state.steamID == steamID, !state.ip.isEmpty, state.port > 0 {
                    endpoint = (state.ip, state.port)
                }
            default:
                note = "Getting SteamVR ready on \(host.name)"
            }
        }
        guard !Task.isCancelled else { return }
        guard let endpoint else {
            await stopOnPC()
            fail("\(host.name) did not get VR ready in time.")
            return
        }
        note = "Connecting to \(host.name)"
        keepWatching(host)
        await connect(to: endpoint, open: open, dismiss: dismiss)
    }

    private func connect(to endpoint: (ip: String, port: Int),
                         open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) async {
        #if canImport(FoveatedStreaming)
        if #available(visionOS 26.4, *) {
            guard let ip = IPv4Address(endpoint.ip), let port = NWEndpoint.Port(rawValue: UInt16(clamping: endpoint.port)) else {
                await stopOnPC()
                fail("The PC gave an address that cannot be connected to (\(endpoint.ip)).")
                return
            }
            let session = VRSessionHolder.shared.session
            // The stream's space opens when the PC starts sending and closes when it stops, with
            // the actions of the window the game was started from.
            session.immersivePresentationBehaviors = .automatic(open, dismiss)
            if #available(visionOS 27.0, *) {
                let wanted: Set<FoveatedStreamingSession.InputCapability> = [.handTracking, .accessoryTracking]
                session.requestedInputCapabilities = wanted
                let allowed = await session.requestAuthorization(for: wanted)
                // In the test log: without "accessoryTracking" no controller reaches the PC, and
                // nothing else says so.
                let words = allowed.map { "\($0.key) \($0.value.rawValue)" }.sorted().joined(separator: ", ")
                TestLog.send("VR INPUTS\n" + words, toHostAt: host.flatMap { $0.activeAddress ?? $0.address }, always: true)
            }
            live = true
            do {
                try await session.connect(endpoint: .local(ipAddress: ip, port: port))
            } catch {
                guard !Task.isCancelled else { return }
                // The session may have said why already, in better words.
                if case .failed = phase { return }
                await stopOnPC()
                fail(error.localizedDescription)
            }
            return
        }
        #endif
        #if DEBUG
        // `-pythia.debug.vrHold 40`: where there is no VR to connect, leave the PC waiting for that many
        // seconds before giving up, to try what the PC does when something is taken away from it meanwhile.
        let hold = UserDefaults.standard.double(forKey: "pythia.debug.vrHold")
        if hold > 0 { try? await Task.sleep(for: .seconds(hold)) }
        #endif
        await stopOnPC()
        fail("VR games need an Apple Vision Pro with visionOS 26.4 or later.")
    }

    /// While connecting and playing: what the PC is doing, in words, and whether it gave up.
    private func keepWatching(_ host: TemporaryHost) {
        watch?.cancel()
        watch = Task {
            var looks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, isBusy, phase != .ending else { return }
                // The headset's controllers: looked for each time (one switched on is told to the
                // PC at once), and said again every sixteen seconds in case the PC missed it.
                looks += 1
                if isPlayingOnPC {
                    VRControllers.shared.look()
                    if looks % 8 == 0 { VRControllers.shared.tellPC() }
                }
                guard let state = await HostStore.shared.vrState(on: host) else { continue }
                guard !Task.isCancelled else { return }
                switch state.stage {
                case "failed":
                    #if canImport(FoveatedStreaming)
                    if #available(visionOS 26.4, *) {
                        await VRSessionHolder.shared.session.disconnect()
                    }
                    #endif
                    fail(state.message.isEmpty ? "\(host.name) ended the VR session." : state.message)
                    return
                case "idle":
                    // Ended on the PC (the web console, or the headset was away too long).
                    if phase == .playing || phase == .paused {
                        #if canImport(FoveatedStreaming)
                        if #available(visionOS 26.4, *) {
                            await VRSessionHolder.shared.session.disconnect()
                        }
                        #endif
                        phase = .idle
                        note = ""
                        return
                    }
                default:
                    if stats != state.stats { take(stats: state.stats) }
                    if state.pairing {
                        note = "Look at the code on \(host.name)'s screen to pair"
                    } else if state.game {
                        note = ""
                    } else if state.headset {
                        note = "Starting \(title) on \(host.name)"
                    }
                }
            }
        }
    }

    #if canImport(FoveatedStreaming)
    /// The system's session changed state. Told by whichever of our views is on screen: the
    /// library, or what we draw inside the VR space.
    @available(visionOS 26.4, *)
    func took(_ status: FoveatedStreamingSession.Status) {
        // Not a game from the library (the test screen's own session), or how the last one ended.
        guard isBusy, live else { return }
        switch status {
        case .connected:
            if phase == .starting || phase == .paused {
                // A game's first connecting, not its coming back from a pause: what the PC
                // keeps of the controllers now is what its SteamVR has just started with.
                if startedAt == nil {
                    startedAt = Date()
                    VRControllers.shared.sessionBegan()
                }
                phase = .playing
                // The PC starts every session from hands: say what this headset has switched on.
                VRControllers.shared.look()
                VRControllers.shared.tellPC()
                if note.hasPrefix("Connecting") { note = "Starting \(title) on \(host?.name ?? "the PC")" }
            }
        case .paused:
            if phase == .playing { phase = .paused }
        case .disconnected(let reason):
            guard phase != .ending else { return }      // end() sees itself out
            work?.cancel()
            watch?.cancel()
            note = ""
            Task { await stopOnPC() }
            switch reason {
            case .appInitiatedDisconnect:
                phase = .idle
            case .endpointInitiatedDisconnect:
                phase = .failed("\(host?.name ?? "The PC") ended the VR session.")
            case .unauthorized:
                phase = .failed("Pythia was not allowed to share your hands with the game. Allow it in Settings, under Apps, Pythia.")
            case .unavailable:
                phase = .failed("VR streaming is not available on this headset right now.")
            default:
                phase = .failed(reason.errorDescription ?? "The VR session was lost.")
            }
        default:
            break
        }
    }
    #endif
}

// MARK: - In the library

/// The strip at the top of the library while a VR game is being started, is paused, or (with the
/// window left open) is being played.
struct VRPlayBanner: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    private let play = VRPlay.shared

    var body: some View {
        if play.isBusy {
            HStack(spacing: 14) {
                switch play.phase {
                case .starting, .ending:
                    ProgressView()
                default:
                    Image(systemName: "visionpro")
                        .font(.title2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.headline)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                if play.phase == .paused {
                    Button("Resume") { play.resume(open: openImmersiveSpace, dismiss: dismissImmersiveSpace) }
                }
                if play.phase != .ending {
                    Button(play.phase == .starting ? "Cancel" : "End VR", role: .destructive) { play.end() }
                }
            }
            .padding(18)
            .background(.regularMaterial, in: .rect(cornerRadius: 20))
            .padding(.horizontal, 40)
            .padding(.bottom, 16)
            .modifier(VRStatusWatch())
        }
    }

    private var headline: String {
        switch play.phase {
        // (SteamVR by itself is not a game "in VR": it is the VR.)
        case .starting: return play.alone ? "Starting SteamVR" : "Starting \(play.title) in VR"
        case .playing: return play.alone ? "SteamVR is open" : "\(play.title) is playing in VR"
        case .paused: return play.alone ? "SteamVR is paused" : "\(play.title) is paused in VR"
        case .ending: return play.restarting ? (play.alone ? "Restarting SteamVR" : "Restarting \(play.title)") : "Ending VR"
        case .idle, .failed: return ""
        }
    }

    private var detail: String {
        switch play.phase {
        case .starting, .playing: return play.note
        case .paused: return "\(play.alone ? "SteamVR" : "The game") is still running on \(play.host?.name ?? "the PC")."
        case .ending:
            if play.restarting { return "Closing it on \(play.host?.name ?? "the PC"), then starting it again with the new setting." }
            return play.alone ? "Closing SteamVR and putting it back as it was." : "Closing the game and putting SteamVR back as it was."
        case .idle, .failed: return ""
        }
    }
}

/// Tells `VRPlay` when the system's session changes state, from whatever view carries it.
struct VRStatusWatch: ViewModifier {
    func body(content: Content) -> some View {
        #if canImport(FoveatedStreaming)
        if #available(visionOS 26.4, *) {
            content.modifier(Watching())
        } else {
            content
        }
        #else
        content
        #endif
    }

    #if canImport(FoveatedStreaming)
    @available(visionOS 26.4, *)
    private struct Watching: ViewModifier {
        private let session = VRSessionHolder.shared.session

        func body(content: Content) -> some View {
            content
                .onChange(of: session.status, initial: true) { _, now in
                    VRPlay.shared.took(now)
                }
        }
    }
    #endif
}
