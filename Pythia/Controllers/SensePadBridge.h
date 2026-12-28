//
//  SensePadBridge.h
//  Pythia
//
//  The headset's two tracked controllers (PlayStation VR2 Sense) as one gamepad, for a stream on
//  a screen: Desktop, Big Picture, a flat game.
//
//  Each of the two is half a gamepad, so the streaming core, which takes whole ones, leaves them
//  out. Between them they have what a gamepad has, less a direction pad: two sticks that click,
//  four face buttons, L1 and R1, analog L2 and R2, Create, Options and PS. This reads both
//  through GameController and feeds the core one pad, the way the Steam Controller's bridge feeds
//  its own.
//
//      left controller                right controller
//      stick, its click  -> left      stick, its click  -> right
//      L2 (trigger)      -> LT        R2                -> RT
//      L1 (grip)         -> LB        R1                -> RB
//      square, triangle  -> X, Y      cross, circle     -> A, B
//      Create            -> Back      Options           -> Start
//      PS on either      -> Guide
//
//  One controller alone gives its half. Sent as an Xbox pad, which every game takes; the face
//  buttons sit where an Xbox pad's do.
//

#import <Foundation/Foundation.h>

@class ControllerSupport;

NS_ASSUME_NONNULL_BEGIN

@interface SensePadBridge : NSObject

- (instancetype)initWithControllerSupport:(ControllerSupport *)support;

/// Both on the main thread.
- (void)start;
- (void)stop;

/// What it is doing, in words, for the test log.
@property (atomic, copy, readonly) NSString *status;

@end

NS_ASSUME_NONNULL_END
