#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Fetch commands for the picture frame from a server, and tell the server how
the frame stands.

The frame takes no connections, so this client asks. It runs beside the
slideshow as a service of its own, and the slideshow never talks to a network:
what the server says is handed to it through one file, and how it stands is
read from another (see "handed in from outside" in Main.qml).

  ~/.local/state/picture-frame/remote/inbox.json    written here
  ~/.local/state/picture-frame/remote/state.json    written by the slideshow
  ~/.local/state/picture-frame/remote/client.json   what this client remembers

The frame stays the owner of its settings. The server keeps none for it: it
shows what the frame reports, and a change made at the server comes as a
command, "set", like "next" or "pause". A command is good for twenty seconds;
one the slideshow could not take in that time is dropped, also a "set".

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
did. With it and the server away nothing changes either.

How it is built. One loop, run(), owns everything this client knows and both
of its files: twice a second it reads how the slideshow stands, takes in what
the two other threads heard, and writes the inbox when there is something new.
It never waits for the network. talk() sends the reports run() prepares, one
at a time; listen() holds the question for commands. Both only pass on what
they hear. A command is not carried over a restart of this client: what lies
in the inbox then is written down as finished, and so are the commands the
slideshow has done and those whose time ran out, before they leave the inbox.
What is written down as finished does not get in again for as long as the
server may hand it out once more.

A photo left out at the frame, on this frame or on all of them, or shown
again, is a request the slideshow keeps in a queue of its own until the server
has it: it lists them in its state as "hide_queue" (oldest first, at most 64),
talk() sends them one at a time in that order, and the inbox says which the
server has taken ("hide_done"), whereupon the slideshow drops those. What is
taken is written down here too and not sent again, also after a restart. The
other way, each answer to a report and to the question for commands carries
the server's lists of the photos left out ("hidden", with a revision); a newer
revision goes into the inbox and stays there until a newer one comes. So a
photo shown again at the server comes back on the frame. A request taken is
told as such only together with lists the server made after it had taken
it: lists in the answer to a question that was asked only after its answer
was in (an answer that arrives later can still have been made before). So
the slideshow never drops a request while it holds lists from before it. A
report goes up soon after a request is taken, to bring such lists at once;
without any, the request is told as taken after a minute.

Nothing from the server is used unchecked: the ids and names of commands and
what a "set" carries must be short and plain, and so must a photo's id in the
server's lists of those left out. Every exchange has a deadline
for the whole of it; one that was given up sends nothing any more, and no new
one of its kind is begun before it is over; and no answer can end a thread.

The talk with the server (class Wire) follows the server's contract. Nothing
else in this file depends on it.
"""
import hashlib
import http.client
import json
import math
import os
import re
import secrets
import socket
import ssl
import sys
import threading
import time
import urllib.parse

COMMAND_LIFE = 20.0     # seconds a command stays good for after it was fetched
MOST_COMMANDS = 16      # commands in the inbox at once; the slideshow looks at no more
# A report that tells nothing but a new photo waits until this long after the
# one before: short, so that the photo a command brings is told soon after
# the command itself was, and still no more than one report a second while
# someone leafs through the photos at the frame.
PHOTO_GAP = 1.0
SAY_AGAIN = 300.0       # seconds after which the server is told how the frame stands, changed or not
WAIT = 30               # seconds the server may hold the question for commands
ASK_PATIENCE = WAIT + 15    # seconds each step of that question may take; the whole of it twice that
SERVER_KEEPS = 30.0     # seconds the server hands a command out again for, by its contract
# A finished command is remembered for as long as it could still come: the
# server's own time, the longest an answer that carries it can be on its way,
# and a minute on top.
REMEMBER = SERVER_KEEPS + 2 * ASK_PATIENCE + 60
MOST_REMEMBERED = 1024  # finished commands remembered at once; while full, no new one is taken in
SLEPT = 1.0             # seconds of sleep inside one question for commands that throw its answer away
LONGEST_PAUSE = 300.0   # seconds between two tries while the server does not answer
LARGEST = 1 << 20       # bytes of an answer, or of the slideshow's state, that are read
HIDE_PATIENCE = 10.0    # seconds each step of a hide request may take: a report waits behind it at most twice that
MOST_HIDES = 64         # hide requests read from the slideshow's state at once; it lists no more
HIDES_REMEMBERED = 256  # hide requests the server has taken, remembered so as not to send them again
MOST_HIDDEN = 4096      # photos in each of the server's lists of those left out; a longer list is not taken
HIDE_SETTLE = 60.0      # seconds a request taken waits for lists from after it, before it is told as taken all the same
SCOPES = ("device", "all")  # where a photo is left out: on this frame, or on all of them
# Whole-text patterns, used with fullmatch().
NAME = re.compile(r"[a-z][a-z0-9_]{0,39}")
PLAIN = re.compile(r"[\x21-\x7e]{1,80}")            # an id: printable, no blanks
TOKEN = re.compile(r"[\x21-\x7e]{1,512}")           # nothing that could break a header
CODE = re.compile(r"[0-9]{6}")
GUID = re.compile(r"[0-9A-Za-z-]{16,64}")           # a photo's id in the album, its file name without the ending (as frame-sync.py)


def clock():
    """Seconds since the tablet started, the time it was asleep included: a
    command's twenty seconds pass while the tablet sleeps too. The same clock
    as the first number in /proc/uptime, which the slideshow reads. (Where
    there is no such clock, as on a Mac running the tests, one that does not
    jump.)"""
    return time.clock_gettime(BOOTTIME) if BOOTTIME is not None else time.monotonic()


BOOTTIME = getattr(time, "CLOCK_BOOTTIME", None)


def awake():
    """Seconds by the clock that stops while the tablet sleeps. Set against
    clock(), it shows whether the tablet slept in between."""
    return time.monotonic()


def boot_id():
    """Which start of the tablet this is; empty where it cannot be read."""
    try:
        with open("/proc/sys/kernel/random/boot_id", encoding="ascii") as handle:
            return handle.read(64).strip()
    except OSError:
        return ""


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


def say(text):
    print(text, flush=True)


def reason(error):
    """What went wrong, by kind and number. Never an error's own text: a
    library may put a header, and with it the token, into that."""
    if isinstance(error, Trouble):
        return str(error)
    if isinstance(error, OSError) and error.errno and not isinstance(error, ssl.SSLError):
        return "no answer (%s)" % os.strerror(error.errno)
    return "no answer (%s)" % type(error).__name__


def read_json(path):
    """The object a file holds, or None: not there, half written, or something else."""
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.loads(handle.read(LARGEST))
    except (OSError, ValueError, RecursionError):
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


def is_name(value):
    return isinstance(value, str) and NAME.fullmatch(value) is not None


def is_id(value):
    return isinstance(value, str) and PLAIN.fullmatch(value) is not None


def plain_value(value):
    """A value a setting may have: a plain one (below), nothing (null: a night
    switched off), a short list of plain ones (some of the values offered, such
    as years), or a small object of short plain texts (a night from start to
    end). Nothing deeper."""
    if value is None:
        return True
    if isinstance(value, list):
        return len(value) <= 64 and all(plain_scalar(one) for one in value)
    if isinstance(value, dict):
        return 0 < len(value) <= 8 and all(is_name(name) and isinstance(one, str) and plain_scalar(one)
                                           for name, one in value.items())
    return plain_scalar(value)


def plain_scalar(value):
    """A truth value, a number that is finite, a short plain text."""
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
    return {name: value for name, value in list(settings.items())[:32] if is_name(name) and plain_value(value)}


def plain_command(command):
    """A command with a plain id and name, and for "set" the plain settings it carries; None if it is none."""
    if not isinstance(command, dict) or not is_id(command.get("id")) or not is_name(command.get("name")):
        return None
    plain = {"id": command["id"], "name": command["name"]}
    if command["name"] == "set":
        plain["args"] = plain_settings(command.get("args")) or {}
    return plain


def plain_commands(commands):
    """The plain ones of a server's commands. The list is bounded only by the
    size of an answer: commands the frame has seen already are left out later,
    and a cut made here would drop the others behind them."""
    if not isinstance(commands, list):
        return []
    return [plain for plain in map(plain_command, commands[:MOST_REMEMBERED]) if plain is not None]


def plain_ids(ids):
    return [ident for ident in ids if is_id(ident)] if isinstance(ids, list) else []


def is_photo(value):
    return isinstance(value, str) and GUID.fullmatch(value) is not None


def plain_hide(entry):
    """A hide request of the slideshow's: a plain id, a photo's id, where, and
    whether to leave the photo out (true) or show it again (false); None if it is none."""
    if not isinstance(entry, dict):
        return None
    ident, photo, scope, on = entry.get("id"), entry.get("photo"), entry.get("scope"), entry.get("on")
    if not is_id(ident) or not is_photo(photo) or not isinstance(scope, str) or scope not in SCOPES or not isinstance(on, bool):
        return None
    return {"id": ident, "photo": photo, "scope": scope, "on": on}


def plain_hides(entries):
    """The plain ones of the slideshow's hide requests, oldest first, each id once. Not settings: they
    have their own form, and do not go through plain_settings()."""
    if not isinstance(entries, list):
        return []
    plain, seen = [], set()
    for entry in map(plain_hide, entries[:MOST_HIDES]):
        if entry is not None and entry["id"] not in seen:
            seen.add(entry["id"])
            plain.append(entry)
    return plain


def plain_hidden(hidden):
    """The server's lists of the photos left out, { rev, all, device }, with
    only the photo ids that are plain; None if it is none or a list is too long."""
    if not isinstance(hidden, dict):
        return None
    rev, everywhere, here = whole(hidden.get("rev")), hidden.get("all"), hidden.get("device")
    if rev is None or not isinstance(everywhere, list) or not isinstance(here, list) \
            or len(everywhere) > MOST_HIDDEN or len(here) > MOST_HIDDEN:
        return None
    return {"rev": rev, "all": list(dict.fromkeys(photo for photo in everywhere if is_photo(photo))),
            "device": list(dict.fromkeys(photo for photo in here if is_photo(photo)))}


class Wire:
    """The talk with the server:

      POST <url>/pair               <- { type, code, release }, with the token
                                       the frame made up; 202 while it waits,
                                       200 once it was accepted
      GET  <url>/commands?wait=30   -> { commands: [{ id, name, args }] }, held
                                       until there is one or the time is up;
                                       may carry hidden too, and comes at once
                                       when those lists change
      POST <url>/state              <- how the frame stands; the answer may
                                       carry hidden: { rev, all, device }, the
                                       photos left out on all frames and on
                                       this one
      POST <url>/hide               <- { photo, scope }: leave a photo out,
      POST <url>/unhide                or show it again, on this frame
                                       ("device") or on all ("all"); 200 with
                                       { ok: true } once the server has it,
                                       also when it had it before; 400 only
                                       for a request without a photo

    JSON over plain requests, the token as "Authorization: Bearer", to the
    named server only: an answer that points elsewhere is an error like any
    other. An error comes as a status with { "error": "<a sentence>",
    "code": "<a word>" }; only the word is used.
    """

    def __init__(self, url, token):
        parts = urllib.parse.urlsplit(url)
        self.secure = parts.scheme == "https"
        self.host = parts.hostname
        self.port = parts.port or (443 if self.secure else 80)
        self.base = parts.path.rstrip("/")
        self.token = token
        self.guard = threading.Lock()
        self.given_up = set()   # the kinds of exchange (their paths) of which one was given up and is not over yet

    def call(self, method, path, body=None, patience=20.0, stamps=None):
        """One question; its status and its answer. Each step of the exchange
        must come within `patience`, and the whole of it within twice that,
        from finding the server to the last piece of any answer. The exchange
        runs in a thread of its own; when its time is up the caller goes on at
        once, whatever that thread is held by: the connection is shut under
        it, and if it has not begun to send, it sends nothing any more. Until
        it is over no new exchange of its kind is begun, so at most one of a
        kind is ever held, and a report of how the frame stood cannot reach
        the server after a newer one. Given a list as `stamps`, the exchange
        puts into it the awake clock and then the boot clock at the moment the
        last byte of the answer was read, before anything else is done with it."""
        data = None if body is None else json.dumps(body, ensure_ascii=True, allow_nan=False).encode("ascii")
        kind = path.partition("?")[0]
        with self.guard:
            if kind in self.given_up:
                raise Trouble("an earlier try is still held")
        over, gone, held, box = threading.Event(), threading.Event(), [], {}

        def work():
            try:
                box["answer"] = self.exchange(method, path, data, patience, held, gone, stamps)
            except BaseException as error:
                box["error"] = error
            finally:
                with self.guard:
                    over.set()
                    if gone.is_set():
                        self.given_up.discard(kind)

        threading.Thread(target=work, daemon=True).start()
        if not over.wait(2 * patience):
            with self.guard:            # over, or given up: one of the two, never both
                if not over.is_set():
                    gone.set()
                    self.given_up.add(kind)
        if gone.is_set():
            for sock in list(held):
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
            raise Trouble("the answer takes too long")
        if "error" in box:
            raise box["error"]
        return box["answer"]

    def exchange(self, method, path, data, patience, held, gone, stamps=None):
        """The exchange itself. `held` gets the socket, so that call() can shut
        it: the library lets go of its own once an answer says "close". Once
        `gone` is set nobody waits for this exchange, and it does not begin
        to send."""
        headers = {"Authorization": "Bearer " + self.token, "Accept": "application/json"}
        if data is not None:
            headers["Content-Type"] = "application/json"
        kind = http.client.HTTPSConnection if self.secure else http.client.HTTPConnection
        link = kind(self.host, self.port, timeout=patience)
        if stamps is not None:
            class Stamping(http.client.HTTPResponse):
                """The library closes the response itself once the last byte of
                the body is read, before read() returns: the arrival is stamped
                first, before that closing."""

                def _close_conn(response):
                    if not stamps:
                        stamps.extend((awake(), clock()))
                    http.client.HTTPResponse._close_conn(response)

            link.response_class = Stamping
        try:
            link.connect()
            held.append(link.sock)
            if gone.is_set():
                raise Trouble("given up before anything was sent")
            link.request(method, self.base + path, body=data, headers=headers)
            reply = link.getresponse()
            status = reply.status
            raw = reply.read(LARGEST + 1)
            if stamps is not None and not stamps:
                stamps.extend((awake(), clock()))     # a body that ends with the connection: right after the read
        finally:
            link.close()
        if len(raw) > LARGEST:
            raise Trouble("the answer is too large")
        answer = {}
        if raw.strip():
            try:
                answer = json.loads(raw.decode("utf-8"))
            except (ValueError, RecursionError):
                answer = None
        if not 200 <= status < 300:
            word = answer.get("code") if isinstance(answer, dict) else None
            raise Refusal(status, word if is_name(word) else "")
        if not isinstance(answer, dict):
            raise Trouble("the answer is not a JSON object")
        return status, answer

    def pair(self, code, release):
        """Ask to be let in; True once the server has accepted this frame."""
        status, answer = self.call("POST", "/pair", {"type": "ipad", "code": code, "release": release})
        return status == 200 and answer.get("status") == "paired"

    def commands(self):
        """The server's commands, and the awake and boot clocks when they came in."""
        stamps = []
        answer = self.call("GET", "/commands?wait=%d" % WAIT, patience=ASK_PATIENCE, stamps=stamps)[1]
        return answer, stamps[0], stamps[1]

    def report(self, body):
        """How the frame stands, in the server's words for the place in the show and the battery."""
        told = {name: value for name, value in body.items() if value is not None}    # every key is optional
        position, battery = body.get("position"), body.get("battery")
        if isinstance(position, dict):
            told["position"] = {"index": position.get("index"), "total": position.get("of")}
        if isinstance(battery, dict):
            told["battery"] = {"pct": battery.get("percent"), "charging": battery.get("state") == "charging"}
        # Sync reports sharedstreams while both protocols' files coexist;
        # pixdcon then includes both hidden-ID forms during either switch.
        source = read_json(os.path.join(os.path.dirname(FOLDER), "album-source.json"))
        if source and source.get("album_source") in ("photos-shared-album", "sharedstreams"):
            told["album_source"] = source["album_source"]
        return self.call("POST", "/state", told)[1]

    def hide(self, photo, scope, on):
        """Leave a photo out (`on`), or show it again, on this frame or on all; returns once the server has it."""
        answer = self.call("POST", "/hide" if on else "/unhide", {"photo": photo, "scope": scope}, patience=HIDE_PATIENCE)[1]
        if answer.get("ok") is not True:
            raise Trouble("the server does not say it has the request")
        return answer


class Client:
    def __init__(self, wire, folder, identity, code="", accepted=None):
        self.wire = wire
        self.folder = folder
        self.identity = identity    # the server and the token this client's memory belongs to
        self.accepted = accepted    # called once, when the server has let this frame in
        kept = read_json(self.path("client.json")) or {}
        lying = read_json(self.path("inbox.json")) or {}
        same = kept.get("for") == identity
        # Its own count goes on from where it was, whatever else changed.
        self.seq = max(whole(kept.get("seq")) or 0, whole(lying.get("seq")) or 0)
        # The commands that left the inbox, for this server and no other: each
        # id with the moment, by this client's own clock, from which it may be
        # forgotten, which is not before the server can no longer hand it out.
        # After a start all of them count as finished just now.
        self.finished = {}
        for ident in (plain_ids(kept.get("finished"))[-MOST_REMEMBERED:] if same else []):
            self.finish(ident)
        # When each command the server handed out first arrived, by the boot
        # clock: its twenty seconds count from then, however often it comes
        # again. Kept over a restart of this client while the tablet has not
        # started anew (the boot clock begins again then).
        self.boot = boot_id()
        self.first = {}
        arrivals = kept.get("first") if same and kept.get("boot") == self.boot else None
        if isinstance(arrivals, dict):
            now = clock()
            for ident, when in list(arrivals.items())[:MOST_REMEMBERED]:
                if is_id(ident) and isinstance(when, (int, float)) and not isinstance(when, bool) \
                        and math.isfinite(when) and now - REMEMBER < when <= now:
                    self.first[ident] = float(when)
        # No command is carried over a restart: what lies in the inbox for this
        # server is finished, done or not, and does not get in again.
        self.pending = []
        if lying.get("for") == identity and isinstance(lying.get("commands"), list):
            for command in lying["commands"][:2 * MOST_COMMANDS]:
                if isinstance(command, dict) and is_id(command.get("id")):
                    self.finish(command["id"])
        # The hide requests this server has taken, oldest first: not sent
        # again, also after a restart, and told in the inbox while the
        # slideshow still lists them.
        self.hides_done = plain_ids(kept.get("hides_done"))[-HIDES_REMEMBERED:] if same else []
        # Of those, the ones not told yet: each with the moment (boot clock)
        # the server's answer was in. Told once lists come from a question
        # asked after that moment, or HIDE_SETTLE later. After a start all
        # wait from then on.
        now = clock()
        self.hides_waiting = {ident: now for ident in self.hides_done}
        self.hide_busy = None       # the id of the hide request handed to talk(), until it is settled
        self.say_soon = False       # a request was taken: a report goes up, changed or not, for lists from after it
        self.hidden = None          # the server's lists of the photos left out, as it last told them
        self.shown_hides = None     # what the inbox last carried of the two: (hide_done, hidden)
        self.unsaved = True         # what is finished is to be written down before the inbox is written
        # Owned by run():
        self.app = None             # how the slideshow stands, as last read
        self.stamp = None
        self.dirty = True           # the inbox is to be written: at a start always, so that it is this client's
        self.shown = None           # the code the inbox last carried
        self.shown_away = None      # and since when the server has not answered, as it last carried it
        self.awaiting = False       # a report is on its way and not settled yet
        self.told = None            # what the server was last told
        self.told_at = 0.0
        # Shared with talk() and listen(), under the lock:
        self.lock = threading.Lock()
        self.wake = threading.Event()
        self.code = code            # the code to show while the server has not accepted this frame
        self.fetched = []           # commands the long poll brought
        self.hidden_heard = []      # lists of the photos left out the long poll brought: (the lists, when that question was asked)
        self.heard = []             # what talk() heard of a report: (the answer or None, what was told, when it was sent)
        self.outgoing = None        # the report to send next
        self.hide_out = None        # the hide request to send next
        self.hide_heard = []        # how each hide request went: (its id, "done", "drop" or "again", when the answer was in)
        self.paired = threading.Event()     # set once the server lets this frame in
        if not code:
            self.paired.set()
        self.grumbled = {}
        self.away = 0               # since when (seconds of the wall clock) the server has not answered; 0: it answers

    def path(self, name):
        return os.path.join(self.folder, name)

    def grumble(self, what, error):
        """Say what is wrong, once per kind of trouble and then every ten minutes."""
        text = reason(error)
        now = clock()
        with self.lock:
            if what == "commands" and not self.away:
                self.away = int(time.time())   # the slideshow marks it after a while (see publish)
            last = self.grumbled.get(what)
            if last is not None and last[0] == text and now - last[1] < 600:
                return
            self.grumbled[what] = (text, now)
        say("%s: %s" % (what, text))

    def fine(self, what):
        with self.lock:
            if what == "commands":
                self.away = 0
            was = self.grumbled.pop(what, None)
        if was is not None:
            say("%s: fine again" % what)

    # ---- everything below, down to run(), is run()'s alone ----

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
        settings = plain_settings(state.get("settings")) if state and state.get("form") == 3 else None
        if settings is None:
            return      # half written, or not the slideshow's: the next look takes it
        self.stamp = stamp
        # What it has done, and what it did not take of a "set", belong to the
        # server the commands came from: of another one, nothing is believed.
        # Its hide requests are its own, for whichever server there is.
        ours = state.get("for") == self.identity
        ignored = state.get("ignored")
        self.app = dict(state, settings=settings, done=plain_ids(state.get("done")) if ours else [],
                        ignored=[name for name in ignored if is_name(name)] if ours and isinstance(ignored, list) else [],
                        hide_queue=plain_hides(state.get("hide_queue")))

    def finish(self, ident):
        """This command does not get in again while the server may still hand it out."""
        self.finished[ident] = clock() + REMEMBER

    def expire(self):
        """Out of the inbox: commands the slideshow has done, and those whose
        time is up. Out of what is remembered as finished: what the server can
        no longer hand out."""
        done = self.app["done"] if self.app else []
        now = clock()
        for ident in [ident for ident, until in self.finished.items() if until <= now]:
            del self.finished[ident]        # the next write of client.json leaves it out
        for ident in [ident for ident, when in self.first.items() if when + REMEMBER <= now]:
            del self.first[ident]
        for ident in [ident for ident, when in self.hides_waiting.items() if when + HIDE_SETTLE <= now]:
            del self.hides_waiting[ident]   # no lists came after it: told as taken all the same
        left = [command for command in self.pending if command["id"] not in done and now < command["end"]]
        if len(left) != len(self.pending):
            staying = {command["id"] for command in left}
            for command in self.pending:
                if command["id"] not in staying:
                    self.finish(command["id"])
            self.pending = left
            self.dirty = True
            self.unsaved = True

    def queue(self, fetched):
        """Commands the long poll brought: into the inbox, each good for a short time."""
        done = self.app["done"] if self.app else []
        known = {command["id"] for command in self.pending}
        now = clock()
        # A command's time counts from its first arrival, whatever copy comes
        # later: the arrival of every command of the answer is noted first,
        # before any of them is taken into the inbox.
        for command in fetched:
            ident = command["id"]
            if ident in self.first or ident in known or ident in done or ident in self.finished:
                continue
            if len(self.first) >= MOST_REMEMBERED:
                break       # no room to note it: it is not taken in below, and comes again
            self.first[ident] = command["arrived"]
            self.unsaved = True
        for command in fetched:
            # A server hands a command out until it hears it was done. One that
            # was in the inbox before does not get in again, also after a restart.
            if command["id"] in known or command["id"] in done or command["id"] in self.finished:
                continue
            if command["id"] not in self.first:
                break
            end = self.first[command["id"]] + COMMAND_LIFE
            if end <= now:
                # Its time ran out before it got into the inbox (the tablet
                # slept): it is not taken, now or later, and lapses at the server.
                self.finish(command["id"])
                self.unsaved = True
                continue
            if len(self.pending) >= MOST_COMMANDS or len(self.finished) + len(self.pending) >= MOST_REMEMBERED:
                # No room in the inbox, or none to remember it by once it is
                # finished: it is not taken in and not written down, and the
                # server hands it out again while it is good.
                break
            self.pending.append(dict(command, end=end))
            known.add(command["id"])
            self.dirty = True

    def publish(self):
        """Write the inbox, if it is to be written. The count moves only with
        the file, and a command leaves the inbox only after it was written
        down as finished: first that, then the inbox, and both again with the
        next look if either fails."""
        with self.lock:
            code, away = self.code, self.away
        hides = self.hide_news()
        if code != self.shown or away != self.shown_away or hides != self.shown_hides:
            self.dirty = True
        if self.unsaved and not self.remember():
            return
        if not self.dirty:
            return
        inbox = {
            "form": 3,
            "for": self.identity,
            "seq": self.seq + 1,
            "commands": [dict({name: command[name] for name in ("id", "name", "args") if name in command},
                              by=math.floor(command["end"] * 1000) / 1000)
                         for command in self.pending],
            "pair": code,
            "away": away,
            "hide_done": hides[0],
        }
        if hides[1] is not None:
            inbox["hidden"] = hides[1]
        try:
            write_json(self.path("inbox.json"), inbox)
        except OSError as error:
            self.grumble("files", error)    # tried again with the next look
            return
        self.seq += 1
        self.dirty = False
        self.shown, self.shown_away, self.shown_hides = code, away, hides
        self.fine("files")
        self.remember()

    def hide_news(self):
        """For the inbox: the hide requests the server has taken of those the
        slideshow still lists (at most as many as it lists), once lists came
        after them, and the server's lists of the photos left out, as it last
        told them."""
        listed = {entry["id"] for entry in self.app["hide_queue"]} if self.app else set()
        return [ident for ident in self.hides_done if ident in listed and ident not in self.hides_waiting], self.hidden

    def remember(self):
        """Write down what this client needs to go on after its own restart; True if that worked."""
        try:
            write_json(self.path("client.json"), {"for": self.identity, "seq": self.seq, "finished": list(self.finished),
                                                  "boot": self.boot, "first": self.first, "hides_done": self.hides_done})
        except OSError as error:
            self.grumble("files", error)
            return False
        self.unsaved = False
        return True

    def settle(self, answer, told, asked):
        """What talk() heard of the report that was on its way; an answer of None: it failed."""
        self.awaiting = False       # only here: the next report is prepared on what this one settled
        if answer is None:
            return
        self.told, self.told_at = told, clock()
        form = whole(answer.get("api"))
        if form is not None and form > 1:
            self.grumble("server", Trouble("the server speaks a newer form (api %d) than this client knows" % form))
        self.take_hidden(answer.get("hidden"), asked)

    def take_hidden(self, given, asked):
        """The server's lists of the photos left out, from a report's answer or
        the long poll's, the question for which was asked at `asked` (boot
        clock, read before it was sent): into the inbox (publish() sees the
        change) when newer than those it has. Only newer: the two answers can
        cross on the way, and an older revision arriving after a newer one
        would bring back what was just changed. Whatever their revision, lists
        made for a question asked after a request was taken show what it did,
        in them or in newer ones the inbox carries: it is told now. When they
        arrived says nothing: an answer made before can come in later, and a
        taken request need not change the revision."""
        hidden = plain_hidden(given)
        if hidden is None:
            return
        for ident in [ident for ident, when in self.hides_waiting.items() if when < asked]:
            del self.hides_waiting[ident]
        if self.hidden is None or hidden["rev"] > self.hidden["rev"]:
            self.hidden = hidden

    def settle_hide(self, ident, outcome, answered):
        """What talk() heard of the hide request that was on its way: taken
        ("done"), refused for good ("drop"), or to be tried again ("again");
        `answered` is when its answer was in (boot clock)."""
        if ident == self.hide_busy:
            self.hide_busy = None
        if outcome in ("done", "drop") and ident not in self.hides_done:
            self.hides_done.append(ident)
            del self.hides_done[:-HIDES_REMEMBERED]
            self.hides_waiting[ident] = answered    # told with lists from a question asked after it
            self.say_soon = True    # such a question: the next report
            self.unsaved = True     # written down before the inbox tells the slideshow

    def prepare_hide(self):
        """Give talk() the oldest hide request the server has not taken yet,
        one at a time: a later one may take an earlier one back."""
        if self.hide_busy is not None or self.app is None:
            return
        done = set(self.hides_done)
        for entry in self.app["hide_queue"]:
            if entry["id"] not in done:
                self.hide_busy = entry["id"]
                with self.lock:
                    self.hide_out = entry
                self.wake.set()
                return

    def prepare_report(self):
        """Give talk() something to tell the server: how the frame stands, when
        that changed, and now and then in any case. One report at a time. What
        is told is the whole of it each time, so telling it twice does no harm."""
        if self.awaiting or self.app is None:
            return
        app = self.app
        view = {
            "release": app.get("release"),
            "playing": app.get("playing"),
            "next_at": whole(app.get("next_at")),
            "night_until": whole(app.get("night_until")),
            "screen": app.get("screen") if app.get("screen") in ("on", "dim", "off") else None,
            "held": app.get("held") if app.get("held") in ("night", "battery") else None,
            "photo": app.get("photo"),
            "position": app.get("position"),
            "battery": app.get("battery"),
            "settings": app["settings"],
            "capabilities": {"commands": app.get("commands"), "settings": app.get("choices")},
            "done": app["done"],
            "ignored": app["ignored"],
        }
        since = clock() - self.told_at
        if self.told is not None and since < SAY_AGAIN and not self.say_soon:
            if view == self.told:
                return
            apart = [name for name in view if view[name] != self.told.get(name)]
            if all(name in ("photo", "position", "next_at") for name in apart) and since < PHOTO_GAP:
                return
        self.awaiting = True
        self.say_soon = False
        with self.lock:
            self.outgoing = view
        self.wake.set()

    def turn(self):
        """One turn of run()."""
        self.look()
        with self.lock:
            heard, self.heard = self.heard, []
            fetched, self.fetched = self.fetched, []
            hides_heard, self.hide_heard = self.hide_heard, []
            hidden_heard, self.hidden_heard = self.hidden_heard, []
        # The requests first, then the lists: lists for a question asked after
        # a request was taken, heard in the same turn, tell it.
        for ident, outcome, answered in hides_heard:
            self.settle_hide(ident, outcome, answered)
        for answer, told, asked in heard:
            self.settle(answer, told, asked)
        for given, asked in hidden_heard:
            self.take_hidden(given, asked)
        self.expire()
        self.queue(fetched)
        self.publish()
        self.prepare_report()
        self.prepare_hide()

    def run(self):
        """Twice a second: look at the slideshow, take in what the threads heard, write what is new."""
        while True:
            time.sleep(0.5)
            try:
                self.turn()
                self.fine("this client")
            except Exception as error:      # nothing the files hold may end the loop
                self.grumble("this client", error)

    # ---- the server: two threads that only pass on what they hear ----

    def release(self):
        """The release that is installed, for the server's page; "" if it cannot be read."""
        here = read_json(os.path.join(os.path.dirname(os.path.abspath(__file__)), "version", "release.json")) or {}
        return here["version"] if is_id(here.get("version")) else ""

    def ask_in(self):
        """Until the server accepts this frame: ask, every quarter of a minute."""
        with self.lock:
            code = self.code
        pause = 0.0
        while True:
            try:
                if self.wire.pair(code, self.release()):
                    break
                pause = 15.0
                self.fine("server")
            except Exception as error:
                self.grumble("server", error)
                pause = min(max(15.0, pause * 2), LONGEST_PAUSE)
            time.sleep(pause)
        if self.accepted:
            self.accepted()
        with self.lock:
            self.code = ""
        self.paired.set()
        say("the server has accepted this frame")

    def send_hide(self, entry):
        """Send one hide request. How it went: "done" once the server has it,
        "drop" if the server refuses it for good (400: it lacks the photo),
        else "again", with the error."""
        try:
            self.wire.hide(entry["photo"], entry["scope"], entry["on"])
        except Exception as error:      # whatever the server sends, this thread goes on
            if isinstance(error, Refusal) and error.status == 400:
                say("hide: the server refuses a request (%s); it is dropped" % reason(error))
                return "drop", error
            self.grumble("hide", error)
            return "again", error
        self.fine("hide")
        return "done", None

    def talk(self):
        """Send the reports and the hide requests run() prepares, one at a
        time, a report first; each kind waits after a failure by itself."""
        if not self.paired.is_set():
            self.ask_in()
        pause, again = 0.0, 0.0
        hide_pause, hide_again = 0.0, 0.0
        while True:
            self.wake.wait(0.5)
            self.wake.clear()
            if clock() >= again:
                with self.lock:
                    view, self.outgoing = self.outgoing, None
                if view is not None:
                    answer, asked = None, clock()   # before it is sent: lists in its answer were made later
                    try:
                        answer = self.wire.report(view)
                        pause = 0.0
                        self.fine("server")
                    except Exception as error:      # whatever the server sends, this thread goes on
                        self.grumble("server", error)
                        pause = min(max(5.0, pause * 2), LONGEST_PAUSE)
                        if isinstance(error, Refusal) and error.status == 401:
                            # The server does not know this frame (any more): asked again
                            # now and then, no more. To pair anew, name the server again at install.
                            pause = LONGEST_PAUSE
                        again = clock() + pause
                    finally:
                        # run() hears how it went, and prepares the next report on that.
                        with self.lock:
                            self.heard.append((answer, view, asked))
            if clock() >= hide_again:
                with self.lock:
                    entry, self.hide_out = self.hide_out, None
                if entry is not None:
                    outcome, answered = "again", 0.0
                    try:
                        outcome, error = self.send_hide(entry)
                        answered = clock()      # after the answer: only a question asked later counts for it
                        if outcome == "again":
                            # Not lost: run() hands the same request again, after this pause.
                            hide_pause = LONGEST_PAUSE if isinstance(error, Refusal) and error.status == 401 \
                                else min(max(5.0, hide_pause * 2), LONGEST_PAUSE)
                            hide_again = clock() + hide_pause
                        else:
                            hide_pause = 0.0
                    finally:
                        with self.lock:
                            self.hide_heard.append((entry["id"], outcome, answered))

    def listen(self):
        """Ask for commands, again and again; the server holds each question until there is one."""
        self.paired.wait()
        pause = 0.0
        while True:
            if pause:
                time.sleep(pause)
            asked, asked_awake = clock(), awake()
            try:
                answer, came_awake, arrived = self.wire.commands()
            except Exception as error:
                self.grumble("commands", error)
                pause = min(max(5.0, pause * 2), LONGEST_PAUSE)
                if isinstance(error, Refusal) and error.status == 401:
                    pause = LONGEST_PAUSE
                continue
            self.fine("commands")
            # A server that answers at once is not asked in a tight loop.
            pause = 1.0 if clock() - asked < 1.0 else 0.0
            # The awake clock is read before the boot clock, and the deadline
            # by a second awake reading after it: time lost between two
            # readings can only make a sleep look longer and an answer later.
            # The arrival is the moment the answer came in, stamped by the
            # thread that received it (the awake clock read before the boot
            # clock): a delay before this thread gets to it can make a sleep
            # look longer, never give a command more time.
            took = came_awake - asked_awake
            if (arrived - asked) - took > SLEPT or took > 2 * ASK_PATIENCE:
                # The tablet slept while the answer was on its way, or the
                # answer came later than the question's deadline allows (it
                # won a race with that deadline): what is still good comes again.
                continue
            if isinstance(answer, dict) and answer.get("hidden") is not None:
                # The lists of the photos left out, also when they woke the
                # question with no command: run() takes them in.
                with self.lock:
                    self.hidden_heard.append((answer.get("hidden"), asked))
            fresh = plain_commands(answer.get("commands"))
            if fresh:
                # The server hands out every command it has not heard of as
                # done, each time: its newest answer holds all an older one did.
                # A command still waiting from an older answer keeps the time it
                # arrived then.
                with self.lock:
                    before = {command["id"]: command["arrived"] for command in self.fetched}
                    self.fetched = [dict(command, arrived=min(arrived, before.get(command["id"], arrived)))
                                    for command in fresh]


def guarded(work):
    """A thread that ends all the same takes the process with it; systemd starts it again."""
    def run():
        try:
            work()
        except BaseException as error:
            say("ended by an error of the kind %s" % type(error).__name__)
            os._exit(1)
    return run


def keep(url, token, code):
    """The settings file: the server, this frame's token, and the code while it
    waits to be accepted. For its owner only from the moment it is there, and
    written under a name of this process's own before it is moved in."""
    data = {"url": url, "token": token}
    if code:
        data["code"] = code
    text = json.dumps(data, ensure_ascii=True, indent=1) + "\n"
    beside = "%s.new.%d" % (CONFIG, os.getpid())
    handle = os.open(beside, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(handle, 0o600)
    # A file object writes every byte or fails, and so does its closing: only
    # a whole file is moved in.
    with os.fdopen(handle, "w", encoding="ascii") as written:
        written.write(text)
        written.flush()
        os.fsync(written.fileno())
    os.replace(beside, CONFIG)


def main():
    # Only a settings file that is not there means "no server". One that
    # cannot be opened for another reason (a folder that may not be entered,
    # a disk error) or that is not settings is an error, so that systemd
    # tries again and the log says why.
    try:
        with open(CONFIG, encoding="utf-8") as handle:
            config = json.loads(handle.read(LARGEST))
    except FileNotFoundError:
        say("not set up (%s is not there): nothing to do" % CONFIG)
        return 0
    except (OSError, ValueError, RecursionError) as error:
        say("cannot read %s as settings (%s); trying again" % (CONFIG, reason(error) if isinstance(error, OSError) else "not JSON"))
        return 1
    if not isinstance(config, dict):
        say("cannot read %s as settings (not a JSON object); trying again" % CONFIG)
        return 1
    url, token, code = config.get("url"), config.get("token"), config.get("code")
    parts = urllib.parse.urlsplit(url) if isinstance(url, str) and url.isprintable() and " " not in url else None
    try:
        named = parts is not None and parts.scheme in ("http", "https") and bool(parts.hostname) \
            and not parts.username and not parts.password and (parts.port or True)
    except ValueError:      # a port that is none
        named = False
    if not named:
        say("%s names no server (http or https, without a password in it): nothing to do" % CONFIG)
        return 0
    code = code if isinstance(code, str) and CODE.fullmatch(code) else ""
    if not (isinstance(token, str) and TOKEN.fullmatch(token)):
        # The first start with this server: a token of this frame's own, and
        # the code to compare at the server while it has not accepted the frame.
        token = secrets.token_urlsafe(32)
        code = "%06d" % secrets.randbelow(1000000)
        try:
            keep(url, token, code)
        except OSError as error:
            say("cannot write %s (%s); trying again" % (CONFIG, reason(error)))
            return 1

    def accepted():
        """The code leaves the settings file, if that still is the one this client started with."""
        now = read_json(CONFIG) or {}
        if now.get("url") != url or now.get("token") != token:
            say("%s names another server or token now: left alone" % CONFIG)
            os._exit(0)
        try:
            keep(url, token, "")
        except OSError as error:
            say("cannot write %s (%s); trying again" % (CONFIG, reason(error)))
            os._exit(1)

    os.makedirs(FOLDER, exist_ok=True)
    identity = hashlib.sha256((url + "\n" + token).encode("utf-8")).hexdigest()[:16]
    client = Client(Wire(url, token), FOLDER, identity, code, accepted)
    if code:
        say("asking %s://%s to let this frame in; the code stands at the foot of the frame's settings"
            % (parts.scheme, parts.netloc))
    else:
        say("asking %s://%s for commands" % (parts.scheme, parts.netloc))
    threading.Thread(target=guarded(client.talk), daemon=True).start()
    threading.Thread(target=guarded(client.listen), daemon=True).start()
    guarded(client.run)()
    return 1


if __name__ == "__main__":
    sys.exit(main())
