//
//  BluetoothSurvey.m
//  Pythia
//

#import "BluetoothSurvey.h"

#import <CoreBluetooth/CoreBluetooth.h>

// Valve's own Bluetooth LE service, which carries the Steam Controller's full input.
static NSString *const kValveService = @"100F6C32-1735-4313-B402-38567131E5F3";
// Valve Corporation's Bluetooth company number, as it appears in advertising data.
static const uint16_t kValveCompany = 0x055D;

@interface PYSeenDevice : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSInteger rssi;
@property (nonatomic) BOOL valve;
@property (nonatomic, strong) CBPeripheral *peripheral;
@end

@implementation PYSeenDevice
@end

@interface BluetoothSurvey () <CBCentralManagerDelegate, CBPeripheralDelegate>
@end

@implementation BluetoothSurvey {
    CBCentralManager *_central;
    NSTimer *_timer;
    NSMutableDictionary<NSUUID *, PYSeenDevice *> *_seen;
    NSMutableSet<NSUUID *> *_unnamed;
    NSArray<CBPeripheral *> *_connectedPeripherals;
    CBPeripheral *_inspected;
    NSMutableArray<NSString *> *_inspectionLines;
    NSInteger _reports;        // input reports received from the inspected controller
    NSInteger _reportsLine;    // where the running count sits in _inspectionLines, or -1
}

+ (BluetoothSurvey *)shared {
    static BluetoothSurvey *survey;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ survey = [[BluetoothSurvey alloc] init]; });
    return survey;
}

- (instancetype)init {
    self = [super init];
    _seen = [NSMutableDictionary dictionary];
    _unnamed = [NSMutableSet set];
    _connectedPeripherals = @[];
    _inspectionLines = [NSMutableArray array];
    _access = @"Not asked yet";
    _radio = @"Starting";
    _connected = @[];
    _nearby = @[];
    _inspection = @[];
    return self;
}

+ (BOOL)looksLikeSteamController:(nullable NSString *)name {
    return name != nil && [name rangeOfString:@"steam" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

- (void)start {
    if (_running) {
        return;
    }
    _running = YES;
    if (_central == nil) {
        // Delegate calls arrive on the main queue, which is also where the screen reads the results.
        _central = [[CBCentralManager alloc] initWithDelegate:self queue:nil];
    } else {
        [self centralManagerDidUpdateState:_central];
    }
    _timer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}

- (void)stop {
    if (!_running) {
        return;
    }
    _running = NO;
    [_timer invalidate];
    _timer = nil;
    if (_central.state == CBManagerStatePoweredOn) {
        [_central stopScan];
    }
    if (_inspected != nil) {
        [_central cancelPeripheralConnection:_inspected];
        _inspected = nil;
    }
    [_seen removeAllObjects];
    [_unnamed removeAllObjects];
    _nearby = @[];
    _unnamedNearby = 0;
    _steamControllerConnected = NO;
}

#pragma mark - State

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    switch (CBCentralManager.authorization) {
        case CBManagerAuthorizationAllowedAlways: _access = @"Allowed"; break;
        case CBManagerAuthorizationDenied:        _access = @"Not allowed"; break;
        case CBManagerAuthorizationRestricted:    _access = @"Restricted"; break;
        default:                                  _access = @"Not asked yet"; break;
    }
    switch (central.state) {
        case CBManagerStatePoweredOn:    _radio = @"On"; break;
        case CBManagerStatePoweredOff:   _radio = @"Off"; break;
        case CBManagerStateUnauthorized: _radio = @"Not allowed for Pythia"; break;
        case CBManagerStateUnsupported:  _radio = @"Not available on this device"; break;
        case CBManagerStateResetting:    _radio = @"Restarting"; break;
        default:                         _radio = @"Starting"; break;
    }
    if (_running && central.state == CBManagerStatePoweredOn) {
        // Every advertiser, repeated, so signal strength stays current while the screen is open.
        [central scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey: @YES}];
        [self refresh];
    }
}

/// Devices the headset already holds a connection to. Apps are only told about those that offer a
/// service they ask for by name, so ask for the ones a controller would have.
- (void)refresh {
    if (_central.state != CBManagerStatePoweredOn) {
        return;
    }
    NSArray<CBUUID *> *services = @[
        [CBUUID UUIDWithString:@"180A"],          // device information
        [CBUUID UUIDWithString:@"1812"],          // human interface device
        [CBUUID UUIDWithString:@"180F"],          // battery
        [CBUUID UUIDWithString:kValveService],
    ];
    _connectedPeripherals = [_central retrieveConnectedPeripheralsWithServices:services];
    // SDL's reader asks for the device information service alone, and takes names starting "Steam".
    NSArray<CBPeripheral *> *asSDLAsks = [_central retrieveConnectedPeripheralsWithServices:@[[CBUUID UUIDWithString:@"180A"]]];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    BOOL steamConnected = NO;
    for (CBPeripheral *peripheral in _connectedPeripherals) {
        NSString *name = peripheral.name ?: @"(no name)";
        if ([BluetoothSurvey looksLikeSteamController:name]) {
            _sawSteamController = YES;
            steamConnected = YES;
        }
        BOOL listed = NO;
        for (CBPeripheral *other in asSDLAsks) {
            listed = listed || [other.identifier isEqual:peripheral.identifier];
        }
        NSString *verdict = !listed ? @"not offered to the reader"
            : [name hasPrefix:@"Steam"] ? @"the reader should take it"
            : @"the reader skips this name";
        [lines addObject:[NSString stringWithFormat:@"\"%@\": %@", name, verdict]];
    }
    _connected = lines;
    _steamControllerConnected = steamConnected;
    [self rebuildNearby];
}

- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *, id> *)advertisementData
                  RSSI:(NSNumber *)RSSI {
    NSString *name = advertisementData[CBAdvertisementDataLocalNameKey] ?: peripheral.name;
    BOOL valve = NO;
    NSData *maker = advertisementData[CBAdvertisementDataManufacturerDataKey];
    if (maker.length >= 2) {
        const uint8_t *bytes = maker.bytes;
        valve = (uint16_t)(bytes[0] | (bytes[1] << 8)) == kValveCompany;
    }
    for (CBUUID *uuid in advertisementData[CBAdvertisementDataServiceUUIDsKey]) {
        if ([uuid isEqual:[CBUUID UUIDWithString:kValveService]]) {
            valve = YES;
        }
    }
    if (name.length == 0 && !valve) {
        [_unnamed addObject:peripheral.identifier];
        _unnamedNearby = _unnamed.count;
        return;
    }
    PYSeenDevice *device = _seen[peripheral.identifier];
    if (device == nil) {
        device = [[PYSeenDevice alloc] init];
        device.peripheral = peripheral;
        _seen[peripheral.identifier] = device;
    }
    device.name = name.length > 0 ? name : @"(no name)";
    device.rssi = RSSI.integerValue;
    device.valve = device.valve || valve;
    if (valve || [BluetoothSurvey looksLikeSteamController:name]) {
        _sawSteamController = YES;
    }
}

- (void)rebuildNearby {
    NSArray<PYSeenDevice *> *sorted = [_seen.allValues sortedArrayUsingComparator:^NSComparisonResult(PYSeenDevice *a, PYSeenDevice *b) {
        return [@(b.rssi) compare:@(a.rssi)];
    }];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (PYSeenDevice *device in sorted) {
        if (lines.count == 12) {
            break;
        }
        [lines addObject:[NSString stringWithFormat:@"%@%@  %ld dBm", device.name, device.valve ? @" (Valve)" : @"", (long)device.rssi]];
    }
    _nearby = lines;
}

#pragma mark - Inspection

- (nullable CBPeripheral *)steamPeripheral {
    for (CBPeripheral *peripheral in _connectedPeripherals) {
        if ([BluetoothSurvey looksLikeSteamController:peripheral.name]) {
            return peripheral;
        }
    }
    for (PYSeenDevice *device in _seen.allValues) {
        if (device.valve || [BluetoothSurvey looksLikeSteamController:device.name]) {
            return device.peripheral;
        }
    }
    return nil;
}

- (void)note:(NSString *)line {
    [_inspectionLines addObject:line];
    _inspection = [_inspectionLines copy];
}

- (void)inspect {
    [_inspectionLines removeAllObjects];
    _inspection = @[];
    _reports = 0;
    _reportsLine = -1;
    CBPeripheral *peripheral = [self steamPeripheral];
    if (peripheral == nil) {
        [self note:@"No Steam Controller in sight to inspect."];
        return;
    }
    if (_inspected != nil && _inspected != peripheral) {
        [_central cancelPeripheralConnection:_inspected];
    }
    _inspected = peripheral;
    peripheral.delegate = self;
    [self note:[NSString stringWithFormat:@"Connecting to %@", peripheral.name ?: @"(no name)"]];
    [_central connectPeripheral:peripheral options:nil];
}

- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
    if (peripheral != _inspected) {
        return;
    }
    [self note:@"Connected. Asking what it offers."];
    [peripheral discoverServices:nil];
}

- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)peripheral error:(nullable NSError *)error {
    if (peripheral == _inspected) {
        [self note:[NSString stringWithFormat:@"Could not connect: %@", error.localizedDescription ?: @"no reason given"]];
    }
}

- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(nullable NSError *)error {
    if (error != nil) {
        [self note:[NSString stringWithFormat:@"Could not list services: %@", error.localizedDescription]];
        return;
    }
    BOOL hasValve = NO;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (CBService *service in peripheral.services) {
        BOOL valve = [service.UUID isEqual:[CBUUID UUIDWithString:kValveService]];
        hasValve = hasValve || valve;
        [names addObject:valve ? @"Valve" : service.UUID.UUIDString];
    }
    [self note:[NSString stringWithFormat:@"Services (%lu): %@", (unsigned long)names.count, [names componentsJoinedByString:@", "]]];
    if (!hasValve) {
        [self note:@"Valve's service is missing, so SDL cannot read this controller."];
    }
    for (CBService *service in peripheral.services) {
        [peripheral discoverCharacteristics:nil forService:service];
    }
}

- (void)peripheral:(CBPeripheral *)peripheral didDiscoverCharacteristicsForService:(CBService *)service error:(nullable NSError *)error {
    if (![service.UUID isEqual:[CBUUID UUIDWithString:kValveService]]) {
        return;
    }
    if (error != nil) {
        [self note:[NSString stringWithFormat:@"Could not list Valve's characteristics: %@", error.localizedDescription]];
        return;
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (CBCharacteristic *characteristic in service.characteristics) {
        // They all share one long base; the part that differs is characters 5 to 8.
        NSString *uuid = characteristic.UUID.UUIDString;
        [names addObject:uuid.length >= 8 ? [uuid substringWithRange:NSMakeRange(4, 4)] : uuid];
    }
    [self note:[NSString stringWithFormat:@"Valve characteristics (%lu): %@", (unsigned long)names.count, [names componentsJoinedByString:@" "]]];

    // Then do what the reader does next: ask for input reports, and see whether any arrive.
    CBCharacteristic *input = nil;
    for (NSString *wanted in @[@"6C7A", @"6C7C", @"6C33"]) {
        for (CBCharacteristic *characteristic in service.characteristics) {
            NSString *uuid = characteristic.UUID.UUIDString;
            if (input == nil && uuid.length >= 8 && [[uuid substringWithRange:NSMakeRange(4, 4)] isEqualToString:wanted]) {
                input = characteristic;
            }
        }
    }
    if (input == nil) {
        [self note:@"No input characteristic the reader knows (6C7A, 6C7C or 6C33)."];
        return;
    }
    [self note:[NSString stringWithFormat:@"Asking for input reports on %@", [input.UUID.UUIDString substringWithRange:NSMakeRange(4, 4)]]];
    [peripheral setNotifyValue:YES forCharacteristic:input];
}

- (void)peripheral:(CBPeripheral *)peripheral didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic error:(nullable NSError *)error {
    if (error != nil) {
        [self note:[NSString stringWithFormat:@"Refused: %@", error.localizedDescription]];
    } else {
        [self note:characteristic.isNotifying ? @"Accepted. Press a button on the controller." : @"Stopped listening."];
    }
}

- (void)peripheral:(CBPeripheral *)peripheral didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic error:(nullable NSError *)error {
    if (error != nil) {
        [self note:[NSString stringWithFormat:@"Input error: %@", error.localizedDescription]];
        return;
    }
    _reports += 1;
    NSString *line = [NSString stringWithFormat:@"Input reports received: %ld (%lu bytes each)", (long)_reports, (unsigned long)characteristic.value.length];
    if (_reportsLine < 0 || _reportsLine >= (NSInteger)_inspectionLines.count) {
        _reportsLine = _inspectionLines.count;
        [_inspectionLines addObject:line];
    } else {
        _inspectionLines[_reportsLine] = line;
    }
    _inspection = [_inspectionLines copy];
}

@end
