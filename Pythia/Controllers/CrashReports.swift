//
//  CrashReports.swift
//  Pythia
//
//  Why the app last died, as the system tells it. iOS and visionOS hand an app a report of its
//  own crashes when it is next opened (MetricKit): what kind of stop it was, and where each
//  thread stood. Pythia keeps it and sends it to the test log's receiver on the PC, where the
//  places in it are turned back into names with the build's symbols.
//
//  It exists because the phone app once stopped every time it was left on an iPhone Duo, and
//   nothing a simulator does showed why. Like the rest of the test log it goes to the person's
//  own PC and nowhere else, and is off where the test log is off.
//

import Foundation
import MetricKit

final class CrashReports: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashReports()

    private let lock = NSLock()
    private var started = false

    /// Where reports wait until a PC is known to send them to.
    private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("crash-reports")
    }

    /// Asks the system for reports from now on. It delivers the ones it already has soon after.
    /// Does nothing while the test log is off, and throws away what was kept while it was on.
    @MainActor
    func start() {
        guard TestLog.enabled else {
            if let folder = Self.folder { try? FileManager.default.removeItem(at: folder) }
            return
        }
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        guard first else { return }
        MXMetricManager.shared.add(self)
        // And the app's own note of what stopped it, written as it happens and there at the
        // next start: the system's report can be a day in coming (see CrashTrace.h).
        if let folder = Self.folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            PythiaInstallCrashTrace(folder.appendingPathComponent("trace.txt").path, AppVersion.text)
            // And where the main thread stands whenever it stops answering: iOS's watchdog
            // ends the app for that and tells it nothing (see CrashTrace.h).
            if Thread.isMainThread { PythiaStartHangWatch() }
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard let folder = Self.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for payload in payloads {
            var texts: [String] = []
            for crash in payload.crashDiagnostics ?? [] { texts.append(Self.describe(crash)) }
            for hang in payload.hangDiagnostics ?? [] {
                texts.append("HANG of \(hang.hangDuration.description), build \(hang.metaData.applicationBuildVersion)\n"
                             + Self.stack(hang.callStackTree))
            }
            for text in texts {
                let file = folder.appendingPathComponent(UUID().uuidString + ".txt")
                try? text.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Sends what is waiting to the PC at this address, and forgets what was sent.
    @MainActor
    func send(toHostAt address: String?) {
        guard TestLog.enabled, let address, !address.isEmpty, let folder = Self.folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files.prefix(6) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            TestLog.send("CRASH REPORT\n" + text, toHostAt: address, always: true)
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// One crash in words: how the app was stopped, and where the thread that did it stood.
    private static func describe(_ crash: MXCrashDiagnostic) -> String {
        var lines = ["build \(crash.metaData.applicationBuildVersion) on \(crash.metaData.deviceType), \(crash.metaData.osVersion)"]
        if let type = crash.exceptionType { lines.append("exception type \(type)") }
        if let code = crash.exceptionCode { lines.append("exception code \(code)") }
        if let signal = crash.signal { lines.append("signal \(signal)") }
        if let reason = crash.terminationReason { lines.append("termination: \(reason)") }
        if let memory = crash.virtualMemoryRegionInfo { lines.append("memory: \(memory.prefix(300))") }
        if #available(iOS 17.0, visionOS 1.0, *), let why = crash.exceptionReason {
            lines.append("reason: \(why.composedMessage)")
        }
        lines.append(stack(crash.callStackTree))
        return lines.joined(separator: "\n")
    }

    /// The system's tree of call stacks as lines, the thread that is blamed first: for each
    /// place a binary's name and how far into it, which the build's symbols turn into a name.
    private static func stack(_ tree: MXCallStackTree) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: tree.jsonRepresentation()) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]] else { return "no call stacks" }
        func frames(_ frame: [String: Any], into lines: inout [String]) {
            let binary = frame["binaryName"] as? String ?? "?"
            let offset = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value ?? 0
            let uuid = (frame["binaryUUID"] as? String ?? "").prefix(8)
            lines.append("  \(binary) +\(offset) [\(uuid)]")
            for sub in frame["subFrames"] as? [[String: Any]] ?? [] where lines.count < 60 { frames(sub, into: &lines) }
        }
        var out: [String] = []
        let ordered = stacks.filter { ($0["threadAttributed"] as? NSNumber)?.boolValue == true }
            + stacks.filter { ($0["threadAttributed"] as? NSNumber)?.boolValue != true }
        for (index, thread) in ordered.prefix(4).enumerated() {
            let blamed = (thread["threadAttributed"] as? NSNumber)?.boolValue == true
            out.append(blamed ? "thread blamed:" : "another thread (\(index)):")
            var lines: [String] = []
            for frame in thread["callStackRootFrames"] as? [[String: Any]] ?? [] { frames(frame, into: &lines) }
            out += lines.prefix(blamed ? 60 : 12)
        }
        return out.joined(separator: "\n")
    }
}
