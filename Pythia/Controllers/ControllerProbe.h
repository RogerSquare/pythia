//
//  ControllerProbe.h
//  Pythia
//
//  Reads game controllers through SDL instead of Apple's GameController framework. SDL's HIDAPI
//  driver can talk to Valve's Steam Controller directly over Bluetooth LE, which visionOS does not
//  expose to apps. This class only observes: it is what the Controllers test screen shows.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One controller as SDL sees it at this instant.
@interface PYProbePad : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *type;              ///< SDL's family name: "steam", "ps5", "xboxone", ...
@property (nonatomic) uint16_t vendor;
@property (nonatomic) uint16_t product;
@property (nonatomic, copy) NSArray<NSString *> *pressed;   ///< SDL names of the buttons held down
@property (nonatomic, copy) NSArray<NSNumber *> *axes;      ///< left x/y, right x/y, left trigger, right trigger, -1...1
@property (nonatomic, copy) NSArray<NSString *> *touchpads; ///< one line per trackpad
@property (nonatomic, copy, nullable) NSString *gyro;       ///< rad/s, nil when the controller has none
@property (nonatomic, copy, nullable) NSString *accel;      ///< m/s2

// The same readings as numbers, for drawing.
/// One entry per trackpad, left first: touched (0 or 1), x and y from 0 to 1 with y down, pressure.
@property (nonatomic, copy) NSArray<NSArray<NSNumber *> *> *touches;
@property (nonatomic) BOOL hasMotion;
/// 0 to 100, or -1 when the controller does not say.
@property (nonatomic) NSInteger batteryPercent;
@end

@interface ControllerProbe : NSObject

@property (class, nonatomic, readonly) ControllerProbe *shared;

/// Starts SDL's gamepad subsystem with the Steam Controller driver on. Starting it is what makes
/// visionOS ask for Bluetooth permission. Returns NO and sets lastError on failure.
/// These two are the Controllers test screen's; a stream uses the named pair below.
- (BOOL)start;
- (void)stop;

/// The same, for more than one user at a time: SDL runs while anyone named still wants it. The
/// test screen and a stream both read the controller, and neither should stop it for the other.
- (BOOL)startFor:(NSString *)owner;
- (void)stopFor:(NSString *)owner;
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, copy, readonly, nullable) NSString *lastError;

/// Keeps looking for a Steam Controller in pairing mode until stop. SDL only does this by itself
/// for 20 seconds, and only when it starts with none connected. Call it once Bluetooth is on: SDL
/// loses a request made before then.
- (void)scan;

/// Starts the scan afresh. SDL is told about each advertising device once per scan, so a
/// controller it saw before it could connect (not yet in pairing mode, or held by the system) is
/// never offered again until the scan restarts. Call it now and then while nothing is found.
- (void)rescan;

/// Stops scanning: the scan this object asked for, and SDL's own first one. Scanning shares the
/// radio with Wi-Fi, so a stream calls this as soon as its controller is found. Only call it then.
- (void)stopScanning;

/// What is known about the Bluetooth scan right now, in words, for the test log.
@property (nonatomic, copy, readonly) NSString *radioNote;

/// Current state of every controller. Call from the main thread, about 30 times a second.
- (NSArray<PYProbePad *> *)poll;

/// SDL's own counts as of the last poll: every controller it has found, and those it can use as
/// gamepads. They differ when SDL finds a device but has no layout for it.
@property (nonatomic, readonly) NSInteger joystickCount;
@property (nonatomic, readonly) NSInteger gamepadCount;

/// A short buzz on every controller, to check the output direction works.
- (void)rumble;

@end

NS_ASSUME_NONNULL_END
