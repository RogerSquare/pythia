//
//  ThisDevice.swift
//  Pythia
//
//  What the app calls the device it is running on, where a sentence or a row names it. The
//  same screens are shown on a Vision Pro and on an iPhone.
//

import UIKit

enum ThisDevice {
    /// In a sentence: "this headset", "this iPhone".
    static var word: String {
        #if os(visionOS)
        return "headset"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// By its product name: "this Vision Pro", "this iPhone".
    static var product: String {
        #if os(visionOS)
        return "Vision Pro"
        #else
        return word
        #endif
    }

    /// The system it runs: what a controller paired in Settings comes "through".
    static var system: String {
        #if os(visionOS)
        return "visionOS"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        #endif
    }

    /// Its SF Symbol.
    static var symbol: String {
        #if os(visionOS)
        return "visionpro"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #endif
    }
}
