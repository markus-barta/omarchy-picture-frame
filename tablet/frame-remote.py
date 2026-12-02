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

Where the server is, and the token it knows this frame by, stand in
~/.config/picture-frame/remote.json, a file for its owner only:

  { "url": "http://server:port/api/v2/clients/<name>", "token": "..." }

Without that file this client ends at once and the frame runs as it always
did. With it and the server away nothing changes either: no settings are
handed in, and commands that could not be fetched are not made up for later.

Which side wins: every setting has the value that was set last, at the frame
or at the server. A change made at the frame is seen by comparing how the
frame stands with what was last handed to it, and is sent up with the server's
count of changes it was made on. At the first contact the frame's own settings
are sent up as they are; they are not replaced by a server's defaults.

The talk with the server (class Wire) follows a draft of its contract and will
change with it. Nothing else in this file depends on it.
"""
import http.client
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

COMMAND_LIFE = 20.0     # seconds a command waits for the slideshow before it is dropped
PHOTO_GAP = 5.0         # seconds between two reports that tell nothing but a new photo
SYNC_EVERY = 60.0       # seconds between two questions for the settings, if the server names no time
WAIT = 30               # seconds the server may hold the question for commands
LONGEST_PAUSE = 300.0   # seconds between two tries while the server does not answer
SAME_AGAIN = 30.0       # seconds before the same change made at the frame is sent up once more
LARGEST = 1 << 20       # bytes of an answer, or of the slideshow's state, that are read
# What can go wrong on the way to the server and back: the network, the answer's form.
TROUBLE = (OSError, ValueError, http.client.HTTPException)


def home_of(variable, fallback):
    return os.environ.get(variable) or os.path.expanduser(fallback)


CONFIG = os.path.join(home_of("XDG_CONFIG_HOME", "~/.config"), "picture-frame", "remote.json")
FOLDER = os.path.join(home_of("XDG_STATE_HOME", "~/.local/state"), "picture-frame", "remote")


def say(text):
    print(text, flush=True)


def read_json(path):
    """The object a file holds, or None: not there, half written, or something else."""
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.loads(handle.read(LARGEST))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def write_json(path, data):
    """Written beside and moved in whole, so a reader never sees half a file."""
    with open(path + ".new", "w", encoding="utf-8") as handle:
        json.dump(data, handle, ensure_ascii=False, separators=(",", ":"))
    os.replace(path + ".new", path)


def whole(value):
    """A count that is a whole number and no truth value, or None."""
    return value if isinstance(value, int) and not isinstance(value, bool) else None


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """The token goes to the server that is named, and nowhere an answer points to."""

    def redirect_request(self, *args, **kwargs):
        return None


class Wire:
    """The talk with the server, after the draft of its contract:

      GET  <url>/sync               -> { settings, settings_rev, next_sync_at }
      GET  <url>/commands?wait=30   -> { commands: [{ id, name }] }, held until
                                       there is one or the time is up
      POST <url>/state              <- how the frame stands, and what was
                                       changed at it; may answer like sync

    with the token as "Authorization: Bearer". The settings go by the names
    and values the slideshow uses.
    """

    def __init__(self, url, token):
        self.url = url.rstrip("/")
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect)
        self.calls = 0      # how often the server was asked

    def ask(self, method, path, body=None, timeout=20):
        self.calls += 1
        data = None if body is None else json.dumps(body, ensure_ascii=False).encode("utf-8")
        request = urllib.request.Request(self.url + path, data=data, method=method)
        request.add_header("Authorization", "Bearer " + self.token)
        request.add_header("Accept", "application/json")
        if data is not None:
            request.add_header("Content-Type", "application/json")
        with self.opener.open(request, timeout=timeout) as reply:
            raw = reply.read(LARGEST + 1)
        if len(raw) > LARGEST:
            raise ValueError("the answer is too large")
        if not raw.strip():
            return {}
        answer = json.loads(raw.decode("utf-8"))
        if not isinstance(answer, dict):
            raise ValueError("the answer is not an object")
        return answer

    def sync(self):
        return self.ask("GET", "/sync")

    def commands(self):
        return self.ask("GET", "/commands?wait=%d" % WAIT, timeout=WAIT + 15)

    def report(self, body):
        return self.ask("POST", "/state", body)


class Client:
    def __init__(self, wire, folder):
        self.wire = wire
        self.folder = folder
        self.lock = threading.Lock()    # the inbox, and what is pending, are shared with listen()
        kept = read_json(self.path("client.json")) or {}
        lying = read_json(self.path("inbox.json")) or {}
        # Counts go on from where they were, also if only one of the two files is left.
        self.seq = max(whole(kept.get("seq")) or 0, whole(lying.get("seq")) or 0)
        self.rev = max(whole(kept.get("rev")) or 0, whole(lying.get("rev")) or 0)
        self.handed = kept.get("handed") if isinstance(kept.get("handed"), dict) else None
        self.server_rev = kept.get("server_rev")
        self.pending = []           # commands fetched and not yet seen as done: id, name, at
        self.app = None             # how the slideshow stands, as last read
        self.app_stamp = None
        self.told = None            # what the server was last told
        self.told_at = 0.0
        self.sent = None            # the change made at the frame that was last sent up, and when
        self.next_sync = 0.0
        self.pause = 0.0            # how long to wait before the next try, while there is trouble
        self.again = 0.0
        self.grumbled = {}

    def path(self, name):
        return os.path.join(self.folder, name)

    # ---- the files shared with the slideshow ----

    def hand_in(self):
        """Write the inbox anew: the settings as last taken from the server, and the commands pending."""
        self.seq += 1
        write_json(self.path("inbox.json"), {
            "form": 1,
            "seq": self.seq,
            "rev": self.rev,
            "settings": self.handed or {},
            "commands": [{"id": command["id"], "name": command["name"]} for command in self.pending],
        })
        self.remember()

    def remember(self):
        write_json(self.path("client.json"), {
            "seq": self.seq, "rev": self.rev, "server_rev": self.server_rev, "handed": self.handed,
        })

    def look(self):
        """Read how the slideshow stands, if it wrote since the last look."""
        try:
            status = os.stat(self.path("state.json"))
        except OSError:
            return
        stamp = (status.st_mtime_ns, status.st_size)
        if stamp == self.app_stamp:
            return
        state = read_json(self.path("state.json"))
        if state is None or state.get("form") != 1 or not isinstance(state.get("settings"), dict):
            return      # half written: the next look takes it
        self.app_stamp = stamp
        self.app = state
        applied = whole(state.get("applied_rev")) or 0
        if applied > self.rev:
            # The slideshow took settings this client no longer knows of: go on from its count.
            with self.lock:
                self.rev = applied
                self.handed = None
                self.server_rev = None
                self.remember()

    def tidy(self):
        """Drop commands the slideshow carried out, and those it did not take in time."""
        done = self.app.get("done") if self.app else None
        done = done if isinstance(done, list) else []
        now = time.monotonic()
        with self.lock:
            left = [command for command in self.pending
                    if command["id"] not in done and now - command["at"] < COMMAND_LIFE]
            if len(left) != len(self.pending):
                self.pending = left
                self.hand_in()

    # ---- the server ----

    def take(self, answer):
        """Settings the server sent, with sync or in answer to a report."""
        settings = answer.get("settings")
        if not isinstance(settings, dict):
            return
        count = whole(answer.get("settings_rev"))
        if count is not None and whole(self.server_rev) is not None and count < self.server_rev:
            # The count went back: a server set up anew. It is met like a first
            # one, with the frame's settings sent up before any of its are taken.
            with self.lock:
                self.handed = None
                self.server_rev = None
                self.remember()
            say("the server counts from the start again: the frame's settings go up first")
            return
        # A server that counts tells a change by its count, another by what it sends.
        new = count != self.server_rev if count is not None else settings != self.handed
        if not new:
            return
        with self.lock:
            self.server_rev = count
            # Laid over what is known, name by name: a setting the server does not
            # hold stays as the frame last told it, and is not sent up again and again.
            self.handed = dict(self.handed or {}, **settings)
            mine = self.app["settings"] if self.app else {}
            if all(mine.get(name) == value for name, value in self.handed.items()):
                self.remember()     # the slideshow stands like that already
                return
            self.rev += 1
            self.hand_in()
        say("settings from the server handed in (revision %d here, %s there)" % (self.rev, count))

    def changed_here(self):
        """The settings that were changed at the frame since the last hand-in,
        or None while the slideshow has not taken that hand-in yet."""
        if (whole(self.app.get("applied_rev")) or 0) < self.rev:
            return None
        mine = self.app["settings"]
        if self.handed is None:
            return dict(mine)
        return {name: value for name, value in mine.items() if self.handed.get(name) != value}

    def report(self):
        """Tell the server how the frame stands, when there is something to tell."""
        if self.app is None:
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
        }
        now = time.monotonic()
        if not changed and self.told is not None:
            if view == self.told:
                return
            apart = [name for name in view if view[name] != self.told[name]]
            if all(name in ("photo", "position") for name in apart) and now - self.told_at < PHOTO_GAP:
                return
        if changed and self.sent and self.sent[0] == changed and now - self.sent[1] < SAME_AGAIN:
            # A server that keeps sending a value the frame does not offer gets the
            # frame's answer once in a while, not every second.
            return
        first = self.handed is None
        body = dict(view, changed=changed, base_rev=self.server_rev, initial=first)
        answer = self.wire.report(body)
        self.told, self.told_at = view, now
        if changed:
            self.sent = (changed, now)
            # The server knows these values now; what it answers may say more.
            with self.lock:
                self.handed = dict(self.handed or {}, **changed)
                self.remember()
            say("%s sent up: %s" % ("the frame's settings" if first else "changed at the frame", ", ".join(sorted(changed))))
        self.take(answer)

    def sync(self):
        answer = self.wire.sync()
        self.take(answer)
        after = answer.get("next_sync_in")
        seconds = after if isinstance(after, (int, float)) and not isinstance(after, bool) else SYNC_EVERY
        self.next_sync = time.monotonic() + max(5.0, min(float(seconds), 3600.0))

    def grumble(self, what, error):
        """Say what is wrong, once per kind of trouble and then every ten minutes."""
        if isinstance(error, urllib.error.HTTPError):
            text = "the server answers %d" % error.code
        elif isinstance(error, urllib.error.URLError):
            text = "the server does not answer (%s)" % error.reason
        else:
            text = "%s: %s" % (type(error).__name__, error)
        now = time.monotonic()
        last = self.grumbled.get(what)
        if last is None or last[0] != text or now - last[1] > 600:
            self.grumbled[what] = (text, now)
            say("%s: %s" % (what, text))

    def run(self):
        """Once a second: look at the slideshow, tidy the commands, ask and tell the server."""
        while True:
            time.sleep(1.0)
            try:
                self.look()
                self.tidy()
            except OSError as error:
                self.grumble("files", error)
                continue
            now = time.monotonic()
            if now < self.again:
                continue
            asked = self.wire.calls
            try:
                # The frame's own settings go up before the server's are taken for the first time.
                if self.handed is not None and now >= self.next_sync:
                    self.sync()
                self.report()
                if self.wire.calls > asked:
                    if self.pause:
                        say("the server answers again")
                    self.pause = 0.0
                    self.grumbled.pop("server", None)
            except TROUBLE as error:
                self.grumble("server", error)
                self.pause = min(max(5.0, self.pause * 2), LONGEST_PAUSE)
                self.again = time.monotonic() + self.pause

    def listen(self):
        """Ask for commands, again and again; the server holds each question until there is one."""
        pause = 0.0
        while True:
            if pause:
                time.sleep(pause)
            asked = time.monotonic()
            try:
                answer = self.wire.commands()
            except TROUBLE as error:
                self.grumble("commands", error)
                pause = min(max(5.0, pause * 2), LONGEST_PAUSE)
                continue
            self.grumbled.pop("commands", None)
            # A server that answers at once with nothing is not asked in a tight loop.
            pause = 1.0 if time.monotonic() - asked < 1.0 else 0.0
            listed = answer.get("commands")
            fresh = [command for command in listed if isinstance(command, dict)
                     and isinstance(command.get("id"), str) and isinstance(command.get("name"), str)
                     ] if isinstance(listed, list) else []
            if not fresh:
                continue
            now = time.monotonic()
            with self.lock:
                known = {command["id"] for command in self.pending}
                for command in fresh[:20]:
                    ident = command["id"][:80]
                    if ident not in known:
                        self.pending.append({"id": ident, "name": command["name"][:40], "at": now})
                        known.add(ident)
                self.hand_in()


def main():
    config = read_json(CONFIG)
    if config is None:
        say("not set up (%s is not there or holds no settings): nothing to do" % CONFIG)
        return 0
    url, token = config.get("url"), config.get("token")
    parts = urllib.parse.urlsplit(url) if isinstance(url, str) else None
    if not parts or parts.scheme not in ("http", "https") or not parts.netloc or parts.username or parts.password \
            or not isinstance(token, str) or not token.strip():
        say("%s names no server (http or https, without a password in it) or no token: nothing to do" % CONFIG)
        return 0
    try:
        if os.stat(CONFIG).st_mode & 0o077:
            say("%s can be read by others; it holds a token and should be for its owner only (chmod 600)" % CONFIG)
    except OSError:
        pass
    os.makedirs(FOLDER, exist_ok=True)
    client = Client(Wire(url, token.strip()), FOLDER)
    say("asking %s://%s for settings and commands" % (parts.scheme, parts.netloc))
    threading.Thread(target=client.listen, daemon=True).start()
    client.run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
