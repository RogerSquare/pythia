//
//  HostStore.swift
//  Pythia
//
//  The one place the UI talks to the Moonlight core: saved hosts, discovery,
//  pairing, the app list, cover art and building a stream configuration.
//

import AVFoundation
import Foundation
import Observation
import OrderedCollections
import SwiftUI
import VideoToolbox

@MainActor
@Observable
final class HostStore: NSObject {
    static let shared = HostStore()

    /// Every host we know about, saved or just discovered.
    private(set) var hosts: [TemporaryHost] = []

    /// PIN to type on the PC while a pairing attempt is running.
    private(set) var pairingPIN: String?
    private(set) var pairingHost: TemporaryHost?
    var pairingError: String?
    var addHostError: String?

    /// Paired hosts that report this device may not launch apps, by uuid.
    /// Apollo pairs new devices as "View only" until the owner allows more.
    private(set) var launchBlocked: Set<String> = []

    /// What each PC does with its own desk while streaming to this device, by
    /// host uuid. Only PCs that support the setting (the Apollo fork) appear.
    private(set) var hostPolicies: [String: HostPolicy] = [:]

    /// Hosts we have sent a wake packet to and are waiting on, by uuid.
    private(set) var wakingHosts: Set<String> = []

    /// Hosts whose app list is being fetched right now, by uuid.
    private(set) var refreshingHosts: Set<String> = []

    /// Bumped whenever a cover image lands on disk, so views re-read it.
    private(set) var artRevision = 0

    /// True while a stream window is open. Discovery is paused meanwhile.
    var isStreaming = false {
        didSet {
            guard oldValue != isStreaming else { return }
            if isStreaming { discovery?.stopDiscovery() } else { startDiscovery() }
        }
    }

    /// True while a VR game is being started or played. The headset's radios then belong to the
    /// stream, so nothing here looks for PCs meanwhile. (Closing the library's window for the
    /// game does not stop what the library does: it has to be told.)
    var vrPlaying = false {
        didSet {
            guard oldValue != vrPlaying else { return }
            if vrPlaying { discovery?.stopDiscovery() } else { startDiscovery() }
        }
    }

    @ObservationIgnored private var sessions: [String: StreamConfiguration] = [:]
    /// Covers in hand, by PC and app id. A plain dictionary and not an NSCache: the
    /// system empties one of those the moment the app goes to the background, and the library
    /// is drawn once more on the way there. Every cover was then read from its file again, as
    /// a new picture whose dimmed and blurred versions (kept by the picture, see BakedArt) had
    /// to be made again as well, all on the main thread: more than the ten seconds iOS gives
    /// an app to get out of the way, and it stopped the phone app every time it was left
    /// (the system's report: "scene-update watchdog transgression").
    /// `CoverCheck.swift` shows it in a simulator. Let go when the system says memory is short.
    @ObservationIgnored private var covers: [String: UIImage] = [:]
    /// Cover files looked for and not there, until the next cover arrives (`artRevision` moves).
    @ObservationIgnored private var coversNotThere: (revision: Int, paths: Set<String>) = (-1, [])
    @ObservationIgnored private var memoryWatch: NSObjectProtocol?
    /// Games the owner has and has not installed, by PC.
    private(set) var notInstalledByHost: [String: [OwnedGame]] = [:]
    /// The games not installed that are on their way, by Steam's number, as each PC last said.
    private(set) var installsByHost: [String: [Int: InstallState]] = [:]
    /// What Steam's own Hidden collection holds for the account on each PC, by Steam's number.
    private(set) var steamHiddenByHost: [String: Set<Int64>] = [:]
    /// What each PC says of how it installs: without Steam's own window or not, and where to.
    private(set) var installWayByHost: [String: InstallWay] = [:]
    /// Asked for from here a moment ago: shown as starting until the PC says how the game stands.
    private var installsAsked: [String: [Int: Date]] = [:]
    /// For `-pythia.debug.installing "620=moving"` (debug builds): goes up each time the library
    /// asks how downloads stand, so that what shows the stand-in download is drawn again.
    /// (Not inside `#if DEBUG`: a property there is not observed.)
    private var debugInstallTurn = 0
    /// When the store's own app on a PC last saw each installed game played, by PC and then by
    /// the game's marker in the PC's app list ("steam:620").
    private(set) var playedOnPCByHost: [String: [String: Date]] = [:]
    /// The owner's Favorites collection in Steam on a PC, by Steam's number for each game.
    private(set) var favoritesByHost: [String: Set<Int64>] = [:]
    /// The owner's Steam games that are VR games, installed or not, by PC and then by Steam's
    /// number for each game. Empty for a PC that does not say.
    private(set) var vrByHost: [String: [Int: VRKind]] = [:]
    /// The PCs that say they can open SteamVR by itself, with no game (`home` in the same report).
    private(set) var vrHomeByHost: [String: Bool] = [:]
    /// How far each PC's own setup has got, as it last reported, by PC.
    private(set) var setupByHost: [String: PCSetup] = [:]
    /// Whether anything on a PC acts on its desk speakers setting, for the PCs that have said.
    /// The PC only stores that setting; on most PCs nothing acts on it.
    private(set) var deskSoundByHost: [String: Bool] = [:]
    /// PCs whose "add a Steam key" line in the library the user has put away.
    private(set) var keyHintDismissed = Set(UserDefaults.standard.stringArray(forKey: "pythia.setup.keyHintDismissed") ?? [])
    /// Wide art by "<PC>/<app>", and which of them have been asked for since the app started.
    @ObservationIgnored private var wideCache: [String: WideArt] = [:]
    @ObservationIgnored private var wideAsked: Set<String> = []
    @ObservationIgnored private let dataManager = DataManager()
    @ObservationIgnored private var discovery: DiscoveryManager?
    @ObservationIgnored private var assetManager: AppAssetManager?
    @ObservationIgnored private var clientCert = Data()
    @ObservationIgnored private var uniqueId = ""
    @ObservationIgnored private let workQueue = OperationQueue()
    @ObservationIgnored private var started = false

    private override init() {
        super.init()
    }

    // MARK: - Start-up

    /// Loads saved hosts and starts looking for PCs. Safe to call more than once.
    func start() {
        guard !started else { return }
        started = true

        // Generating the client key pair touches the disk and takes a moment the
        // first time, so it stays off the main thread.
        Task.detached(priority: .userInitiated) {
            CryptoManager.generateKeyPairUsingSSL()
            let cert = CryptoManager.readCertFromFile() ?? Data()
            let id = IdManager.getUniqueId() ?? ""
            await MainActor.run {
                self.clientCert = cert
                self.uniqueId = id
                self.loadSavedHosts()
                self.assetManager = AppAssetManager(callback: self)
                self.discovery = DiscoveryManager(hosts: self.hosts, andCallback: self,
                                                  uniqueId: id, cert: cert)
                self.startDiscovery()
                self.applyDebugLaunchOptions()
            }
        }
    }

    /// Automation hooks for simulator runs, where nothing can tap the UI:
    ///   simctl launch <sim> dev.rogersquare.pythia -pythia.debug.addHost 10.0.0.20 -pythia.debug.autoPair YES
    /// Debug builds only.
    private func applyDebugLaunchOptions() {
        #if DEBUG
        let defaults = UserDefaults.standard
        if let address = defaults.string(forKey: "pythia.debug.addHost") {
            NSLog("[Pythia debug] adding host %@", address)
            addHost(address: address)
        }
        if defaults.bool(forKey: "pythia.debug.autoPair") {
            Task { @MainActor in
                for _ in 0..<30 {
                    try? await Task.sleep(for: .seconds(1))
                    if let host = self.hosts.first(where: { $0.state == .online && $0.pairState != .paired }) {
                        NSLog("[Pythia debug] pairing with %@", host.name)
                        self.pair(host)
                        return
                    }
                    if !self.pairedHosts.isEmpty { return }
                }
            }
        }
        #endif
    }

    private func loadSavedHosts() {
        hosts = (dataManager.getHosts() as [TemporaryHost]?) ?? []
        for host in hosts where host.activeAddress == nil {
            host.activeAddress = host.localAddress ?? host.externalAddress ?? host.address ?? host.ipv6Address
        }
        #if DEBUG
        if let nowhere = Self.debugDeadHost {
            NSLog("[Pythia debug] every PC is at %@ for this run, where nothing answers", nowhere)
            for host in hosts {
                host.activeAddress = nowhere
                host.localAddress = nowhere
                host.address = nowhere
                host.externalAddress = nil
                host.ipv6Address = nil
            }
        }
        // `-pythia.debug.sampleHost YES` stands a paired PC in, for this run only and never
        // saved: with `sampleLibrary`, the app's screens can be looked at in a simulator that
        // has no PC to pair with. It has no address, so nothing is ever asked of it.
        if UserDefaults.standard.bool(forKey: "pythia.debug.sampleHost") {
            let sample = TemporaryHost()
            sample.uuid = "pythia-sample-host"
            sample.name = UserDefaults.standard.string(forKey: "pythia.debug.sampleHostName") ?? "Sample PC"
            sample.pairState = .paired
            sample.state = .online
            // (With `-pythia.debug.deadHost <address>` as well it does have an address, one
            // where nothing answers: a paired PC that is asleep or out of reach, which is asked
            // everything and answers nothing.)
            if let nowhere = Self.debugDeadHost {
                sample.activeAddress = nowhere
                sample.localAddress = nowhere
                sample.address = nowhere
            }
            hosts = [sample]
        }
        #endif
    }

    #if DEBUG
    /// `-pythia.debug.deadHost <address>` puts every saved PC at an address where nothing answers,
    /// for this run only and without saving it: what the app does when the PC's host is not
    /// running. Discovery's finds are ignored meanwhile, or the PC's real address would come back.
    static let debugDeadHost = UserDefaults.standard.string(forKey: "pythia.debug.deadHost")
    #endif

    /// For the test log: what the app as a whole is doing, then a line on the headset's radios.
    var testLogContext: String {
        "library window \(libraryVisible ? "open" : "closed"), "
            + (isStreaming ? "streaming, not looking for PCs" : vrPlaying ? "a VR game on, not looking for PCs" : "not streaming, looking for PCs")
            + "\nRadio: " + RadioWatch.line(streaming: isStreaming)
    }

    func startDiscovery() {
        guard !isStreaming, !vrPlaying else { return }
        discovery?.resetDiscoveryState()
        discovery?.startDiscovery()
    }

    func stopDiscovery() {
        discovery?.stopDiscovery()
    }

    // MARK: - Hosts

    var pairedHosts: [TemporaryHost] { hosts.filter { $0.pairState == .paired } }

    /// The PC the library shows: the last one used if it is still paired,
    /// otherwise the first paired host.
    var currentHost: TemporaryHost? {
        let paired = pairedHosts
        if let uuid = UserDefaults.standard.string(forKey: Keys.currentHost),
           let match = paired.first(where: { $0.uuid == uuid }) {
            return match
        }
        return paired.first
    }

    func select(_ host: TemporaryHost) {
        UserDefaults.standard.set(host.uuid, forKey: Keys.currentHost)
        artRevision += 1
    }

    func addHost(address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        addHostError = nil
        // Away from the main thread: this asks the PC at that address and waits for the
        // answer, which for an address nothing answers at is five seconds and more of waiting
        // (8.8 s of the app standing still, measured in a simulator, 2026-12-27).
        let discovery = self.discovery
        Task.detached { [weak self] in
            discovery?.discoverHost(trimmed) { host, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let host {
                        self.upsert([host])
                    } else {
                        self.addHostError = error ?? "Couldn't reach that PC."
                    }
                }
            }
        }
    }

    func remove(_ host: TemporaryHost) {
        discovery?.removeHost(fromDiscovery: host)
        dataManager.remove(host)
        hosts.removeAll { $0.uuid == host.uuid }
    }

    /// Whether the PC told us a usable MAC address to wake it with.
    func canWake(_ host: TemporaryHost) -> Bool {
        guard let mac = host.mac, !mac.isEmpty else { return false }
        return mac != "00:00:00:00:00:00"
    }

    /// Sends a wake packet, then checks on the PC for up to a minute.
    func wake(_ host: TemporaryHost) {
        guard canWake(host), !wakingHosts.contains(host.uuid) else { return }
        wakingHosts.insert(host.uuid)
        Task.detached { WakeOnLanManager.wake(host) }
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(3))
                await self.update(host)
                if host.state == .online { break }
            }
            self.wakingHosts.remove(host.uuid)
        }
    }

    /// Merges hosts reported by discovery into our list. The discovery manager
    /// already tracks them, so this only updates what the UI shows and then
    /// asks each host for its full status (pair state, running game).
    private func upsert(_ found: [TemporaryHost]) {
        #if DEBUG
        if Self.debugDeadHost != nil { return }
        #endif
        for host in found {
            if let existing = hosts.first(where: { $0.uuid == host.uuid }) {
                if existing !== host {
                    existing.state = host.state
                    existing.name = host.name
                    existing.address = host.address ?? existing.address
                    existing.localAddress = host.localAddress ?? existing.localAddress
                    existing.externalAddress = host.externalAddress ?? existing.externalAddress
                    existing.ipv6Address = host.ipv6Address ?? existing.ipv6Address
                    existing.activeAddress = host.activeAddress ?? existing.activeAddress
                }
                if !existing.updatePending {
                    Task { await self.update(existing) }
                }
            } else {
                hosts.append(host)
                Task { await self.update(host) }
            }
        }
    }

    // MARK: - Pairing

    func pair(_ host: TemporaryHost) {
        guard pairingHost == nil else { return }
        pairingError = nil
        pairingHost = host
        // The looking for PCs is stopped first, and its workers waited for: one that is in the
        // middle of asking a PC that does not answer takes its five seconds. Waited for away
        // from the main thread.
        let discovery = self.discovery
        Task {
            await Task.detached { discovery?.stopDiscoveryBlocking() }.value
            guard pairingHost === host else { return }
            guard let http = HttpManager(host: host),
                  let operation = PairManager(manager: http, clientCert: clientCert, callback: self) else {
                pairingError = "Couldn't start pairing."
                endPairing()
                return
            }
            workQueue.addOperation(operation)
        }
    }

    private func endPairing() {
        pairingPIN = nil
        pairingHost = nil
        startDiscovery()
    }

    // MARK: - Host status and apps

    /// Re-reads serverinfo for a host and saves what it reports.
    func update(_ host: TemporaryHost) async {
        guard !host.updatePending, let http = HttpManager(host: host) else { return }
        host.updatePending = true
        defer { host.updatePending = false }
        discovery?.pauseDiscovery(for: host)
        let response = ServerInfoResponse()
        // The request is built where it is sent from, away from the main thread. Building one
        // is not always free: for a PC whose port for secure requests is not known yet (any PC,
        // the first time it is asked after the app starts) `HttpManager` asks the PC for it
        // there and then and waits for the answer, five seconds for one that does not give it.
        // Built here on the main thread, that wait was the app standing still: iOS ended it
        // for that when it was put away meanwhile ("scene-update watchdog", build 202612272255,
        // the main thread in `ensureHttpsUrlPopulated` under this function and under
        // `requestHostPolicy`), and again for not leaving within five seconds when told to.
        await Task.detached {
            let request = HttpRequest(for: response,
                                      with: http.newServerInfoRequest(false),
                                      fallbackError: 401,
                                      fallbackRequest: http.newHttpServerInfoRequest())
            http.executeRequestSynchronously(request)
        }.value
        if response.isStatusOk() {
            host.state = .online
            response.populateHost(host)
            dataManager.update(host)
            readPermission(from: response, for: host)
        } else {
            host.state = .offline
            #if DEBUG
            // The stand-in PC has no address to answer from, and is there all the same.
            if host.uuid == "pythia-sample-host", Self.debugDeadHost == nil { host.state = .online }
            #endif
        }
        discovery?.resumeDiscovery(for: host)
    }

    /// Apollo adds a `Permission` bit field to serverinfo for a paired device.
    /// Hosts that do not send it (Sunshine, GeForce Experience) are never blocked.
    private func readPermission(from response: ServerInfoResponse, for host: TemporaryHost) {
        var permission = 0
        var known = host.pairState == .paired && response.getIntTag("Permission", value: &permission)
        #if DEBUG
        // Launch arguments arrive as strings, so read through integer(forKey:).
        if UserDefaults.standard.object(forKey: "pythia.debug.permission") != nil {
            permission = UserDefaults.standard.integer(forKey: "pythia.debug.permission")
            known = host.pairState == .paired
        }
        #endif
        #if DEBUG
        if known { NSLog("[Pythia debug] %@ reports permission 0x%lX", host.name, permission) }
        #endif
        let blocked = known && (permission & HostPermission.launch) == 0
        if blocked != launchBlocked.contains(host.uuid) {
            if blocked { launchBlocked.insert(host.uuid) } else { launchBlocked.remove(host.uuid) }
        }
    }

    /// Fetches the host's app list, keeps existing entries where ids match, and
    /// kicks off cover art downloads.
    func refreshApps(for host: TemporaryHost) async {
        guard host.pairState == .paired, !refreshingHosts.contains(host.uuid) else { return }
        refreshingHosts.insert(host.uuid)
        defer { refreshingHosts.remove(host.uuid) }

        discovery?.pauseDiscovery(for: host)
        let response = await Task.detached { ConnectionHelper.getAppList(for: host) }.value
        discovery?.resumeDiscovery(for: host)

        guard let response, response.isStatusOk(),
              let serverApps = response.getAppList() as? Set<TemporaryApp> else {
            return
        }

        var merged = OrderedSet<TemporaryApp>()
        for serverApp in serverApps.sorted(by: { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) {
            if let existing = host.appList.first(where: { $0.id == serverApp.id }) {
                existing.name = serverApp.name
                existing.hdrSupported = serverApp.hdrSupported
                existing.uuid = serverApp.uuid
                existing.source = serverApp.source
                existing.setHost(host)
                merged.append(existing)
            } else {
                serverApp.setHost(host)
                merged.append(serverApp)
            }
        }

        let removed = host.appList.subtracting(merged)
        for app in removed { dataManager.remove(app) }
        host.appList = merged
        dataManager.updateApps(forExisting: host)
        artRevision += 1

        assetManager?.retrieveAssets(from: host)
    }

    // MARK: - Desk monitor and desk audio

    /// Reads this device's host policy from the PC. Also tells the PC that this
    /// device has its own controls, so its tray app need not pop up on connect.
    func refreshHostPolicy(for host: TemporaryHost) async {
        await requestHostPolicy(for: host, changes: nil)
    }

    /// Changes the policy. The PC saves it for this device and, if we are the
    /// one streaming, applies it straight away.
    func setHostPolicy(for host: TemporaryHost, deskMonitorOn: Bool? = nil, deskAudioOn: Bool? = nil) async {
        var changes = ""
        if let deskMonitorOn { changes += "&display=" + (deskMonitorOn ? "primary" : "exclusive") }
        if let deskAudioOn { changes += "&mutedesk=" + (deskAudioOn ? "0" : "1") }
        guard !changes.isEmpty else { return }
        // Show the new state at once; the reply below corrects it if the PC refused.
        if var policy = hostPolicies[host.uuid] {
            if let deskMonitorOn { policy.deskMonitorOn = deskMonitorOn }
            if let deskAudioOn { policy.deskAudioOn = deskAudioOn }
            hostPolicies[host.uuid] = policy
        }
        await requestHostPolicy(for: host, changes: changes)
    }

    private func requestHostPolicy(for host: TemporaryHost, changes: String?) async {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return }
        let response = HttpResponse()
        // (Built where it is sent from, away from the main thread: building a request asks the PC
        // which port it takes secure requests on when that is not yet known, and waits for the answer.)
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newHostPolicyRequest(changes))) }.value
        guard response.isStatusOk(), let display = response.getStringTag("display") else {
            // Not an Apollo fork host, or it refused: only forget the policy if
            // we were just asking.
            if changes == nil { hostPolicies[host.uuid] = nil }
            return
        }
        var muted = 0
        _ = response.getIntTag("mutedesk", value: &muted)
        hostPolicies[host.uuid] = HostPolicy(deskMonitorOn: display.trimmingCharacters(in: .whitespacesAndNewlines) != "exclusive",
                                             deskAudioOn: muted == 0)
    }

    /// The host a stream configuration points at.
    func host(forAddress address: String?) -> TemporaryHost? {
        guard let address else { return nil }
        return hosts.first { $0.activeAddress == address || $0.address == address }
    }

    /// Asks the PC to close whatever game is running. Returns true if it did.
    @discardableResult
    func quitRunningApp(on host: TemporaryHost) async -> Bool {
        guard let http = HttpManager(host: host) else { return false }
        let response = HttpResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newQuitAppRequest())) }.value
        await update(host)
        bumpLibrary()
        return response.isStatusOk()
    }

    /// Tells views that library data outside the host model changed.
    func bumpLibrary() {
        artRevision += 1
    }

    /// Cover image for an app if the core has already downloaded it. The file
    /// is named after the host's app id, which changes whenever the cover
    /// does, so a decoded image can be kept for as long as its path exists.
    func coverImage(for app: TemporaryApp) -> UIImage? {
        let revision = artRevision
        // Kept by the PC and the app's id, which is what the file's name is made of: the
        // file's place itself is only worked out for a cover not yet in hand.
        guard let host = app.host() else { return nil }
        let key = host.uuid + "/" + app.id
        if let kept = covers[key] { return kept }
        // A file that is not there is not looked for again until something has arrived.
        if coversNotThere.revision != revision { coversNotThere = (revision, []) }
        if coversNotThere.paths.contains(key) { return nil }
        guard let path = AppAssetManager.boxArtPath(for: app), let image = UIImage(contentsOfFile: path) else {
            coversNotThere.paths.insert(key)
            return nil
        }
        if memoryWatch == nil {
            memoryWatch = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.covers.removeAll() }
            }
        }
        covers[key] = image
        return image
    }

    // MARK: - Stream configuration

    func streamConfiguration(for app: TemporaryApp) -> StreamConfiguration? {
        guard let host = app.host(),
              let address = host.activeAddress ?? host.address,
              let serverCert = host.serverCert else {
            return nil
        }

        let settings = StreamSettings.current
        let config = StreamConfiguration()
        config.host = address
        config.httpsPort = host.httpsPort
        config.appID = app.id
        config.appName = app.name
        config.serverCert = serverCert
        config.serverCodecModeSupport = host.serverCodecModeSupport
        config.width = Int32(settings.width)
        config.height = Int32(settings.height)
        // The shape last chosen for this PC, at the picture height from the settings.
        let shape = StreamSettings.shape(forHost: host.uuid)
        if shape != .standard {
            let size = shape.size(forHeight: settings.height)
            config.width = Int32(size.width)
            config.height = Int32(size.height)
        }
        config.frameRate = Int32(settings.frameRate)
        config.bitRate = Int32(settings.bitrateKbps)
        config.optimizeGameSettings = false
        config.playAudioOnPC = false
        config.useFramePacing = settings.framePacing
        config.swapABXYButtons = false
        config.reportControllerAsXbox = false
        config.multiController = true
        config.controllerSlotOffset = 0
        config.gamepadMask = ControllerSupport.getConnectedGamepadMask(config, settings: nil)
        config.audioConfiguration = AudioConfig.stereo

        var formats = VideoFormat.h264
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) {
            formats |= VideoFormat.h265
            if settings.hdr && AVPlayer.availableHDRModes.contains(.hdr10) {
                formats |= VideoFormat.h265Main10
            }
        }
        config.supportedVideoFormats = formats
        return config
    }

    /// True while a library window is on screen or has just been asked for.
    /// Every path that wants the library goes through `showLibrary`, so two
    /// of them firing together cannot open two windows.
    @ObservationIgnored var libraryVisible = false

    /// A finished stream window waiting to be closed. visionOS ignores a
    /// request to close an app's only window, so the stream window is closed
    /// by the library once the library is on screen (and the other way round
    /// at launch).
    @ObservationIgnored var sessionToClose: String?

    func showLibrary(using openWindow: OpenWindowAction) {
        guard !libraryVisible else { return }
        libraryVisible = true
        openWindow(id: SceneID.library)
    }

    /// Registers a stream about to open and returns the id its window is keyed by.
    func beginSession(_ config: StreamConfiguration, app: TemporaryApp) -> String {
        let id = UUID().uuidString
        config.sessionUUID = id
        sessions = [id: config]
        sessionGames = [:]
        if Self.reportsWhenUp(app) {
            sessionGames[id] = SessionGame(name: app.name,
                                           art: coverImage(for: app),
                                           freshLaunch: app.host()?.currentGame != app.id)
        }
        isStreaming = true
        return id
    }

    #if DEBUG
    /// For pictures: a session with no PC behind it, for a game of the stand-in library.
    func beginSampleSession(_ config: StreamConfiguration, name: String, art: UIImage?) -> String {
        let id = UUID().uuidString
        config.sessionUUID = id
        sessions = [id: config]
        sessionGames = [id: SessionGame(name: name, art: art, freshLaunch: true)]
        isStreaming = true
        return id
    }
    #endif

    /// A game the PC starts through a launcher and reports on, so its stream
    /// window can keep the desktop out of sight until the game is up.
    struct SessionGame {
        let name: String
        let art: UIImage?
        /// False when joining a game that is already running on the PC.
        let freshLaunch: Bool
    }

    /// By session id. Empty for apps the PC does not report on.
    private(set) var sessionGames: [String: SessionGame] = [:]

    private static func reportsWhenUp(_ app: TemporaryApp) -> Bool {
        #if DEBUG
        // `-pythia.debug.cover YES` treats every app as one the PC reports on.
        if UserDefaults.standard.bool(forKey: "pythia.debug.cover") { return true }
        #endif
        return app.source?.hasPrefix("steam:") == true
    }

    /// What the PC says about the game behind its running app: "none" (nothing
    /// reported yet), "starting", "running" or "ended". Nil when it cannot say:
    /// not an Apollo fork with the feature, or not reachable just now.
    func gameState(on host: TemporaryHost) async -> String? {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return nil }
        let response = HttpResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newGameStateRequest())) }.value
        guard response.isStatusOk(), let state = response.getStringTag("state") else { return nil }
        return state.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The screen the PC streams its running game from, as its Apollo reports it.
    struct HostScreen: Equatable {
        /// Zero when the game is not on a screen of its own (the PC's monitor is being shown).
        var width: Int
        var height: Int
        /// Whether rejoining the game at another size gives it a screen of that size.
        var reshapes: Bool
        /// The size Windows has that screen at this moment, nil when the PC does not say (an
        /// Apollo from before it did). `width` and `height` are what the screen was made for;
        /// this differs when something on the PC has changed its resolution since, a game in
        /// full screen at a resolution of its own most often.
        var nowWidth: Int?
        var nowHeight: Int?

        /// The size to go by: what the screen is at now where the PC says, else what it was made for.
        var current: (width: Int, height: Int) {
            if let nowWidth, let nowHeight, nowWidth > 0, nowHeight > 0 { return (nowWidth, nowHeight) }
            return (width, height)
        }
    }

    /// Nil when the PC cannot say: not Pythia's Apollo, an older one, or not reachable just now.
    func hostScreen(on host: TemporaryHost) async -> HostScreen? {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return nil }
        let response = HttpResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newGameStateRequest())) }.value
        func number(_ tag: String) -> Int? {
            response.getStringTag(tag).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        guard response.isStatusOk(), let width = number("screenwidth"), let height = number("screenheight") else {
            return nil
        }
        return HostScreen(width: width, height: height, reshapes: number("screenreshape") == 1,
                          nowWidth: number("screennowwidth"), nowHeight: number("screennowheight"))
    }

    /// Where to send a Steam Controller's own reports so the PC presents it as a virtual one.
    struct SteamControllerLink: Equatable {
        var port: UInt16
        /// Signs every datagram of the relay.
        var key: Data
    }

    /// Asks the PC to present a virtual Steam Controller for this device's running stream.
    /// Nil when it cannot: not Pythia's Apollo, no driver for it there, or not reachable.
    func steamControllerLink(on host: TemporaryHost) async -> SteamControllerLink? {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return nil }
        let response = HttpResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newSteamControllerRequest())) }.value
        func tag(_ name: String) -> String? { response.getStringTag(name)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard response.isStatusOk(), tag("supported") == "1",
              let port = tag("port").flatMap({ UInt16($0) }), let hex = tag("key"), hex.count == 64 else { return nil }
        var key = Data(capacity: 32)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            key.append(byte)
            index = next
        }
        // Apollo writes a run of bytes as text last byte first (its `util::hex_vec`), as it does
        // elsewhere in the streaming protocol. Read in the order written, every datagram failed
        // the PC's check and was dropped without a word, and the controller went as a pad.
        key.reverse()
        return SteamControllerLink(port: port, key: key)
    }

    /// What the PC says about the data rate of this device's running stream.
    struct StreamRate {
        /// Whether the PC can change the rate without restarting the stream.
        var live: Bool
        /// The rate its encoder is working at, in kbps.
        var encoderKbps: Int
    }

    /// Asks the PC what data rate this device's stream is running at, or, with `kbps`, asks it
    /// to change to that. Nil when it cannot say: not Pythia's Apollo, no stream, or not reachable.
    func streamRate(on host: TemporaryHost, ask kbps: Int? = nil) async -> StreamRate? {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return nil }
        let response = HttpResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newBitrateRequest(Int32(kbps ?? 0)))) }.value
        guard response.isStatusOk(), let live = response.getStringTag("live") else { return nil }
        let encoder = response.getStringTag("encoder")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return StreamRate(live: live.trimmingCharacters(in: .whitespacesAndNewlines) == "1", encoderKbps: Int(encoder) ?? 0)
    }

    func streamConfiguration(forSession id: String) -> StreamConfiguration? {
        sessions[id]
    }

    /// Marks a session finished. Its configuration is kept until the next
    /// session starts so the closing window still has something to show.
    func endSession(_ id: String) {
        if sessions[id] != nil { isStreaming = false }
    }

    private enum Keys {
        static let currentHost = "pythia.currentHostUUID"
    }
}

// MARK: - Constants from moonlight-common-c (Limelight.h)

enum VideoFormat {
    static let h264: Int32 = 0x0001
    static let h265: Int32 = 0x0100
    static let h265Main10: Int32 = 0x0200
}

/// What the PC does with its own desk while it streams to this device.
struct HostPolicy: Equatable {
    /// The desk monitor stays on (extended) instead of being switched off.
    var deskMonitorOn: Bool
    /// The desk speakers keep playing instead of being muted.
    var deskAudioOn: Bool
}

/// Apollo's per-device permission bits (src/crypto.h, PERM).
enum HostPermission {
    static let launch = 0x0400_0000
}

enum AudioConfig {
    /// MAKE_AUDIO_CONFIGURATION(channelCount: 2, channelMask: 0x3)
    static let stereo = (0x3 << 16) | (2 << 8) | 0xCA
}

/// Stream quality the user can change. Kept deliberately small for now.
struct StreamSettings {
    var width = 1920
    var height = 1080
    var frameRate = 60
    var bitrateKbps = 20_000
    var hdr = false
    /// Show frames evenly at the cost of a little delay.
    var framePacing = false
    /// Show the performance readout over the game.
    var showStats = false
    /// Lower the data rate while playing when frames are being lost, and bring it back after.
    var adaptiveRate = true

    enum Keys {
        static let width = "pythia.stream.width"
        static let height = "pythia.stream.height"
        static let frameRate = "pythia.stream.fps"
        static let bitrate = "pythia.stream.bitrate"
        static let hdr = "pythia.stream.hdr"
        static let framePacing = "pythia.stream.pacing"
        static let showStats = "pythia.stream.stats"
        /// Whether the readout is open to its detail.
        static let statsDetail = "pythia.stream.statsDetail"
        static let adaptiveRate = "pythia.stream.adaptive"
        /// Joy-Con and Switch controllers send each face button as the Xbox button in its place.
        /// (Read by the streaming core under this name: ControllerSupport.m.)
        static let nintendoPositions = "pythia.controllers.nintendoPositions"
    }

    static var current: StreamSettings {
        var settings = StreamSettings()
        let defaults = UserDefaults.standard
        if let width = defaults.object(forKey: Keys.width) as? Int { settings.width = width }
        if let height = defaults.object(forKey: Keys.height) as? Int { settings.height = height }
        if let fps = defaults.object(forKey: Keys.frameRate) as? Int { settings.frameRate = fps }
        if let kbps = defaults.object(forKey: Keys.bitrate) as? Int { settings.bitrateKbps = kbps }
        settings.hdr = defaults.bool(forKey: Keys.hdr)
        settings.framePacing = defaults.bool(forKey: Keys.framePacing)
        settings.showStats = defaults.bool(forKey: Keys.showStats)
        if let adaptive = defaults.object(forKey: Keys.adaptiveRate) as? Bool { settings.adaptiveRate = adaptive }
        return settings
    }

    /// A data rate that suits a picture: Moonlight's own rule of thumb, 20 Mbps
    /// for 1080p at 60 and in proportion from there, rounded to a choice on the list.
    static func suggestedBitrateKbps(width: Int, height: Int, frameRate: Int) -> Int {
        let pixels = Double(width * height) / Double(1920 * 1080)
        let frames = Double(frameRate) / 60
        let wanted = 20.0 * pow(pixels, 0.75) * pow(frames, 0.75)
        let choices = [10, 15, 20, 30, 40, 50, 80, 100, 150]
        let nearest = choices.min(by: { abs(Double($0) - wanted) < abs(Double($1) - wanted) }) ?? 20
        return nearest * 1000
    }
}

// MARK: - Core callbacks (arrive on background threads)

extension HostStore: DiscoveryCallback {
    nonisolated func updateAllHosts(_ hosts: [Any]!) {
        guard let found = hosts as? [TemporaryHost] else { return }
        Task { @MainActor in self.upsert(found) }
    }
}

extension HostStore: PairCallback {
    nonisolated func startPairing(_ PIN: String!) {
        #if DEBUG
        NSLog("[Pythia debug] pairing PIN %@", PIN ?? "nil")
        #endif
        Task { @MainActor in self.pairingPIN = PIN }
    }

    nonisolated func pairSuccessful(_ serverCert: Data!) {
        Task { @MainActor in
            if let host = self.pairingHost {
                host.serverCert = serverCert
                host.pairState = .paired
                await self.update(host)
                self.select(host)
                await self.refreshApps(for: host)
            }
            self.endPairing()
        }
    }

    nonisolated func pairFailed(_ message: String!) {
        Task { @MainActor in
            self.pairingError = message ?? "Pairing failed."
            self.endPairing()
        }
    }

    // MARK: Games not installed

    /// A game the owner has in a store's library and has not installed on the PC.
    struct OwnedGame: Identifiable, Hashable {
        /// The store's own number for the game (Steam's app id).
        let id: Int
        let name: String
        let minutesPlayed: Int
        let lastPlayed: Date?

        /// What the library calls it when a controller is on it. Never the same as an installed game's.
        var rowID: String { "owned-\(id)" }
        /// The PC has no art for a game it has not installed: Steam's own picture server has.
        /// The upright cover first; newer games are not kept under that plain name, and for
        /// those the wide header picture usually still is.
        var coverURLs: [URL] {
            ["library_600x900.jpg", "header.jpg"].compactMap {
                URL(string: "https://shared.steamstatic.com/store_item_assets/steam/apps/\(id)/\($0)")
            }
        }
    }

    /// The games not installed on a PC, most recently played first. Empty on a PC that has no
    /// list to give: not Pythia's Apollo, or no library key set in its tray app.
    func notInstalled(for host: TemporaryHost) -> [OwnedGame] {
        let hiding = hiddenState(on: host)
        return allNotInstalled(for: host).filter { !hiding.hides($0) }
    }

    /// The games not installed that are hidden: in Steam, or here.
    func hiddenNotInstalled(for host: TemporaryHost) -> [OwnedGame] {
        let hiding = hiddenState(on: host)
        return allNotInstalled(for: host).filter { hiding.hides($0) }
    }

    /// What Steam's own Hidden collection holds for the account on a PC. Empty where the PC
    /// does not say (an older Pythia Host): then only what was hidden here is hidden.
    func steamHidden(for host: TemporaryHost) -> Set<Int64> {
        #if DEBUG
        // `-pythia.debug.steamHidden "620,1145360"`: those games as if Steam hid them.
        if let said = UserDefaults.standard.string(forKey: "pythia.debug.steamHidden") {
            return Set(said.split(separator: ",").compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) })
        }
        #endif
        return steamHiddenByHost[host.uuid] ?? []
    }

    private func allNotInstalled(for host: TemporaryHost) -> [OwnedGame] {
        #if DEBUG
        // `-pythia.debug.sampleSize 247`: as many made-up games as make the library that large.
        if !SampleLibrary.standInOwned.isEmpty {
            return SampleLibrary.standInOwned.map { OwnedGame(id: $0.id, name: $0.name, minutesPlayed: 0, lastPlayed: nil) }
        }
        if UserDefaults.standard.bool(forKey: "pythia.debug.sampleOwned") {
            // Real Steam numbers, so their pictures load; the list itself is made up. The last
            // four are there for the covers' sake: three newer games whose pictures Steam keeps
            // under a folder with a made-up name, and a number no game has.
            return [(620, "Portal 2"), (1145360, "Hades"), (413150, "Stardew Valley"), (504230, "Celeste"),
                    (367520, "Hollow Knight"), (105600, "Terraria"), (264710, "Subnautica"), (220, "Half-Life 2"),
                    (646570, "Slay the Spire"), (292030, "The Witcher 3: Wild Hunt"),
                    (2767030, "Marvel Rivals"), (3527290, "PEAK"), (1808500, "ARC Raiders"), (999_999_937, "No Such Game")]
                .map { OwnedGame(id: $0.0, name: $0.1, minutesPlayed: 0, lastPlayed: nil) }
        }
        // A made-up PC with something still to do has no list to give either.
        if UserDefaults.standard.string(forKey: "pythia.debug.setup").flatMap(PCSetup.sample)?.toDo != nil { return [] }
        #endif
        return notInstalledByHost[host.uuid] ?? []
    }

    /// Whether to offer the desk speakers switch for a PC. Not when the PC has said that nothing
    /// there acts on it: the switch would change nothing, because the PC already sends the game's
    /// sound here by itself. A PC that has not said keeps the switch, as before.
    func offersDeskSound(for host: TemporaryHost) -> Bool {
        deskSoundByHost[host.uuid] != false
    }

    /// What a PC's library answer says about its desk speakers setting: whether anything there
    /// acts on it. Only a plain yes or no counts; a number, a word or nothing at all is a PC
    /// that has not said.
    static func deskSound(inLibraryAnswer root: [String: Any]?) -> Bool? {
        let desk = (root?["setup"] as? [String: Any])?["desk"] as? [String: Any]
        guard let sound = desk?["sound"] as? NSNumber, CFGetTypeID(sound) == CFBooleanGetTypeID() else { return nil }
        return sound.boolValue
    }

    /// How far a PC's own setup has got, as the PC last reported it.
    func setup(for host: TemporaryHost) -> PCSetup {
        #if DEBUG
        if let sample = UserDefaults.standard.string(forKey: "pythia.debug.setup").flatMap(PCSetup.sample) { return sample }
        #endif
        return setupByHost[host.uuid] ?? .unknown
    }

    /// Whether the library says, where the games not installed would be, that the PC has no
    /// Steam key yet. Only when the key is the one thing missing, and until the user puts the
    /// line away; the PCs screen goes on saying it.
    func showsKeyHint(for host: TemporaryHost) -> Bool {
        setup(for: host).toDo == .addSteamKey && !keyHintDismissed.contains(host.uuid)
    }

    func dismissKeyHint(for host: TemporaryHost) {
        keyHintDismissed.insert(host.uuid)
        UserDefaults.standard.set(keyHintDismissed.sorted(), forKey: "pythia.setup.keyHintDismissed")
    }

    func refreshNotInstalled(for host: TemporaryHost) async {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return }
        let response = AppAssetResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newLibraryRequest())) }.value
        // Anything that is not the list (an older Apollo's error page, nothing at all) means none.
        var games: [OwnedGame] = []
        if let data = response.data,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["games"] as? [[String: Any]] {
            games = list.compactMap { entry in
                guard let id = (entry["appid"] as? NSNumber)?.intValue, id > 0,
                      let name = entry["name"] as? String, !name.isEmpty else { return nil }
                let last = (entry["last"] as? NSNumber)?.doubleValue ?? 0
                return OwnedGame(id: id, name: name,
                                 minutesPlayed: (entry["minutes"] as? NSNumber)?.intValue ?? 0,
                                 lastPlayed: last > 0 ? Date(timeIntervalSince1970: last) : nil)
            }
            .sorted { a, b in
                if a.lastPlayed != b.lastPlayed { return (a.lastPlayed ?? .distantPast) > (b.lastPlayed ?? .distantPast) }
                if a.minutesPlayed != b.minutesPlayed { return a.minutesPlayed > b.minutesPlayed }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
        if notInstalledByHost[host.uuid] != games {
            notInstalledByHost[host.uuid] = games
        }
        // The same answer says when Steam last saw each installed game played.
        var played: [String: Date] = [:]
        if let data = response.data,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["played"] as? [[String: Any]] {
            for entry in list {
                if let source = entry["source"] as? String, let last = (entry["last"] as? NSNumber)?.doubleValue, last > 0 {
                    played[source] = Date(timeIntervalSince1970: last)
                }
            }
        }
        if playedOnPCByHost[host.uuid] != played {
            playedOnPCByHost[host.uuid] = played
        }
        var favorites: Set<Int64> = []
        if let data = response.data,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["favorites"] as? [NSNumber] {
            favorites = Set(list.map(\.int64Value))
        }
        if favoritesByHost[host.uuid] != favorites {
            favoritesByHost[host.uuid] = favorites
        }
        // And what the owner has hidden in Steam itself.
        var steamHidden: Set<Int64> = []
        if let data = response.data,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["hidden"] as? [NSNumber] {
            steamHidden = Set(list.map(\.int64Value))
        }
        if steamHiddenByHost[host.uuid] != steamHidden {
            steamHiddenByHost[host.uuid] = steamHidden
        }
        // Which of the owner's games are VR games, installed or not.
        var vr: [Int: VRKind] = [:]
        var vrHome = false
        if let data = response.data,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let reported = root["vr"] as? [String: Any]
            vr = VRKind.games(reported: reported)
            vrHome = (reported?["home"] as? NSNumber)?.boolValue ?? false
        }
        if vrByHost[host.uuid] != vr {
            vrByHost[host.uuid] = vr
        }
        if vrHomeByHost[host.uuid] != vrHome {
            vrHomeByHost[host.uuid] = vrHome
        }
        // Which of the games not installed are on their way, and how the PC goes about installing.
        var installs: [Int: InstallState] = [:]
        var way = InstallWay()
        if let data = response.data,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for entry in root["installing"] as? [[String: Any]] ?? [] {
                guard let id = (entry["appid"] as? NSNumber)?.intValue,
                      let stage = (entry["state"] as? String).flatMap(InstallState.Stage.init(rawValue:)) else { continue }
                installs[id] = InstallState(stage: stage, total: (entry["total"] as? NSNumber)?.int64Value ?? 0,
                                            done: (entry["done"] as? NSNumber)?.int64Value ?? 0,
                                            rate: (entry["rate"] as? NSNumber)?.int64Value ?? 0)
            }
            way.quiet = (root["quiet_install"] as? NSNumber)?.boolValue ?? false
            if let target = root["install_to"] as? [String: Any] {
                way.drive = target["drive"] as? String ?? ""
                way.free = (target["free"] as? NSNumber)?.int64Value ?? 0
            }
        }
        if installsByHost[host.uuid] != installs {
            installsByHost[host.uuid] = installs
        }
        // What the PC now says of a game takes the place of having asked for it.
        for id in installs.keys { installsAsked[host.uuid]?[id] = nil }
        if installWayByHost[host.uuid] != way {
            installWayByHost[host.uuid] = way
        }
        // And how far the PC's own setup has got. No answer at all changes nothing: the PC may
        // only be asleep. An answer that is not a library is another streaming program's.
        if let data = response.data, !data.isEmpty {
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let setup: PCSetup = root?["games"] is [Any] ? PCSetup(reported: root?["setup"] as? [String: Any]) : .otherProgram
            if setupByHost[host.uuid] != setup {
                setupByHost[host.uuid] = setup
            }
            // And whether its desk speakers setting does anything there.
            var answer = root
            #if DEBUG
            // `-pythia.debug.deskSound no|yes|word`: the PC's answer with that put in its place,
            // as the PC would have written it, so that the reading below is what is tried.
            if let said = UserDefaults.standard.string(forKey: "pythia.debug.deskSound") {
                let value = said == "no" ? "false" : said == "yes" ? "true" : "\"\(said)\""
                let made = try? JSONSerialization.jsonObject(with: Data("{\"desk\":{\"sound\":\(value)}}".utf8))
                answer?["setup"] = made
            }
            #endif
            let sound = Self.deskSound(inLibraryAnswer: answer)
            if deskSoundByHost[host.uuid] != sound {
                deskSoundByHost[host.uuid] = sound
            }
        }
    }

    /// How far a game that is not installed yet has got on the PC.
    struct InstallState: Equatable {
        enum Stage: String {
            /// Asked for; Steam has not begun.
            case starting
            /// Steam is fetching it.
            case downloading
            /// Steam's own install window is up on the PC, waiting for an answer there.
            case asked
        }
        var stage: Stage
        var total: Int64 = 0
        var done: Int64 = 0
        /// How many of `total`'s bytes arrive in a second at the moment, where the PC says
        /// (a Pythia Host that reckons a download as it runs); 0 where it does not.
        var rate: Int64 = 0

        /// How much of it is here, 0 to 1, where the PC knows how much there is.
        var share: Double? { total > 0 ? min(1, Double(done) / Double(total)) : nil }

        /// The share as a figure worth showing: nil until something of it is here. Steam's own
        /// record of a download stands at nothing until the download ends, so a PC that does
        /// not reckon it as it runs says "0 of so much" all the way: that is no figure, and
        /// is shown as a ring that turns, not as 0%.
        var shownShare: Double? { share.flatMap { $0 > 0 ? $0 : nil } }

        /// The figure in whole hundredths, rounded down: a download is at 100 when it is over.
        var percent: Int? { shownShare.map { min(99, Int(($0 * 100).rounded(.down))) } }

        /// About how long is left at the speed it has now, in seconds; nil where the PC gives no speed.
        var secondsLeft: Double? { rate > 0 && total > done ? Double(total - done) / Double(rate) : nil }

        /// "2 min left", "under a minute left", "1 h 20 min left"; nil without a speed.
        var leftWords: String? {
            guard let seconds = secondsLeft else { return nil }
            if seconds < 50 { return "under a minute left" }
            let minutes = Int((seconds / 60).rounded())
            if minutes < 60 { return "\(minutes) min left" }
            // Past the hour, to the nearest five minutes: it is a reckoning.
            let rest = minutes % 60 / 5 * 5
            return rest == 0 ? "\(minutes / 60) h left" : "\(minutes / 60) h \(rest) min left"
        }

        /// How it stands in a few words, for a line under a game's name or beside it.
        var words: String {
            switch stage {
            case .asked: return "Steam is waiting on the PC's screen"
            case .starting: return "Starting to download"
            case .downloading:
                guard let percent else { return "Downloading" }
                return "Downloading, \(percent)%" + (leftWords.map { " · about \($0)" } ?? "")
            }
        }
    }

    /// How a PC installs a game asked for from a device.
    struct InstallWay: Equatable {
        /// It begins the download itself; Steam's own window is not needed.
        var quiet = false
        /// The drive a new game goes to ("C:") and its free room in bytes, where the PC says.
        var drive = ""
        var free: Int64 = 0
    }

    /// For `-pythia.debug.installing "620=moving"` (debug builds): when the app started.
    private static let debugBegan = Date()

    /// How a game that is not installed stands on the PC: on its way, or nil.
    func installState(of game: OwnedGame, on host: TemporaryHost) -> InstallState? {
        #if DEBUG
        // `-pythia.debug.installing "1091500=0.4"` (or `=starting`, `=asked`): that game as if it
        // were on its way, for pictures from the simulator.
        if let words = UserDefaults.standard.string(forKey: "pythia.debug.installing") {
            let parts = words.split(separator: "=")
            if parts.count == 2, Int(parts[0]) == game.id {
                // `=moving`: a download that runs, a hundredth every second from a few seconds
                // after the app starts, as a PC that reckons it would say every two seconds.
                if parts[1] == "moving" {
                    _ = debugInstallTurn
                    let total: Int64 = 48_000_000_000
                    let seconds = Date().timeIntervalSince(Self.debugBegan) - 6
                    if seconds < 0 { return InstallState(stage: .starting) }
                    let share = min(0.995, (seconds / 2).rounded(.down) * 2 / 100)
                    return InstallState(stage: .downloading, total: total, done: Int64(share * Double(total)), rate: share < 0.995 ? total / 100 : 0)
                }
                if let share = Double(parts[1]) { return InstallState(stage: .downloading, total: 48_000_000_000, done: Int64(share * 48_000_000_000)) }
                if let stage = InstallState.Stage(rawValue: String(parts[1])) { return InstallState(stage: stage) }
            }
        }
        #endif
        if let said = installsByHost[host.uuid]?[game.id] { return said }
        // Asked for from here and not yet in the PC's answer: for two and a half minutes, starting.
        if let asked = installsAsked[host.uuid]?[game.id], Date().timeIntervalSince(asked) < 150 { return InstallState(stage: .starting) }
        return nil
    }

    /// The games on their way to a PC, each with how it stands: the ones Steam is fetching
    /// first, the furthest along at the head.
    func arriving(on host: TemporaryHost) -> [(game: OwnedGame, state: InstallState)] {
        allNotInstalled(for: host)
            .compactMap { game in installState(of: game, on: host).map { (game, $0) } }
            .sorted { ($0.state.share ?? -1) > ($1.state.share ?? -1) }
    }

    /// Something is on its way to the PC, or was asked for a moment ago: its answer is worth asking for often.
    func isInstalling(on host: TemporaryHost) -> Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "pythia.debug.installing")?.hasSuffix("=moving") == true {
            // (And the stand-in download moves on: what a turn of asking the PC would bring.)
            debugInstallTurn += 1
            return true
        }
        #endif
        if !(installsByHost[host.uuid] ?? [:]).isEmpty { return true }
        return (installsAsked[host.uuid] ?? [:]).values.contains { Date().timeIntervalSince($0) < 150 }
    }

    func installWay(for host: TemporaryHost) -> InstallWay {
        #if DEBUG
        // `-pythia.debug.quietInstall "C:=121"`: a PC that installs without Steam's window, onto that drive with that many GB free.
        if let words = UserDefaults.standard.string(forKey: "pythia.debug.quietInstall") {
            let parts = words.split(separator: "=")
            return InstallWay(quiet: true, drive: parts.first.map(String.init) ?? "", free: Int64((parts.count > 1 ? Double(parts[1]) ?? 0 : 0) * 1_000_000_000))
        }
        #endif
        return installWayByHost[host.uuid] ?? InstallWay()
    }

    /// Asks the PC to install a game. A current Pythia Host begins the download itself (see
    /// `installWay`); an older one hands it to Steam's own window on the PC's screen, where
    /// nothing is installed until that is answered.
    func requestInstall(_ game: OwnedGame, on host: TemporaryHost) async -> Bool {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return false }
        let response = HttpResponse()
        await Task.detached { http.executeRequestSynchronously(HttpRequest(for: response, with: http.newLibraryInstallRequest(Int32(game.id)))) }.value
        if response.isStatusOk() { installsAsked[host.uuid, default: [:]][game.id] = Date() }
        return response.isStatusOk()
    }

    // MARK: Wide art

    /// A game's wide art: a banner, and the game's name as a picture to lay over it when the
    /// banner does not carry it.
    struct WideArt {
        let banner: UIImage
        let logo: UIImage?
        /// The banner again, small, greyed, softened and dimmed: the library keeps one of these
        /// per game behind the row, and draws it as it is.
        let backdrop: UIImage

        init(banner: UIImage, logo: UIImage?) {
            self.banner = banner
            self.logo = logo
            // Small, and already grey, soft and dim as the library shows it: see BakedArt.
            backdrop = BakedArt.make(banner, for: .backdrop)
        }
    }

    /// A library item's wide art: see `wideArt(for:)` for the PC's app behind it.
    func wideArt(for item: LibraryItem) -> WideArt? {
        #if DEBUG
        if let art = SampleLibrary.wideArt(for: item.id) { return art }
        #endif
        return item.app.flatMap { wideArt(for: $0) }
    }

    /// The wide art the PC's tray app exports for a game, if there is any yet. The first call for
    /// a game since the app started fetches it in the background; the copy kept from last time
    /// shows meanwhile, and the library redraws when the new one arrives. Nil on a PC that has
    /// none to give, which then shows the upright cover instead.
    func wideArt(for app: TemporaryApp) -> WideArt? {
        _ = artRevision
        guard let host = app.host(), let folder = Self.wideFolder(for: host) else { return nil }
        let id = app.id
        let key = "\(host.uuid)/\(id)"
        if !wideAsked.contains(key) {
            wideAsked.insert(key)
            if let banner = UIImage(contentsOfFile: folder.appendingPathComponent("\(id).wide").path) {
                let logo = UIImage(contentsOfFile: folder.appendingPathComponent("\(id).logo").path)
                wideCache[key] = WideArt(banner: banner, logo: logo)
            }
            Task { await fetchWideArt(for: app, on: host, key: key, into: folder) }
        }
        return wideCache[key]
    }

    private func fetchWideArt(for app: TemporaryApp, on host: TemporaryHost, key: String, into folder: URL) async {
        guard host.pairState == .paired, let http = HttpManager(host: host) else { return }
        let id = app.id
        let cover = AppAssetManager.boxArtPath(for: app).flatMap { FileManager.default.contents(atPath: $0) }
        let fetched: (banner: Data?, logo: Data?) = await Task.detached {
            func asset(_ index: Int32) -> Data? {
                let response = AppAssetResponse()
                http.executeRequestSynchronously(HttpRequest(for: response, with: http.newAppAssetRequest(withAppId: id, index: index)))
                // A PC that knows nothing of wide art answers every index with the cover.
                guard let data = response.data, !data.isEmpty, data != cover else { return nil }
                return data
            }
            guard let banner = asset(1) else { return (nil, nil) }
            return (banner, asset(2))
        }.value

        // No banner: none on the PC, or the PC could not be asked. Either way, keep what there is.
        guard let bannerData = fetched.banner, let banner = UIImage(data: bannerData),
              banner.size.width > banner.size.height * 1.2 else { return }
        let logo = fetched.logo.flatMap { UIImage(data: $0) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? bannerData.write(to: folder.appendingPathComponent("\(id).wide"), options: .atomic)
        let logoFile = folder.appendingPathComponent("\(id).logo")
        if let logoData = fetched.logo, logo != nil {
            try? logoData.write(to: logoFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: logoFile)
        }
        wideCache[key] = WideArt(banner: banner, logo: logo)
        artRevision += 1
    }

    /// Beside the covers the streaming core keeps for this PC.
    private static func wideFolder(for host: TemporaryHost) -> URL? {
        guard !host.uuid.isEmpty, let caches = cachesFolder else { return nil }
        return caches.appendingPathComponent(host.uuid).appendingPathComponent("wide")
    }

    /// Asked of the system once: this is on the library's way each time it is drawn.
    private static let cachesFolder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first

    nonisolated func alreadyPaired() {
        Task { @MainActor in
            if let host = self.pairingHost {
                host.pairState = .paired
                await self.update(host)
                await self.refreshApps(for: host)
            }
            self.endPairing()
        }
    }
}

extension HostStore: AppAssetCallback {
    nonisolated func receivedAsset(for app: TemporaryApp!) {
        Task { @MainActor in self.artRevision += 1 }
    }
}
