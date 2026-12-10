#include <CoreGraphics/CoreGraphics.h>
#include <inttypes.h>
#include <limits.h>
#include <math.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

enum { preparation_seconds = 5, capture_seconds = 8, max_samples = 32, marker_samples = 6 };

enum mode { capture_moves, detect_marker, center_marker };

struct sample {
    uint64_t time;
    CGPoint position;
    int64_t dx, dy, pid, source, tag;
};

struct capture {
    enum mode mode;
    uint64_t start;
    size_t count;
    CGEventType interruption;
    struct sample samples[max_samples];
    struct sample marker[marker_samples];
    size_t marker_count;
};

static bool near_magnitude(int64_t a, int64_t b) {
    return llabs(a - b) <= 2 || llabs(a - b) * 4 <= b;
}

static bool matches_marker(const struct sample *s) {
    if (s[0].dy < 3) return false;
    for (size_t i = 0; i < marker_samples; ++i) {
        if (s[i].dx < -1 || s[i].dx > 1 || fabs(s[i].position.x - s[0].position.x) > 2) return false;
        if (i > 0) {
            if (s[i].dy < -40 || s[i].dy > 40 || (i % 2 ? s[i].dy > -3 : s[i].dy < 3)) return false;
            uint64_t gap = s[i].time - s[i - 1].time;
            if (gap < 25000000 || gap > 65000000) return false;
        }
    }
    int64_t small = -s[1].dy;
    int64_t large = s[2].dy;
    return large * 4 >= small * 5 && large <= small * 3 &&
           near_magnitude(-s[3].dy, large) && near_magnitude(s[4].dy, small) && near_magnitude(-s[5].dy, small) &&
           fabs(s[5].position.y - s[1].position.y) <= 4;
}

static void focus_display(CGDirectDisplayID display) {
    const char *home = getenv("HOME");
    char script[PATH_MAX];
    if (!home || snprintf(script, sizeof(script), "%s/.config/karabiner/uc-focus-display.sh", home) >= (int)sizeof(script)) {
        fputs("Could not locate uc-focus-display.sh\n", stderr);
        return;
    }
    char id[16];
    snprintf(id, sizeof(id), "%u", display);
    char *args[] = {script, id, NULL};
    int error = posix_spawn(NULL, script, NULL, NULL, args, environ);
    if (error) fprintf(stderr, "Could not start uc-focus-display.sh: %s\n", strerror(error));
}

static void check_marker(struct capture *capture, struct sample event) {
    size_t n = sizeof(capture->marker) / sizeof(capture->marker[0]);
    if (capture->marker_count == n) {
        memmove(capture->marker, capture->marker + 1, (n - 1) * sizeof(event));
        capture->marker_count--;
    }
    capture->marker[capture->marker_count++] = event;
    if (capture->marker_count < n || !matches_marker(capture->marker)) return;

    CGDirectDisplayID displays[8];
    uint32_t count;
    if (CGGetDisplaysWithPoint(event.position, 8, displays, &count) != kCGErrorSuccess) return;
    for (uint32_t i = 0; i < count; ++i) {
        if (!CGDisplayIsActive(displays[i])) continue;
        CGRect bounds = CGDisplayBounds(displays[i]);
        if (fabs(event.position.x - CGRectGetMinX(bounds)) > 12 &&
            fabs(event.position.x - CGRectGetMaxX(bounds)) > 12) continue;
        if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) ||
            CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight) ||
            CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonCenter)) return;
        capture->marker_count = 0;
        if (capture->mode == detect_marker) {
            printf("Marker detected on display %u\n", displays[i]);
        } else {
            CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
            CGError error = CGWarpMouseCursorPosition(center);
            if (error == kCGErrorSuccess) printf("Centered on display %u\n", displays[i]);
            else fprintf(stderr, "Could not center on display %u: %d\n", displays[i], error);
            focus_display(displays[i]);
        }
        fflush(stdout);
        return;
    }
}

static CGEventRef record(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    (void)proxy;
    struct capture *capture = context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        capture->interruption = type;
        CFRunLoopStop(CFRunLoopGetCurrent());
    } else if (type == kCGEventMouseMoved) {
        if (capture->mode != capture_moves || capture->count < max_samples) {
            struct sample sample = {
                .time = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - capture->start,
                .position = CGEventGetLocation(event),
                .dx = CGEventGetIntegerValueField(event, kCGMouseEventDeltaX),
                .dy = CGEventGetIntegerValueField(event, kCGMouseEventDeltaY),
                .pid = CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID),
                .source = CGEventGetIntegerValueField(event, kCGEventSourceStateID),
                .tag = CGEventGetIntegerValueField(event, kCGEventSourceUserData),
            };
            if (capture->mode == capture_moves) capture->samples[capture->count] = sample;
            else check_marker(capture, sample);
        }
        capture->count++;
    } else {
        capture->marker_count = 0;
    }
    return event;
}

int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "local") && strcmp(argv[1], "mouse") && strcmp(argv[1], "hotkey") &&
                      strcmp(argv[1], "detect") && strcmp(argv[1], "center"))) {
        fputs("Usage: uc-observe local|mouse|hotkey|detect|center\n", stderr);
        return EXIT_FAILURE;
    }
    struct capture capture = {.mode = !strcmp(argv[1], "center") ? center_marker :
                                      !strcmp(argv[1], "detect") ? detect_marker : capture_moves};
    if (capture.mode == center_marker &&
        sigaction(SIGCHLD, &(struct sigaction){.sa_handler = SIG_DFL, .sa_flags = SA_NOCLDWAIT}, NULL) < 0) {
        perror("uc-observe: sigaction");
        return EXIT_FAILURE;
    }
    CGEventMask events = CGEventMaskBit(kCGEventMouseMoved);
    if (capture.mode == capture_moves) {
        printf("%s: get ready; capture starts in %d seconds.\n", argv[1], preparation_seconds);
        fflush(stdout);
        sleep(preparation_seconds);
    } else {
        events |= CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventRightMouseDragged) |
                  CGEventMaskBit(kCGEventOtherMouseDragged) | CGEventMaskBit(kCGEventLeftMouseDown) |
                  CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown);
    }

    CFMachPortRef tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
                                        events, record, &capture);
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
    if (capture.mode == capture_moves) printf("%s: CAPTURING for %d seconds.\n", argv[1], capture_seconds);
    else printf("%s: listening for handoff markers (Ctrl+C to stop).\n", argv[1]);
    fflush(stdout);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
    capture.start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (capture.mode == capture_moves) CFRunLoopRunInMode(kCFRunLoopDefaultMode, capture_seconds, false);
    else CFRunLoopRun();
    CFMachPortInvalidate(tap);
    CFRelease(source);
    CFRelease(tap);

    if (capture.mode == capture_moves) printf("%s: %zu mouse moves\n", argv[1], capture.count);
    for (size_t i = 0; capture.mode == capture_moves && i < capture.count && i < max_samples; ++i) {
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
