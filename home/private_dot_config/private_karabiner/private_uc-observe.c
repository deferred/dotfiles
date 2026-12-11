#include <CoreGraphics/CoreGraphics.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

enum { preparation_seconds = 5, capture_seconds = 8, max_samples = 32 };

struct sample {
    uint64_t time;
    CGPoint position;
    int64_t dx, dy, pid, source, tag;
};

struct capture {
    uint64_t start;
    size_t count;
    CGEventType interruption;
    struct sample samples[max_samples];
};

static CGEventRef record(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    (void)proxy;
    struct capture *capture = context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        capture->interruption = type;
        CFRunLoopStop(CFRunLoopGetCurrent());
    } else if (type == kCGEventMouseMoved) {
        size_t index = capture->count++;
        if (index < max_samples) {
            capture->samples[index] = (struct sample){
                .time = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - capture->start,
                .position = CGEventGetLocation(event),
                .dx = CGEventGetIntegerValueField(event, kCGMouseEventDeltaX),
                .dy = CGEventGetIntegerValueField(event, kCGMouseEventDeltaY),
                .pid = CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID),
                .source = CGEventGetIntegerValueField(event, kCGEventSourceStateID),
                .tag = CGEventGetIntegerValueField(event, kCGEventSourceUserData),
            };
        }
    }
    return event;
}

int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "local") && strcmp(argv[1], "mouse") && strcmp(argv[1], "hotkey"))) {
        fputs("Usage: uc-observe local|mouse|hotkey\n", stderr);
        return EXIT_FAILURE;
    }
    struct capture capture = {0};
    printf("%s: get ready; capture starts in %d seconds.\n", argv[1], preparation_seconds);
    fflush(stdout);
    sleep(preparation_seconds);

    CFMachPortRef tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
                                        CGEventMaskBit(kCGEventMouseMoved), record, &capture);
    if (!tap) {
        if (!CGPreflightListenEventAccess()) CGRequestListenEventAccess();
        fputs("Could not listen for mouse movement. Check System Settings > Privacy & Security > Input Monitoring.\n",
              stderr);
        return EXIT_FAILURE;
    }
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0);
    if (!source) {
        CFRelease(tap);
        fputs("Could not create the event tap run loop source.\n", stderr);
        return EXIT_FAILURE;
    }
    printf("%s: CAPTURING for %d seconds.\n", argv[1], capture_seconds);
    fflush(stdout);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
    capture.start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, capture_seconds, false);
    CFMachPortInvalidate(tap);
    CFRelease(source);
    CFRelease(tap);

    printf("%s: %zu mouse moves\n", argv[1], capture.count);
    for (size_t i = 0; i < capture.count && i < max_samples; ++i) {
        const struct sample *s = &capture.samples[i];
        printf("%6.1f ms x=%5.0f y=%5.0f dx=%4" PRId64 " dy=%4" PRId64 " pid=%" PRId64
               " source=%" PRId64 " tag=%" PRId64 "\n",
               s->time / 1e6, s->position.x, s->position.y, s->dx, s->dy, s->pid, s->source, s->tag);
    }
    if (capture.interruption) {
        fprintf(stderr, "Capture interrupted: macOS disabled the event tap (%s).\n",
                capture.interruption == kCGEventTapDisabledByTimeout ? "timeout" : "user input");
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
