//
//  Glass.swift
//  Pythia
//
//  The system's glass behind a control that floats over other things: the headset's own
//  kind there, Liquid Glass on a phone. For the views both apps share.
//

import SwiftUI

extension View {
    @ViewBuilder
    func floatingGlass<S: InsettableShape>(in shape: S) -> some View {
        #if os(visionOS)
        glassBackgroundEffect(in: shape)
        #else
        glassEffect(.regular, in: shape)
        #endif
    }
}
