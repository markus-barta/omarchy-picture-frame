#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The picture frame's supervisor: runs the slideshow, keeps the tablet awake.

picture-frame run execs this, so it is the service's main process:

    frame-supervise.py --backlight <dir or ""> --settings <frame.conf> -- <app argv>

Omarchy's shell keeps its own stay-awake state and reads it from a mark file
through a folder watch, which misses a mark taken away and set again within a
moment. So every change the frame makes to the mark goes through the shell's
own command (shell-awake hold and allow), which the shell applies in order.
The file is written by hand only when no shell is running at all.

  - At the start: hold ("stay awake"), then the app. Verifications 30 s and
    120 s after the start hold again if the shell lost it.
  - A quit on purpose (the app ends by itself with status 0, no stop known
    before the commit point): allow idle again.
  - A stop by systemd, a crash or a signal leaves the mark: a restart follows.
  - However the frame ends: the night ends (night_over).

Processes. The app is started, signalled and reaped only here (P1, P2/P2k,
P6, P7), through a pidfd, so that no signal can reach another process that
got its number. A helper (shell-awake) runs in a session of its own; its
whole process group is KILLed every time it is left, while its leader is
still unreaped and so still holds the group's number (H1 to H4). SIGCHLD
keeps its default; nothing else reaps. TERM and INT only set a flag. The
labels match the design note on the ticket; tests/supervise-inventory-test.py
checks that the calls are where the note puts them.
"""
import configparser
import os
import select
import signal
import subprocess
import sys
import time

APP_DIR = os.path.dirname(os.path.realpath(__file__))


def setting(name, default):
    """A number from the environment (the test hooks), else the default."""
    try:
        return float(os.environ.get(name, default))
    except ValueError:
        return float(default)


HELPER = os.environ.get("FRAME_AWAKE_HELPER") or os.path.join(APP_DIR, "shell-awake")
HOLD_DEADLINE = setting("FRAME_HOLD_DEADLINE", 30)
VERIFY_DEADLINE = setting("FRAME_VERIFY_DEADLINE", 15)
ALLOW_DEADLINE = setting("FRAME_ALLOW_DEADLINE", 15)
GRACE = setting("FRAME_TERM_GRACE", 10)
VERIFY_AT = [float(at) for at in os.environ.get("FRAME_VERIFY_AT", "30,120").split(",") if at.strip()]
TEST_FAIL = os.environ.get("FRAME_TEST_FAIL", "")
MARK = os.path.join(os.path.expanduser("~"), ".local", "state", "omarchy", "indicators", "stay-awake")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "picture-frame")

stopping = False
phase = "SETUP"


def log(text):
    print("frame-supervise: " + text, file=sys.stderr, flush=True)


def test_fail(point):
    if TEST_FAIL == point:
        raise OSError("test: injected failure at " + point)


def test_gate(name):
    """Test hook: block on reading the fifo the hook names, if set (first
    marking <fifo>.reached, so a test knows it waits there)."""
    gate = os.environ.get(name)
    if gate:
        open(gate + ".reached", "w").close()
        with open(gate) as handle:
            handle.read()


def on_signal(signum, frame):
    global stopping
    stopping = True


def create_mark():
    """Only when no shell is running: then there is no queue to overtake."""
    try:
        os.makedirs(os.path.dirname(MARK), exist_ok=True)
        if not os.path.exists(MARK):
            open(MARK, "a").close()
    except OSError as error:
        log("could not create the stay-awake mark: %s" % error)


def remove_mark():
    """Only when no shell is running (see create_mark)."""
    try:
        os.remove(MARK)
    except FileNotFoundError:
        pass
    except OSError as error:
        log("could not remove the stay-awake mark: %s" % error)


def night_over(backlight, settings_path):
    """The night ends with the frame: the album sync's night marker is emptied,
    and the backlight comes back to the brightness from before the night
    (nightBlackAt in the settings, never below the frame's floor of 55 %).
    Errors are ignored, each step on its own."""
    try:
        marker = os.path.join(STATE, "night")
        if os.path.getsize(marker) > 0:
            open(marker, "w").close()
    except OSError:
        pass
    if not backlight:
        return
    try:
        settings = configparser.ConfigParser(interpolation=None)
        settings.read(settings_path)
        try:
            at = float(settings.get("General", "nightBlackAt", fallback="-1"))
        except ValueError:
            at = -1
        if at >= 0:
            with open(os.path.join(backlight, "max_brightness")) as handle:
                top = int(handle.read())
            with open(os.path.join(backlight, "brightness"), "w") as handle:
                handle.write(str(max(1, round(top * max(min(at, 1), 0.55)))))
    except Exception:
        pass


def run_helper(mode, deadline):
    """shell-awake <mode> in a session of its own, for at most deadline
    seconds. 0 done, 3 no shell running, 1 anything else. Its group is
    KILLed every time, while its leader is unreaped (H3), and only then is
    the leader reaped (H4). Never raises."""
    ended = False
    try:
        helper = subprocess.Popen([HELPER, mode], start_new_session=True,  # H1
                                  stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    except Exception as error:
        log("%s: the helper could not be started: %s" % (mode, error))
        return 1
    try:
        test_fail("helper-pidfd")
        helper_fd = os.pidfd_open(helper.pid)  # H1f
        try:
            test_fail("helper-after-H1f")
            end = time.monotonic() + deadline
            while not ended:
                remaining = end - time.monotonic()
                if remaining <= 0:
                    log("%s: no answer within %g s" % (mode, deadline))
                    break
                ready, _, _ = select.select([helper_fd], [], [], remaining)  # H2
                ended = bool(ready)
        finally:
            os.close(helper_fd)
    except Exception as error:
        log("%s: %s" % (mode, error))
        ended = False
    finally:
        try:
            os.killpg(helper.pid, signal.SIGKILL)  # H3
        except OSError:
            pass
        code = helper.wait()  # H4
    if ended and code in (0, 3):
        return code
    if ended:
        log("%s: the helper ended with %s" % (mode, code))
    return 1


def stop_app(app, app_fd):
    """TERM through the pidfd; KILL after the grace if it has not ended; reap."""
    signal.pidfd_send_signal(app_fd, signal.SIGTERM)  # P6
    end = time.monotonic() + GRACE
    ended = False
    while not ended:
        remaining = end - time.monotonic()
        if remaining <= 0:
            break
        ready, _, _ = select.select([app_fd], [], [], remaining)  # P6 (the grace)
        ended = bool(ready)
    if not ended:
        log("the slideshow did not end within %g s of TERM: KILL" % GRACE)
        signal.pidfd_send_signal(app_fd, signal.SIGKILL)  # P6
    return app.wait()  # P7


def exit_code(status):
    return 128 - status if status < 0 else status


def main(argv):
    global phase
    try:
        split = argv.index("--")
    except ValueError:
        log("usage: frame-supervise.py --backlight <dir> --settings <frame.conf> -- <app argv>")
        return 2
    options, app_argv = argv[:split], argv[split + 1:]
    backlight = options[options.index("--backlight") + 1] if "--backlight" in options else ""
    settings_path = options[options.index("--settings") + 1] if "--settings" in options else ""
    if not app_argv:
        log("no app to run")
        return 2
    app = app_fd = None
    started = time.monotonic()

    def end_night():
        night_over(backlight, settings_path)

    try:
        # a. SETUP
        wake_r, wake_w = os.pipe()  # P4
        os.set_blocking(wake_r, False)  # P4
        os.set_blocking(wake_w, False)  # P4
        signal.set_wakeup_fd(wake_w)  # P4
        signal.signal(signal.SIGTERM, on_signal)  # P4
        signal.signal(signal.SIGINT, on_signal)  # P4

        # b. HOLD
        phase = "HOLD"
        test_fail("hold")
        if run_helper("hold", HOLD_DEADLINE) == 3:
            create_mark()
        checks = [started + at for at in VERIFY_AT]
        if stopping:
            end_night()
            return 0

        # c. the app
        try:
            app = subprocess.Popen(app_argv)  # P1
        except OSError as error:
            log("the slideshow could not be started: %s" % error)
            end_night()
            return 127
        # d. its pidfd
        try:
            if os.environ.get("FRAME_TEST_P2_AFTER_EXIT") == "1":
                if not wait_for_zombie(app.pid):
                    return 2
            test_fail("p2")
            app_fd = os.pidfd_open(app.pid)  # P2
        except OSError as error:
            log("the slideshow cannot be watched: %s" % error)
            app.kill()  # P2k (unreaped, so the number is still its)
            app.wait()  # P2k
            end_night()
            return 1

        # e. RUN
        phase = "RUN"
        repair = False
        while True:
            ready_file = os.environ.get("FRAME_TEST_READY")
            if ready_file:
                open(ready_file, "a").close()
            if repair:
                timeout = 0
            elif checks:
                timeout = max(0.0, checks[0] - time.monotonic())
            else:
                timeout = None
            ready, _, _ = select.select([app_fd, wake_r], [], [], timeout)  # P3
            if wake_r in ready:
                try:
                    while os.read(wake_r, 512):
                        pass
                except (BlockingIOError, InterruptedError):
                    pass
            if stopping:
                break
            if app_fd in ready:
                break
            test_fail("run")
            if repair:
                repair = False
                if run_helper("hold", HOLD_DEADLINE) == 3:
                    create_mark()
                continue
            if checks and time.monotonic() >= checks[0]:
                checks.pop(0)
                verdict = run_helper("verify", VERIFY_DEADLINE)
                if verdict == 1:
                    repair = True
                elif verdict == 3:
                    create_mark()

        if stopping:
            # g. a stop: TERM the app, reap it, end the night; the mark stays
            stop_app(app, app_fd)
            phase = "ENDED"
            end_night()
            return 0

        # f. the app ended by itself
        status = exit_code(app.wait())  # P7
        phase = "ENDED"
        test_gate("FRAME_TEST_GATE_F")
        test_fail("ended")
        if stopping:
            end_night()
            return 0
        return leave(status, end_night)
    except BaseException as error:
        log("unexpected in phase %s: %r" % (phase, error))
        if phase == "RUN" and app is not None and app_fd is not None:
            try:
                stop_app(app, app_fd)
                phase = "ENDED"
            except BaseException as again:
                log("stopping the slideshow failed too: %r" % again)
        if phase != "COMMITTED":
            try:
                end_night()
            except BaseException:
                pass
        return 1


def leave(status, end_night):
    """The app ended by itself and no stop was known: end the night, and on a
    quit on purpose allow idle again."""
    global phase
    end_night()
    if status == 0:
        test_gate("FRAME_TEST_GATE")
        if stopping:  # the commit point: a stop known now keeps the mark
            return 0
        phase = "COMMITTED"
        verdict = run_helper("allow", ALLOW_DEADLINE)
        if verdict == 3:
            remove_mark()
        elif verdict == 1:
            log("allow failed; the stay-awake mark stays")
    return status


def wait_for_zombie(pid):
    """Test hook: wait until the app has ended but is not reaped (state Z)."""
    end = time.monotonic() + 5
    while time.monotonic() < end:
        try:
            with open("/proc/%d/stat" % pid) as handle:
                state = handle.read().rsplit(")", 1)[1].split()[0]
            if state == "Z":
                return True
        except OSError:
            pass
        time.sleep(0.02)
    log("test: the app did not reach state Z within 5 s")
    return False


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
