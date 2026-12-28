//
//  SensePadBridge.m
//  Pythia
//

#import "SensePadBridge.h"

#import "Controller.h"
#import "ControllerSupport.h"
#include "Limelight.h"

@import GameController;

/// What is read from one controller: found once when it connects, read many times a second.
@interface PYSenseHalf : NSObject
@property (nonatomic, strong) GCController *controller;
@property (nonatomic, strong, nullable) GCControllerDirectionPad *stick;
@property (nonatomic, strong, nullable) GCControllerButtonInput *stickButton;
@property (nonatomic, strong, nullable) GCControllerButtonInput *trigger;
@property (nonatomic, strong, nullable) GCControllerButtonInput *grip;
@property (nonatomic, strong, nullable) GCControllerButtonInput *lower;     // square on the left, cross on the right
@property (nonatomic, strong, nullable) GCControllerButtonInput *upper;     // triangle on the left, circle on the right
@property (nonatomic, strong, nullable) GCControllerButtonInput *menu;      // Create on the left, Options on the right
@property (nonatomic, strong, nullable) GCControllerButtonInput *home;
@end

@implementation PYSenseHalf
@end

@interface SensePadBridge ()
@property (atomic, copy, readwrite) NSString *status;
@end

@implementation SensePadBridge {
    __weak ControllerSupport *_support;
    Controller *_slot;
    PYSenseHalf *_left;
    PYSenseHalf *_right;
    NSMutableArray<id> *_observers;
    NSTimer *_timer;
    BOOL _running;
    int _ticks;

    uint32_t _flags;
    int16_t _sticks[4];
    uint8_t _triggers[2];
}

static const int kReadsPerSecond = 120;

- (instancetype)initWithControllerSupport:(ControllerSupport *)support {
    if ((self = [super init])) {
        _support = support;
        _observers = [NSMutableArray array];
        _status = @"not started";
    }
    return self;
}

- (void)start {
    if (_running) {
        return;
    }
    _running = YES;
    __weak SensePadBridge *weakSelf = self;
    for (NSNotificationName name in @[GCControllerDidConnectNotification, GCControllerDidDisconnectNotification]) {
        [_observers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                                           usingBlock:^(NSNotification *note) {
            [weakSelf look];
        }]];
    }
    [self look];
    // Read on a clock and not from the controllers' own callbacks: two controllers make one pad,
    // and what is sent is always the two together as they are at one moment.
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / kReadsPerSecond repeats:YES block:^(NSTimer *timer) {
        [weakSelf read];
    }];
    _timer.tolerance = 0;
}

- (void)stop {
    if (!_running) {
        return;
    }
    _running = NO;
    [_timer invalidate];
    _timer = nil;
    for (id observer in _observers) {
        [NSNotificationCenter.defaultCenter removeObserver:observer];
    }
    [_observers removeAllObjects];
    [self giveUpSlot];
    _left = nil;
    _right = nil;
    self.status = @"stopped";
}

#pragma mark - Which controllers are there

/// A button by the name the system gives it on a one-handed controller, or failing that by a word
/// in its name (the shortest such name: "Trigger" before "Trigger Touch").
static GCControllerButtonInput *Button(GCPhysicalInputProfile *profile, NSArray<NSString *> *names, NSArray<NSString *> *words) {
    for (NSString *name in names) {
        GCControllerButtonInput *found = profile.buttons[name];
        if (found != nil) {
            return found;
        }
    }
    NSString *best = nil;
    for (NSString *word in words) {
        for (NSString *key in profile.buttons) {
            if ([key rangeOfString:word options:NSCaseInsensitiveSearch].location != NSNotFound &&
                (best == nil || key.length < best.length)) {
                best = key;
            }
        }
        if (best != nil) {
            return profile.buttons[best];
        }
    }
    return nil;
}

static PYSenseHalf *Half(GCController *controller) {
    GCPhysicalInputProfile *profile = controller.physicalInputProfile;
    PYSenseHalf *half = [[PYSenseHalf alloc] init];
    half.controller = controller;
    half.stick = profile.dpads[GCInputThumbstick] ?: profile.dpads[GCInputLeftThumbstick] ?: profile.dpads[GCInputRightThumbstick];
    if (half.stick == nil) {
        for (NSString *key in profile.dpads) {
            if ([key rangeOfString:@"thumbstick" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                half.stick = profile.dpads[key];
                break;
            }
        }
    }
    half.stickButton = Button(profile, @[GCInputThumbstickButton, GCInputLeftThumbstickButton, GCInputRightThumbstickButton], @[@"thumbstick"]);
    half.trigger = Button(profile, @[GCInputTrigger, GCInputLeftTrigger, GCInputRightTrigger], @[@"trigger"]);
    half.grip = Button(profile, @[GCInputGripButton, GCInputLeftShoulder, GCInputRightShoulder], @[@"grip", @"shoulder", @"bumper"]);
    half.lower = Button(profile, @[GCInputButtonA, GCInputButtonX], @[]);
    half.upper = Button(profile, @[GCInputButtonB, GCInputButtonY], @[]);
    half.menu = Button(profile, @[GCInputButtonMenu, GCInputButtonOptions, GCInputButtonShare], @[@"menu", @"options", @"share", @"create"]);
    half.home = Button(profile, @[GCInputButtonHome], @[@"home"]);
    return half;
}

- (void)look {
    if (!_running) {
        return;
    }
    GCController *left = nil;
    GCController *right = nil;
    for (GCController *controller in GCController.controllers) {
        if (![controller.productCategory isEqualToString:GCProductCategorySpatialController]) {
            continue;
        }
        // By the "(L)" or "(R)" the system puts in its name; one that says neither takes the free side.
        NSString *name = controller.vendorName ?: @"";
        if ([name hasSuffix:@"(R)"] || (![name hasSuffix:@"(L)"] && left != nil)) {
            right = right ?: controller;
        } else {
            left = left ?: controller;
        }
    }
    if (left != _left.controller) {
        _left = left ? Half(left) : nil;
    }
    if (right != _right.controller) {
        _right = right ? Half(right) : nil;
    }

    if (_left == nil && _right == nil) {
        [self giveUpSlot];
        self.status = @"none switched on";
        return;
    }
    if (_slot == nil) {
        // An Xbox pad: every game takes one, and the face buttons sit where its own do.
        const uint32_t buttons = A_FLAG | B_FLAG | X_FLAG | Y_FLAG | LB_FLAG | RB_FLAG |
                                 LS_CLK_FLAG | RS_CLK_FLAG | PLAY_FLAG | BACK_FLAG | SPECIAL_FLAG;
        _slot = [_support addExternalControllerOfType:LI_CTYPE_XBOX
                                          buttonFlags:buttons
                                         capabilities:LI_CCAP_ANALOG_TRIGGERS
                                               rumble:nil];
        _flags = 0;
        memset(_sticks, 0, sizeof(_sticks));
        memset(_triggers, 0, sizeof(_triggers));
    }
    NSString *which = (_left && _right) ? @"left and right, as one pad" : _left ? @"left only, as half a pad" : @"right only, as half a pad";
    self.status = _slot ? which : [which stringByAppendingString:@", but all four player numbers are taken"];
}

- (void)giveUpSlot {
    if (_slot != nil) {
        [_support removeExternalController:_slot];
        _slot = nil;
    }
}

#pragma mark - Reading

static int16_t StickValue(float value) {
    const float clamped = MAX(-1.0f, MIN(1.0f, value));
    return (int16_t)lroundf(clamped * 32767.0f);
}

static uint8_t TriggerValue(GCControllerButtonInput *button) {
    if (button == nil) {
        return 0;
    }
    return (uint8_t)lroundf(MAX(0.0f, MIN(1.0f, button.value)) * 255.0f);
}

- (void)read {
    if (!_running) {
        return;
    }
    // Once a second: a tracked controller can be there without a connect being told (it has a
    // list of its own on newer systems).
    if (++_ticks % kReadsPerSecond == 0) {
        [self look];
    }
    if (_slot == nil) {
        return;
    }

    uint32_t flags = 0;
    if (_right.lower.isPressed) flags |= A_FLAG;
    if (_right.upper.isPressed) flags |= B_FLAG;
    if (_left.lower.isPressed) flags |= X_FLAG;
    if (_left.upper.isPressed) flags |= Y_FLAG;
    if (_left.grip.isPressed) flags |= LB_FLAG;
    if (_right.grip.isPressed) flags |= RB_FLAG;
    if (_left.stickButton.isPressed) flags |= LS_CLK_FLAG;
    if (_right.stickButton.isPressed) flags |= RS_CLK_FLAG;
    if (_right.menu.isPressed) flags |= PLAY_FLAG;
    if (_left.menu.isPressed) flags |= BACK_FLAG;
    if (_left.home.isPressed || _right.home.isPressed) flags |= SPECIAL_FLAG;

    // GameController's up is positive, and so is the host's.
    const int16_t sticks[4] = {
        StickValue(_left.stick.xAxis.value), StickValue(_left.stick.yAxis.value),
        StickValue(_right.stick.xAxis.value), StickValue(_right.stick.yAxis.value),
    };
    const uint8_t triggers[2] = {TriggerValue(_left.trigger), TriggerValue(_right.trigger)};

    if (flags == _flags && memcmp(sticks, _sticks, sizeof(sticks)) == 0 && memcmp(triggers, _triggers, sizeof(triggers)) == 0) {
        return;
    }
    _flags = flags;
    memcpy(_sticks, sticks, sizeof(sticks));
    memcpy(_triggers, triggers, sizeof(triggers));
    @synchronized (_slot) {
        _slot.lastButtonFlags = (int)flags;
        _slot.lastLeftStickX = sticks[0];
        _slot.lastLeftStickY = sticks[1];
        _slot.lastRightStickX = sticks[2];
        _slot.lastRightStickY = sticks[3];
        _slot.lastLeftTrigger = triggers[0];
        _slot.lastRightTrigger = triggers[1];
    }
    [_support updateFinished:_slot];
}

@end
