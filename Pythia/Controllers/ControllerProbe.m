//
//  ControllerProbe.m
//  Pythia
//

#import "ControllerProbe.h"

#define SDL_MAIN_HANDLED
#import <SDL3/SDL.h>
#import <SDL3/SDL_main.h>

@implementation PYProbePad
@end

@implementation ControllerProbe {
    NSMutableDictionary<NSNumber *, NSValue *> *_open;   // SDL_JoystickID -> SDL_Gamepad*
    BOOL _scanning;
    NSMutableSet<NSString *> *_owners;
    CFAbsoluteTime _firstStarted;       // when SDL was first started in this run of the app; 0 before
    CFAbsoluteTime _quietedAt;          // when a found controller last had the scan stopped; 0 before
}

static NSString *const kScreen = @"screen";

+ (ControllerProbe *)shared {
    static ControllerProbe *probe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ probe = [[ControllerProbe alloc] init]; });
    return probe;
}

- (instancetype)init {
    self = [super init];
    _open = [NSMutableDictionary dictionary];
    _owners = [NSMutableSet set];
    return self;
}

- (BOOL)start {
    return [self startFor:kScreen];
}

- (void)stop {
    [self stopFor:kScreen];
}

- (BOOL)startFor:(NSString *)owner {
    if (![self startSDL]) {
        return NO;
    }
    [_owners addObject:owner];
    return YES;
}

- (void)stopFor:(NSString *)owner {
    [_owners removeObject:owner];
    if ([owner isEqualToString:kScreen]) {
        // The screen's own handles on the controllers; a stream holds its own.
        for (NSValue *value in _open.allValues) {
            SDL_CloseGamepad((SDL_Gamepad *)value.pointerValue);
        }
        [_open removeAllObjects];
    }
    if (_owners.count == 0) {
        [self stopSDL];
    }
}

- (BOOL)startSDL {
    if (_running) {
        return YES;
    }
    // Pythia owns the app lifecycle; SDL is only used as a library.
    SDL_SetMainReady();
    // HIDAPI is off by default on Apple's mobile platforms. The Steam driver is what speaks to the
    // Steam Controller over Bluetooth LE.
    SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI, "1");
    SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_STEAM, "1");
    // Leave controllers that visionOS already supports to Apple's framework, which the streaming
    // core uses. With SDL's own GameController driver on, both would be reading the same pads.
    SDL_SetHint(SDL_HINT_JOYSTICK_MFI, "0");
    if (!SDL_InitSubSystem(SDL_INIT_GAMEPAD)) {
        _lastError = [NSString stringWithUTF8String:SDL_GetError() ?: "unknown SDL error"];
        return NO;
    }
    _lastError = nil;
    _running = YES;
    if (_firstStarted == 0) {
        _firstStarted = CFAbsoluteTimeGetCurrent();
    }
    return YES;
}

- (void)stopSDL {
    if (!_running) {
        return;
    }
    for (NSValue *value in _open.allValues) {
        SDL_CloseGamepad((SDL_Gamepad *)value.pointerValue);
    }
    [_open removeAllObjects];
    if (_scanning) {
        // SDL counts scan requests; hand ours back or the radio keeps scanning after the screen closes.
        SDL_hid_ble_scan(false);
        _scanning = NO;
    }
    SDL_QuitSubSystem(SDL_INIT_GAMEPAD);
    _running = NO;
    _joystickCount = 0;
    _gamepadCount = 0;
}

- (void)scan {
    if (_running && !_scanning) {
        SDL_hid_ble_scan(true);
        _scanning = YES;
    }
}

- (void)stopScanning {
    if (_scanning) {
        SDL_hid_ble_scan(false);
        _scanning = NO;
    }
    // SDL's Bluetooth side scans by itself for 20 seconds from the first time it is used, and
    // counts that request with ours: handing ours back leaves the radio scanning until those 20
    // seconds are up. That scan shares the radio with the Wi-Fi a game's picture arrives on, and
    // the first stream after opening the app used to start inside it. This is only called once
    // a controller has been found, so hand SDL's request back as well. The count stops at zero.
    SDL_hid_ble_scan(false);
    _quietedAt = CFAbsoluteTimeGetCurrent();
}

- (NSString *)radioNote {
    if (_firstStarted == 0) {
        return @"reader not started";
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    NSMutableString *note = [NSMutableString stringWithFormat:@"scan asked for by Pythia %@, reader first started %.0f s ago",
                             _scanning ? @"ON" : @"off", now - _firstStarted];
    if (_quietedAt != 0) {
        [note appendFormat:@", scan stopped for a found controller %.0f s ago", now - _quietedAt];
    } else if (now - _firstStarted < 20) {
        [note appendString:@", SDL's own first scan still running"];
    }
    return note;
}

- (void)rescan {
    if (!_running) {
        return;
    }
    if (_scanning) {
        // Handing our request back stops the scan once SDL's own 20 second one has also ended;
        // asking again then starts a new one, which reports every device anew.
        SDL_hid_ble_scan(false);
        _scanning = NO;
    }
    [self scan];
}

- (void)rumble {
    for (NSValue *value in _open.allValues) {
        SDL_RumbleGamepad((SDL_Gamepad *)value.pointerValue, 0x7000, 0x7000, 350);
    }
}

- (NSArray<PYProbePad *> *)poll {
    if (!_running) {
        return @[];
    }
    SDL_UpdateGamepads();

    // Open what arrived, close what left.
    int count = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&count);
    NSMutableSet<NSNumber *> *present = [NSMutableSet set];
    for (int i = 0; ids != NULL && i < count; i++) {
        NSNumber *key = @(ids[i]);
        [present addObject:key];
        if (_open[key] == nil) {
            SDL_Gamepad *pad = SDL_OpenGamepad(ids[i]);
            if (pad != NULL) {
                SDL_SetGamepadSensorEnabled(pad, SDL_SENSOR_GYRO, true);
                SDL_SetGamepadSensorEnabled(pad, SDL_SENSOR_ACCEL, true);
                _open[key] = [NSValue valueWithPointer:pad];
            }
        }
    }
    SDL_free(ids);
    _gamepadCount = count;
    int joysticks = 0;
    SDL_free(SDL_GetJoysticks(&joysticks));
    _joystickCount = joysticks;
    for (NSNumber *key in _open.allKeys) {
        if (![present containsObject:key]) {
            SDL_CloseGamepad((SDL_Gamepad *)_open[key].pointerValue);
            [_open removeObjectForKey:key];
        }
    }

    NSMutableArray<PYProbePad *> *pads = [NSMutableArray array];
    for (NSNumber *key in [_open.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        SDL_Gamepad *pad = (SDL_Gamepad *)_open[key].pointerValue;
        PYProbePad *state = [[PYProbePad alloc] init];
        const char *name = SDL_GetGamepadName(pad);
        const char *type = SDL_GetGamepadStringForType(SDL_GetGamepadType(pad));
        state.name = name ? [NSString stringWithUTF8String:name] : @"Unnamed controller";
        state.type = type ? [NSString stringWithUTF8String:type] : @"unknown";
        state.vendor = SDL_GetGamepadVendor(pad);
        state.product = SDL_GetGamepadProduct(pad);

        NSMutableArray<NSString *> *pressed = [NSMutableArray array];
        for (int b = 0; b < SDL_GAMEPAD_BUTTON_COUNT; b++) {
            if (SDL_GetGamepadButton(pad, (SDL_GamepadButton)b)) {
                const char *label = SDL_GetGamepadStringForButton((SDL_GamepadButton)b);
                [pressed addObject:label ? [NSString stringWithUTF8String:label] : [NSString stringWithFormat:@"button %d", b]];
            }
        }
        state.pressed = pressed;

        NSMutableArray<NSNumber *> *axes = [NSMutableArray array];
        for (int a = 0; a < SDL_GAMEPAD_AXIS_COUNT; a++) {
            [axes addObject:@(SDL_GetGamepadAxis(pad, (SDL_GamepadAxis)a) / 32767.0)];
        }
        state.axes = axes;

        NSMutableArray<NSString *> *touchpads = [NSMutableArray array];
        NSMutableArray<NSArray<NSNumber *> *> *touches = [NSMutableArray array];
        int padCount = SDL_GetNumGamepadTouchpads(pad);
        for (int t = 0; t < padCount; t++) {
            bool down = false;
            float x = 0, y = 0, pressure = 0;
            if (SDL_GetGamepadTouchpadFinger(pad, t, 0, &down, &x, &y, &pressure)) {
                [touches addObject:@[@(down ? 1 : 0), @(x), @(y), @(pressure)]];
                [touchpads addObject:down
                    ? [NSString stringWithFormat:@"Trackpad %d: touched at %.2f, %.2f, pressure %.2f", t + 1, x, y, pressure]
                    : [NSString stringWithFormat:@"Trackpad %d: not touched", t + 1]];
            }
        }
        state.touchpads = touchpads;
        state.touches = touches;
        state.hasMotion = SDL_GamepadHasSensor(pad, SDL_SENSOR_GYRO) || SDL_GamepadHasSensor(pad, SDL_SENSOR_ACCEL);
        int percent = -1;
        SDL_GetGamepadPowerInfo(pad, &percent);
        state.batteryPercent = percent;

        float values[3] = {0, 0, 0};
        if (SDL_GamepadHasSensor(pad, SDL_SENSOR_GYRO) && SDL_GetGamepadSensorData(pad, SDL_SENSOR_GYRO, values, 3)) {
            state.gyro = [NSString stringWithFormat:@"%+.2f  %+.2f  %+.2f", values[0], values[1], values[2]];
        }
        if (SDL_GamepadHasSensor(pad, SDL_SENSOR_ACCEL) && SDL_GetGamepadSensorData(pad, SDL_SENSOR_ACCEL, values, 3)) {
            state.accel = [NSString stringWithFormat:@"%+.2f  %+.2f  %+.2f", values[0], values[1], values[2]];
        }
        [pads addObject:state];
    }
    return pads;
}

@end
