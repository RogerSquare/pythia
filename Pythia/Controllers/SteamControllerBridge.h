//
//  SteamControllerBridge.h
//  Pythia
//
//  Carries a controller that SDL reads directly (the Steam Controller) into a stream. visionOS
//  does not hand this controller to apps, so the streaming core, which listens to Apple's
//  GameController framework, never hears from it. While a stream runs, this reads SDL's view of
//  the controller and writes it into a controller slot of the streaming core, which sends it to
//  the PC like any other pad.
//
//  There are two ways it can reach the PC, and the bridge waits to be told which:
//
//  As itself. A PC running Pythia's Apollo with the WinUHid driver presents a virtual Steam
//  Controller. The bridge then sends the controller's own reports, untouched, over a signed
//  side channel, and hands back what Steam sends to the controller (settings, queries,
//  haptics). Steam sees the real thing: trackpads, gyro, back grips and its own layouts.
//
//  As an Xbox-style pad, through the streaming core like any other controller: buttons, sticks,
//  triggers and rumble. This is what any other PC gets.
//

#import <Foundation/Foundation.h>

@class ControllerSupport;

NS_ASSUME_NONNULL_BEGIN

@interface SteamControllerBridge : NSObject

- (instancetype)initWithControllerSupport:(ControllerSupport *)support;

/// Starts looking for the controller and feeding it to the stream. Main thread.
- (void)start;
/// Releases everything held and stops. Main thread. Safe to call more than once.
- (void)stop;

/// The PC presents a virtual Steam Controller: relay the controller's own reports to it.
/// `key` signs every datagram; the PC handed it out over the paired connection.
- (void)useVirtualControllerAtHost:(NSString *)host port:(uint16_t)port key:(NSData *)key;
/// The PC has no virtual Steam Controller: send it as an Xbox-style pad.
- (void)usePad;

/// One line on what the bridge is doing and sending, for the test log.
@property (atomic, copy, readonly) NSString *status;

@end

NS_ASSUME_NONNULL_END
