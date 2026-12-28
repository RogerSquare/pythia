//
//  ReaderLog.h
//  Pythia
//
//  What SDL's Bluetooth reader says while it works. SDL writes its progress with NSLog and keeps
//  no state an app can ask for, so on a headset there is no other way to see whether it found the
//  controller, connected, or was refused. This catches the app's own log output and keeps the
//  reader's lines for the Controllers test screen.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ReaderLog : NSObject

@property (class, nonatomic, readonly) ReaderLog *shared;

/// Starts catching log output. Safe to call again. Everything still reaches the usual log.
- (void)start;

/// The reader's most recent lines, oldest first, shortened. Repeats are folded into one line
/// with a count.
@property (atomic, copy, readonly) NSArray<NSString *> *lines;

@end

NS_ASSUME_NONNULL_END
