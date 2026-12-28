//
//  TestLog.swift
//  Pythia
//
//  Sends what the Controllers test screen sees to the PC Pythia streams from,
//  so readings from a headset can be looked at on the PC instead of being read
//  off a screenshot. For development: nothing on the PC listens unless a
//  developer has started the receiver, and then each send simply fails.
//
//  It leaves out the names of other devices advertising nearby.
//
//  Off unless it is switched on: Settings, then About.
//

import UIKit

/// The app's version and build, as TestFlight shows them.
enum AppVersion {
    static var text: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

@MainActor
enum TestLog {
    /// The receiver's port on the PC. The address is the PC's own, known only at run time.
    static let port = 47995
    static let enabledKey = "pythia.testlog.enabled"

    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// One line about the app as a whole, added to every report: which windows are open and
    /// whether it is looking for PCs. Set once by the store.
    static var context: (() -> String)?

    private static var lastText = ""
    private static var lastSent = Date.distantPast
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// Sends a reading if it differs from the last one, at most four times a
    /// second, and repeats an unchanged one every few seconds so the PC can
    /// tell the screen is still open.
    ///
    /// `always` sends it whatever was sent just before: for a change of state that happens once
    /// and must not lose its place to another screen's once-a-second report.
    static func send(_ text: String, toHostAt address: String?, always: Bool = false) {
        guard enabled, let url = receiver(forHostAt: address) else { return }
        StallWatch.shared.start()
        let now = Date()
        let age = now.timeIntervalSince(lastSent)
        guard always || (age >= 0.25 && (text != lastText || age >= 3)) else { return }
        lastText = text
        lastSent = now

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let about = context.map { "\nApp: " + $0() } ?? ""
        // And how the interface kept up since the last report that was sent.
        request.httpBody = Data((header + "\n" + text + about + "\n" + StallWatch.shared.report()).utf8)
        session.dataTask(with: request).resume()
    }

    private static var header: String { "Pythia " + AppVersion.text + ", \(ThisDevice.system) " + UIDevice.current.systemVersion }

    /// `http://<the PC>:<port>/pythia-log`. The PC's address may carry its own port.
    /// `path` names another of the receiver's doors (the VR test's hand adjustment).
    static func receiver(forHostAt address: String?, path: String = "pythia-log") -> URL? {
        guard var host = address, !host.isEmpty else { return nil }
        if host.filter({ $0 == ":" }).count == 1, let colon = host.lastIndex(of: ":") {
            host = String(host[..<colon])       // "10.1.2.3:47989" -> "10.1.2.3"
        }
        if host.contains(":") { host = "[" + host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) + "]" }
        return URL(string: "http://\(host):\(port)/\(path)")
    }
}
