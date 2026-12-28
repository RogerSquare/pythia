//
//  RadioWatch.swift
//  Pythia
//
//  One line for the test log about the headset's radios: whether Apple's device-to-device Wi-Fi
//  is up and how many packets moved on it since the last report, the same for the low-latency
//  link and for ordinary Wi-Fi, and whether the stream's sockets carry the real-time mark.
//  See RadioWatch.h for why.
//

import Foundation

@MainActor
enum RadioWatch {
    /// The interfaces reported, with the words the log uses for them.
    private static let watched: [(name: String, label: String)] = [
        ("awdl0", "device-to-device Wi-Fi"),
        ("llw0", "low-latency link"),
        ("en0", "Wi-Fi"),
    ]

    private static var last: [String: PythiaInterfaceReading] = [:]

    /// The line, and a note of the counts so the next call can say what moved in between.
    static func line(streaming: Bool) -> String {
        var parts: [String] = []
        for (name, label) in watched {
            let now = PythiaReadInterface(name)
            defer { last[name] = now }
            guard now.present else {
                parts.append("\(label) (\(name)) not listed")
                continue
            }
            let state = now.up && now.running ? "on" : (now.up ? "up, no link" : "off")
            var text = "\(label) (\(name)) \(state)"
            if name != "en0" {
                text += ", \(now.addresses) address\(now.addresses == 1 ? "" : "es")"
            }
            if let before = last[name], before.present {
                // The counters wrap at 32 bits; wrapping subtraction gives the true difference.
                text += ", \(now.packetsIn &- before.packetsIn) in / \(now.packetsOut &- before.packetsOut) out since the last report"
            }
            parts.append(text)
        }
        if streaming {
            let marked = LiGetMarkedStreamSocketCount()
            parts.append(marked > 0 ? "stream marked real-time on \(marked) socket\(marked == 1 ? "" : "s")"
                                    : "stream not marked real-time")
        }
        return parts.joined(separator: "; ")
    }
}
