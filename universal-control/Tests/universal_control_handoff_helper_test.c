#define UNIVERSAL_CONTROL_HANDOFF_TEST
#define main universal_control_handoff_production_main
#include "../Sources/UniversalControlHandoff/main.c"
#undef main

static unsigned test_points;
static uint32_t test_buttons[2];
static bool transfer_keyboard;
static int cross_direction;

static bool fake_point(struct stream *stream, int8_t dx, int8_t dy, uint32_t buttons) {
    (void)stream;
    if (dx != 0 && dx == cross_direction && dy == 0 && buttons == 0) test_state ^= pointer_remote;
    if (test_points < 2) test_buttons[test_points] = buttons;
    ++test_points;
    if (transfer_keyboard && buttons == (UINT32_C(1) << (focus_button_number - 1))) {
        test_state ^= keyboard_remote;
    }
    return true;
}

static int check(bool condition, const char *message) {
    if (condition) return EXIT_SUCCESS;
    fprintf(stderr, "handoff helper test: %s\n", message);
    return EXIT_FAILURE;
}

static void reset_test(uint64_t state, bool transfer) {
    test_state = state;
    test_pointing = fake_point;
    test_points = 0;
    test_buttons[0] = 0;
    test_buttons[1] = 0;
    transfer_keyboard = transfer;
    cross_direction = 0;
}

int main(void) {
    struct stream stream = {.fd = -1, .ready = true};
    int failures = 0;

    failures += check(response_exit_code('O') == EXIT_SUCCESS, "maps a successful response to exit zero");
    failures += check(response_exit_code('R') == 2, "maps a remote boundary to the public boundary exit code");
    failures += check(response_exit_code('K') == EXIT_FAILURE, "maps a keyboard failure to exit failure");
    failures += check(response_exit_code('T') == EXIT_FAILURE, "maps a crossing timeout to exit failure");

    reset_test(0, false);
    cross_direction = -step;
    failures += check(sweep(&stream, 0, false, true) == 'S' && test_points == 0,
                      "rejects a return when the pointer is already local");
    failures += check(sweep(&stream, 0, false, false) == 'O' && test_points == 1,
                      "stops on the first outbound west crossing");

    reset_test(pointer_remote | keyboard_remote, false);
    cross_direction = step;
    failures += check(sweep(&stream, 0, true, false) == 'S' && test_points == 0,
                      "rejects an outbound sweep when the pointer is already remote");
    failures += check(sweep(&stream, 0, true, true) == 'O' && test_points == 1,
                      "returns east when only the pointer becomes local");

    reset_test(0, false);
    failures += check(sweep(&stream, 0, true, false) == 'T', "a local timeout is a failed crossing");
    reset_test(pointer_remote, false);
    failures += check(sweep(&stream, 0, false, true) == 'R', "a remote timeout is an outer boundary");

    reset_test(keyboard_remote, true);
    failures += check(focus_keyboard(&stream, 0, false) == 'O' && test_points == 2,
                      "corrects the keyboard on return to the owner");

    reset_test(pointer_remote | keyboard_remote, false);
    failures += check(focus_keyboard(&stream, 0, true) == 'O' && test_points == 0,
                      "skips correction when keyboard already follows the pointer");

    reset_test(pointer_remote, true);
    failures += check(focus_keyboard(&stream, 0, true) == 'O' && test_points == 2 &&
                          test_buttons[0] == (UINT32_C(1) << 7) && test_buttons[1] == 0,
                      "sends one button 8 press and release for a successful correction");

    reset_test(pointer_remote, false);
    failures += check(focus_keyboard(&stream, 0, true) == 'K' && test_points == 2,
                      "reports a failed correction after the verification timeout");

    reset_test(0, false);
    failures += check(focus_keyboard(&stream, 0, true) == 'S' && test_points == 0,
                      "does not correct when the pointer is on the wrong Mac");

    return failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
