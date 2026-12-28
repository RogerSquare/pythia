//
//  CrashTrace.m
//  Pythia
//

#import "CrashTrace.h"

#import <dlfcn.h>
#import <execinfo.h>
#import <fcntl.h>
#import <math.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <pthread.h>
#import <signal.h>
#import <stdatomic.h>
#import <string.h>
#import <time.h>
#import <unistd.h>

// Everything the handlers need is made ready beforehand: in a signal's handler there is no
// allocating, no Objective-C and no printf, only a few plain system calls.
static char tracePath[1024];
static char traceHeader[256];
static BOOL installed = NO;
static NSUncaughtExceptionHandler *earlierHandler = NULL;
static const int fatalSignals[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE};

/// The file, opened for adding to. Made now if it is not there: an app that never stops badly
/// never has one.
static int openTrace(void) {
    return open(tracePath, O_WRONLY | O_CREAT | O_APPEND, 0644);
}

static void put(int file, const char *text) {
    if (file >= 0 && text != NULL) {
        (void)write(file, text, strlen(text));
    }
}

/// An Objective-C exception that nothing caught: UIKit's and AVFoundation's complaints come
/// this way, with the reason in words. (The abort that follows it is then written as a signal.)
static void onException(NSException *exception) {
    int file = openTrace();
    @autoreleasepool {
        NSMutableString *text = [NSMutableString stringWithFormat:@"%sEXCEPTION %@: %@\n", traceHeader,
                                 exception.name, exception.reason ?: @"(no reason given)"];
        for (NSString *line in exception.callStackSymbols) {
            [text appendFormat:@"%@\n", line];
        }
        put(file, text.UTF8String);
    }
    if (file >= 0) {
        close(file);
    }
    if (earlierHandler != NULL) {
        earlierHandler(exception);
    }
}

/// A signal that ends the app: a bad address, a trap (which is how Swift stops on a nil that
/// was promised not to be one, or an index past the end), an abort.
static void onSignal(int number, siginfo_t *info, void *context) {
    int file = openTrace();
    if (file >= 0) {
        put(file, traceHeader);
        const char *name = number == SIGABRT ? "SIGNAL abort\n" : number == SIGSEGV ? "SIGNAL bad address (SEGV)\n"
            : number == SIGBUS ? "SIGNAL bad address (BUS)\n" : number == SIGILL ? "SIGNAL illegal instruction\n"
            : number == SIGTRAP ? "SIGNAL trap\n" : number == SIGFPE ? "SIGNAL arithmetic\n" : "SIGNAL other\n";
        put(file, name);
        void *frames[64];
        int count = backtrace(frames, 64);
        // One line a frame: the binary, the address, and the name or the binary's start plus an
        // offset, which the build's symbols turn back into a name.
        backtrace_symbols_fd(frames, count, file);
        put(file, "\n");
        close(file);
    }
    // On with the stop as it would have gone, so that the system's own report of it is still
    // made and shows the same place: the handler is taken away and this returns, the thing
    // that went wrong goes wrong again, and nothing stands in its way. (An abort does the
    // same by itself: it asks again once its handler has come back.)
    signal(number, SIG_DFL);
}

// MARK: - A page's layouts

typedef struct {
    double at;                              // seconds the system has been up
    float width, height;                    // what the page was given
    float top, bottom, leading, trailing;   // what the bars and the round edges took
    int sideways;
} LayoutNote;

enum { layoutNotesKept = 40 };
static LayoutNote layoutNotes[layoutNotesKept];
/// How many have been noted in all: the newest is at (noted - 1) % kept. The main thread
/// alone writes; the hang watch only reads, and a half-written note costs it nothing.
static _Atomic(unsigned long) layoutsNoted = 0;
/// How often a layout was on the other side from the one before it.
static _Atomic(unsigned long) layoutTurns = 0;
static unsigned long layoutsSaid = 0;
static unsigned long turnsSaid = 0;

static double secondsUp(void) {
    return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

unsigned long PythiaNoteLayout(double width, double height, double top, double bottom,
                               double leading, double trailing, int sideways) {
    unsigned long noted = atomic_load(&layoutsNoted);
    if (noted > 0) {
        const LayoutNote *last = &layoutNotes[(noted - 1) % layoutNotesKept];
        if (last->sideways == sideways && fabs(last->width - width) < 0.5 && fabs(last->height - height) < 0.5
            && fabs(last->top - top) < 0.5 && fabs(last->bottom - bottom) < 0.5
            && fabs(last->leading - leading) < 0.5 && fabs(last->trailing - trailing) < 0.5) {
            return 0;
        }
        if (last->sideways != sideways) {
            atomic_fetch_add(&layoutTurns, 1);
        }
    }
    LayoutNote *note = &layoutNotes[noted % layoutNotesKept];
    note->at = secondsUp();
    note->width = (float)width;
    note->height = (float)height;
    note->top = (float)top;
    note->bottom = (float)bottom;
    note->leading = (float)leading;
    note->trailing = (float)trailing;
    note->sideways = sideways;
    atomic_store(&layoutsNoted, noted + 1);
    return noted + 1;
}

/// One layout as a line: how long ago, what the page had of what screen, and what it made of it.
static void layoutLine(char *line, size_t size, const LayoutNote *note, double now) {
    snprintf(line, size, "  %.2f s ago: %.0f x %.0f of a screen of %.0f x %.0f (taken: top %.0f, bottom %.0f, sides %.0f and %.0f), %s\n",
             now - note->at, note->width, note->height,
             note->width + note->leading + note->trailing, note->height + note->top + note->bottom,
             note->top, note->bottom, note->leading, note->trailing, note->sideways ? "on its side" : "upright");
}

NSString *PythiaLayoutNotes(void) {
    unsigned long noted = atomic_load(&layoutsNoted);
    unsigned long turns = atomic_load(&layoutTurns);
    if (noted == layoutsSaid) {
        return nil;
    }
    unsigned long fresh = noted - layoutsSaid;
    unsigned long shown = fresh < layoutNotesKept ? fresh : layoutNotesKept;
    NSMutableString *text = [NSMutableString stringWithFormat:
        @"%lu new layouts of the library, the side it is on changed %lu times; the last %lu, oldest first:\n",
        fresh, turns - turnsSaid, shown];
    double now = secondsUp();
    char line[240];
    for (unsigned long index = noted - shown; index < noted; index++) {
        layoutLine(line, sizeof(line), &layoutNotes[index % layoutNotesKept], now);
        [text appendFormat:@"%s", line];
    }
    layoutsSaid = noted;
    turnsSaid = turns;
    return text;
}

// MARK: - The hang watch

static thread_t watchedThread = MACH_PORT_NULL;
/// Counted up by the main thread each time it answers.
static _Atomic(int) answers = 0;
static BOOL watching = NO;

/// The part of a return address that is the address: on Apple's processors the system's own
/// code keeps a signature in the bits above it.
static const uintptr_t addressBits = 0x0000000FFFFFFFFF;

/// Where the watched thread stands: its program counter, then the return addresses up its
/// stack. The thread is stopped for the reading and started again, and between the two only
/// the kernel is asked anything: no memory is taken and no lock, since the stopped thread
/// may hold any of them.
static int standsAt(uintptr_t *places, int most) {
    int count = 0;
#if defined(__arm64__)
    if (thread_suspend(watchedThread) != KERN_SUCCESS) {
        return 0;
    }
    arm_thread_state64_t state;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(watchedThread, ARM_THREAD_STATE64, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        uintptr_t frame = (uintptr_t)arm_thread_state64_get_fp(state);
        places[count++] = (uintptr_t)arm_thread_state64_get_pc(state) & addressBits;
        uintptr_t link = (uintptr_t)arm_thread_state64_get_lr(state) & addressBits;
        if (link != 0 && count < most) {
            places[count++] = link;
        }
        while (frame != 0 && count < most) {
            uintptr_t pair[2] = {0, 0};
            vm_size_t got = 0;
            if (vm_read_overwrite(mach_task_self(), (vm_address_t)frame, sizeof(pair), (vm_address_t)pair, &got) != KERN_SUCCESS
                || got != sizeof(pair)) {
                break;
            }
            uintptr_t back = pair[1] & addressBits;
            if (back == 0) {
                break;
            }
            places[count++] = back;
            // (Swift marks the frame of a function that can wait with a bit set high in the
            // saved pointer: without it the pointer is the next frame's as usual.)
            uintptr_t next = pair[0] & addressBits;
            if (next <= frame) {
                break;      // a stack only goes one way
            }
            frame = next;
        }
    }
    thread_resume(watchedThread);
#endif
    return count;
}

/// One line a place: the binary it is in, how far into the binary (which the build's symbols
/// turn into a name for the app's own code), and the nearest name the system knows.
static void putPlaces(int file, const uintptr_t *places, int count) {
    char line[640];
    for (int index = 0; index < count; index++) {
        Dl_info found;
        if (dladdr((const void *)places[index], &found) != 0 && found.dli_fname != NULL) {
            const char *slash = strrchr(found.dli_fname, '/');
            snprintf(line, sizeof(line), "  %s +%lu  %s\n", slash != NULL ? slash + 1 : found.dli_fname,
                     (unsigned long)(places[index] - (uintptr_t)found.dli_fbase), found.dli_sname != NULL ? found.dli_sname : "?");
        } else {
            snprintf(line, sizeof(line), "  ? %p\n", (void *)places[index]);
        }
        put(file, line);
    }
}

/// The page layouts noted of late, under a hang: how many there have been, how many since
/// the hang watch last looked, and the last of them.
static void putLayouts(int file, unsigned long before) {
    unsigned long noted = atomic_load(&layoutsNoted);
    char line[240];
    snprintf(line, sizeof(line), "The library has been laid out anew %lu times, %lu of them since the main thread last answered; "
             "the side it is on has changed %lu times. The last, oldest first:\n",
             noted, noted - before, atomic_load(&layoutTurns));
    put(file, line);
    unsigned long shown = noted < 12 ? noted : 12;
    double now = secondsUp();
    for (unsigned long index = noted - shown; index < noted; index++) {
        layoutLine(line, sizeof(line), &layoutNotes[index % layoutNotesKept], now);
        put(file, line);
    }
}

static void *watchForHangs(void *unused) {
    pthread_setname_np("Pythia hang watch");
    int seen = atomic_load(&answers);
    int missed = 0;
    int written = 0;
    unsigned long layoutsBefore = atomic_load(&layoutsNoted);
    for (;;) {
        dispatch_async(dispatch_get_main_queue(), ^{
            atomic_fetch_add(&answers, 1);
        });
        sleep(1);
        int now = atomic_load(&answers);
        if (now != seen) {
            // A hang that ended: how long it was. (One that iOS ends the app for never gets here.)
            if (missed >= 3 && written < 16) {
                int file = openTrace();
                if (file >= 0) {
                    char line[160];
                    snprintf(line, sizeof(line), "%sHANG over: the main thread answered again after about %d seconds\n\n", traceHeader, missed);
                    put(file, line);
                    close(file);
                    written += 1;
                }
            }
            seen = now;
            missed = 0;
            layoutsBefore = atomic_load(&layoutsNoted);
            continue;
        }
        // Counted in this thread's own seconds: while iOS has the whole app asleep neither
        // thread runs, and waking up is then not taken for a hang.
        missed += 1;
        if ((missed == 3 || missed == 6 || missed == 9) && written < 16) {
            // (Static: 2 KB of addresses is a good part of this small thread's stack, and
            // only this thread reads them.)
            static uintptr_t places[256];
            int count = standsAt(places, 256);
            int file = openTrace();
            if (file >= 0) {
                char head[160];
                snprintf(head, sizeof(head), "HANG the main thread has not answered for %d seconds; it stands at:\n", missed);
                put(file, traceHeader);
                put(file, head);
                putPlaces(file, places, count);
                putLayouts(file, layoutsBefore);
                put(file, "\n");
                close(file);
                written += 1;
            }
        }
    }
    return NULL;
}

// MARK: - The stall meter

static _Atomic(uint64_t) lastAnswered = 0;

static void *meterStalls(void *unused) {
    pthread_setname_np("Pythia stall meter");
    uint64_t began = 0;
    for (;;) {
        dispatch_async(dispatch_get_main_queue(), ^{
            atomic_store(&lastAnswered, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
        });
        usleep(20000);
        uint64_t last = atomic_load(&lastAnswered);
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (last != 0 && now - last > 200000000ull) {
            if (began == 0) {
                began = last;
            }
        } else if (began != 0) {
            NSLog(@"[Pythia debug] the main thread was away for %.0f ms; %lu layouts of the library so far, its side changed %lu times",
                  (double)(last - began) / 1e6, atomic_load(&layoutsNoted), atomic_load(&layoutTurns));
            began = 0;
        }
    }
    return NULL;
}

void PythiaStartStallMeter(void) {
    static BOOL metering = NO;
    if (metering) {
        return;
    }
    metering = YES;
    pthread_t thread;
    pthread_attr_t how;
    pthread_attr_init(&how);
    pthread_attr_setdetachstate(&how, PTHREAD_CREATE_DETACHED);
    pthread_create(&thread, &how, &meterStalls, NULL);
    pthread_attr_destroy(&how);
}

void PythiaStartHangWatch(void) {
    if (watching || !installed || pthread_main_np() == 0) {
        return;
    }
    watching = YES;
    watchedThread = mach_thread_self();
    pthread_t thread;
    pthread_attr_t how;
    pthread_attr_init(&how);
    pthread_attr_setdetachstate(&how, PTHREAD_CREATE_DETACHED);
    pthread_create(&thread, &how, &watchForHangs, NULL);
    pthread_attr_destroy(&how);
}

// MARK: - Installing

void PythiaInstallCrashTrace(NSString *path, NSString *build) {
    if (installed || path.length == 0) {
        return;
    }
    const char *plain = path.fileSystemRepresentation;
    if (plain == NULL || strlen(plain) >= sizeof(tracePath)) {
        return;
    }
    installed = YES;
    strlcpy(tracePath, plain, sizeof(tracePath));
    // Where the app's own binary sits in memory this run: with it an address in the binary
    // becomes an offset the symbols can name.
    snprintf(traceHeader, sizeof(traceHeader), "IN THE APP'S OWN WORDS, build %s, binary at %p\n",
             build.UTF8String ?: "?", (void *)_dyld_get_image_header(0));

    earlierHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(&onException);

    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = &onSignal;
    action.sa_flags = SA_SIGINFO;
    sigemptyset(&action.sa_mask);
    for (size_t index = 0; index < sizeof(fatalSignals) / sizeof(fatalSignals[0]); index++) {
        sigaction(fatalSignals[index], &action, NULL);
    }
}
