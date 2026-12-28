//
//  VRSettingsView.swift
//  Pythia
//
//  How VR games look and are controlled. The HUD's part of it (VRGameSettings.swift) also opens
//  from the library's bar. What belongs to the PC alone (where its VR parts are) is in Pythia
//  Host's web console under VR.
//
//  Each switch is named for what it does, with at most one short line under the name; the
//  longer explanation is its tooltip. The controllers are only said to be on or not here:
//  their drawing, which shows what is pressed, is on the Controllers page and nowhere else.
//

import SwiftUI

struct VRSettingsView: View {
    @Environment(HostStore.self) private var store
    /// Whether visionOS is asked to hold back its palm Home button during a session.
    @AppStorage(VRTest.quietPalmKey) private var quietPalm = true
    /// Whether Pythia's window goes away while the VR space is up.
    @AppStorage(VRTest.hideWindowKey) private var hidesWindow = true
    @State private var everyGame = VRChoicesKeeper(game: nil)
    private let controllers = VRControllers.shared

    var body: some View {
        Form {
            Section {
                if controllers.units.isEmpty {
                    LabeledContent("Controllers", value: "None On")
                } else {
                    ForEach(controllers.units) { unit in
                        LabeledContent(unit.name, value: unit.batteryWords.map { "Battery \($0)" } ?? "On")
                    }
                }
            } footer: {
                Text("Test them in Controllers. They pair in Settings, under Bluetooth.")
            }
            .help("PlayStation VR2 Sense controllers. Switch them on before or during a game: the game then gets the controllers, and your hands again when they are off. To choose yourself, see Play With.")

            VRHudSection()
            VRHandsSection()
            if let host = store.currentHost { VRChoicesSection(keeper: everyGame, host: host) }

            Section {
                SettingToggle("Hide Pythia's Window", detail: "Nothing of Pythia hangs over the game.", isOn: $hidesWindow)
                SettingToggle("Hold Back the Palm Home Button", detail: "It then waits for a tap on your palm.",
                              tip: "A hand turned palm-up is a gesture in many games. visionOS does not let an app remove its palm Home button; it can be made to wait for a tap.",
                              isOn: $quietPalm)
            } header: {
                Text("System")
            }

            #if canImport(FoveatedStreaming)
            if #available(visionOS 26.4, *) {
                Section {
                    NavigationLink("Connect by Address") { VRProofView() }
                        .help("Connects to a VR endpoint that is already running on a PC, without starting a game")
                } header: {
                    Text("Testing")
                }
            }
            #endif
        }
        .navigationTitle("VR")
        .onAppear { controllers.look() }
        .task(id: store.currentHost?.uuid) {
            if let host = store.currentHost { await everyGame.load(from: host) }
        }
        // While this page is open, who is switched on is looked at as often as a battery changes.
        .task {
            while (try? await Task.sleep(for: .seconds(2))) != nil { controllers.look() }
        }
    }
}
