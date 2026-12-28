//
//  StallWatch.swift
//  Pythia
//
//  For the test log: how well the app keeps up. A frame callback on the main
//  thread notes how many frames came late and the longest the main thread was
//  away, so a laggy or frozen interface shows up in figures and not only in
//  what the wearer says. It runs only while the test log is on.
//

import UIKit

@MainActor
final class StallWatch: NSObject {
    static let shared = StallWatch()

    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var frames = 0
    private var lateFrames = 0
    private var longestWait: CFTimeInterval = 0

    /// Starts counting, if the test log is on. Safe to call again.
    func start() {
        guard link == nil, TestLog.enabled else { return }
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        lastFrame = 0
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastFrame = now }
        guard lastFrame > 0 else { return }
        let wait = now - lastFrame
        let oneFrame = max(link.targetTimestamp - link.timestamp, 1.0 / 120)
        frames += 1
        // Late: more than half a frame over. A frame the system chose to skip while nothing
        // changed counts too, which is why the longest wait is the figure to trust for freezes.
        if wait > oneFrame * 1.5 { lateFrames += 1 }
        if wait > longestWait { longestWait = wait }
        #if DEBUG
        if wait > 0.5 { NSLog("[Pythia debug] main thread was away for %.1f s", wait) }
        #endif
    }

    /// What happened since the last call, in words, and starts over.
    func report() -> String {
        guard link != nil else { return "Interface: not measured" }
        defer { frames = 0; lateFrames = 0; longestWait = 0 }
        guard frames > 0 else { return "Interface: no frames drawn since the last report" }
        return "Interface: \(frames) frames, \(lateFrames) late, longest wait \(Int((longestWait * 1000).rounded())) ms"
    }
}
