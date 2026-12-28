//
//  StreamViewController.swift
//  Pythia
//
//  Runs one streaming session: the Moonlight connection, the video layer and
//  controller input. Everything the host tells us (rumble, gyro requests, LED)
//  is passed on to ControllerSupport.
//

import AVFoundation
import UIKit

final class StreamViewController: UIViewController {
    private let config: StreamConfiguration
    private var streamView: StreamView?
    private var controllerSupport: ControllerSupport?
    /// Feeds a controller visionOS does not hand to apps (the Steam Controller) into the stream.
    private var steamController: SteamControllerBridge?
    /// The headset's two tracked controllers, read together as one pad.
    private var sensePad: SensePadBridge?
    private var testLogTimer: Timer?
    private var streamManager: StreamManager?
    private weak var videoRenderer: VideoDecoderRenderer?
    private var surface: AVSampleBufferVideoRenderer?
    private let operationQueue = OperationQueue()
    private var stopped = false

    /// Called on the main thread whenever the session changes state.
    var onStatus: ((StreamStatus) -> Void)?
    /// Each finished second of the stream in numbers, once each.
    var onFigures: ((StreamFigures) -> Void)?
    /// The streaming core's verdict on the connection, whenever it changes: true while it is poor.
    var onConnectionPoor: ((Bool) -> Void)?
    /// Once a second: what the Steam Controller bridge is doing, in its own words.
    var onControllerStatus: ((String) -> Void)?
    /// The surface the picture was sent to refused it, and the picture is flat again. Once, with why.
    var onSurfaceRefused: ((String) -> Void)?
    /// The data rate in words, kept current by whoever is adjusting it. Goes into the test log.
    var rateNote = ""
    private var controllerRouteChosen = false
    /// Pythia's own controller reader was started for this stream (see viewDidLoad).
    private var bridgeStarted = false

    /// Whether a stream starts Pythia's own reader, which looks for a Steam Controller over
    /// Bluetooth. Always on the headset; on a phone, only with no controller of the system's.
    private static var readsControllersDirectly: Bool {
        #if os(iOS)
        return !ControllerFacts.systemPadConnected
        #else
        return true
        #endif
    }

    /// How a Steam Controller reaches this PC, once the PC has been asked: as itself on a
    /// virtual controller there (`link`), or as an ordinary pad (nil). Only the first call counts.
    func chooseSteamControllerRoute(_ link: HostStore.SteamControllerLink?) {
        guard !controllerRouteChosen, bridgeStarted, let bridge = steamController else { return }
        controllerRouteChosen = true
        // The PC's address is kept with its port ("10.1.2.3:47989"); the side channel wants the
        // address alone. Handing it the pair made the lookup fail, and the controller went as a pad.
        if let link, let host = config.host.flatMap({ Utils.addressPortString(toAddress: $0) }), !host.isEmpty {
            bridge.useVirtualController(atHost: host, port: link.port, key: link.key)
        } else {
            bridge.usePad()
        }
    }
    private var lastFiguresEnd = 0.0

    /// Where the picture is drawn: on this view's own flat layer (nil), or through a renderer
    /// that feeds a surface drawn elsewhere, such as a curved screen. This view then draws
    /// nothing and is see-through, but goes on taking the pointer.
    func useSurface(_ renderer: AVSampleBufferVideoRenderer?) {
        guard surface !== renderer else { return }
        surface = renderer
        if isViewLoaded { view.backgroundColor = renderer == nil ? .black : .clear }
        videoRenderer?.useSurfaceRenderer(renderer)
    }

    init(config: StreamConfiguration) {
        self.config = config
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = surface == nil ? .black : .clear
        UIApplication.shared.isIdleTimerDisabled = true

        let controllers = ControllerSupport(config: config, delegate: self)
        controllerSupport = controllers
        // Started now, not when the picture arrives, so it has the connecting time to find the
        // controller. It is announced to the PC once the connection is up.
        if let controllers {
            ReaderLog.shared.start()
            let bridge = SteamControllerBridge(controllerSupport: controllers)
            // The bridge is Pythia's own reader, for a Steam Controller, and while it has not
            // found one it asks for a Bluetooth scan every few seconds. On a phone a scan
            // through a game costs the picture: an iPhone Duo, played with a Joy-Con pair,
            // lost up to a tenth of its frames while the data rate went up and down for
            // nothing (2026-12-27). So there, with a controller the system reads already
            // connected, the bridge is not started: that controller is what is played with.
            // The headset is as it was: its system gives no Steam Controller to apps, and it
            // has its own rules for when the radio is kept quiet.
            bridgeStarted = Self.readsControllersDirectly
            if bridgeStarted { bridge.start() }
            steamController = bridge
            TestLog.send("CONTROLLERS\n" + ControllerFacts.describe()
                         + "\nPythia's own reader: \(bridgeStarted ? "started" : "not started, a controller is connected through \(ThisDevice.system)")",
                         toHostAt: config.host)
            let pair = SensePadBridge(controllerSupport: controllers)
            pair.start()
            sensePad = pair
            let address = config.host
            testLogTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak bridge] _ in
                Task { @MainActor in
                    guard let self, let bridge else { return }
                    let stats = self.streamManager?.getStatsOverlayText() ?? ""
                    if self.surface != nil, let refusal = self.videoRenderer?.surfaceRefusal {
                        self.useSurface(nil)
                        self.onSurfaceRefused?(refusal)
                    }
                    self.onControllerStatus?(bridge.status)
                    if let figures = StreamFigures(self.streamManager?.getBitrateCheckMetrics()),
                       figures.windowEnd != self.lastFiguresEnd {
                        self.lastFiguresEnd = figures.windowEnd
                        self.onFigures?(figures)
                    }
                    TestLog.send("STREAM\n" + (stats.isEmpty ? "no figures yet" : stats)
                                 + (self.rateNote.isEmpty ? "" : "\nData rate: \(self.rateNote)")
                                 + "\nSteam Controller: \(bridge.status)\nSense controllers: \(self.sensePad?.status ?? "not read")"
                                 + "\nBluetooth: \(ControllerProbe.shared.radioNote)\nReader says: "
                                 + ReaderLog.shared.lines.suffix(4).joined(separator: " | "),
                                 toHostAt: address)
                }
            }
        }

        let streamView = StreamView(frame: view.bounds)
        streamView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        streamView.setupStreamView(controllers, interactionDelegate: self, config: config)
        view.addSubview(streamView)
        self.streamView = streamView

        let aspect = Float(config.width) / Float(config.height)
        let framePacing = config.useFramePacing
        let manager = StreamManager(config: config, rendererProvider: { [weak self] in
            let renderer = VideoDecoderRenderer(view: streamView, callbacks: self,
                                                streamAspectRatio: aspect, useFramePacing: framePacing)
            self?.videoRenderer = renderer
            if let surface = self?.surface { renderer?.useSurfaceRenderer(surface) }
            return renderer
        }, connectionCallbacks: self)
        streamManager = manager
        if let manager {
            operationQueue.addOperation(manager)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        streamView?.frame = view.bounds
    }

    /// Ends the session. Safe to call more than once.
    func stop() {
        guard !stopped else { return }
        stopped = true
        UIApplication.shared.isIdleTimerDisabled = false
        testLogTimer?.invalidate()
        testLogTimer = nil
        steamController?.stop()      // before the core goes: it hands its player number back
        steamController = nil
        sensePad?.stop()
        sensePad = nil
        controllerSupport?.cleanup()
        controllerSupport = nil
        let manager = streamManager
        streamManager = nil
        manager?.stopStream(completion: nil)
    }

    /// Ends the session so that another can take its place in the same window: nothing more is
    /// reported, and it returns only once the connection is fully down (or after a few seconds
    /// if the streaming core never says so), so the next one does not start into its remains.
    func stopForRestart() async {
        onStatus = nil
        onFigures = nil
        onConnectionPoor = nil
        onControllerStatus = nil
        onSurfaceRefused = nil
        guard !stopped else { return }
        stopped = true
        testLogTimer?.invalidate()
        testLogTimer = nil
        steamController?.stop()
        steamController = nil
        sensePad?.stop()
        sensePad = nil
        controllerSupport?.cleanup()
        controllerSupport = nil
        guard let manager = streamManager else { return }
        streamManager = nil
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var finished = false
            let finish = {
                guard !finished else { return }
                finished = true
                done.resume()
            }
            manager.stopStream(completion: finish)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: finish)
        }
    }

    private func report(_ status: StreamStatus) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped || status == .ended else { return }
            self.onStatus?(status)
        }
    }
}

// MARK: - ConnectionCallbacks (called from connection threads)

extension StreamViewController: ConnectionCallbacks {
    func connectionStarted() {
        DispatchQueue.main.async { [weak self] in
            self?.controllerSupport?.connectionEstablished()
            // Without this the core samples controllers and sends nothing: it was only ever
            // switched on by a mode button in the app this core came from.
            self?.controllerSupport?.setInputSyncEnabled(true)
        }
    }

    func videoContentShown() {
        report(.running)
    }

    func connectionTerminated(_ errorCode: Int32) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let wasStopped = self.stopped
            self.stop()
            if wasStopped || errorCode == 0 {
                self.onStatus?(.ended)
            } else {
                self.onStatus?(.failed("The connection to your PC was lost (error \(errorCode))."))
            }
        }
    }

    func stageStarting(_ stageName: UnsafePointer<CChar>!) {
        guard let stageName else { return }
        report(.starting("Starting \(String(cString: stageName))"))
    }

    func stageComplete(_ stageName: UnsafePointer<CChar>!) {}

    func stageFailed(_ stageName: UnsafePointer<CChar>!, withError errorCode: Int32, portTestFlags: Int32) {
        let stage = stageName.map { String(cString: $0) } ?? "connection"
        DispatchQueue.main.async { [weak self] in
            self?.stop()
            self?.onStatus?(.failed("Couldn't start \(stage) (error \(errorCode)). Check that the PC is reachable."))
        }
    }

    func launchFailed(_ message: String!) {
        let text: String
        if let message, !message.isEmpty {
            if message.localizedCaseInsensitiveContains("permission") {
                text = "Your PC refused to start this game: permission denied.\n\nOn the PC, click the Pythia Host icon by the clock and choose Open the web console. Go to PIN, then Device Management, and give this device the Launch Apps permission."
            } else {
                text = "Your PC couldn't start this game: \(message)"
            }
        } else {
            text = "Your PC couldn't start this game."
        }
        DispatchQueue.main.async { [weak self] in
            self?.stop()
            self?.onStatus?(.failed(text))
        }
    }

    func connectionStatusUpdate(_ status: Int32) {
        // 0 is fine, 1 is the core calling the connection poor.
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionPoor?(status != 0)
        }
    }

    func setHdrMode(_ enabled: Bool) {}

    func rumble(_ controllerNumber: UInt16, lowFreqMotor: UInt16, highFreqMotor: UInt16) {
        controllerSupport?.rumble(controllerNumber, lowFreqMotor: lowFreqMotor, highFreqMotor: highFreqMotor)
    }

    func rumbleTriggers(_ controllerNumber: UInt16, leftTrigger: UInt16, rightTrigger: UInt16) {
        controllerSupport?.rumbleTriggers(controllerNumber, leftTrigger: leftTrigger, rightTrigger: rightTrigger)
    }

    func setMotionEventState(_ controllerNumber: UInt16, motionType: UInt8, reportRateHz: UInt16) {
        controllerSupport?.setMotionEventState(controllerNumber, motionType: motionType, reportRateHz: reportRateHz)
    }

    func setControllerLed(_ controllerNumber: UInt16, r: UInt8, g: UInt8, b: UInt8) {
        controllerSupport?.setControllerLed(controllerNumber, r: r, g: g, b: b)
    }
}

// MARK: - Input delegates

extension StreamViewController: ControllerSupportDelegate {
    func gamepadPresenceChanged() {}
    func mousePresenceChanged() {}

    func streamExitRequested() {
        DispatchQueue.main.async { [weak self] in
            self?.stop()
            self?.onStatus?(.ended)
        }
    }
}

extension StreamViewController: UserInteractionDelegate {
    func userInteractionBegan() {}
    func userInteractionEnded() {}
}
