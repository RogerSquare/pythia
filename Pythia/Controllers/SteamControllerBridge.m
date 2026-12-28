//
//  SteamControllerBridge.m
//  Pythia
//

#import "SteamControllerBridge.h"

#import "Controller.h"
#import "ControllerProbe.h"
#import "ControllerSupport.h"
#include "Limelight.h"

#define SDL_MAIN_HANDLED
#import <SDL3/SDL.h>

#import <CommonCrypto/CommonHMAC.h>
#include <fcntl.h>
#include <netdb.h>
#include <sys/socket.h>
#include <unistd.h>

static NSString *const kOwner = @"stream";

// How often SDL is read. The controller reports about every 4 ms.
static const uint64_t kTickNanoseconds = 4 * NSEC_PER_MSEC;
static const uint64_t kTicksPerSecond = 250;

typedef NS_ENUM(NSInteger, BridgeMode) {
    BridgeModeUndecided,    // found or not, nothing is announced to the PC yet
    BridgeModePad,          // an Xbox-style pad through the streaming core
    BridgeModeRelay,        // the controller's own reports, to a virtual Steam Controller on the PC
};

// The relay's datagrams (see steamctl.cpp in the Apollo fork): "PYSC", type, 32-bit sequence
// number, payload, then the first 8 bytes of HMAC-SHA256 over everything before it.
enum {
    kRelayInput = 0x01, kRelayHello = 0x02, kRelayAck = 0x03, kRelayReply = 0x04,
    kRelayState = 0x10, kRelaySet = 0x11, kRelayGet = 0x12, kRelayWrite = 0x13,
};
static const size_t kRelayHead = 9;
static const size_t kRelayMac = 8;
static const uint16_t kValveVendor = 0x28DE;
static const uint16_t kSteamControllerBluetooth = 0x1303;

@interface SteamControllerBridge ()
@property (atomic, copy, readwrite) NSString *status;
@end

@implementation SteamControllerBridge {
    __weak ControllerSupport *_support;
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    BOOL _running;                 // main thread

    // Everything below is touched on _queue only.
    SDL_Gamepad *_pad;
    Controller *_slot;             // this controller's place in the streaming core
    BOOL _askedForSlot;
    uint64_t _ticks;
    uint64_t _sends;
    uint32_t _flags;
    int16_t _sticks[4];
    uint8_t _triggers[2];

    BridgeMode _mode;
    // Relay only.
    NSData *_relayKey;
    int _socket;
    SDL_hid_device *_hid;
    uint32_t _sequenceOut;
    uint32_t _lastWriteSequence;
    BOOL _haveRequest;
    uint16_t _lastRequest;
    NSData *_lastAnswer;            // sent again if the PC asks the same thing twice
    BOOL _virtualUp;                // the PC says its virtual controller exists
    uint64_t _relayModeTick;        // when relaying began
    uint64_t _relayStartTick;       // when the controller was last opened, or looked for
    uint64_t _lastReportTick;
    uint64_t _reportsSent;
    uint64_t _reportsAtLastStatus;
    uint64_t _requestsServed;
    BOOL _cableForm;                // send state reports dressed as the cable's (a test setting)
    NSMutableDictionary<NSNumber *, NSData *> *_pendingWrites;   // newest haptics command per report id
    uint64_t _writesSent;
    uint64_t _writesMerged;
    uint64_t _gapNow;               // longest wait between two reports, in ticks, this second
    uint64_t _gapLastSecond;        // and over the second before, for the status line
    uint64_t _gapWorst;             // and since relaying began
}

- (instancetype)initWithControllerSupport:(ControllerSupport *)support {
    self = [super init];
    _support = support;
    _queue = dispatch_queue_create("dev.rogersquare.pythia.steamcontroller", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    _status = @"not started";
    _socket = -1;
    return self;
}

- (void)start {
    if (_running) {
        return;
    }
    _running = YES;
    if (![ControllerProbe.shared startFor:kOwner]) {
        self.status = [NSString stringWithFormat:@"reader could not start: %@", ControllerProbe.shared.lastError ?: @"unknown"];
        _running = NO;
        return;
    }
    self.status = @"looking for a controller";

    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), kTickNanoseconds, NSEC_PER_MSEC);
    __weak SteamControllerBridge *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf tick]; });
    dispatch_resume(_timer);
}

- (void)stop {
    if (!_running) {
        return;
    }
    _running = NO;
    dispatch_source_cancel(_timer);
    _timer = nil;

    __block Controller *slot = nil;
    dispatch_sync(_queue, ^{
        [self endRelay];
        slot = self->_slot;
        self->_slot = nil;
        if (self->_pad != NULL) {
            SDL_RumbleGamepad(self->_pad, 0, 0, 0);
            SDL_CloseGamepad(self->_pad);
            self->_pad = NULL;
        }
    });
    if (slot != nil) {
        [_support removeExternalController:slot];
    }
    [ControllerProbe.shared stopFor:kOwner];
    self.status = @"stopped";
}

#pragma mark - Reading (on _queue)

- (void)tick {
    _ticks++;
    if (_mode == BridgeModeRelay) {
        [self relayTick];
        return;
    }
    SDL_UpdateGamepads();

    if (_pad != NULL && !SDL_GamepadConnected(_pad)) {
        [self dropPad];
    }
    if (_pad == NULL) {
        if (_ticks % (kTicksPerSecond / 2) == 0) {
            [self findPad];
        }
        // SDL scans by itself for 20 seconds only, and is told about each advertising controller
        // once per scan: keep asking while there is none. Not sooner than three seconds in, since
        // SDL loses a request made before the radio is on.
        if (_ticks == 3 * kTicksPerSecond || (_ticks > 3 * kTicksPerSecond && _ticks % (15 * kTicksPerSecond) == 0)) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ControllerProbe.shared rescan]; });
        }
        return;
    }
    if (_slot == nil) {
        return;     // the streaming core has not given it a player number yet
    }

    uint32_t flags = [self readButtons];
    int16_t sticks[4] = {
        SDL_GetGamepadAxis(_pad, SDL_GAMEPAD_AXIS_LEFTX),
        Inverted(SDL_GetGamepadAxis(_pad, SDL_GAMEPAD_AXIS_LEFTY)),      // SDL's up is negative, the host's is positive
        SDL_GetGamepadAxis(_pad, SDL_GAMEPAD_AXIS_RIGHTX),
        Inverted(SDL_GetGamepadAxis(_pad, SDL_GAMEPAD_AXIS_RIGHTY)),
    };
    uint8_t triggers[2] = {
        TriggerByte(SDL_GetGamepadAxis(_pad, SDL_GAMEPAD_AXIS_LEFT_TRIGGER)),
        TriggerByte(SDL_GetGamepadAxis(_pad, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER)),
    };

    if (flags != _flags || memcmp(sticks, _sticks, sizeof(sticks)) != 0 || memcmp(triggers, _triggers, sizeof(triggers)) != 0) {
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
        _sends++;
    }
    if (_ticks % (kTicksPerSecond / 4) == 0) {
        self.status = [NSString stringWithFormat:@"player %d, %llu changes sent, buttons 0x%06X, sticks %d %d %d %d, triggers %d %d",
                       _slot.playerIndex + 1, (unsigned long long)_sends, flags, sticks[0], sticks[1], sticks[2], sticks[3], triggers[0], triggers[1]];
    }
}

static int16_t Inverted(int16_t value) {
    return value == INT16_MIN ? INT16_MAX : (int16_t)-value;
}

static uint8_t TriggerByte(int16_t value) {
    return value <= 0 ? 0 : (uint8_t)((int32_t)value * 255 / 32767);
}

- (uint32_t)readButtons {
    static const struct { SDL_GamepadButton button; uint32_t flag; } map[] = {
        {SDL_GAMEPAD_BUTTON_SOUTH, A_FLAG}, {SDL_GAMEPAD_BUTTON_EAST, B_FLAG},
        {SDL_GAMEPAD_BUTTON_WEST, X_FLAG}, {SDL_GAMEPAD_BUTTON_NORTH, Y_FLAG},
        {SDL_GAMEPAD_BUTTON_BACK, BACK_FLAG}, {SDL_GAMEPAD_BUTTON_START, PLAY_FLAG},
        {SDL_GAMEPAD_BUTTON_GUIDE, SPECIAL_FLAG},
        {SDL_GAMEPAD_BUTTON_LEFT_STICK, LS_CLK_FLAG}, {SDL_GAMEPAD_BUTTON_RIGHT_STICK, RS_CLK_FLAG},
        {SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, LB_FLAG}, {SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, RB_FLAG},
        {SDL_GAMEPAD_BUTTON_DPAD_UP, UP_FLAG}, {SDL_GAMEPAD_BUTTON_DPAD_DOWN, DOWN_FLAG},
        {SDL_GAMEPAD_BUTTON_DPAD_LEFT, LEFT_FLAG}, {SDL_GAMEPAD_BUTTON_DPAD_RIGHT, RIGHT_FLAG},
        // The four back grips, in the host's order: upper right, upper left, lower right, lower left.
        {SDL_GAMEPAD_BUTTON_RIGHT_PADDLE1, PADDLE1_FLAG}, {SDL_GAMEPAD_BUTTON_LEFT_PADDLE1, PADDLE2_FLAG},
        {SDL_GAMEPAD_BUTTON_RIGHT_PADDLE2, PADDLE3_FLAG}, {SDL_GAMEPAD_BUTTON_LEFT_PADDLE2, PADDLE4_FLAG},
        {SDL_GAMEPAD_BUTTON_MISC1, MISC_FLAG},
    };
    uint32_t flags = 0;
    for (size_t i = 0; i < sizeof(map) / sizeof(map[0]); i++) {
        if (SDL_GetGamepadButton(_pad, map[i].button)) {
            flags |= map[i].flag;
        }
    }
    return flags;
}

- (void)findPad {
    int count = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&count);
    SDL_Gamepad *pad = (ids != NULL && count > 0) ? SDL_OpenGamepad(ids[0]) : NULL;
    SDL_free(ids);
    if (pad == NULL) {
        return;
    }
    _pad = pad;
    _flags = 0;
    memset(_sticks, 0, sizeof(_sticks));
    memset(_triggers, 0, sizeof(_triggers));
    const char *name = SDL_GetGamepadName(pad);
    self.status = [NSString stringWithFormat:@"found %s, waiting for a player number", name ?: "a controller"];
    // Found: stop scanning. A Bluetooth scan takes radio time from the Wi-Fi the picture arrives on.
    dispatch_async(dispatch_get_main_queue(), ^{ [ControllerProbe.shared stopScanning]; });

    [self askForSlotIfDue];
}

/// Announces the pad to the PC, once it is both found and known to be going as a pad.
- (void)askForSlotIfDue {
    if (_mode != BridgeModePad || _pad == NULL || _askedForSlot) {
        return;
    }
    _askedForSlot = YES;
    __weak SteamControllerBridge *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf askForSlot]; });
}

- (void)dropPad {
    SDL_CloseGamepad(_pad);
    _pad = NULL;
    self.status = @"controller gone, looking again";
    Controller *slot = _slot;
    _slot = nil;
    _askedForSlot = NO;
    if (slot != nil) {
        ControllerSupport *support = _support;
        dispatch_async(dispatch_get_main_queue(), ^{ [support removeExternalController:slot]; });
    }
}

#pragma mark - Choosing how it goes

- (void)usePad {
    dispatch_async(_queue, ^{
        if (self->_mode == BridgeModeRelay) {
            [self endRelay];
        }
        self->_mode = BridgeModePad;
        [self askForSlotIfDue];
    });
}

- (void)useVirtualControllerAtHost:(NSString *)host port:(uint16_t)port key:(NSData *)key {
    dispatch_async(_queue, ^{
        if (self->_mode == BridgeModeRelay) {
            return;
        }
        int handle = [SteamControllerBridge socketToHost:host port:port];
        if (handle < 0) {
            self->_mode = BridgeModePad;
            [self askForSlotIfDue];
            return;
        }
        // SDL's own driver for this controller must let go of it: two readers would each get
        // half the reports. With the driver off, SDL keeps the Bluetooth link and reads nothing.
        if (self->_pad != NULL) {
            [self dropPad];
        }
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_STEAM, "0");
        SDL_UpdateGamepads();
        self->_socket = handle;
        self->_relayKey = [key copy];
        self->_mode = BridgeModeRelay;
        self->_relayModeTick = self->_ticks;
        self->_relayStartTick = self->_ticks;
        self->_virtualUp = NO;
        self->_haveRequest = NO;
        self->_lastWriteSequence = 0;
        self->_cableForm = [NSUserDefaults.standardUserDefaults boolForKey:@"pythia.controller.cableForm"];
        self->_pendingWrites = [NSMutableDictionary dictionary];
        self->_writesSent = 0;
        self->_writesMerged = 0;
        self->_gapNow = 0;
        self->_gapLastSecond = 0;
        self->_gapWorst = 0;
        self.status = @"as itself: waiting for the controller";
    });
}

#pragma mark - Relay (on _queue)

+ (int)socketToHost:(NSString *)host port:(uint16_t)port {
    struct addrinfo hints = {0};
    hints.ai_socktype = SOCK_DGRAM;
    struct addrinfo *found = NULL;
    char service[8];
    snprintf(service, sizeof(service), "%u", port);
    if (getaddrinfo(host.UTF8String, service, &hints, &found) != 0 || found == NULL) {
        return -1;
    }
    int handle = socket(found->ai_family, found->ai_socktype, found->ai_protocol);
    if (handle >= 0 && connect(handle, found->ai_addr, found->ai_addrlen) != 0) {
        close(handle);
        handle = -1;
    }
    freeaddrinfo(found);
    if (handle >= 0) {
        fcntl(handle, F_SETFL, fcntl(handle, F_GETFL, 0) | O_NONBLOCK);
    }
    return handle;
}

- (void)relaySend:(uint8_t)type payload:(const uint8_t *)payload length:(size_t)length {
    uint8_t datagram[kRelayHead + 256 + kRelayMac];
    if (_socket < 0 || length > 256) {
        return;
    }
    memcpy(datagram, "PYSC", 4);
    datagram[4] = type;
    uint32_t sequence = ++_sequenceOut;
    datagram[5] = (uint8_t)(sequence >> 24);
    datagram[6] = (uint8_t)(sequence >> 16);
    datagram[7] = (uint8_t)(sequence >> 8);
    datagram[8] = (uint8_t)sequence;
    if (length > 0) {
        memcpy(datagram + kRelayHead, payload, length);
    }
    uint8_t mac[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, _relayKey.bytes, _relayKey.length, datagram, kRelayHead + length, mac);
    memcpy(datagram + kRelayHead + length, mac, kRelayMac);
    size_t total = kRelayHead + length + kRelayMac;
    send(_socket, datagram, total, 0);
    if (type == kRelayAck || type == kRelayReply) {
        // Kept so it can be sent again unchanged if the PC did not hear it.
        _lastAnswer = [NSData dataWithBytes:datagram length:total];
    }
}

- (void)relayHello {
    uint8_t present = _hid != NULL ? 1 : 0;
    [self relaySend:kRelayHello payload:&present length:1];
}

- (void)relayTick {
    // SDL still keeps the Bluetooth side going (finding the controller, connecting to it). It
    // also acts on the driver being switched off only when it is next updated, and closing its
    // side stops the controller's reports: so it must have let go before ours is opened.
    uint64_t relaying = _ticks - _relayModeTick;
    if (relaying < 100 || _ticks % 25 == 0) {
        SDL_UpdateGamepads();
    }

    if (_hid == NULL) {
        if (relaying >= 100 && _ticks % (kTicksPerSecond / 4) == 0) {
            [self openHid];
        }
        uint64_t waited = _ticks - _relayStartTick;
        if (_hid == NULL && (waited == 3 * kTicksPerSecond || (waited > 3 * kTicksPerSecond && waited % (15 * kTicksPerSecond) == 0))) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ControllerProbe.shared rescan]; });
        }
    } else {
        // Everything that came in since the last tick, oldest first.
        uint8_t report[128];
        for (int i = 0; i < 32; i++) {
            int size = SDL_hid_read(_hid, report, sizeof(report));
            if (size > 0) {
                if (_cableForm && report[0] == 0x45 && size == 46) {
                    // A test setting. Over a cable the same report has another number and four
                    // more values on its end: the controller's own reckoning of how it is
                    // turned, which it leaves out over Bluetooth. Send it under the cable's
                    // number with "not turned at all" (a whole 1 and three zeros).
                    report[0] = 0x42;
                    memset(report + 46, 0, 8);
                    report[46] = 0xFF;
                    report[47] = 0x7F;
                    size = 54;
                }
                [self relaySend:kRelayInput payload:report length:(size_t)size];
                if (_reportsSent > 0) {
                    uint64_t gap = _ticks - _lastReportTick;
                    _gapNow = MAX(_gapNow, gap);
                    _gapWorst = MAX(_gapWorst, gap);
                }
                _reportsSent++;
                _lastReportTick = _ticks;
            } else {
                if (size < 0) {
                    SDL_hid_close(_hid);
                    _hid = NULL;
                    _virtualUp = NO;
                    [self relayHello];
                    self.status = @"as itself: controller gone, looking again";
                }
                break;
            }
        }
    }

    // The controller reports all the time, held or not. Silence for a second means its reports
    // were switched off under us: opening it again switches them back on.
    if (_hid != NULL && _ticks - _lastReportTick > kTicksPerSecond) {
        SDL_hid_close(_hid);
        _hid = NULL;
        [self openHid];
        _lastReportTick = _ticks;
    }

    [self relayReceive];

    // Haptics commands go on to the controller fifty times a second at most, the newest of each
    // kind. Steam sends them as fast as a cable takes them while a trackpad is touched; Bluetooth
    // takes one or two each time the link wakes, and a queue of them would hold up everything
    // else on it, the controller's own reports included.
    if (_hid != NULL && _pendingWrites.count > 0 && _ticks % 5 == 0) {
        for (NSData *command in _pendingWrites.allValues) {
            SDL_hid_write(_hid, command.bytes, command.length);
            _writesSent++;
        }
        [_pendingWrites removeAllObjects];
    }

    // Never leave the player without a controller: if ten seconds pass without one report read
    // directly, hand it back to SDL's driver and send it as a pad, as before. (A controller
    // switched on later than that goes as a pad for the rest of the session.)
    if (_reportsSent == 0 && relaying > 10 * kTicksPerSecond) {
        self.status = @"could not read the controller directly: going as a pad";
        [self endRelay];
        _mode = BridgeModePad;
        return;
    }

    if (_ticks % kTicksPerSecond == 0) {
        _gapLastSecond = _gapNow;
        _gapNow = 0;
        [self relayHello];
        // A PC that said it could, and then does not put the controller up, gets a pad instead.
        if (_hid != NULL && !_virtualUp && _ticks - _relayStartTick > 6 * kTicksPerSecond) {
            self.status = @"the PC did not put up a virtual controller: going as a pad";
            [self endRelay];
            _mode = BridgeModePad;
            return;
        }
    }
    if (_hid != NULL && _ticks % (kTicksPerSecond / 4) == 0) {
        uint64_t perSecond = (_reportsSent - _reportsAtLastStatus) * 4;
        _reportsAtLastStatus = _reportsSent;
        // A tick is 4 ms: the waits are good to that.
        self.status = [NSString stringWithFormat:@"as itself (%@), %llu reports a second%@, longest wait between reports %llu ms in the last second and %llu ms this game, %llu requests from Steam answered, %llu haptics commands passed on (%llu more merged)",
                       _virtualUp ? @"virtual Steam Controller up on the PC" : @"waiting for the PC", (unsigned long long)perSecond,
                       _cableForm ? @" in the cable's form" : @"",
                       (unsigned long long)(_gapLastSecond * 4), (unsigned long long)(_gapWorst * 4),
                       (unsigned long long)_requestsServed, (unsigned long long)_writesSent, (unsigned long long)_writesMerged];
    }
}

- (void)openHid {
    SDL_hid_device_info *list = SDL_hid_enumerate(kValveVendor, kSteamControllerBluetooth);
    if (list == NULL) {
        return;
    }
    SDL_hid_device *device = SDL_hid_open_path(list->path);
    SDL_hid_free_enumeration(list);
    if (device == NULL) {
        return;
    }
    SDL_hid_set_nonblocking(device, 1);
    if (_hid == NULL) {
        _relayStartTick = _ticks;   // the PC's time to answer counts from here
    }
    _hid = device;
    _lastReportTick = _ticks;
    dispatch_async(dispatch_get_main_queue(), ^{ [ControllerProbe.shared stopScanning]; });
    self.status = @"as itself: controller found, telling the PC";
    [self relayHello];
}

- (void)relayReceive {
    uint8_t datagram[512];
    for (int i = 0; i < 16; i++) {
        ssize_t size = recv(_socket, datagram, sizeof(datagram), 0);
        if (size < (ssize_t)(kRelayHead + kRelayMac)) {
            return;
        }
        size_t signedBytes = (size_t)size - kRelayMac;
        uint8_t mac[CC_SHA256_DIGEST_LENGTH];
        CCHmac(kCCHmacAlgSHA256, _relayKey.bytes, _relayKey.length, datagram, signedBytes, mac);
        if (memcmp(datagram, "PYSC", 4) != 0 || timingsafe_bcmp(mac, datagram + signedBytes, kRelayMac) != 0) {
            continue;
        }
        uint8_t type = datagram[4];
        uint32_t sequence = ((uint32_t)datagram[5] << 24) | ((uint32_t)datagram[6] << 16) | ((uint32_t)datagram[7] << 8) | datagram[8];
        const uint8_t *payload = datagram + kRelayHead;
        size_t length = signedBytes - kRelayHead;

        if (type == kRelayState) {
            _virtualUp = length > 0 && payload[0] != 0;
        } else if (type == kRelayWrite) {
            // Haptics: each once, never an old one again.
            if (_hid != NULL && length > 0 && sequence > _lastWriteSequence) {
                _lastWriteSequence = sequence;
                NSNumber *kind = @(payload[0]);
                if (_pendingWrites[kind] != nil) {
                    _writesMerged++;
                }
                _pendingWrites[kind] = [NSData dataWithBytes:payload length:length];
            }
        } else if ((type == kRelaySet || type == kRelayGet) && length >= 3) {
            uint16_t request = (uint16_t)((payload[0] << 8) | payload[1]);
            if (_haveRequest && request == _lastRequest) {
                // The PC did not hear the answer: say it again, do not do it again.
                if (_lastAnswer != nil) {
                    send(_socket, _lastAnswer.bytes, _lastAnswer.length, 0);
                }
                continue;
            }
            _haveRequest = YES;
            _lastRequest = request;
            _lastAnswer = nil;
            if (_hid == NULL) {
                continue;
            }
            if (type == kRelaySet) {
                // One spare byte: SDL's Bluetooth side reads a byte past the report it is given.
                uint8_t report[66] = {0};
                size_t reportLength = MIN(length - 2, (size_t)64);
                memcpy(report, payload + 2, reportLength);
                SDL_hid_send_feature_report(_hid, report, 64);
                [self relaySend:kRelayAck payload:payload length:2];
            } else {
                uint8_t answer[3 + 65] = {payload[0], payload[1], 0};
                answer[3] = payload[2];     // the report id asked for
                int got = SDL_hid_get_feature_report(_hid, answer + 3, 64);
                answer[2] = got > 0 ? 1 : 0;
                // Always the full 64 bytes a cable gives: over Bluetooth the report can come back
                // shorter, and the PC's side hands Steam exactly what it is given.
                [self relaySend:kRelayReply payload:answer length:3 + (got > 0 ? (size_t)64 : 0)];
            }
            _requestsServed++;
        }
    }
}

- (void)endRelay {
    if (_mode != BridgeModeRelay) {
        return;
    }
    if (_hid != NULL) {
        SDL_hid_close(_hid);
        _hid = NULL;
    }
    if (_socket >= 0) {
        [self relayHello];          // "no controller": the PC takes its virtual one away at once
        close(_socket);
        _socket = -1;
    }
    _virtualUp = NO;
    _mode = BridgeModeUndecided;
    // Give the controller back to SDL's driver, for the Controllers screen and for pad mode.
    SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_STEAM, "1");
}

#pragma mark - The streaming core's side (main thread)

- (void)askForSlot {
    ControllerSupport *support = _support;
    if (!_running || support == nil) {
        return;
    }
    const uint32_t buttons =
        A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
        LB_FLAG | RB_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | PLAY_FLAG | BACK_FLAG | SPECIAL_FLAG |
        PADDLE1_FLAG | PADDLE2_FLAG | PADDLE3_FLAG | PADDLE4_FLAG | MISC_FLAG;
    __weak SteamControllerBridge *weakSelf = self;
    Controller *slot = [support addExternalControllerOfType:LI_CTYPE_XBOX
                                                buttonFlags:buttons
                                               capabilities:LI_CCAP_RUMBLE
                                                     rumble:^(uint16_t low, uint16_t high) {
        [weakSelf rumbleLow:low high:high];
    }];
    dispatch_async(_queue, ^{
        if (slot == nil) {
            self.status = @"found, but all four player numbers are taken";
            return;
        }
        if (self->_pad == NULL) {
            // It went away while we were asking.
            dispatch_async(dispatch_get_main_queue(), ^{ [support removeExternalController:slot]; });
            self->_askedForSlot = NO;
            return;
        }
        self->_slot = slot;
        self->_flags = UINT32_MAX;      // make the first reading count as a change, so it is announced
    });
}

- (void)rumbleLow:(uint16_t)low high:(uint16_t)high {
    dispatch_async(_queue, ^{
        if (self->_pad != NULL) {
            // The host says when to stop; the long time is only a guard against a lost stop.
            SDL_RumbleGamepad(self->_pad, low, high, 5000);
        }
    });
}

@end
