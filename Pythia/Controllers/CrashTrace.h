//
//  CrashTrace.h
//  Pythia
//
//  What stopped the app, written down by the app itself at the moment it happens. The system
//  hands an app its own crash reports too (see CrashReports.swift), but when it pleases, which
//  can be the next day; this is there at the next start. Like the rest of the test log it goes
//  to the person's own PC and nowhere else.
//

#import <Foundation/Foundation.h>

/// From now on: an Objective-C exception nobody caught (its name, its reason and where it was
/// raised) or a fatal signal (where the thread stood) is written to the file at `path`, which
/// is made only then. The stop then goes on as it would have, so the system's own report of it
/// is still made. `build` goes in the first line. Calling it again changes nothing.
void PythiaInstallCrashTrace(NSString *path, NSString *build);

/// From now on a thread of its own asks the main thread once a second whether it is there.
/// When the main thread has not answered three times running, where it stands at that moment
/// is added to the same file, and again at six and at nine seconds. For the stops nothing
/// else can catch: iOS ends an app whose main thread is busy too long while the app is being
/// put away or brought back (its watchdog), with no word to the app and, in the system's own
/// report, often no usable account of where the thread was. Call on the main thread, after
/// PythiaInstallCrashTrace.
void PythiaStartHangWatch(void);

/// A layout of a page, noted each time the page is laid out: what it was given (the parts
/// under the system's bars and round edges left out), those parts, and whether the page took
/// itself to be on its side. Only a layout that differs from the one before is kept. The hang
/// watch writes the last of them under where the main thread stands: a layout that goes round
/// and round (one size leading to the other and back, which no stack shows) is then there to
/// read as such. Answers the note's number, or 0 for a layout like the last. Main thread.
unsigned long PythiaNoteLayout(double width, double height, double top, double bottom,
                               double leading, double trailing, int sideways);

/// The layouts noted since this was last asked, in words, for the test log; nil when there
/// are none. Main thread.
NSString * _Nullable PythiaLayoutNotes(void);

/// For measuring in a simulator: from now on the log says each time the main thread was away
/// for more than a fifth of a second, and for how long. (The hang watch speaks only from
/// three seconds, which is what iOS ends an app for; this is for seeing what a change costs.)
void PythiaStartStallMeter(void);
