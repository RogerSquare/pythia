//
//  RadioWatch.h
//  Pythia
//
//  Reads one network interface's state and packet counts, for the test log. A stream that starts
//  rough and settles after half a minute looks, from the PC, like the headset's Wi-Fi radio
//  leaving its channel for short spells. Apple's device-to-device Wi-Fi (AirDrop, Handoff,
//  AirPlay; the interface is named awdl0) does exactly that when it is busy, on a channel of its
//  own. An app cannot ask whether it is busy, but it can see whether the interface is up and
//  whether packets are moving on it, which is what this reads.
//

#import <Foundation/Foundation.h>

/// What the system says about one interface right now.
typedef struct {
    /// False when the system lists no interface of that name.
    bool present;
    /// The interface is switched on.
    bool up;
    /// The interface has a link.
    bool running;
    /// Addresses it holds. Device-to-device Wi-Fi gets one only while it is in use.
    int addresses;
    /// Packets received and sent since the device started. They wrap around at 32 bits.
    uint32_t packetsIn;
    uint32_t packetsOut;
} PythiaInterfaceReading;

/// Reads the interface called `name` ("awdl0", "llw0", "en0").
PythiaInterfaceReading PythiaReadInterface(const char * _Nonnull name);
