//
//  BluetoothSurvey.h
//  Pythia
//
//  What Bluetooth looks like from inside the app, in plain lines for the Controllers test screen.
//  It answers the questions that cannot be seen from outside a headset: is Bluetooth allowed, is the
//  Steam Controller connected to the headset, is it advertising nearby, and does it offer the
//  service SDL's driver needs. It only looks; reading the controller is ControllerProbe's job.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BluetoothSurvey : NSObject

@property (class, nonatomic, readonly) BluetoothSurvey *shared;

- (void)start;
- (void)stop;
@property (nonatomic, readonly) BOOL running;

/// "Allowed", "Not allowed", "Not asked yet" or "Restricted".
@property (nonatomic, copy, readonly) NSString *access;
/// "On", "Off", "Starting" and so on.
@property (nonatomic, copy, readonly) NSString *radio;
/// One line per Bluetooth LE device the headset is connected to that the app can see.
@property (nonatomic, copy, readonly) NSArray<NSString *> *connected;
/// One line per named device advertising nearby, strongest signal first.
@property (nonatomic, copy, readonly) NSArray<NSString *> *nearby;
/// Advertising devices that give no name, which are not listed.
@property (nonatomic, readonly) NSInteger unnamedNearby;
/// YES once a device that looks like a Steam Controller has been seen, connected or nearby.
@property (nonatomic, readonly) BOOL sawSteamController;
/// YES while one is among the devices the headset is connected to.
@property (nonatomic, readonly) BOOL steamControllerConnected;

/// Connects to the Steam Controller the survey has seen, lists what it offers, then asks it for
/// input reports as the reader would and counts what arrives. Lines appear in `inspection` as
/// they arrive.
- (void)inspect;
@property (nonatomic, copy, readonly) NSArray<NSString *> *inspection;

@end

NS_ASSUME_NONNULL_END
