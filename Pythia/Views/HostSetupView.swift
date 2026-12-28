//
//  HostSetupView.swift
//  Pythia
//
//  The gaming PCs: find one on the network, pair with it, or add one by address. It is the
//  app's first screen while no PC is paired, where it says how to begin, and the PC page of
//  Settings afterwards, where it also shows how the PC in use is set up and what that PC does
//  with its own desk while a game is played.
//

import SwiftUI

struct HostSetupView: View {
    @Environment(HostStore.self) private var store
    /// The app's first screen, with no tabs round it. Otherwise the PC page of Settings.
    var isFirstScreen = true
    @State private var address = ""
    @State private var addingByAddress = false
    @State private var searchedAWhile = false

    var body: some View {
        List {
            if isFirstScreen || !store.hosts.contains(where: { $0.pairState == .paired }) {
                Section {
                    Label("Install Pythia Host on your gaming PC.", systemImage: "1.circle")
                    Label("Choose Pair next to your PC below.", systemImage: "2.circle")
                    Label("Type the PIN shown here on the PC.", systemImage: "3.circle")
                } header: {
                    Text("Get Started")
                } footer: {
                    Text("Your PC and this \(ThisDevice.word) need to be on the same network.")
                }
            }

            Section {
                if store.hosts.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(searchedAWhile ? "Still looking. Is Pythia Host running on the PC?" : "Looking for PCs")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(store.hosts) { host in
                        HostRow(host: host)
                    }
                }
                Button {
                    store.addHostError = nil
                    addingByAddress = true
                } label: {
                    Label("Add by Address", systemImage: "plus")
                }
                .help("For a PC that is not found by itself: type its network address or name")
                if let error = store.addHostError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            } header: {
                Text("PCs")
            }

            if !isFirstScreen, let host = store.currentHost, host.pairState == .paired {
                PCSetupSection(host: host)
            }

            if let host = store.currentHost, store.hostPolicies[host.uuid] != nil {
                Section {
                    DeskControls(host: host)
                } header: {
                    Text("While You Play")
                } footer: {
                    #if os(visionOS)
                    Text("Also in the bar under a game.")
                    #endif
                }
            }

            if let host = store.currentHost {
                let hidden = store.hiddenGames(for: host)
                if !hidden.isEmpty {
                    Section {
                        NavigationLink {
                            HiddenGamesView(host: host)
                        } label: {
                            LabeledContent("Hidden Games", value: "\(hidden.count)")
                        }
                    }
                }
            }

            if isFirstScreen {
                Section {
                    LabeledContent("Version", value: AppVersion.text)
                }
            }
        }
        .navigationTitle(isFirstScreen ? "Pythia" : "PC")
        .task {
            try? await Task.sleep(for: .seconds(8))
            searchedAWhile = true
        }
        // What the PC does with its desk is asked for here too: this page can be the first
        // thing opened, before the library has asked.
        .task(id: store.currentHost?.uuid) {
            if let host = store.currentHost, host.pairState == .paired, store.hostPolicies[host.uuid] == nil {
                await store.refreshHostPolicy(for: host)
            }
        }
        .alert("Add a PC", isPresented: $addingByAddress) {
            TextField("Address or name", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Add", action: add)
            Button("Cancel", role: .cancel) { address = "" }
        } message: {
            Text("The PC's network address or name.")
        }
        .sheet(item: pairingBinding) { host in
            PairingSheet(host: host)
        }
        .alert("Pairing failed", isPresented: pairingErrorBinding) {
            Button("OK", role: .cancel) { store.pairingError = nil }
        } message: {
            Text(store.pairingError ?? "")
        }
    }

    private func add() {
        let wanted = address.trimmingCharacters(in: .whitespaces)
        address = ""
        guard !wanted.isEmpty else { return }
        store.addHost(address: wanted)
    }

    private var pairingBinding: Binding<TemporaryHost?> {
        Binding(get: { store.pairingPIN == nil ? nil : store.pairingHost }, set: { _ in })
    }

    private var pairingErrorBinding: Binding<Bool> {
        Binding(get: { store.pairingError != nil }, set: { if !$0 { store.pairingError = nil } })
    }
}

/// The switches for what the PC does with its own desk during a stream: the monitor, and the
/// speakers where the PC has something that acts on that setting.
struct DeskControls: View {
    @Environment(HostStore.self) private var store
    let host: TemporaryHost

    var body: some View {
        let policy = store.hostPolicies[host.uuid] ?? HostPolicy(deskMonitorOn: true, deskAudioOn: true)
        Toggle(isOn: Binding(get: { policy.deskMonitorOn },
                             set: { on in Task { await store.setHostPolicy(for: host, deskMonitorOn: on) } })) {
            Label("Keep Desk Monitor On", systemImage: "display")
        }
        .help("Off, \(host.name)'s own monitor goes dark while you play")
        if store.offersDeskSound(for: host) {
            Toggle(isOn: Binding(get: { policy.deskAudioOn },
                                 set: { on in Task { await store.setHostPolicy(for: host, deskAudioOn: on) } })) {
                Label("Keep Desk Speakers On", systemImage: "speaker.wave.2")
            }
            .help("Off, \(host.name)'s own speakers are muted while you play")
        }
    }
}

/// The games taken out of the library on this headset, each with the way back.
private struct HiddenGamesView: View {
    @Environment(HostStore.self) private var store
    let host: TemporaryHost

    var body: some View {
        let hidden = store.hiddenGames(for: host)
        List {
            if hidden.isEmpty {
                Text("No hidden games")
                    .foregroundStyle(.secondary)
            }
            ForEach(hidden) { item in
                HStack {
                    Text(item.title)
                    Spacer()
                    Button("Show") { store.unhide(item, on: host) }
                }
            }
        }
        .navigationTitle("Hidden Games")
    }
}

/// How far the PC's own setup has got, as the PC reports it. With nothing left to do it is one
/// line, and the particulars are a page behind it; with something to do, that is what shows.
/// Nothing in it is changed from here: that happens on the PC, and the last line says where.
private struct PCSetupSection: View {
    @Environment(HostStore.self) private var store
    let host: TemporaryHost

    var body: some View {
        let setup = store.setup(for: host)
        let blocked = store.launchBlocked.contains(host.uuid)
        let ready = setup.toDo == nil && setup != .unknown && !blocked
        Section {
            if ready {
                NavigationLink {
                    List {
                        Section {
                            PCSetupRows(host: host, setup: setup, blocked: blocked)
                        } footer: {
                            Text(PCSetupRows.footer(setup, blocked: blocked, on: host.name))
                        }
                    }
                    .navigationTitle("Setup")
                } label: {
                    HStack {
                        Label("Setup", systemImage: "checklist")
                        Spacer()
                        Text("Ready")
                            .foregroundStyle(.secondary)
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            } else {
                PCSetupRows(host: host, setup: setup, blocked: blocked)
            }
        } header: {
            if !ready { Text("Setup") }
        } footer: {
            if !ready { Text(PCSetupRows.footer(setup, blocked: blocked, on: host.name)) }
        }
        // The library asks every minute while it is open; ask now as well, so the screen
        // someone opens after changing something on the PC is not a minute old.
        .task(id: host.uuid) { await store.refreshNotInstalled(for: host) }
    }
}

/// The PC's setup, a line for each part of it.
private struct PCSetupRows: View {
    let host: TemporaryHost
    let setup: PCSetup
    let blocked: Bool

    var body: some View {
        switch setup {
        case .unknown:
            SetupRow(symbol: "desktopcomputer", title: "Pythia Host", detail: "Checking", state: .checking)
        case .otherProgram:
            SetupRow(symbol: "desktopcomputer", title: "Pythia Host", detail: "Not found. This PC runs another streaming program", state: .toDo)
        case .notReported:
            SetupRow(symbol: "desktopcomputer", title: "Pythia Host", detail: "Running, but it has not said how Steam is set up", state: .toDo)
        case .reported(let steam):
            SetupRow(symbol: "desktopcomputer", title: "Pythia Host", detail: "Running", state: .done)
            SetupRow(symbol: "gamecontroller", title: "Steam", detail: Self.steamDetail(steam),
                     state: steam.installed && steam.signedIn ? .done : .toDo)
            if steam.installed && steam.signedIn {
                SetupRow(symbol: "key", title: "Steam library key", detail: Self.keyDetail(steam),
                         state: steam.hasKey ? .done : .toDo)
            }
        }
        SetupRow(symbol: ThisDevice.symbol, title: "This \(ThisDevice.word)",
                 detail: blocked ? "Can connect, can't start games yet" : "Can start games",
                 state: blocked ? .toDo : .done)
    }

    private static func steamDetail(_ steam: PCSetup.Steam) -> String {
        if !steam.installed { return "Not installed" }
        if !steam.signedIn { return "Installed, nobody signed in" }
        return steam.games == 1 ? "Signed in, 1 game on the PC" : "Signed in, \(steam.games) games on the PC"
    }

    private static func keyDetail(_ steam: PCSetup.Steam) -> String {
        if !steam.hasKey { return "Not added, so games you haven't installed aren't listed" }
        return steam.owned == 1 ? "Added, 1 game in your library" : "Added, \(steam.owned) games in your library"
    }

    /// Where on the PC the next thing is done, or where any of it is changed.
    static func footer(_ setup: PCSetup, blocked: Bool, on pc: String) -> String {
        if let toDo = setup.toDo { return toDo.howTo(on: pc) }
        if blocked {
            return "On \(pc), click the Pythia Host icon by the clock and choose Open the web console. Go to PIN, then Device Management."
        }
        if setup == .unknown { return "Waiting for \(pc) to answer." }
        return "To change any of this, click the Pythia Host icon by the clock on \(pc) and choose Setup…"
    }
}

/// One line of the PC's setup: what it is, how it stands, and a mark for done or still to do.
private struct SetupRow: View {
    enum Mark { case done, toDo, checking }
    let symbol: String
    let title: String
    let detail: String
    let state: Mark

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            switch state {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .toDo: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            case .checking: ProgressView()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .done ? "done" : state == .toDo ? "still to do" : "checking")
    }
}

private struct HostRow: View {
    @Environment(HostStore.self) private var store
    let host: TemporaryHost

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(host.name)
                    .font(.headline)
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            action
        }
        .swipeActions {
            Button("Forget", role: .destructive) { store.remove(host) }
        }
        .contextMenu {
            if host.pairState == .paired {
                Button("Use this PC") { store.select(host) }
            }
            Button("Forget this PC", role: .destructive) { store.remove(host) }
        }
    }

    private var statusText: String {
        if store.wakingHosts.contains(host.uuid) { return "Waking up" }
        switch host.state {
        case .online:
            if host.pairState != .paired { return "Not paired" }
            return store.launchBlocked.contains(host.uuid) ? "Paired, not allowed to start games yet" : "Paired"
        case .offline: return "Offline"
        default: return "Checking"
        }
    }

    @ViewBuilder
    private var action: some View {
        if store.wakingHosts.contains(host.uuid) {
            ProgressView()
        } else if host.state == .offline {
            Button("Wake") { store.wake(host) }
                .disabled(!store.canWake(host))
        } else if host.pairState == .paired {
            if store.currentHost?.uuid == host.uuid {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
            } else {
                Button("Use") { store.select(host) }
            }
        } else if host.state == .online {
            Button("Pair") { store.pair(host) }
                .disabled(store.pairingHost != nil)
        }
    }
}

private struct PairingSheet: View {
    @Environment(HostStore.self) private var store
    let host: TemporaryHost

    var body: some View {
        VStack(spacing: 20) {
            Text("Pair with \(host.name)")
                .font(.title2)
            Text(store.pairingPIN ?? "")
                .font(.system(size: 64, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .kerning(6)
            Text("On \(host.name), click the Pythia Host icon by the clock, choose Pair a device… and type this PIN.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            ProgressView()
        }
        .padding(40)
        .frame(minWidth: 420)
        .interactiveDismissDisabled()
    }
}
