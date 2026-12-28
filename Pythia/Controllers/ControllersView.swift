//
//  ControllersView.swift
//  Pythia
//
//  The controllers this headset can use. Each one is drawn, and the drawing
//  shows its input as it happens, with a few facts about the device beside it.
//  The Steam Controller is read by Pythia directly over Bluetooth (visionOS
//  does not hand it to apps); other controllers come through visionOS.
//
//  The measurements that were used to get the Steam Controller working are
//  kept under Troubleshooting, closed unless asked for.
//

import GameController
import SwiftUI

struct ControllersView: View {
    @Environment(HostStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var probeError: String?
    @State private var showsTroubleshooting = false
    @AppStorage(StreamSettings.Keys.nintendoPositions) private var nintendoPositions = false
    #if os(visionOS)
    /// What is pressed on the headset's own tracked controllers (PlayStation VR2 Sense), for their drawing.
    @State private var sense = SenseReader()
    #endif

    #if DEBUG
    /// How many times the page has been worked out, for finding work done while it is not on show.
    nonisolated(unsafe) static var debugDraws = 0
    #endif

    /// On show now. The page is worked out thirty times a second only while it is.
    @State private var isShown = false

    var body: some View {
        // (A clock that never strikes while the page is out of sight: left running, it went on
        // being worked out ten times a second behind another tab.)
        TimelineView(.periodic(from: .now, by: isShown ? 1.0 / 30.0 : 3600)) { context in
            #if DEBUG
            let _ = { Self.debugDraws += 1 }()
            #endif
            let probe = ControllerProbe.shared
            let survey = BluetoothSurvey.shared
            let directPads = probe.running ? probe.poll() : []
            let pads = Self.pads(direct: directPads, at: context.date)

            ScrollView {
                VStack(spacing: 20) {
                    if let probeError {
                        Text(probeError).foregroundStyle(.red)
                    }
                    // The headset's tracked controllers are a pair, each half a gamepad: one card
                    // for the two, with their own drawing, and not a gamepad's card each.
                    #if os(visionOS)
                    let tracked = VRControllers.shared.units
                    if !tracked.isEmpty {
                        SenseCard(units: tracked, left: sense.left, right: sense.right)
                    }
                    let hasTracked = !tracked.isEmpty
                    #else
                    // (a phone has no tracked controllers of its own)
                    let hasTracked = false
                    #endif
                    if pads.isEmpty && !hasTracked {
                        NoController(looking: Self.waitingText(survey: survey))
                    }
                    ForEach(pads) { pad in
                        ControllerCard(state: pad, rumble: pad.id.hasPrefix("direct") ? { probe.rumble() } : nil)
                    }
                    // Those that come through visionOS are heard only while this page is looked at.
                    if hasTracked || pads.contains(where: { $0.id.hasPrefix("system") }) {
                        Text(Self.pressWords)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    #if os(iOS)
                    // Joy-Con are the phone's own controllers (two of them, one in each hand or
                    // on its rails): how their lettering goes to the PC is chosen here.
                    SettingToggle("Xbox Button Positions", detail: "Joy-Con and Switch controllers: the lower button is A.",
                                  tip: "A Nintendo controller has A on the right and B below, the other way round from an Xbox pad. Off, each button goes to the PC as the letter it carries. On, each goes as the Xbox button that sits in its place. From the next game on.",
                                  isOn: $nintendoPositions)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
                    #endif
                    ReportFormCard()
                    troubleshooting(probe: probe, survey: survey, directPads: directPads)
                }
                .padding(24)
            }
        }
        // By itself visionOS makes pinches of a controller's presses and keeps them from the
        // app. Asked for here, they come through the Game Controller framework for as long as
        // this page is what is looked at, and the drawings can show them: the tracked
        // controllers and every gamepad the system supports. (A Steam Controller is read by
        // Pythia directly and needs none of this.)
        .handlesGameControllerEvents(matching: .gamepad)
        .navigationTitle("Controllers")
        .onAppear {
            isShown = true
            startLooking()
        }
        .onDisappear {
            isShown = false
            stopLooking()
        }
        // Which tracked controllers are switched on, looked at while this screen is open.
        .task {
            #if os(visionOS)
            VRControllers.shared.look()
            while (try? await Task.sleep(for: .seconds(2))) != nil { VRControllers.shared.look() }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            // The Bluetooth permission prompt takes the app out of the foreground for a moment.
            if phase == .active { startLooking() }
        }
        .task {
            // Four times a second, what this screen reads goes to the PC as text.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                let host = store.currentHost
                TestLog.send(Self.reading(), toHostAt: host?.activeAddress ?? host?.address)
            }
        }
        .task {
            // SDL only scans for 20 seconds by itself, and loses a scan request made before
            // Bluetooth is on. Ask once the radio is up, and it keeps scanning until the screen closes.
            var waited = 0
            var inspected = false
            var sinceScan = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                let survey = BluetoothSurvey.shared
                if survey.radio == "On" {
                    // The reader hears about each advertising controller once per scan, so while
                    // it has none, start the scan again every so often. Not once a controller is
                    // connected: the reader finds those another way, and being told about one
                    // again makes it start over, which must not happen in the middle of pairing.
                    sinceScan += 2
                    if ControllerProbe.shared.gamepadCount == 0, !survey.steamControllerConnected, sinceScan >= 10 {
                        sinceScan = 0
                        ControllerProbe.shared.rescan()
                    } else {
                        ControllerProbe.shared.scan()
                    }
                }
                // A controller in sight that the reader has not picked up after a while: look into
                // it without waiting to be asked, so Troubleshooting has the whole story.
                if survey.sawSteamController, ControllerProbe.shared.gamepadCount == 0 {
                    waited += 2
                    if waited >= 10, !inspected {
                        inspected = true
                        survey.inspect()
                    }
                } else {
                    waited = 0
                }
            }
        }
    }

    /// Under the drawings: what pressing does on this page.
    private static var pressWords: String {
        #if os(visionOS)
        return "Look at this page while you press, and what you press lights up."
        #else
        return "What you press lights up."
        #endif
    }

    // MARK: Troubleshooting

    private func troubleshooting(probe: ControllerProbe, survey: BluetoothSurvey, directPads: [PYProbePad]) -> some View {
        DisclosureGroup(isExpanded: $showsTroubleshooting) {
            VStack(alignment: .leading, spacing: 14) {
                LabeledContent("Pythia", value: AppVersion.text)
                LabeledContent("Bluetooth for Pythia", value: survey.access)
                LabeledContent("Bluetooth radio", value: survey.radio)
                LabeledContent("Pythia's reader", value: Self.readerText(probe: probe))
                CheckLines(title: "Connected to this \(ThisDevice.product)",
                           lines: survey.connected,
                           empty: "Nothing Pythia can see")
                CheckLines(title: "Advertising nearby",
                           lines: survey.nearby,
                           empty: "Nothing with a name",
                           note: survey.unnamedNearby > 0 ? "and \(survey.unnamedNearby) with no name" : nil)
                ForEach(Array(directPads.enumerated()), id: \.offset) { _, pad in
                    RawReadings(pad: pad)
                }
                if survey.sawSteamController && directPads.isEmpty {
                    Button("Inspect the Steam Controller again") { survey.inspect() }
                }
                if !survey.inspection.isEmpty {
                    CheckLines(title: "Inspection", lines: survey.inspection, empty: "")
                }
                CheckLines(title: "What the reader says",
                           lines: ReaderLog.shared.lines,
                           empty: "Nothing yet")
            }
            .padding(.top, 14)
        } label: {
            Text("Troubleshooting").font(.headline)
        }
        .padding(20)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    // MARK: Looking

    private func startLooking() {
        #if os(visionOS)
        sense.start()
        #endif
        ReaderLog.shared.start()      // before the reader, so its first lines are caught
        BluetoothSurvey.shared.start()
        if ControllerProbe.shared.start() {
            probeError = nil
        } else {
            probeError = "Couldn't start: \(ControllerProbe.shared.lastError ?? "unknown error")"
        }
    }

    private func stopLooking() {
        #if os(visionOS)
        sense.stop()
        #endif
        ControllerProbe.shared.stop()
        BluetoothSurvey.shared.stop()
    }

    /// Every controller in sight: the ones Pythia reads itself, then the ones visionOS reports.
    private static func pads(direct: [PYProbePad], at date: Date) -> [PadState] {
        var pads = direct.enumerated().map { PadState(direct: $0.element, index: $0.offset) }
        // Not the headset's tracked controllers: those have a card of their own (SenseCard).
        pads += GCController.controllers()
            .filter { $0.productCategory != GCProductCategorySpatialController }
            .enumerated().map { PadState(system: $0.element, index: $0.offset) }
        #if DEBUG
        // `-pythia.debug.sampleController YES` adds a Steam Controller that plays by itself;
        // `ALL` adds one with everything held, for checking where each part lights.
        switch UserDefaults.standard.string(forKey: "pythia.debug.sampleController") {
        case "ALL": pads.insert(.sampleEverythingHeld, at: 0)
        case "YES": pads.insert(.sample(at: date.timeIntervalSinceReferenceDate), at: 0)
        default: break
        }
        #endif
        return pads
    }

    /// Everything this screen reads as plain text, for the test log. Other devices'
    /// names are left out: only how many are advertising.
    private static func reading() -> String {
        let probe = ControllerProbe.shared
        let survey = BluetoothSurvey.shared
        var lines: [String] = []
        lines.append("Bluetooth: \(survey.access), radio \(survey.radio)")
        lines.append("Connected to the \(ThisDevice.word): " + (survey.connected.isEmpty ? "nothing the app can see" : survey.connected.joined(separator: "; ")))
        lines.append("Steam Controller seen: \(survey.sawSteamController ? "yes" : "no"), connected: \(survey.steamControllerConnected ? "yes" : "no"); \(survey.nearby.count + survey.unnamedNearby) devices advertising nearby")
        lines.append("Reader: \(readerText(probe: probe))")
        for pad in GCController.controllers() {
            lines.append("Seen by \(ThisDevice.system): \(pad.vendorName ?? "controller") (\(pad.productCategory))")
        }
        let pads = probe.running ? probe.poll() : []
        for pad in pads {
            lines.append("PAD \(pad.name) [\(pad.type) \(String(format: "%04X:%04X", pad.vendor, pad.product))] battery \(pad.batteryPercent)")
            lines.append("  pressed: " + (pad.pressed.isEmpty ? "-" : pad.pressed.joined(separator: ", ")))
            lines.append("  axes: " + pad.axes.map { String(format: "%+.2f", $0.doubleValue) }.joined(separator: " "))
            for line in pad.touchpads { lines.append("  " + line) }
            if let gyro = pad.gyro { lines.append("  gyro: \(gyro)") }
            if let accel = pad.accel { lines.append("  accel: \(accel)") }
        }
        if !survey.inspection.isEmpty {
            lines.append("Inspection:")
            lines.append(contentsOf: survey.inspection.map { "  " + $0 })
        }
        let said = ReaderLog.shared.lines
        if !said.isEmpty {
            lines.append("Reader says:")
            lines.append(contentsOf: said.map { "  " + $0 })
        }
        return lines.joined(separator: "\n")
    }

    private static func waitingText(survey: BluetoothSurvey) -> String {
        if survey.access == "Not allowed" {
            return "Pythia is not allowed to use Bluetooth. Turn it on in Settings, Apps, Pythia."
        }
        if survey.radio != "On" {
            return "Waiting for Bluetooth: \(survey.radio.lowercased())."
        }
        if survey.sawSteamController {
            return "Steam Controller found. Connecting to it."
        }
        return "Looking for a Steam Controller."
    }

    private static func readerText(probe: ControllerProbe) -> String {
        guard probe.running else { return "Not running" }
        if probe.joystickCount == probe.gamepadCount {
            return "Running, \(probe.gamepadCount) found"
        }
        return "Running, \(probe.joystickCount) found, \(probe.gamepadCount) usable"
    }
}

// MARK: - One controller

private struct ControllerCard: View {
    let state: PadState
    let rumble: (() -> Void)?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 28) {
                ControllerDiagram(state: state).frame(minWidth: 420).onDarkPanel()
                details.frame(width: 240, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 20) {
                ControllerDiagram(state: state).onDarkPanel()
                details
            }
        }
        .padding(24)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.name).font(.title2.weight(.semibold))
            fact("Connection", state.connection)
            if let battery = state.battery {
                fact("Battery", "\(battery)%")
            }
            fact("In games", state.worksInGames ? "Ready" : "Not yet")
            if state.hasMotion {
                fact("Motion sensors", "Yes")
            }
            if let rumble {
                Button("Test rumble", action: rumble)
                    .padding(.top, 4)
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
        }
    }
}

// MARK: - The headset's tracked controllers

#if os(visionOS)

/// The PlayStation VR2 Sense pair: their drawing, lit where one is pressed, with what is known of
/// each beside it.
private struct SenseCard: View {
    let units: [VRControllerUnit]
    let left: SenseState?
    let right: SenseState?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 28) {
                SenseDiagram(left: left, right: right).frame(minWidth: 420)
                details.frame(width: 240, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 20) {
                SenseDiagram(left: left, right: right)
                details
            }
        }
        .padding(24)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PlayStation VR2 Sense").font(.title2.weight(.semibold))
            ForEach(units) { unit in
                fact(unit.isLeft == nil ? unit.name : unit.side, unit.batteryWords.map { "Battery \($0)" } ?? "Switched on")
            }
            fact("In VR games", "Ready")
            fact("On a screen", units.count > 1 ? "The two as one gamepad" : "Half a gamepad: switch the other one on")
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
        }
    }
}
#endif

/// A test setting for how a Steam Controller's reports reach a PC that presents it as itself.
private struct ReportFormCard: View {
    @AppStorage("pythia.controller.cableForm") private var cableForm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Steam Controller on the PC")
                .font(.headline)
            Picker("Reports go to the PC", selection: $cableForm) {
                Text("As the controller sends them").tag(false)
                Text("Dressed as a cable controller's").tag(true)
            }
            .sideBySideWhereThereIsRoom()
            Text("Changes how the trackpads feel. Applies to the next game you start.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .help("Only matters on a PC that shows the controller to Steam as itself.")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }
}

private struct NoController: View {
    let looking: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("No controller yet").font(.title2.weight(.semibold))
            Text(looking).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                Label("Steam Controller: put it in Bluetooth pairing mode. Leave it out of Settings, Bluetooth.", systemImage: "dot.radiowaves.left.and.right")
                #if os(iOS)
                Label("Joy-Con: hold the small round button on each one's rail until its lights run, then pair both in Settings, Bluetooth. They are joined into one controller.", systemImage: "gamecontroller")
                #endif
                Label("Other controllers: pair them in Settings, Bluetooth.", systemImage: "gearshape")
            }
            .font(.callout)
            .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(32)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }
}

// MARK: - Troubleshooting parts

/// A titled list of short lines, or one line saying there are none.
private struct CheckLines: View {
    let title: String
    let lines: [String]
    let empty: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Group {
                if lines.isEmpty, !empty.isEmpty {
                    Text(empty)
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
                if let note {
                    Text(note)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One directly read controller as the numbers SDL gives.
private struct RawReadings: View {
    let pad: PYProbePad

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(pad.name) · \(pad.type) · \(String(format: "%04X:%04X", pad.vendor, pad.product))")
            Group {
                Text(pad.pressed.isEmpty ? "Nothing pressed" : pad.pressed.joined(separator: ", "))
                Text("Sticks and triggers  " + pad.axes.map { String(format: "%+.2f", $0.doubleValue) }.joined(separator: " "))
                ForEach(pad.touchpads, id: \.self) { line in
                    Text(line)
                }
                if let gyro = pad.gyro { Text("Gyro   \(gyro)") }
                if let accel = pad.accel { Text("Accel  \(accel)") }
            }
            .font(.callout.monospaced())
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    /// The controller drawings are drawn in white, for the headset's glass. On a phone, which
    /// may be in its light look, they stand on a dark panel of their own.
    @ViewBuilder
    func onDarkPanel() -> some View {
        #if os(visionOS)
        self
        #else
        padding(14).background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        #endif
    }

    /// A picker's choices side by side on the headset, whose window has the room for long
    /// ones, and as a menu on a phone, where they would be cut short.
    @ViewBuilder
    func sideBySideWhereThereIsRoom() -> some View {
        #if os(visionOS)
        pickerStyle(.segmented)
        #else
        pickerStyle(.menu)
        #endif
    }
}
