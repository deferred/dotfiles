#include <arpa/inet.h>
#include <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <launch.h>
#include <notify.h>
#include <os/log.h>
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
    report_bytes = 8, max_frame_bytes = 2048, step = 127, interval_ms = 4,
    focus_button_number = 8,
    focus_settle_ms = 80, focus_press_ms = 10, focus_timeout_ms = 250,
    startup_ms = 2500, sweep_ms = 600, heartbeat_ms = 4000, reconnect_ms = 1000,
};

static const char control_socket[] = "/var/run/local.universal-control.handoff.sock";
static const char driver_socket[] =
    "/Library/Application Support/org.pqrs/tmp/rootonly/karabiner_virtual_hid_device_service.sock";

static os_log_t handoff_log(void) {
    static os_log_t log;
    if (!log) log = os_log_create("local.universal-control", "handoff");
    return log;
}

static os_log_t client_log(void) {
    static os_log_t log;
    if (!log) log = os_log_create("local.universal-control", "client");
    return log;
}

struct stream {
    int fd;
    uint64_t next_id;
    size_t used;
    uint8_t input[max_frame_bytes + 4];
    bool ready;
};

#ifdef UNIVERSAL_CONTROL_HANDOFF_TEST
static uint64_t test_state;
static bool (*test_pointing)(struct stream *, int8_t, int8_t, uint32_t);
#endif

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

static int fail_with_log(os_log_t log, const char *message) {
    os_log_with_type(log, OS_LOG_TYPE_ERROR, "handoff operation failed");
    fprintf(stderr, "universal-control-handoff: %s\n", message);
    return EXIT_FAILURE;
}

static int fail(const char *message) {
    return fail_with_log(handoff_log(), message);
}

static int client_fail(const char *message) {
    return fail_with_log(client_log(), message);
}

static int response_exit_code(char response) {
    switch (response) {
        case 'O': return EXIT_SUCCESS;
        case 'R': return 2;
        default: return EXIT_FAILURE;
    }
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
#ifdef UNIVERSAL_CONTROL_HANDOFF_TEST
    if (test_pointing) return test_pointing(s, dx, dy, buttons);
#endif
    if (!receive_frames(s) || !s->ready || !request(s, post_pointing, dx, dy, buttons)) {
        s->ready = false;
        return false;
    }
    return true;
}

static bool read_state(int token, uint64_t *state) {
#ifdef UNIVERSAL_CONTROL_HANDOFF_TEST
    (void)token;
    *state = test_state;
    return true;
#else
    return notify_get_state(token, state) == NOTIFY_STATUS_OK;
#endif
}

static char sweep(struct stream *s, int token, bool east, bool from_remote) {
    const uint64_t deadline = now_ms() + sweep_ms;
    uint64_t state;
    if (!read_state(token, &state)) return 'E';
    if (((state & pointer_remote) != 0) != from_remote) return 'S';
    for (;;) {
        if (now_ms() >= deadline) return from_remote ? 'R' : 'T';
        if (!point(s, east ? step : -step, 0, 0)) return 'E';
        wait_tick();
        if (!read_state(token, &state)) return 'E';
        if (((state & pointer_remote) != 0) != from_remote) return 'O';
    }
}

static char focus_keyboard(struct stream *s, int token, bool remote) {
    const uint32_t button = UINT32_C(1) << (focus_button_number - 1);
    uint64_t state;
    if (!read_state(token, &state)) return 'E';
    if (((state & pointer_remote) != 0) != remote) return 'S';
    if (((state & keyboard_remote) != 0) == remote) return 'O';

    nanosleep(&(struct timespec){.tv_nsec = focus_settle_ms * 1000000L}, NULL);
    if (!read_state(token, &state)) return 'E';
    if (((state & pointer_remote) != 0) != remote) return 'S';
    if (((state & keyboard_remote) != 0) == remote) return 'O';
    if (!point(s, 0, 0, button)) return 'E';
    nanosleep(&(struct timespec){.tv_nsec = focus_press_ms * 1000000L}, NULL);
    if (!point(s, 0, 0, 0)) return 'E';

    const uint64_t deadline = now_ms() + focus_timeout_ms;
    for (;;) {
        if (!read_state(token, &state)) return 'E';
        if (((state & pointer_remote) != 0) != remote) return 'S';
        if (((state & keyboard_remote) != 0) == remote) return 'O';
        if (now_ms() >= deadline) return 'K';
        wait_tick();
    }
}

static void reset_stream(struct stream *s) {
    if (s->fd >= 0) os_log(handoff_log(), "handoff driver disconnected");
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

static char handle_command(struct stream *s, int token, char command) {
    if (!s->ready) return 'N';
    switch (command) {
        case '?': return 'O';
        case 'W': case 'E': return sweep(s, token, command == 'E', false);
        case 'w': case 'e': return sweep(s, token, command == 'e', true);
        case 'F': case 'H': return focus_keyboard(s, token, command == 'F');
        default: return 'E';
    }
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
            char response = handle_command(s, token, command);
            send(fd, &response, 1, MSG_DONTWAIT);
            os_log(handoff_log(), "handoff command completed");
        }
    }
    close(fd);
}

static int run_service(uid_t uid) {
    os_log(handoff_log(), "handoff service started");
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
                os_log(handoff_log(), "handoff driver connected");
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
    if (fd < 0) {
        return client_fail("handoff service is not available");
    }
    char response = '\0';
    struct pollfd input = {.fd = fd, .events = POLLIN};
    bool received = send(fd, &command, 1, 0) == 1 && poll(&input, 1, 1500) > 0 &&
        recv(fd, &response, 1, MSG_DONTWAIT) == 1;
    close(fd);
    if (!received) return client_fail("no reply from the handoff service");
    switch (response) {
        case 'O':
            os_log(client_log(), "handoff client command completed");
            if (command == 'F' || command == 'H') puts("Keyboard handoff confirmed");
            else if (command != '?') printf("Handoff confirmed (%llu ms)\n", (unsigned long long)(now_ms() - start));
            return response_exit_code(response);
        case 'N': return client_fail("virtual mouse is still starting");
        case 'K':
            fprintf(stderr, "universal-control-handoff: button %u did not transfer keyboard control; click the destination manually\n",
                    (unsigned)focus_button_number);
            return response_exit_code(response);
        case 'S': return client_fail("pointer is not on the expected Mac");
        case 'R': return response_exit_code(response);
        case 'T': return client_fail("no handoff after 600 ms of DriverKit movement");
        default: return client_fail("handoff service could not complete the request");
    }
}

static int position_pointer(const char *display_id, bool west) {
    char *end;
    errno = 0;
    unsigned long id = strtoul(display_id, &end, 10);
    if (errno || *end != '\0' || id == 0 || id > UINT32_MAX || !CGDisplayIsActive((CGDirectDisplayID)id)) {
        return client_fail("the focused display is no longer active");
    }
    CGRect bounds = CGDisplayBounds((CGDirectDisplayID)id);
    CGFloat x = west ? CGRectGetMinX(bounds) + 10 : CGRectGetMaxX(bounds) - 10;
    if (CGWarpMouseCursorPosition(CGPointMake(x, CGRectGetMidY(bounds))) != kCGErrorSuccess) {
        return client_fail("could not position the pointer on the display");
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
    if (argc == 2 && strcmp(argv[1], "return-west") == 0) return control_request('w');
    if (argc == 2 && strcmp(argv[1], "return-east") == 0) return control_request('e');
    if (argc == 2 && strcmp(argv[1], "focus-remote") == 0) return control_request('F');
    if (argc == 2 && strcmp(argv[1], "focus-local") == 0) return control_request('H');
    const bool status_only = argc == 2 && strcmp(argv[1], "status") == 0;
    const bool stage_west = argc == 3 && strcmp(argv[1], "stage-west") == 0;
    const bool stage_east = argc == 3 && strcmp(argv[1], "stage-east") == 0;
    if (!status_only && !stage_west && !stage_east) return client_fail("invalid command or display argument");

    int token;
    if (register_state(getuid(), &token) != NOTIFY_STATUS_OK) {
        return client_fail("could not register for pointer state");
    }

    uint64_t state;
    int status;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) {
        status = client_fail("could not read pointer state");
    } else if (status_only) {
        puts(state & pointer_remote ? "remote" : "local");
        status = EXIT_SUCCESS;
    } else {
        status = state & pointer_remote ? client_fail("the pointer is remote") : position_pointer(argv[2], stage_west);
    }
    notify_cancel(token);
    return status;
}
