//
//  ReaderLog.m
//  Pythia
//

#import "ReaderLog.h"

#import <unistd.h>

static const NSUInteger kKeep = 12;

@interface ReaderLog ()
@property (atomic, copy, readwrite) NSArray<NSString *> *lines;
@end

@implementation ReaderLog {
    BOOL _started;
    int _console;                                  // where log output went before we stepped in
    NSMutableArray<NSString *> *_kept;
    NSMutableArray<NSNumber *> *_counts;
}

+ (ReaderLog *)shared {
    static ReaderLog *log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = [[ReaderLog alloc] init]; });
    return log;
}

- (instancetype)init {
    self = [super init];
    _kept = [NSMutableArray array];
    _counts = [NSMutableArray array];
    _lines = @[];
    return self;
}

- (void)start {
    if (_started) {
        return;
    }
    _started = YES;

    // NSLog only writes to the standard error stream when asked to, or when a debugger is
    // attached. Ask, then put a pipe where that stream was and read the other end.
    setenv("CFLOG_FORCE_STDERR", "YES", 1);
    int ends[2];
    if (pipe(ends) != 0) {
        return;
    }
    _console = dup(STDERR_FILENO);
    if (dup2(ends[1], STDERR_FILENO) < 0) {
        close(ends[0]);
        close(ends[1]);
        return;
    }
    close(ends[1]);

    int source = ends[0];
    int console = _console;
    __weak ReaderLog *weakSelf = self;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        NSMutableData *pending = [NSMutableData data];
        char buffer[4096];
        ssize_t count;
        while ((count = read(source, buffer, sizeof(buffer))) > 0) {
            if (console >= 0) {
                (void)write(console, buffer, (size_t)count);   // pass everything on unchanged
            }
            [pending appendBytes:buffer length:(NSUInteger)count];
            for (;;) {
                const char *bytes = pending.bytes;
                const char *newline = memchr(bytes, '\n', pending.length);
                if (newline == NULL) {
                    break;
                }
                NSUInteger length = (NSUInteger)(newline - bytes);
                NSString *line = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
                [pending replaceBytesInRange:NSMakeRange(0, length + 1) withBytes:NULL length:0];
                if (line != nil) {
                    [weakSelf take:line];
                }
            }
            if (pending.length > 65536) {
                pending.length = 0;      // a line that never ends is not one of ours
            }
        }
    }];
    thread.name = @"Pythia reader log";
    thread.qualityOfService = NSQualityOfServiceUtility;
    [thread start];
}

/// Keeps a line if it is one of the Bluetooth reader's. Called on the reading thread only.
- (void)take:(NSString *)line {
    static NSArray<NSString *> *marks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        marks = @[@"BLE: ", @"HIDBLE", @"CoreBluetooth BLE", @"connected peripheral: ", @"Failed to connect: ",
                  @"Found Service: ", @"Found Characteristic ", @"Found '"];
    });
    BOOL ours = NO;
    for (NSString *mark in marks) {
        ours = ours || [line containsString:mark];
    }
    if (!ours) {
        return;
    }
    // SDL names every device the headset is connected to while it looks for a controller. Only
    // the controller's own line is wanted: the rest are other devices' names.
    if ([line containsString:@"connected peripheral: "] && ![line containsString:@"Steam"]) {
        return;
    }

    // "2026-12-19 03:45:25.982 Pythia[5629:42869c7] message" -> "message"
    NSRange prefix = [line rangeOfString:@"] "];
    NSString *text = prefix.location != NSNotFound && prefix.location < 60 ? [line substringFromIndex:NSMaxRange(prefix)] : line;
    // Objects print with their address and every field: keep what tells them apart.
    NSRange uuid = [text rangeOfString:@"UUID = "];
    if (uuid.location != NSNotFound) {
        NSString *rest = [text substringFromIndex:NSMaxRange(uuid)];
        NSRange end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@",>"]];
        NSString *value = end.location != NSNotFound ? [rest substringToIndex:end.location] : rest;
        NSRange angle = [text rangeOfString:@"<"];
        NSString *head = angle.location != NSNotFound ? [text substringToIndex:angle.location] : @"";
        text = [NSString stringWithFormat:@"%@%@", head, value];
    }
    if (text.length > 150) {
        text = [[text substringToIndex:150] stringByAppendingString:@"..."];
    }

    @synchronized (self) {
        if (_kept.count > 0 && [_kept.lastObject isEqualToString:text]) {
            _counts[_counts.count - 1] = @(_counts.lastObject.integerValue + 1);
        } else {
            [_kept addObject:text];
            [_counts addObject:@1];
            if (_kept.count > kKeep) {
                [_kept removeObjectAtIndex:0];
                [_counts removeObjectAtIndex:0];
            }
        }
        NSMutableArray<NSString *> *shown = [NSMutableArray array];
        for (NSUInteger i = 0; i < _kept.count; i++) {
            NSInteger times = _counts[i].integerValue;
            [shown addObject:times > 1 ? [NSString stringWithFormat:@"%@  (x%ld)", _kept[i], (long)times] : _kept[i]];
        }
        self.lines = shown;
#if DEBUG
        // The simulator cannot scroll the screen from a script: leave a copy where a test can read it.
        [[shown componentsJoinedByString:@"\n"] writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"reader-log.txt"]
                                                 atomically:YES encoding:NSUTF8StringEncoding error:NULL];
#endif
    }
}

@end
