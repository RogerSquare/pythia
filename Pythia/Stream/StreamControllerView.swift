//
//  StreamControllerView.swift
//  Pythia
//
//  The stream's controller (StreamViewController) as a SwiftUI view, and the handle a screen
//  keeps on it to end the connection or start another. Shared by the Vision Pro app's stream
//  screen and the iPhone one.
//

import AVFoundation
import SwiftUI

/// Lets the stream's window reach the connection it is showing, to end it and start another.
@MainActor
final class StreamHandle {
    weak var controller: StreamViewController?
}

struct StreamControllerView: UIViewControllerRepresentable {
    let config: StreamConfiguration
    let handle: StreamHandle
    @Binding var status: StreamStatus
    @Binding var connectionPoor: Bool
    @Binding var controllerNote: String
    var rateNote = ""
    var figures: ((StreamFigures) -> Void)?
    var controllerRoute: HostStore.SteamControllerLink?? = nil
    /// Where the picture is drawn when it is not this view's own flat layer.
    var surface: AVSampleBufferVideoRenderer? = nil
    var surfaceRefused: ((String) -> Void)?

    func makeUIViewController(context: Context) -> StreamViewController {
        let controller = StreamViewController(config: config)
        handle.controller = controller
        controller.useSurface(surface)
        controller.onSurfaceRefused = surfaceRefused
        controller.onFigures = figures
        controller.rateNote = rateNote
        controller.onStatus = { newStatus in
            status = newStatus
        }
        controller.onConnectionPoor = { poor in
            if connectionPoor != poor { connectionPoor = poor }
        }
        controller.onControllerStatus = { text in
            // The line carries running counts. Cut it down first, so the view is left alone
            // while nothing a player would notice has changed.
            let line = Self.controllerLine(text)
            if controllerNote != line { controllerNote = line }
        }
        return controller
    }

    func updateUIViewController(_ controller: StreamViewController, context: Context) {
        controller.rateNote = rateNote
        controller.useSurface(surface)
        if let route = controllerRoute {
            controller.chooseSteamControllerRoute(route)
        }
    }

    static func dismantleUIViewController(_ controller: StreamViewController, coordinator: ()) {
        controller.stop()
    }

    /// The bridge's test-log line cut down to what a player wants to know: whether the PC sees
    /// the Steam Controller as itself or as an ordinary pad. Empty when there is no controller.
    static func controllerLine(_ status: String) -> String {
        if status.hasPrefix("as itself (") { return "As itself: trackpads, gyro and back grips reach Steam" }
        if status.hasPrefix("as itself:") { return "Connecting as itself" }
        if status.hasPrefix("player ") || status.hasPrefix("the PC did not") { return "As an Xbox-style pad" }
        return ""
    }
}
