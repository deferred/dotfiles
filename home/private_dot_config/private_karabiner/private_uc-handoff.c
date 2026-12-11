#include <arpa/inet.h>
#include <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <launch.h>
#include <notify.h>
#include <poll.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

enum {
    frame_heartbeat = 0, frame_health_check = 2, frame_health_reply = 3,
    frame_request = 4, frame_response = 5,
    protocol_version = 7, init_pointing = 3, post_pointing = 11,
    version_mismatch = 3, pointing_ready = 5, keyboard_remote = 1, pointer_remote = 2,
    report_bytes = 8, max_frame_bytes = 2048, step = 96, interval_ms = 8,
    marker_interval_ms = 40, marker_settle_ms = 80,
    focus_button_number = 8, first_probe_button = 6, last_probe_button = 31,
    focus_settle_ms = 80, focus_press_ms = 10, focus_timeout_ms = 250,
    startup_ms = 2500, sweep_ms = 600, heartbeat_ms = 4000, reconnect_ms = 1000,
};

static const char control_socket[] = "/var/run/local.uc-handoff.sock";
static const char driver_socket[] =
    "/Library/Application Support/org.pqrs/tmp/rootonly/karabiner_virtual_hid_device_service.sock";

struct stream {
    int fd;
    uint64_t next_id;
    size_t used;
    uint8_t input[max_frame_bytes + 4];
    bool ready;
};

static uint64_t now_ms(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000;
}

static void wait_tick(void) {
    nanosleep(&(struct timespec){.tv_nsec = interval_ms * 1000000L}, NULL);
}

// match the stream framing and pointing report layout of DriverKit 8.9.0
static bool send_frame(struct stream *s, uint8_t kind, const uint8_t *id,
                       const uint8_t *payload, size_t count) {
    uint8_t frame[4 + 1 + 8 + 3 + report_bytes];
    uint32_t length = htonl((uint32_t)(1 + (id ? 8 : 0) + count));
    memcpy(frame, &length, 4);
    size_t used = 4;
    frame[used++] = kind;
    if (id) {
        memcpy(frame + used, id, 8);
        used += 8;
    }
    if (count) {
        memcpy(frame + used, payload, count);
        used += count;
    }
    size_t sent = 0;
    while (sent < used) {
        ssize_t n = send(s->fd, frame + sent, used - sent, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        sent += (size_t)n;
    }
    return true;
}

static bool request(struct stream *s, uint8_t action, int8_t dx, int8_t dy, uint32_t buttons) {
    uint8_t id[8];
    uint64_t value = ++s->next_id;
    for (size_t i = sizeof(id); i > 0; value >>= 8) id[--i] = (uint8_t)value;
    uint8_t payload[3 + report_bytes] = {protocol_version, 0, action};
    for (size_t i = 0; i < 4; ++i) payload[3 + i] = (uint8_t)(buttons >> (i * 8));
    payload[3 + 4] = (uint8_t)dx;
    payload[3 + 5] = (uint8_t)dy;
    return send_frame(s, frame_request, id, payload, action == post_pointing ? sizeof(payload) : 3);
}

static bool receive_frames(struct stream *s) {
    ssize_t n = recv(s->fd, s->input + s->used, sizeof(s->input) - s->used, MSG_DONTWAIT);
    if (n < 0) return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR;
    if (n == 0) return false;
    s->used += (size_t)n;
    size_t offset = 0;
    while (s->used - offset >= 4) {
        uint32_t length;
        memcpy(&length, s->input + offset, 4);
        length = ntohl(length);
        if (length == 0 || length > max_frame_bytes) return false;
        if (s->used - offset - 4 < length) break;
        const uint8_t *body = s->input + offset + 4;
        if (body[0] == frame_health_check) {
            if (!send_frame(s, frame_health_reply, NULL, NULL, 0)) return false;
        } else if (body[0] == frame_request || body[0] == frame_response) {
            if (length < 9 || (length - 9) % 2 != 0) return false;
            for (size_t i = 9; i + 1 < length; i += 2) {
                if (body[i] == version_mismatch && body[i + 1]) return false;
                if (body[i] == pointing_ready) s->ready = body[i + 1] != 0;
            }
            if (body[0] == frame_request && !send_frame(s, frame_response, body + 1, NULL, 0)) return false;
        }
        offset += 4 + length;
    }
    memmove(s->input, s->input + offset, s->used - offset);
    s->used -= offset;
    return true;
}

static int fail(const char *message) {
    fprintf(stderr, "uc-handoff: %s\n", message);
    return EXIT_FAILURE;
}

static int connect_socket(const char *path) {
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    if (strlcpy(address.sun_path, path, sizeof(address.sun_path)) >= sizeof(address.sun_path)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &(int){1}, sizeof(int)) != 0 ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &(struct timeval){.tv_usec = 100000}, sizeof(struct timeval)) != 0 ||
        connect(fd, (const struct sockaddr *)&address, sizeof(address)) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static bool point(struct stream *s, int8_t dx, int8_t dy, uint32_t buttons) {
    if (!receive_frames(s) || !s->ready || !request(s, post_pointing, dx, dy, buttons)) {
        s->ready = false;
        return false;
    }
    return true;
}

static char sweep(struct stream *s, int token, bool returning, bool east) {
    const uint64_t deadline = now_ms() + sweep_ms;
    uint64_t state;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 'E';
    if (((state & pointer_remote) != 0) != returning) return 'S';
    for (;;) {
        if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 'E';
        if (((state & pointer_remote) != 0) != returning) return 'O';
        if (now_ms() >= deadline) return 'T';
        if (!point(s, east ? step : -step, 0, 0)) return 'E';
        wait_tick();
    }
}

static char marker_probe(struct stream *s, int token) {
    static const int8_t pulses[] = {14, -14, 22, -22, 14, -14};
    for (size_t i = 0; i < sizeof(pulses) / sizeof(pulses[0]); ++i) {
        uint64_t state;
        if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 'E';
        if (!(state & pointer_remote)) return 'S';
        if (!point(s, 0, pulses[i], 0)) return 'E';
        if (i + 1 < sizeof(pulses) / sizeof(pulses[0])) {
            nanosleep(&(struct timespec){.tv_nsec = marker_interval_ms * 1000000L}, NULL);
        }
    }
    return 'O';
}

static char focus_keyboard(struct stream *s, int token, bool remote, unsigned probe) {
    uint32_t button = UINT32_C(1) << ((probe ? probe : focus_button_number) - 1);
    uint64_t state;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 'E';
    if (((state & pointer_remote) != 0) != remote) return 'S';
    if (((state & keyboard_remote) != 0) == remote) return probe ? 'I' : 'O';

    nanosleep(&(struct timespec){.tv_nsec = focus_settle_ms * 1000000L}, NULL);
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 'E';
    if (((state & pointer_remote) != 0) != remote) return 'S';
    if (((state & keyboard_remote) != 0) == remote) return probe ? 'I' : 'O';
    if (!point(s, 0, 0, button)) return 'E';
    nanosleep(&(struct timespec){.tv_nsec = focus_press_ms * 1000000L}, NULL);
    if (!point(s, 0, 0, 0)) return 'E';

    const uint64_t deadline = now_ms() + focus_timeout_ms;
    for (;;) {
        if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 'E';
        if (((state & pointer_remote) != 0) != remote) return 'S';
        if (((state & keyboard_remote) != 0) == remote) return 'O';
        if (now_ms() >= deadline) return 'K';
        wait_tick();
    }
}

static void reset_stream(struct stream *s) {
    if (s->fd >= 0) close(s->fd);
    *s = (struct stream){.fd = -1};
}

static bool active_user(uid_t uid) {
    struct stat console;
    return uid != 0 && stat("/dev/console", &console) == 0 && console.st_uid == uid;
}

static int register_state(uid_t uid, int *token) {
    char name[80];
    snprintf(name, sizeof(name), "user.uid.%u.com.apple.universalcontrol.inputstate", (unsigned)uid);
    return notify_register_check(name, token);
}

static unsigned probe_button_number(char command) {
    if (command == 'V') return 6;
    if (command == 'Q') return 31;
    if (command >= 'a' && command <= 'z') return (unsigned)(command - 'a') + first_probe_button;
    return 0;
}

static void serve_request(int listener, struct stream *s, uid_t uid, int token) {
    int fd = accept(listener, NULL, NULL);
    if (fd < 0) return;
    uid_t peer;
    gid_t group;
    if (getpeereid(fd, &peer, &group) == 0 && peer == uid && active_user(uid) &&
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &(int){1}, sizeof(int)) == 0) {
        char command;
        struct pollfd input = {.fd = fd, .events = POLLIN};
        if (poll(&input, 1, 100) > 0 && recv(fd, &command, 1, MSG_DONTWAIT) == 1) {
            char response = 'E';
            const bool marker = command == 'L' || command == 'R';
            const unsigned probe = probe_button_number(command);
            if (command == '?' || command == 'W' || command == 'E' || command == 'A' || command == 'B' || marker) {
                bool returning = command == 'E' || command == 'B';
                bool east = command == 'E' || command == 'A' || command == 'R';
                response = !s->ready ? 'N' : command == '?' ? 'O' : sweep(s, token, returning, east);
                if (marker && response == 'O') {
                    nanosleep(&(struct timespec){.tv_nsec = marker_settle_ms * 1000000L}, NULL);
                    if (marker_probe(s, token) != 'O') response = 'P';
                }
            } else if (command == 'M') {
                response = s->ready ? marker_probe(s, token) : 'N';
            } else if (command == 'F' || command == 'H' || probe) {
                response = s->ready ? focus_keyboard(s, token, command != 'H', probe) : 'N';
            }
            send(fd, &response, 1, MSG_DONTWAIT);
        }
    }
    close(fd);
}

static int run_service(uid_t uid) {
    int *fds;
    size_t count;
    int error = launch_activate_socket("Control", &fds, &count);
    if (error != 0) return fail(strerror(error));
    if (count != 1) {
        free(fds);
        return fail("expected one launchd socket");
    }
    int listener = fds[0];
    free(fds);
    int token;
    if (register_state(uid, &token) != NOTIFY_STATUS_OK) return fail("could not register for pointer state");

    struct stream s = {.fd = -1};
    uint64_t next_connect = 0, initialized = 0, next_heartbeat = 0;
    for (;;) {
        uint64_t now = now_ms();
        if (s.fd < 0 && now >= next_connect) {
            next_connect = now + reconnect_ms;
            s.fd = connect_socket(driver_socket);
            if (s.fd >= 0) {
                if (!request(&s, init_pointing, 0, 0, 0)) reset_stream(&s);
                initialized = now;
                next_heartbeat = now + heartbeat_ms;
            }
        }
        if (s.fd >= 0 && !s.ready && now - initialized >= startup_ms) reset_stream(&s);
        if (s.fd >= 0 && now >= next_heartbeat) {
            if (!send_frame(&s, frame_heartbeat, NULL, NULL, 0)) reset_stream(&s);
            next_heartbeat = now + heartbeat_ms;
        }
        struct pollfd events[] = {{.fd = listener, .events = POLLIN}, {.fd = s.fd, .events = POLLIN}};
        int timeout = s.fd < 0 ? reconnect_ms : s.ready ? heartbeat_ms : 100;
        if (poll(events, 2, timeout) < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if ((events[1].revents & (POLLERR | POLLHUP | POLLNVAL)) ||
            ((events[1].revents & POLLIN) && !receive_frames(&s))) reset_stream(&s);
        if (events[0].revents & POLLIN) {
            bool was_ready = s.ready;
            serve_request(listener, &s, uid, token);
            if (was_ready && !s.ready) reset_stream(&s);
        }
        if (events[0].revents & (POLLERR | POLLHUP | POLLNVAL)) break;
    }
    reset_stream(&s);
    close(listener);
    notify_cancel(token);
    return fail("control socket stopped listening");
}

static int control_request(char command) {
    uint64_t start = now_ms();
    int fd = connect_socket(control_socket);
    if (fd < 0) return fail("handoff service is not available");
    char response = '\0';
    struct pollfd input = {.fd = fd, .events = POLLIN};
    bool received = send(fd, &command, 1, 0) == 1 && poll(&input, 1, 1500) > 0 &&
        recv(fd, &response, 1, MSG_DONTWAIT) == 1;
    close(fd);
    if (!received) return fail("no reply from the handoff service");
    const unsigned probe = probe_button_number(command);
    switch (response) {
        case 'O':
            if (command == 'M') puts("Marker reports sent");
            else if (probe) printf("Button %u transferred keyboard control\n", probe);
            else if (command == 'F' || command == 'H') puts("Keyboard handoff confirmed");
            else if (command != '?') printf("Handoff confirmed (%llu ms)\n", (unsigned long long)(now_ms() - start));
            return EXIT_SUCCESS;
        case 'N': return fail("virtual mouse is still starting");
        case 'P': return fail("handoff succeeded but the marker did not finish");
        case 'I': return fail("keyboard is already remote; no test click sent");
        case 'K':
            if (probe) {
                fprintf(stderr, "uc-handoff: button %u did not transfer keyboard control\n", probe);
                return 2;
            }
            fprintf(stderr, "uc-handoff: button %u did not transfer keyboard control; click the destination manually\n",
                    (unsigned)focus_button_number);
            return EXIT_FAILURE;
        case 'S': return fail(command == 'M' ? "marker requires the pointer to stay on the other Mac" :
                                              "pointer is not on the expected Mac");
        case 'T': return fail("no handoff after 600 ms of DriverKit movement");
        default: return fail("handoff service could not complete the request");
    }
}

static int position_pointer(const char *display_id, int edge) {
    char *end;
    errno = 0;
    unsigned long id = strtoul(display_id, &end, 10);
    if (errno || *end != '\0' || id == 0 || id > UINT32_MAX || !CGDisplayIsActive((CGDirectDisplayID)id)) {
        return fail("the focused display is no longer active");
    }
    CGRect bounds = CGDisplayBounds((CGDirectDisplayID)id);
    CGFloat x = edge == -1 ? CGRectGetMinX(bounds) + 10 : edge == 1 ? CGRectGetMaxX(bounds) - 10 : CGRectGetMidX(bounds);
    if (CGWarpMouseCursorPosition(CGPointMake(x, CGRectGetMidY(bounds))) != kCGErrorSuccess) {
        return fail("could not position the pointer on the display");
    }
    return EXIT_SUCCESS;
}

int main(int argc, char **argv) {
    if (geteuid() == 0) {
        if (argc != 3 || strcmp(argv[1], "serve") != 0) return fail("expected serve UID from launchd");
        char *end;
        errno = 0;
        unsigned long parsed = strtoul(argv[2], &end, 10);
        if (errno || *end != '\0' || parsed == 0 || (uid_t)parsed != parsed) return fail("invalid login UID");
        return run_service((uid_t)parsed);
    }

    if (argc == 2 && strcmp(argv[1], "ready") == 0) return control_request('?');
    if (argc == 2 && strcmp(argv[1], "west") == 0) return control_request('W');
    if (argc == 2 && strcmp(argv[1], "east") == 0) return control_request('E');
    if (argc == 2 && strcmp(argv[1], "cross-east") == 0) return control_request('A');
    if (argc == 2 && strcmp(argv[1], "return-west") == 0) return control_request('B');
    if (argc == 2 && strcmp(argv[1], "mark-west") == 0) return control_request('L');
    if (argc == 2 && strcmp(argv[1], "mark-east") == 0) return control_request('R');
    if (argc == 2 && strcmp(argv[1], "probe-marker") == 0) return control_request('M');
    if (argc == 2 && strcmp(argv[1], "focus-remote") == 0) return control_request('F');
    if (argc == 2 && strcmp(argv[1], "focus-local") == 0) return control_request('H');
    if (argc == 2 && strcmp(argv[1], "probe-button6") == 0) return control_request('V');
    if (argc == 2 && strcmp(argv[1], "probe-button31") == 0) return control_request('Q');
    if (argc == 3 && strcmp(argv[1], "probe-button") == 0) {
        char *end;
        errno = 0;
        unsigned long button = strtoul(argv[2], &end, 10);
        if (errno || *end != '\0' || button < first_probe_button || button > last_probe_button) {
            return fail("probe-button expects a button number from 6 to 31");
        }
        return control_request((char)('a' + button - first_probe_button));
    }
    const bool status_only = argc == 2 && strcmp(argv[1], "status") == 0;
    const bool stage_west = argc == 3 && strcmp(argv[1], "stage-west") == 0;
    const bool stage_east = argc == 3 && strcmp(argv[1], "stage-east") == 0;
    const bool center = argc == 3 && strcmp(argv[1], "center") == 0;
    if (!status_only && !stage_west && !stage_east && !center) return fail("invalid command or display argument");

    int token;
    if (register_state(getuid(), &token) != NOTIFY_STATUS_OK) return fail("could not register for pointer state");

    uint64_t state;
    int status;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) {
        status = fail("could not read pointer state");
    } else if (status_only) {
        puts(state & pointer_remote ? "remote" : "local");
        status = EXIT_SUCCESS;
    } else {
        status = state & pointer_remote ? fail("the pointer is remote") : position_pointer(argv[2], stage_west ? -1 : stage_east ? 1 : 0);
    }
    notify_cancel(token);
    return status;
}
