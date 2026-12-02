#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Fetch settings and commands for the picture frame from a server, and tell
the server how the frame stands.

The frame takes no connections, so this client asks. It runs beside the
slideshow as a service of its own, and the slideshow never talks to a network:
what the server says is handed to it through one file, and how it stands is
read from another (see "handed in from outside" in Main.qml).

  ~/.local/state/picture-frame/remote/inbox.json    written here
  ~/.local/state/picture-frame/remote/state.json    written by the slideshow
  ~/.local/state/picture-frame/remote/client.json   what this client remembers

Where the server is stands in ~/.config/picture-frame/remote.json, a file
for its owner only, written at install:

  { "url": "http://server:port/api/v2/clients/<name>" }

No one copies a token. At its first start this client makes one up, with a
code of six digits that the slideshow shows at the foot of its settings, and
asks the server to be let in. Whoever runs the server compares the code there
and accepts; from then on the token stands in the same file. A server that
later says it does not know the token is asked again now and then, no more; to
pair anew, the server is named again at install.

Without that file this client ends at once and the frame runs as it always
did. With it and the server away nothing changes either: no settings are
handed in, and commands that could not be fetched are not made up for later.

How it is built. One loop, run(), owns the files: twice a second it reads how
the slideshow stands and writes the inbox when there is something new, and it
never waits for the network. Two threads talk to the server and only pass on
what they hear: talk() asks for the settings and reports, listen() holds the
question for commands. If any of the three ends by an error the whole process
ends, and systemd starts it again.

Which side wins. Every setting has the value that was set last, at the frame
or at the server. `agreed` is what the frame and the server last both knew the
frame's settings to be. A setting that differs from it at the frame was
changed there: it goes up to the server, before the server's value for the
same setting is taken. A setting that differs from it at the server was
changed there: it is handed to the slideshow as a change from the agreed value
to the new one, and the slideshow takes it only if it still has the agreed
value. At the first contact, and with a server whose count of changes went
back (one set up anew), the frame's own settings go up first.

Nothing from the server is used unchecked: names and values of settings, and
the ids and names of commands, must be short and plain. A command is handed in
with the time it stays good for.

The talk with the server (class Wire) follows a draft of its contract and will
change with it. Nothing else in this file depends on it.
"""
import collections
import http.client
import json
import math
import os
import re
import secrets
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

COMMAND_LIFE = 20.0     # seconds a command stays good for after it was fetched
MOST_COMMANDS = 16      # commands in the inbox at once; the slideshow looks at no more
PHOTO_GAP = 5.0         # seconds between two reports that tell nothing but a new photo
SYNC_EVERY = 60.0       # seconds between two questions for the settings, if the server names no time
WAIT = 30               # seconds the server may hold the question for commands
LONGEST_PAUSE = 300.0   # seconds between two tries while the server does not answer
LARGEST = 1 << 20       # bytes of an answer, or of the slideshow's state, that are read
NAME = re.compile(r"^[a-z][a-z0-9_]{0,39}$")
PLAIN = re.compile(r"^[\x21-\x7e]{1,80}$")          # an id: printable, no blanks
TOKEN = re.compile(r"^[\x21-\x7e]{1,512}$")         # nothing that could break a header


def home_of(variable, fallback):
    return os.environ.get(variable) or os.path.expanduser(fallback)


CONFIG = os.path.join(home_of("XDG_CONFIG_HOME", "~/.config"), "picture-frame", "remote.json")
FOLDER = os.path.join(home_of("XDG_STATE_HOME", "~/.local/state"), "picture-frame", "remote")


class Trouble(Exception):
    """Something wrong with an answer; its text is ours and safe to log."""


class Refusal(Trouble):
    """The server answered with an error: its status, and its own short word for it."""

    def __init__(self, status, word):
        Trouble.__init__(self, "the server answers %d%s" % (status, " (%s)" % word if word else ""))
        self.status = status
        self.word = word


# What can go wrong on the way to the server and back.
NETWORK = (OSError, http.client.HTTPException, Trouble, ValueError)


def say(text):
    print(text, flush=True)


def reason(error):
    """What went wrong, by kind and number. Never an error's own text: a
    library may put a header, and with it the token, into that."""
    if isinstance(error, Trouble):
        return str(error)
    if isinstance(error, urllib.error.URLError):
        error = error.reason
    if isinstance(error, OSError) and error.errno:
        return "no answer (%s)" % os.strerror(error.errno)
    return "no answer (%s)" % type(error).__name__


def read_json(path):
    """The object a file holds, or None: not there, half written, or something else."""
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.loads(handle.read(LARGEST))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def write_json(path, data):
    """Strict JSON, written beside and moved in whole, so a reader never sees half a file."""
    text = json.dumps(data, ensure_ascii=True, allow_nan=False, separators=(",", ":"))
    with open(path + ".new", "w", encoding="ascii") as handle:
        handle.write(text)
    os.replace(path + ".new", path)


def whole(value):
    """A count that is a whole number and no truth value, or None."""
    return value if isinstance(value, int) and not isinstance(value, bool) and abs(value) < 2 ** 53 else None


def plain_value(value):
    """A value a setting may have: a truth value, a number that is finite, a short plain text."""
    if isinstance(value, bool):
        return True
    if isinstance(value, int):
        return abs(value) < 2 ** 53
    if isinstance(value, float):
        return math.isfinite(value)
    if isinstance(value, str):
        return len(value) <= 80 and value.isprintable() and value.isascii()
    return False


def plain_settings(settings):
    """The settings in what a server or the slideshow sent that are plain; None if there are none to read."""
    if not isinstance(settings, dict):
        return None
    return {name: value for name, value in list(settings.items())[:32]
            if isinstance(name, str) and NAME.match(name) and plain_value(value)}


def plain_commands(commands):
    if not isinstance(commands, list):
        return []
    return [{"id": command["id"], "name": command["name"]} for command in commands[:2 * MOST_COMMANDS]
            if isinstance(command, dict) and isinstance(command.get("id"), str) and PLAIN.match(command["id"])
            and isinstance(command.get("name"), str) and NAME.match(command["name"])]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """The token goes to the server that is named, and nowhere an answer points to."""

    def redirect_request(self, *args, **kwargs):
        return None


class Wire:
    """The talk with the server, after the draft of its contract:

      POST <url>/pair               <- { type, code, release }, with the token
                                       the frame made up; 202 while it waits,
                                       200 once it was accepted
      GET  <url>/sync               -> { api, settings, settings_rev, next_sync_in }
      GET  <url>/commands?wait=30   -> { commands: [{ id, name }] }, held until
                                       there is one or the time is up
      POST <url>/state              <- how the frame stands, and what was
                                       changed at it; answers like sync

    with the token as "Authorization: Bearer". The settings go by the names
    and values the slideshow uses. An error comes as a status with
    { "error": "<a sentence>", "code": "<a word>" }; only the word is used.
    """

    def __init__(self, url, token):
        self.url = url.rstrip("/")
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect)

    def ask(self, method, path, body=None, patience=20.0):
        return self.call(method, path, body, patience)[1]

    def call(self, method, path, body=None, patience=20.0):
        """One question; its status and its answer. The server's first word,
        and every further piece, must come within `patience`; the whole answer
        within twice that, however it trickles."""
        data = None if body is None else json.dumps(body, ensure_ascii=True, allow_nan=False).encode("ascii")
        request = urllib.request.Request(self.url + path, data=data, method=method)
        request.add_header("Authorization", "Bearer " + self.token)
        request.add_header("Accept", "application/json")
        if data is not None:
            request.add_header("Content-Type", "application/json")
        end = time.monotonic() + 2 * patience
        pieces, size = [], 0
        try:
            with self.opener.open(request, timeout=patience) as reply:
                status = reply.status
                while True:
                    piece = reply.read1(65536)
                    if not piece:
                        break
                    size += len(piece)
                    if size > LARGEST:
                        raise Trouble("the answer is too large")
                    if time.monotonic() > end:
                        raise Trouble("the answer takes too long")
                    pieces.append(piece)
        except urllib.error.HTTPError as error:
            # Its word for the error is taken only if it is a plain one.
            word = ""
            try:
                told = json.loads(error.read(4096).decode("utf-8"))
                if isinstance(told, dict) and isinstance(told.get("code"), str) and NAME.match(told["code"]):
                    word = told["code"]
            except (OSError, ValueError, http.client.HTTPException):
                pass
            raise Refusal(error.code, word) from None
        raw = b"".join(pieces)
        if not raw.strip():
            return status, {}
        try:
            answer = json.loads(raw.decode("utf-8"))
        except ValueError:
            raise Trouble("the answer is not JSON") from None
        if not isinstance(answer, dict):
            raise Trouble("the answer is not an object")
        return status, answer

    def pair(self, code, release):
        """Ask to be let in; True once the server has accepted this frame."""
        status, answer = self.call("POST", "/pair", {"type": "ipad", "code": code, "release": release})
        return status == 200 and answer.get("status") == "paired"

    def sync(self):
        return self.ask("GET", "/sync")

    def commands(self):
        return self.ask("GET", "/commands?wait=%d" % WAIT, patience=WAIT + 15)

    def report(self, body):
        """How the frame stands, in the server's words for the place in the show and the battery."""
        told = {name: value for name, value in body.items() if name != "kept"}
        position, battery = body.get("position"), body.get("battery")
        if isinstance(position, dict):
            told["position"] = {"index": position.get("index"), "total": position.get("of")}
        if isinstance(battery, dict):
            told["battery"] = {"pct": battery.get("percent"), "charging": battery.get("state") == "charging"}
        return self.ask("POST", "/state", told)


class Client:
    def __init__(self, wire, folder, code="", accepted=None):
        self.wire = wire
        self.folder = folder
        self.code = code            # the code to show while the server has not accepted this frame; "" once it has
        self.accepted = accepted    # called once, when it has
        self.shown = None           # the code the inbox last carried
        kept = read_json(self.path("client.json")) or {}
        lying = read_json(self.path("inbox.json")) or {}
        # Counts go on from where they were, also if only one of the two files is left.
        self.seq = max(whole(kept.get("seq")) or 0, whole(lying.get("seq")) or 0)
        self.rev = max(whole(kept.get("rev")) or 0, whole(lying.get("rev")) or 0)
        self.agreed = plain_settings(kept.get("agreed"))
        self.count = whole(kept.get("count"))   # the server's count of changes that `agreed` belongs to
        # Owned by run():
        self.app = None             # how the slideshow stands, as last read
        self.stamp = None
        self.server = None          # the server's settings as last heard
        self.changes = {}           # what the inbox hands in under the revision self.rev
        self.refused = {}           # values the slideshow did not take: not handed in a second time
        self.pending = []           # commands in the inbox: id, name, until
        self.finished = collections.deque(maxlen=256)   # ids that left the inbox: done, or too old
        self.dirty = False          # the inbox is to be written
        self.told = None            # what the server was last told
        self.told_at = 0.0
        # Shared with talk() and listen(), under the lock:
        self.lock = threading.Lock()
        self.wake = threading.Event()
        self.fetched = []           # commands the long poll brought
        self.heard = []             # the server's answers: (answer, the changes that went up with the report, what was told)
        self.outgoing = None        # the report to send next: (body, changes, what it tells)
        self.sending = False
        self.met = self.agreed is not None      # the frame's settings went up once: the server's may be asked for
        self.paired = threading.Event()         # set while the server lets this frame in
        if not code:
            self.paired.set()
        self.grumbled = {}

    def path(self, name):
        return os.path.join(self.folder, name)

    def grumble(self, what, error):
        """Say what is wrong, once per kind of trouble and then every ten minutes."""
        text = reason(error)
        now = time.monotonic()
        with self.lock:
            last = self.grumbled.get(what)
            if last is not None and last[0] == text and now - last[1] < 600:
                return
            self.grumbled[what] = (text, now)
        say("%s: %s" % (what, text))

    def fine(self, what):
        with self.lock:
            was = self.grumbled.pop(what, None)
        if was is not None:
            say("%s: fine again" % what)

    # ---- the files, owned by run() ----

    def look(self):
        """Read how the slideshow stands, if it wrote since the last look."""
        try:
            status = os.stat(self.path("state.json"))
        except OSError:
            return
        stamp = (status.st_mtime_ns, status.st_size)
        if stamp == self.stamp:
            return
        state = read_json(self.path("state.json"))
        settings = plain_settings(state.get("settings")) if state and state.get("form") == 2 else None
        if settings is None:
            return      # half written, or not the slideshow's: the next look takes it
        self.stamp = stamp
        self.app = dict(state, settings=settings)
        applied = whole(state.get("applied_rev")) or 0
        if applied > self.rev:
            # The slideshow took settings this client no longer knows of: it
            # goes on from that count and meets the server as for the first time.
            self.rev = applied
            self.forget_server()
        if applied == self.rev and self.changes:
            # What the slideshow would not take is not handed in a second time.
            ignored = state.get("ignored")
            for name in ignored if isinstance(ignored, list) else []:
                if isinstance(name, str) and name in self.changes:
                    self.refused[name] = self.changes[name]["to"]

    def forget_server(self):
        with self.lock:
            self.met = False
        self.agreed = None
        self.count = None
        self.server = None
        self.remember()

    def caught_up(self):
        """The slideshow has taken everything that was handed in."""
        return self.app is not None and (whole(self.app.get("applied_rev")) or 0) >= self.rev and not self.dirty

    def changed_here(self):
        """The settings that were changed at the frame, or None while that cannot be told."""
        if not self.caught_up():
            return None
        mine = self.app["settings"]
        if self.agreed is None:
            return dict(mine)
        return {name: value for name, value in mine.items() if name not in self.agreed or self.agreed[name] != value}

    def settle(self, answer, sent, told):
        """An answer of the server, to a question for the settings or to a report."""
        if told is not None:
            self.told, self.told_at = told, time.monotonic()
        if sent:
            # The server knows these values of the frame now.
            self.agreed = dict(self.agreed or {}, **sent)
            with self.lock:
                self.met = True
            self.remember()
        form = whole(answer.get("api"))
        if form is not None and form > 1:
            # A newer form of the talk than this client knows: it goes on with what it has.
            self.grumble("server", Trouble("the server speaks a newer form (api %d); its settings are not taken" % form))
            return
        settings = plain_settings(answer.get("settings"))
        if settings is None:
            return
        count = whole(answer.get("settings_rev"))
        if count is not None and self.count is not None and count < self.count:
            say("the server counts from the start again: the frame's settings go up first")
            self.forget_server()
            return
        if count != self.count:
            self.count = count
            self.remember()
        self.server = settings

    def hand_in_settings(self):
        """What the server changed, and the frame did not, goes to the slideshow as changes."""
        if self.agreed is None or self.server is None:
            return
        here = self.changed_here()
        if here is None:
            return
        todo = {name: value for name, value in self.server.items()
                if (name not in self.agreed or self.agreed[name] != value) and name not in here
                and not (name in self.refused and self.refused[name] == value)}
        if not todo:
            return
        self.rev += 1
        self.changes = {name: ({"to": value, "from": self.agreed[name]} if name in self.agreed else {"to": value})
                        for name, value in todo.items()}
        # Taken to hold from now on. Where the slideshow keeps its own value
        # instead, that shows as a change made at the frame and goes up.
        self.agreed.update(todo)
        self.dirty = True
        say("handing in from the server: %s (revision %d)" % (", ".join(sorted(todo)), self.rev))

    def queue(self, fetched):
        """Commands the long poll brought: into the inbox, each good for a short time."""
        done = self.app.get("done") if self.app else None
        done = done if isinstance(done, list) else []
        known = {command["id"] for command in self.pending}
        until = int((time.time() + COMMAND_LIFE) * 1000)
        for command in fetched:
            # A server hands a command out until it hears it was done. One that
            # was in the inbox before does not get in again.
            if command["id"] in known or command["id"] in done or command["id"] in self.finished:
                continue
            if len(self.pending) >= MOST_COMMANDS:
                break       # no room now: the server hands the rest out again
            self.pending.append({"id": command["id"], "name": command["name"], "until": until})
            known.add(command["id"])
            self.dirty = True

    def expire(self):
        """Out of the inbox: commands the slideshow has done, and those whose time is up."""
        done = self.app.get("done") if self.app else None
        done = done if isinstance(done, list) else []
        now = time.time() * 1000
        left = [command for command in self.pending if command["id"] not in done and now <= command["until"]]
        if len(left) != len(self.pending):
            staying = {command["id"] for command in left}
            self.finished.extend(command["id"] for command in self.pending if command["id"] not in staying)
            self.pending = left
            self.dirty = True

    def publish(self):
        """Write the inbox, if it is to be written. The counts move only with the file."""
        with self.lock:
            code = self.code
        if code != self.shown:
            self.dirty = True
        if not self.dirty:
            return
        try:
            write_json(self.path("inbox.json"), {
                "form": 2,
                "seq": self.seq + 1,
                "rev": self.rev,
                "settings": self.changes,
                "commands": self.pending,
                "pair": code,
            })
        except OSError as error:
            self.grumble("files", error)    # tried again with the next look
            return
        self.seq += 1
        self.dirty = False
        self.shown = code
        self.fine("files")
        self.remember()

    def remember(self):
        try:
            write_json(self.path("client.json"), {
                "seq": self.seq, "rev": self.rev, "count": self.count, "agreed": self.agreed,
            })
        except OSError as error:
            self.grumble("files", error)

    def prepare_report(self):
        """Give talk() something to tell the server, when there is something."""
        with self.lock:
            if self.sending or self.outgoing is not None:
                return
        changed = self.changed_here()
        if changed is None:
            return
        app = self.app
        view = {
            "release": app.get("release"),
            "playing": app.get("playing"),
            "photo": app.get("photo"),
            "position": app.get("position"),
            "battery": app.get("battery"),
            "settings": app["settings"],
            "capabilities": {"commands": app.get("commands"), "settings": app.get("choices")},
            "done": app.get("done"),
            "ignored": app.get("ignored"),
            "kept": app.get("kept"),
        }
        if not changed and self.told is not None:
            if view == self.told:
                return
            apart = [name for name in view if view[name] != self.told.get(name)]
            if all(name in ("photo", "position") for name in apart) and time.monotonic() - self.told_at < PHOTO_GAP:
                return
        body = dict(view, changed=changed, base_rev=self.count, initial=self.agreed is None)
        with self.lock:
            self.outgoing = (body, changed, view)
        self.wake.set()

    def run(self):
        """Twice a second: look at the slideshow, take in what the threads heard, write what is new."""
        while True:
            time.sleep(0.5)
            self.look()
            with self.lock:
                heard, self.heard = self.heard, []
                fetched, self.fetched = self.fetched, []
            for answer, sent, told in heard:
                self.settle(answer, sent, told)
            self.expire()
            self.queue(fetched)
            self.hand_in_settings()
            self.publish()
            self.prepare_report()

    # ---- the server: two threads that only pass on what they hear ----

    def release(self):
        """The release that is installed, for the server's page; "" if it cannot be read."""
        here = read_json(os.path.join(os.path.dirname(os.path.abspath(__file__)), "version", "release.json")) or {}
        version = here.get("version")
        return version if isinstance(version, str) and PLAIN.match(version) else ""

    def ask_in(self):
        """Until the server accepts this frame: ask, every quarter of a minute."""
        pause = 0.0
        while True:
            try:
                if self.wire.pair(self.code, self.release()):
                    break
                pause = 15.0
                self.fine("server")
            except NETWORK as error:
                self.grumble("server", error)
                pause = min(max(15.0, pause * 2), LONGEST_PAUSE)
            time.sleep(pause)
        if self.accepted:
            self.accepted()
        with self.lock:
            self.code = ""
        self.paired.set()
        say("the server has accepted this frame")

    def talk(self):
        """Send the reports run() prepares, and ask for the settings when it is time."""
        if not self.paired.is_set():
            self.ask_in()
        pause, again, next_sync = 0.0, 0.0, 0.0
        while True:
            self.wake.wait(0.5)
            self.wake.clear()
            now = time.monotonic()
            if now < again:
                continue
            with self.lock:
                job, self.outgoing = self.outgoing, None
                self.sending = job is not None
                met = self.met
            try:
                if job is not None:
                    answer = self.wire.report(job[0])
                    with self.lock:
                        self.heard.append((answer, job[1], job[2]))
                elif met and now >= next_sync:
                    # The frame's own settings went up before the server's are asked for.
                    answer = self.wire.sync()
                    with self.lock:
                        self.heard.append((answer, None, None))
                    after = answer.get("next_sync_in")
                    seconds = after if isinstance(after, (int, float)) and not isinstance(after, bool) \
                        and math.isfinite(after) else SYNC_EVERY
                    next_sync = time.monotonic() + max(5.0, min(float(seconds), 86400.0))
                else:
                    continue
                pause = 0.0
                self.fine("server")
            except NETWORK as error:
                self.grumble("server", error)
                pause = min(max(5.0, pause * 2), LONGEST_PAUSE)
                if isinstance(error, Refusal) and error.status == 401:
                    # The server does not know this frame (any more): asked again
                    # now and then, no more. To pair anew, name the server again at install.
                    pause = LONGEST_PAUSE
                again = time.monotonic() + pause
            finally:
                with self.lock:
                    self.sending = False

    def listen(self):
        """Ask for commands, again and again; the server holds each question until there is one."""
        self.paired.wait()
        pause = 0.0
        while True:
            if pause:
                time.sleep(pause)
            asked = time.monotonic()
            try:
                answer = self.wire.commands()
            except NETWORK as error:
                self.grumble("commands", error)
                pause = min(max(5.0, pause * 2), LONGEST_PAUSE)
                if isinstance(error, Refusal) and error.status == 401:
                    pause = LONGEST_PAUSE
                continue
            self.fine("commands")
            # A server that answers at once is not asked in a tight loop.
            pause = 1.0 if time.monotonic() - asked < 1.0 else 0.0
            fresh = plain_commands(answer.get("commands"))
            if fresh:
                with self.lock:
                    self.fetched = (self.fetched + fresh)[-2 * MOST_COMMANDS:]


def guarded(work):
    """A thread that ends by an error takes the process with it; systemd starts it again."""
    def run():
        try:
            work()
        except BaseException as error:      # nothing may end a thread quietly
            say("ended by an error of the kind %s" % type(error).__name__)
            os._exit(1)
    return run


def keep(url, token, code):
    """The settings file: the server, this frame's token, and the code while it
    waits to be accepted. For its owner only, from the moment it is there."""
    data = {"url": url, "token": token}
    if code:
        data["code"] = code
    text = json.dumps(data, ensure_ascii=True, indent=1) + "\n"
    handle = os.open(CONFIG + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.fchmod(handle, 0o600)
        os.write(handle, text.encode("ascii"))
    finally:
        os.close(handle)
    os.replace(CONFIG + ".new", CONFIG)


def main():
    config = read_json(CONFIG)
    if config is None:
        say("not set up (%s is not there or holds no settings): nothing to do" % CONFIG)
        return 0
    url, token = config.get("url"), config.get("token")
    parts = urllib.parse.urlsplit(url) if isinstance(url, str) and url.isprintable() and " " not in url else None
    if not parts or parts.scheme not in ("http", "https") or not parts.netloc or parts.username or parts.password:
        say("%s names no server (http or https, without a password in it): nothing to do" % CONFIG)
        return 0
    code = config.get("code")
    code = code if isinstance(code, str) and re.match(r"^[0-9]{6}$", code) else ""
    if not isinstance(token, str) or not TOKEN.match(token):
        # The first start with this server: a token of this frame's own, and
        # the code to compare at the server while it has not accepted the frame.
        token = secrets.token_urlsafe(32)
        code = "%06d" % secrets.randbelow(1000000)
    try:
        keep(url, token, code)
    except OSError as error:
        say("cannot write %s (%s): nothing to do" % (CONFIG, reason(error)))
        return 0
    os.makedirs(FOLDER, exist_ok=True)
    client = Client(Wire(url, token), FOLDER, code, lambda: keep(url, token, ""))
    if code:
        say("asking %s://%s to let this frame in; the code stands at the foot of the frame's settings"
            % (parts.scheme, parts.netloc))
    else:
        say("asking %s://%s for settings and commands" % (parts.scheme, parts.netloc))
    threading.Thread(target=guarded(client.talk), daemon=True).start()
    threading.Thread(target=guarded(client.listen), daemon=True).start()
    guarded(client.run)()
    return 1


if __name__ == "__main__":
    sys.exit(main())
