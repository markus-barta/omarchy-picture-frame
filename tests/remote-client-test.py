#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Step-by-step tests of the pull client's own logic, without the slideshow:
a made-up state file here, made-up commands there, one turn of the loop at a
time; and its deadline against a socket that trickles. Test tool, not part of
the app.

  remote-client-test.py <path to frame-remote.py>
"""
import errno
import importlib.util
import json
import os
import socket
import sys
import tempfile
import threading
import time

spec = importlib.util.spec_from_file_location("frame_remote", sys.argv[1])
fr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fr)

failed = []


def check(label, got, want):
    ok = got == want
    print("%s %s%s" % ("ok  " if ok else "FAIL", label, "" if ok else "  got %r, wanted %r" % (got, want)))
    if not ok:
        failed.append(label)


class NoWire:
    """A wire nobody talks over: the tests play the server by hand."""


def fresh(folder=None, identity="server-a"):
    folder = folder or tempfile.mkdtemp(prefix="remote-unit-")
    return fr.Client(NoWire(), folder, identity), folder


def app_says(client, folder, settings=None, done=(), ignored=(), photo="p1", playing=True, server="server-a", held=None, hide_queue=None, choices=None):
    """The slideshow writes how it stands; `server` is whom its done and ignored lists are for."""
    state = {"form": 3, "for": server, "seq": client.seq, "done": list(done), "ignored": list(ignored),
             "settings": settings or {"interval": 60}, "choices": choices if choices is not None else {"interval": [30, 60]},
             "commands": ["next", "prev", "pause", "resume", "set"], "playing": playing,
             "photo": {"id": photo, "taken": "2024-05-17", "shown_at": 1764712800}, "position": {"index": 1, "of": 9},
             "next_at": 1764712920, "screen": "dim", "night_until": 1764741600, "held": held,
             "battery": {"percent": 80, "state": "charging"}, "release": "1"}
    if hide_queue is not None:
        state["hide_queue"] = hide_queue
    with open(os.path.join(folder, "state.json"), "w") as handle:
        json.dump(state, handle)
    client.stamp = None
    client.look()


def turn(client, fetched=()):
    """One turn of run(), with these commands as the question for commands brought them, just now."""
    now = fr.clock()
    with client.lock:
        client.fetched.extend(dict(command, arrived=command.get("arrived", now)) for command in fetched)
    client.turn()


def answer_report(client, answer, asked=None):
    """talk() sends the report that is waiting (just now, or at `asked`) and hands back how it went; None: it failed."""
    with client.lock:
        view, client.outgoing = client.outgoing, None
        client.heard.append((answer, view, fr.clock() if asked is None else asked))
    return view


def inbox(folder):
    with open(os.path.join(folder, "inbox.json")) as handle:
        return json.load(handle)


forty = [{"id": "c%d" % n, "name": "next"} for n in range(40)]

print("--- 1. commands: once each, at most sixteen at a time, none twice, none too old ---")
client, folder = fresh()
app_says(client, folder)
turn(client, fetched=fr.plain_commands(forty))
first = [command["id"] for command in inbox(folder)["commands"]]
check("sixteen in the inbox", len(first), 16)
check("each with its id, its name and the moment its time is up, by the clock that counts sleep",
      (sorted(inbox(folder)["commands"][0]), all(fr.clock() < command["by"] <= fr.clock() + fr.COMMAND_LIFE for command in inbox(folder)["commands"])),
      (["by", "id", "name"], True))
check("the inbox says which server it is from", inbox(folder)["for"], "server-a")
app_says(client, folder, done=first)
turn(client, fetched=fr.plain_commands(forty))                          # the server hands all out again
second = [command["id"] for command in inbox(folder)["commands"]]
check("the next sixteen, none of the first", (len(second), set(first) & set(second)), (16, set()))
app_says(client, folder, done=first + second)
check("all forty of a server's answer are kept, not the first thirty-two", len(fr.plain_commands(forty)), 40)
turn(client, fetched=fr.plain_commands(forty))                          # the server has heard of none as done yet and hands all forty out again
third = [command["id"] for command in inbox(folder)["commands"]]
check("then the last eight, behind the thirty-two it knows", (len(third), set(first + second) & set(third)), (8, set()))
client.pending[0]["end"] = 0                                            # one whose time is up
turn(client)
check("a command past its time leaves the inbox", len(inbox(folder)["commands"]), 7)
turn(client, fetched=fr.plain_commands(forty[32:]))
check("and does not come back", len(inbox(folder)["commands"]), 7)



def stamped(answer):
    """An answer as Wire.commands() hands it back: with the awake and the boot clock when it came in."""
    return answer, fr.awake(), fr.clock()


class Answers:
    """A wire whose question for commands gets these answers, then no more."""

    def __init__(self, *answers):
        self.answers = list(answers)

    def commands(self):
        if self.answers:
            return stamped(self.answers.pop(0))
        time.sleep(3600)


listener_client = fr.Client(Answers({"commands": forty[:5]}, {"commands": forty}), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
threading.Thread(target=listener_client.listen, daemon=True).start()
time.sleep(1.5)
with listener_client.lock:
    held = [command["id"] for command in listener_client.fetched]
check("what the question for commands brings replaces what an older answer brought, all of it", (len(held), held[0], held[-1]), (40, "c0", "c39"))

place = tempfile.mkdtemp(prefix="remote-unit-")
was_config, fr.CONFIG = fr.CONFIG, os.path.join(place, "remote.json")
check("no settings file: nothing to do, and no error", fr.main(), 0)
with open(fr.CONFIG, "w") as handle:
    handle.write('{"url": "http://127.0.0.1:9/x", "tok')                # a file cut short
check("a settings file that cannot be read is an error, so that systemd tries again", fr.main(), 1)
with open(fr.CONFIG, "w") as handle:
    handle.write('["not", "settings"]')
check("a settings file that holds no object is an error too", fr.main(), 1)
os.chmod(place, 0o000)                                                  # a folder that may not be entered
try:
    entered = os.access(fr.CONFIG, os.F_OK)
    check("a settings file in a folder that may not be entered is an error, not \"not set up\"", (fr.main(), entered), (1, False))
finally:
    os.chmod(place, 0o700)
fr.keep("http://127.0.0.1:9/x", "t" * 43, "123456")
check("the settings file is written whole, for its owner only",
      (json.load(open(fr.CONFIG)), oct(os.stat(fr.CONFIG).st_mode & 0o777), [name for name in os.listdir(place) if name != "remote.json"]),
      ({"url": "http://127.0.0.1:9/x", "token": "t" * 43, "code": "123456"}, "0o600", []))
fr.CONFIG = was_config

print("--- 2. what a command may be, and what a 'set' may carry ---")
check("ids and names that are not plain are dropped",
      fr.plain_commands([{"id": "a b", "name": "next"}, {"id": "x", "name": "Next"}, {"id": 5, "name": "next"},
                         {"id": "ok", "name": "next"}, "next", {"id": "\n", "name": "next"}, {"id": "nl\n", "name": "next"}]),
      [{"id": "ok", "name": "next"}])
poison = json.loads('{"id": "s1", "name": "set", "args": {"date": "year", "interval": 1e309, "fit": NaN, "night": {"deep": 1},'
                    ' "Order": "x", "orientation": "\\ud800", "brightness": "' + "x" * 500 + '", "big": ' + "9" * 400 + '}}')
check("only the plain settings of a set are kept", fr.plain_commands([poison]), [{"id": "s1", "name": "set", "args": {"date": "year"}}])
nested = json.loads('{"id": "s4", "name": "set", "args": {"night": {"start": "21:30", "end": "06:45"}, "range_years": [2019, 2021],'
                    ' "night_style": null, "deep": {"a": {"b": "c"}}, "list": [[1]], "long": ' + json.dumps(list(range(65))) + ','
                    ' "wide": ' + json.dumps({"k%d" % i: "v" for i in range(9)}) + ', "empty": {}, "Bad": {"start": "x"},'
                    ' "keys": {"Start": "21:00"}, "texts": {"start": "' + "x" * 81 + '"}}}')
check("a night as an object of short texts, a short list of plain values and null are kept; nothing deeper, longer or wider",
      fr.plain_commands([nested]),
      [{"id": "s4", "name": "set", "args": {"night": {"start": "21:30", "end": "06:45"}, "range_years": [2019, 2021], "night_style": None}}])
check("a set without anything to set, and args on another command",
      fr.plain_commands([{"id": "s2", "name": "set"}, {"id": "s3", "name": "set", "args": [1]}, {"id": "n1", "name": "next", "args": {"date": "year"}}]),
      [{"id": "s2", "name": "set", "args": {}}, {"id": "s3", "name": "set", "args": {}}, {"id": "n1", "name": "next"}])
client, folder = fresh()
app_says(client, folder)
turn(client, fetched=fr.plain_commands([poison, {"id": "n1", "name": "next"}]))
text = open(os.path.join(folder, "inbox.json")).read()
check("a set reaches the inbox with what it carries", inbox(folder)["commands"][0]["args"], {"date": "year"})
check("the inbox is strict JSON", ("Infinity" in text, "NaN" in text), (False, False))

print("--- 3. the client starts again: no command is carried over, and none comes back ---")
client, folder = fresh()
app_says(client, folder)
turn(client, fetched=fr.plain_commands([{"id": "s9", "name": "set", "args": {"interval": 30}}] + forty[:2]))
was = inbox(folder)
check("three commands lie in the inbox", [command["id"] for command in was["commands"]], ["s9", "c0", "c1"])
again, _ = fresh(folder=folder)                                         # a new process on the same folder
check("it takes up none of them", again.pending, [])
turn(again, fetched=fr.plain_commands([{"id": "s9", "name": "set", "args": {"interval": 30}}] + forty[:2]))   # the server hands them out again
now = inbox(folder)
check("the inbox is empty, under a new number, and none gets a fresh time", (now["commands"], now["seq"] > was["seq"]), ([], True))
check("they are written down as finished", [ident in json.load(open(os.path.join(folder, "client.json")))["finished"] for ident in ("s9", "c0", "c1")],
      [True, True, True])
third, _ = fresh(folder=folder)                                         # and once more
turn(third, fetched=fr.plain_commands(forty[:2]))
check("nor after a further restart", inbox(folder)["commands"], [])
stale = inbox(folder)
stale["commands"] = [{"id": "x1", "name": "next", "until": int("9" * 400)}, {"id": 7}, "next"]   # an inbox no client would write
json.dump(stale, open(os.path.join(folder, "inbox.json"), "w"))
odd, _ = fresh(folder=folder)
check("a number of four hundred digits and other nonsense in the inbox do not end a start", (odd.pending, "x1" in odd.finished), ([], True))

print("--- 4. a command leaves the inbox only after it was written down as finished ---")
client, folder_b = fresh()
app_says(client, folder_b)
turn(client, fetched=fr.plain_commands(forty[:2]))
os.rename(os.path.join(folder_b, "client.json"), os.path.join(folder_b, "client.away"))
os.mkdir(os.path.join(folder_b, "client.json"))                         # what is finished cannot be written down
app_says(client, folder_b, done=["c0", "c1"])                           # the slideshow has done both
turn(client)
check("while that cannot be written, they stay in the inbox", [command["id"] for command in inbox(folder_b)["commands"]], ["c0", "c1"])
os.rmdir(os.path.join(folder_b, "client.json"))
turn(client)
check("once it is written, they leave", (inbox(folder_b)["commands"], json.load(open(os.path.join(folder_b, "client.json")))["finished"][-2:]),
      ([], ["c0", "c1"]))

print("--- 4b. what the slideshow has done counts only for the server it was done for ---")
client, folder_c = fresh()
app_says(client, folder_c, done=["c0"], ignored=["interval"], server="server-old")   # ids of another server's commands
turn(client, fetched=fr.plain_commands(forty[:1]))                      # this server's own c0
check("this server's command of the same id is handed in all the same", [command["id"] for command in inbox(folder_c)["commands"]], ["c0"])
check("and nothing of the other server's is told to this one", (client.outgoing["done"], client.outgoing["ignored"]), ([], []))

print("--- 4c. what is finished is remembered for a time, not for a count ---")
client, folder_d = fresh()
many = [{"id": "m%d" % n, "name": "next"} for n in range(304)]
for start in range(0, 304, 16):                                         # three hundred and four commands, done as fast as they come
    turn(client, fetched=fr.plain_commands(many[start:start + 16]))
    app_says(client, folder_d, done=[command["id"] for command in many[start:start + 16]])
    turn(client)
check("all of them are remembered, the first as well", (len(client.finished), "m0" in client.finished), (304, True))
turn(client, fetched=fr.plain_commands(many[:1] + many[150:151]))       # the server hands two of them out again
check("none of them gets in again", inbox(folder_d)["commands"], [])
again, _ = fresh(folder=folder_d)
check("nor after a restart, where all are remembered afresh", (len(again.finished), "m0" in again.finished), (304, True))

was = fr.MOST_REMEMBERED, fr.REMEMBER
fr.MOST_REMEMBERED, fr.REMEMBER = 20, 0.6
client, folder_e = fresh()
app_says(client, folder_e)
turn(client, fetched=fr.plain_commands(many[:16]))
app_says(client, folder_e, done=[command["id"] for command in many[:16]])
turn(client, fetched=fr.plain_commands(many[16:32]))
check("with room to remember twenty, sixteen are finished and four more are taken in",
      (len(client.finished), [command["id"] for command in inbox(folder_e)["commands"]]), (16, ["m16", "m17", "m18", "m19"]))
app_says(client, folder_e, done=[command["id"] for command in many[16:20]])
turn(client, fetched=fr.plain_commands(many[20:22]))
check("while that memory is full nothing is taken in, and nothing is forgotten for it",
      (inbox(folder_e)["commands"], len(client.finished), "m20" in client.finished, "m0" in client.finished), ([], 20, False, True))
time.sleep(0.7)
turn(client, fetched=fr.plain_commands(many[20:22]))                    # the server hands them out again, as it does while they are good
check("once the time to remember has passed, the next ones get in",
      ([command["id"] for command in inbox(folder_e)["commands"]], "m0" in client.finished), (["m20", "m21"], False))
fr.MOST_REMEMBERED, fr.REMEMBER = was
check("the time to remember covers the server's thirty seconds and an answer on its way",
      fr.REMEMBER >= fr.SERVER_KEEPS + 2 * fr.ASK_PATIENCE, True)

print("--- 4d. a sleeping tablet: a command's time counts from its first arrival, sleep included ---")


class Clocks:
    """The boot clock (sleep included) and the awake clock, as the test sets them."""

    def __init__(self, boot, awake):
        self.boot, self.up = boot, awake

    def sleep(self, seconds):
        self.boot += seconds

    def wait(self, seconds):
        self.boot += seconds
        self.up += seconds


real_clock, real_awake, real_boot_id = fr.clock, fr.awake, fr.boot_id
clocks = Clocks(100.0, 50.0)
fr.clock, fr.awake = (lambda: clocks.boot), (lambda: clocks.up)
try:
    # S1
    client, folder_s = fresh()
    app_says(client, folder_s)
    clocks.wait(0.5)
    turn(client, fetched=[{"id": "s1", "name": "next", "arrived": 100.0}])
    check("S1: taken in half a second after it arrived, good until its arrival plus twenty", inbox(folder_s)["commands"][0]["by"], 120.0)

    # S2
    clocks = Clocks(100.0, 50.0)
    client, folder_s = fresh()
    app_says(client, folder_s)
    turn(client)                                                        # a clean first write of client.json
    clocks.sleep(300)                                                   # the answer came at 100, the tablet slept
    turn(client, fetched=[{"id": "s2", "name": "next", "arrived": 100.0}])
    on_disk = json.load(open(os.path.join(folder_s, "client.json")))
    check("S2: stale after a sleep: not in the inbox, written down as finished on disk",
          (inbox(folder_s)["commands"], "s2" in on_disk["finished"]), ([], True))
    again, _ = fresh(folder=folder_s)
    clocks.wait(0.2)
    turn(again, fetched=[{"id": "s2", "name": "next", "arrived": clocks.boot}])   # the server hands it out again
    check("S2: a new process, given the same id with a new arrival, does not take it", inbox(folder_s)["commands"], [])

    # S5
    clocks = Clocks(100.0, 50.0)
    client, folder_s = fresh()
    app_says(client, folder_s)
    full = [{"id": "f%d" % n, "name": "next", "arrived": 100.0} for n in range(16)]
    turn(client, fetched=full + [{"id": "late", "name": "next", "arrived": 100.0}])
    check("S5: with the inbox full the seventeenth waits, its first arrival noted",
          ("late" in [c["id"] for c in inbox(folder_s)["commands"]], client.first.get("late")), (False, 100.0))
    app_says(client, folder_s, done=[c["id"] for c in full])
    turn(client)                                                        # the sixteen leave the inbox; all is written down
    clocks.sleep(25)                                                    # twenty-five seconds asleep
    turn(client, fetched=[{"id": "late", "name": "next", "arrived": clocks.boot}])   # handed out again, by an answer without sleep
    check("S5: the later copy keeps the first arrival: past its time, not taken",
          ("late" in [c["id"] for c in inbox(folder_s)["commands"]], "late" in client.finished), (False, True))
    check("S5: ... and it is written down as finished on disk",
          "late" in json.load(open(os.path.join(folder_s, "client.json")))["finished"], True)

    clocks = Clocks(100.0, 50.0)
    client, folder_s = fresh()
    app_says(client, folder_s)
    turn(client, fetched=full + [{"id": "w17", "name": "next", "arrived": 100.0}, {"id": "w18", "name": "prev", "arrived": 100.0}])
    check("S5c: of eighteen, the two that wait both have their first arrival noted",
          (client.first.get("w17"), client.first.get("w18")), (100.0, 100.0))
    app_says(client, folder_s, done=[c["id"] for c in full])
    turn(client)
    clocks.sleep(25)
    again, _ = fresh(folder=folder_s)                                   # and the client starts again
    app_says(again, folder_s)
    turn(again, fetched=[{"id": "w17", "name": "next", "arrived": clocks.boot}, {"id": "w18", "name": "prev", "arrived": clocks.boot}])
    check("S5c: after the sleep and a restart, neither gets new time: both finished, none in the inbox",
          (inbox(folder_s)["commands"], "w17" in again.finished, "w18" in again.finished), ([], True, True))

    clocks = Clocks(100.0, 50.0)
    client, folder_s = fresh()
    app_says(client, folder_s)
    turn(client, fetched=full + [{"id": "late", "name": "next", "arrived": 100.0}])
    clocks.sleep(25)
    again, _ = fresh(folder=folder_s)                                   # the client starts again, the tablet has not
    app_says(again, folder_s)
    turn(again, fetched=[{"id": "late", "name": "next", "arrived": clocks.boot}])
    check("S5: the first arrival is kept over a restart of the client: the copy is past its time, not taken",
          ("late" in [c["id"] for c in inbox(folder_s)["commands"]], again.first.get("late")), (False, 100.0))
    check("S5: ... and the copy is finished", "late" in again.finished, True)

    clocks = Clocks(100.0, 50.0)
    client, folder_s = fresh()
    app_says(client, folder_s)
    turn(client, fetched=full + [{"id": "late", "name": "next", "arrived": 100.0}])
    fr.boot_id = lambda: "another-start"
    clocks = Clocks(150.0, 150.0)                                       # the tablet started anew and has run for 150 s
    other, _ = fresh(folder=folder_s)
    check("S5: after a new start of the tablet the first arrivals are not taken over", other.first, {})
    fr.boot_id = real_boot_id

    # S3 and S4: the question for commands


    class Asleep:
        """A wire whose question for commands takes `took` seconds awake and `slept` seconds asleep, once."""

        def __init__(self, took, slept):
            self.took, self.slept, self.done = took, slept, False

        def commands(self):
            if self.done:
                time.sleep(3600)
            self.done = True
            clocks.wait(self.took)
            clocks.sleep(self.slept)
            return stamped({"commands": [{"id": "q", "name": "next"}]})


    def heard(took, slept):
        global clocks
        clocks = Clocks(100.0, 50.0)
        listener = fr.Client(Asleep(took, slept), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
        threading.Thread(target=listener.listen, daemon=True).start()
        time.sleep(0.6)
        with listener.lock:
            return [(command["id"], command["arrived"]) for command in listener.fetched]


    check("S3: an answer during which the tablet slept 300 s is thrown away", heard(1, 300), [])
    check("S3: 0.9 s of sleep inside the question is let through", heard(31, 0.9), [("q", 131.9)])
    check("S3: 1.1 s is not", heard(31, 1.1), [])
    check("S4: a question of 30 s without sleep: its commands, stamped with the arrival", heard(30, 0), [("q", 130.0)])
    check("S4: an answer later than the question's deadline (a race with it) is thrown away",
          heard(2 * fr.ASK_PATIENCE + 1, 0), [])

    after = {"on": False}


    def slow_reading(read):
        """After the answer: two seconds pass, awake, before every reading of either clock."""
        def reading():
            if after["on"]:
                clocks.wait(2)
            return read()
        return reading


    class Slept2:
        def __init__(self):
            self.done = False

        def commands(self):
            if self.done:
                time.sleep(3600)
            self.done = True
            clocks.wait(1)
            clocks.sleep(2)
            after["on"] = True
            return stamped({"commands": [{"id": "q", "name": "next"}]})


    clocks = Clocks(100.0, 50.0)
    fr.clock, fr.awake = slow_reading(lambda: clocks.boot), slow_reading(lambda: clocks.up)
    listener = fr.Client(Slept2(), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
    threading.Thread(target=listener.listen, daemon=True).start()
    time.sleep(0.6)
    after["on"] = False
    with listener.lock:
        slow_fetched = list(listener.fetched)
    fr.clock, fr.awake = (lambda: clocks.boot), (lambda: clocks.up)
    check("S3c: 2 s of sleep inside the question, and time lost between the readings after it: still thrown away", slow_fetched, [])


    class OnceAtOnce:
        def __init__(self):
            self.done = False

        def commands(self):
            if self.done:
                time.sleep(3600)
            self.done = True
            return stamped({"commands": [{"id": "d", "name": "next"}]})


    clocks = Clocks(100.0, 50.0)
    listener = fr.Client(OnceAtOnce(), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
    held_up = listener.fine


    def fine_but_slow(what):
        clocks.wait(25)                                                 # 25 s awake before this thread gets on
        held_up(what)


    listener.fine = fine_but_slow
    threading.Thread(target=listener.listen, daemon=True).start()
    time.sleep(0.6)
    with listener.lock:
        delayed = [(command["id"], command["arrived"]) for command in listener.fetched]
    check("S4b: an answer that came in at 100, taken up by its thread 25 s later, keeps the arrival 100", delayed, [("d", 100.0)])
    clocks = Clocks(100.0, 50.0)
    client, folder_s = fresh()
    app_says(client, folder_s)
    turn(client, fetched=[{"id": "floor", "name": "next", "arrived": 100.0006}])
    check("S1: by is rounded down to the millisecond, never up", inbox(folder_s)["commands"][0]["by"], 120.0)


    class TwoAnswers:
        """Two answers with the same command, each at once; then no more."""

        def __init__(self):
            self.count = 0

        def commands(self):
            self.count += 1
            if self.count > 2:
                time.sleep(3600)
            return stamped({"commands": [{"id": "q", "name": "next"}]})


    clocks = Clocks(100.0, 50.0)
    listener = fr.Client(TwoAnswers(), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
    threading.Thread(target=listener.listen, daemon=True).start()
    time.sleep(0.3)                                                     # the first answer is in; listen() pauses a second
    clocks.sleep(25)                                                    # the tablet sleeps between the two questions
    time.sleep(1.3)                                                     # the second answer is in; run() took neither
    with listener.lock:
        kept_arrival = [(command["id"], command["arrived"]) for command in listener.fetched]
    check("S5b: the second question saw no sleep", listener.wire.count, 2)
    check("S5b: a later answer that replaces one not yet taken in keeps the first arrival", kept_arrival, [("q", 100.0)])
finally:
    fr.clock, fr.awake, fr.boot_id = real_clock, real_awake, real_boot_id

print("--- 5. named for another server or token: nothing of the old one is used ---")
other, _ = fresh(folder=folder, identity="server-b")
check("no list of finished commands, none from the inbox", (list(other.finished), other.pending), ([], []))
check("its own count goes on", other.seq >= third.seq, True)

print("--- 6. a write that fails is tried again, and the count moves only with the file ---")
client, folder = fresh()
os.chmod(folder, 0o500)
client.turn()
check("no inbox while the folder cannot be written", (os.path.exists(os.path.join(folder, "inbox.json")), client.seq), (False, 0))
os.chmod(folder, 0o700)
client.turn()
check("written with the next turn, and the count moved once", (inbox(folder)["seq"], client.seq), (1, 1))

print("--- 7. reports: how the frame stands, whole, one at a time ---")
client, folder = fresh()
turn(client)
check("nothing is told before the slideshow has written", client.outgoing, None)
app_says(client, folder, {"interval": 60})
turn(client)
view = client.outgoing
check("the first look is told, with settings and what the frame can do",
      (view["settings"], view["capabilities"]["commands"][-1], sorted(view)),
      ({"interval": 60}, "set", ["battery", "capabilities", "done", "held", "ignored", "next_at", "night_until", "photo", "playing", "position", "release", "screen", "settings"]))
check("nothing in it speaks of counts or of who wins", [name for name in ("changed", "base_rev", "initial", "settings_rev") if name in view], [])
app_says(client, folder, {"interval": 30})                              # changed at the frame meanwhile
turn(client)
check("no second report while the first is on its way", (client.awaiting, client.outgoing is view), (True, True))
answer_report(client, {"api": 1})
turn(client)
check("then the new state goes up", client.outgoing["settings"], {"interval": 30})
answer_report(client, None)                                             # this one fails
turn(client)
check("a report that failed is prepared again from how the frame stands now", client.outgoing["settings"], {"interval": 30})
answer_report(client, {})
turn(client)
check("then nothing more goes up", (client.outgoing, client.awaiting), (None, False))
check("the report says when the photo came, when the next comes, how the screen is lit and when the night ends",
      (client.told["photo"].get("shown_at"), client.told.get("next_at"), client.told.get("screen"), client.told.get("night_until")),
      (1764712800, 1764712920, "dim", 1764741600))
check("nothing holds the frame: held is told as null", ("held" in client.told, client.told["held"]), (True, None))
app_says(client, folder, {"interval": 30}, held="battery")
turn(client)
check("\"Bitte laden\" begins: told at once, not held back like a new photo", (client.outgoing or {}).get("held"), "battery")
answer_report(client, {})
turn(client)
app_says(client, folder, {"interval": 30}, held="night")
turn(client)
check("a dark night: told as night", (client.outgoing or {}).get("held"), "night")
answer_report(client, {})
turn(client)
app_says(client, folder, {"interval": 30}, held="sleepy")
turn(client)
check("a value this client does not know is told as null", ((client.outgoing or {}).get("held", "missing")), None)
answer_report(client, {})
turn(client)
app_says(client, folder, {"interval": 30}, photo="p2")
turn(client)
check("a new photo alone waits a moment", client.outgoing, None)
client.told_at -= fr.PHOTO_GAP + 1
turn(client)
check("and is told then", client.outgoing["photo"]["id"], "p2")
answer_report(client, {})
turn(client)
client.told_at -= fr.SAY_AGAIN + 1
turn(client)
check("now and then the frame says how it stands, changed or not", client.outgoing is not None, True)
sent = fr.Wire("http://x", "t")
sent.call = lambda method, path, body: (200, body)
check("the report speaks the server's words",
      (lambda told: (told["position"], told["battery"]))(sent.report({"position": {"index": 2, "of": 9}, "battery": {"percent": 80, "state": "charging"}})),
      ({"index": 2, "total": 9}, {"pct": 80, "charging": True}))

auto_client, auto_folder = fresh()
auto_settings = {"brightness": 0.63, "brightness_auto": True}
auto_choices = {"brightness": {"from": 0, "to": 1}, "brightness_auto": [False, True]}
app_says(auto_client, auto_folder, auto_settings, choices=auto_choices)
turn(auto_client)
check("automatic brightness availability and current brightness pass through the existing contract",
      (auto_client.outgoing["settings"], auto_client.outgoing["capabilities"]["settings"]),
      (auto_settings, auto_choices))
check("the wire preserves the advertised automatic brightness setting",
      sent.report(auto_client.outgoing)["settings"], auto_settings)

print("--- 8. what is logged about an error never is the error's own text; whole-text checks ---")
check("an error with a header in its text", fr.reason(ValueError("Invalid header value b'Bearer secret\\nx'")), "no answer (ValueError)")
check("a refusal by the server", fr.reason(fr.Refusal(401, "unauthorized")), "the server answers 401 (unauthorized)")
check("connection refused", fr.reason(ConnectionRefusedError(errno.ECONNREFUSED, "whatever the library says")),
      "no answer (%s)" % os.strerror(errno.ECONNREFUSED))
check("a token with a line break, inside or at its end, is no token",
      [bool(fr.TOKEN.fullmatch(token)) for token in ("abc\ndef", "abcdef\n", "abc def", "", "abcdef")],
      [False, False, False, False, True])
check("a code is six digits and nothing else", [bool(fr.CODE.fullmatch(code)) for code in ("482913", "482913\n", "48291", "4829134")],
      [True, False, False, False])


def served(script):
    """A socket that plays a server after `script`, a function of the connection; its port."""
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)

    def serve():
        connection, _ = listener.accept()
        try:
            connection.recv(65536)
            script(connection)
        except OSError:
            pass
        finally:
            connection.close()
            listener.close()

    threading.Thread(target=serve, daemon=True).start()
    return listener.getsockname()[1]


def trickle(connection, text, every=0.3):
    for letter in text:
        connection.sendall(letter.encode())
        time.sleep(every)


def timed(port, patience=1.0):
    began = time.monotonic()
    try:
        result = fr.Wire("http://127.0.0.1:%d/base" % port, "token").call("GET", "/commands", patience=patience)
    except Exception as error:
        result = fr.reason(error)
    return result, round(time.monotonic() - began, 1)


print("--- 9. the deadline holds for headers, a body and an error's body alike ---")
body = b'{"api": 1}'
result, took = timed(served(lambda c: c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 10\r\n\r\n" + body)))
check("a quick answer is taken", result, (200, {"api": 1}))
result, took = timed(served(lambda c: trickle(c, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" + "X-Pad: y\r\n" * 40)))
check("headers that trickle", (result, took <= 2.6), ("the answer takes too long", True))
result, took = timed(served(lambda c: (c.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 400\r\n\r\n"), trickle(c, "{" + " " * 398))))
check("a body that trickles", (result, took <= 2.6), ("the answer takes too long", True))
result, took = timed(served(lambda c: (c.sendall(b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n"), trickle(c, "{" + " " * 398))))
check("a body that trickles on a connection the server will close", (result, took <= 2.6), ("the answer takes too long", True))
result, took = timed(served(lambda c: (c.sendall(b"HTTP/1.0 200 OK\r\n\r\n"), trickle(c, "{" + " " * 398))))
check("the same in the older form of the talk", (result, took <= 2.6), ("the answer takes too long", True))
result, took = timed(served(lambda c: (c.sendall(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 400\r\n\r\n"), trickle(c, "{" + " " * 398))))
check("an error's body that trickles", (result, took <= 2.6), ("the answer takes too long", True))
told = b'{"error": "a sentence, however long", "code": "unauthorized"}'
result, took = timed(served(lambda c: c.sendall(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: %d\r\n\r\n" % len(told) + told)))
check("an error's word is read from its code", result, "the server answers 401 (unauthorized)")
result, took = timed(served(lambda c: c.sendall(b"HTTP/1.1 302 Found\r\nLocation: http://elsewhere.invalid/\r\nContent-Length: 0\r\n\r\n")))
check("an answer that points elsewhere is not followed", result, "the server answers 302")
result, took = timed(served(lambda c: time.sleep(3)))
check("no word at all ends with the patience", (result, took <= 1.6), ("no answer (TimeoutError)", True))
readings, real_clock2, real_awake2 = [], fr.clock, fr.awake
fr.awake = lambda: (readings.append("awake"), 7.0)[1]
fr.clock = lambda: (readings.append("boot"), 9.0)[1]
try:
    port = served(lambda c: c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"))
    stamped_answer = fr.Wire("http://127.0.0.1:%d/base" % port, "token").commands()
finally:
    fr.clock, fr.awake = real_clock2, real_awake2
check("the thread that received the answer stamps it: the awake clock first, then the boot clock",
      (stamped_answer, readings), (({}, 7.0, 9.0), ["awake", "boot"]))
clocks_d = {"boot": 100.0, "up": 50.0}
real_clock3, real_awake3, real_loads = fr.clock, fr.awake, fr.json.loads
fr.clock, fr.awake = (lambda: clocks_d["boot"]), (lambda: clocks_d["up"])


def slow_loads(text, *rest, **named):
    clocks_d["boot"] += 25                                              # 25 s pass, awake, while the answer is decoded
    clocks_d["up"] += 25
    return real_loads(text, *rest, **named)


fr.json.loads = slow_loads
try:
    port = served(lambda c: c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"))
    decoded_late = fr.Wire("http://127.0.0.1:%d/base" % port, "token").commands()
finally:
    fr.clock, fr.awake, fr.json.loads = real_clock3, real_awake3, real_loads
check("the stamp is taken when the last byte is read, not after decoding (25 s spent decoding)", decoded_late, ({}, 50.0, 100.0))

clocks_d = {"boot": 100.0, "up": 50.0}
real_close = fr.http.client.HTTPResponse._close_conn
fr.clock, fr.awake = (lambda: clocks_d["boot"]), (lambda: clocks_d["up"])


def slow_close(response):
    clocks_d["boot"] += 25                                              # 25 s pass, awake, inside the library's own closing
    clocks_d["up"] += 25
    real_close(response)


fr.http.client.HTTPResponse._close_conn = slow_close
try:
    port = served(lambda c: c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"))
    closed_late = fr.Wire("http://127.0.0.1:%d/base" % port, "token").commands()
    clocks_d.update(boot=100.0, up=50.0)                                # the clocks start again for the second answer
    port = served(lambda c: c.sendall(b"HTTP/1.0 200 OK\r\nContent-Type: application/json\r\n\r\n{}"))
    ended_by_close = fr.Wire("http://127.0.0.1:%d/base" % port, "token").commands()
finally:
    fr.http.client.HTTPResponse._close_conn = real_close
    fr.clock, fr.awake, fr.json.loads = real_clock3, real_awake3, real_loads
check("the stamp comes before the library's own closing of the response (25 s spent closing)", closed_late, ({}, 50.0, 100.0))
check("a body that ends with the connection is stamped right after the read, before the closing", ended_by_close, ({}, 50.0, 100.0))
stuck = fr.Wire("http://127.0.0.1:9/base", "token")
stuck.exchange = lambda *arguments: time.sleep(10)                      # held before there is any socket, as by a name that does not resolve
began = time.monotonic()
try:
    result = stuck.call("GET", "/commands", patience=0.5)
except Exception as error:
    result = fr.reason(error)
check("held before any connection exists, the caller goes on at the deadline", (result, time.monotonic() - began <= 1.3),
      ("the answer takes too long", True))


print("--- 10. an exchange that was given up sends nothing, and no second one of its kind is begun meanwhile ---")
got = []                                                                # what each connection sent first


def answering():
    """A server that takes every connection, notes what it sent, and answers a request with {}."""
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(8)

    def serve():
        while True:
            try:
                connection, _ = listener.accept()
            except OSError:
                return
            connection.settimeout(3)
            try:
                data = connection.recv(65536)
                got.append(data.split(b" HTTP/")[0])
                if data:
                    connection.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}")
            except OSError:
                got.append(b"(nothing)")
            finally:
                connection.close()

    threading.Thread(target=serve, daemon=True).start()
    return listener


def tried(wire, method, path, body=None, patience=0.5):
    began = time.monotonic()
    try:
        result = wire.call(method, path, body, patience=patience)[0]
    except Exception as error:
        result = fr.reason(error)
    return result, round(time.monotonic() - began, 1)


listener = answering()
wire = fr.Wire("http://127.0.0.1:%d/base" % listener.getsockname()[1], "token")
real = fr.http.client.HTTPConnection.connect


def slow(self):
    time.sleep(1.6)                                                     # as when the server is slow to be found
    real(self)


fr.http.client.HTTPConnection.connect = slow
result, took = tried(wire, "POST", "/state", {"old": True})
check("held while connecting, the caller goes on at the deadline", (result, took), ("the answer takes too long", 1.0))
fr.http.client.HTTPConnection.connect = real
result, took = tried(wire, "POST", "/state", {"new": True})
check("no new exchange of that kind is begun while the old one is held", (result, took), ("an earlier try is still held", 0.0))
check("one of another kind is", tried(wire, "GET", "/commands?wait=30")[0], 200)
time.sleep(1.0)                                                         # the old one comes through connecting, and is over
check("the one given up has sent nothing", [what for what in got if b"/state" in what], [])
check("after it is over, that kind is begun again", tried(wire, "POST", "/state", {"new": True})[0], 200)
time.sleep(0.2)
check("the server saw the question for commands, one connection without a word, and the new report",
      got, [b"GET /base/commands?wait=30", b"", b"POST /base/state"])
check("nothing is left held", wire.given_up, set())
listener.close()

print("--- 10. the inbox tells since when the server has not answered ---")
c10, f10 = fresh()
c10.publish()
inbox10 = json.load(open(os.path.join(f10, "inbox.json")))
check("at first: away 0", inbox10.get("away"), 0)
before10 = int(time.time())
c10.grumble("commands", ConnectionRefusedError(111, "refused"))
c10.publish()
inbox10 = json.load(open(os.path.join(f10, "inbox.json")))
check("the server not answering: the inbox is written anew with since when", (inbox10.get("away", 0) >= before10, inbox10.get("seq")), (True, 2))
first10 = inbox10["away"]
c10.grumble("commands", ConnectionRefusedError(111, "refused"))
c10.publish()
check("still not answering: the time stays the first one, no new inbox", (json.load(open(os.path.join(f10, "inbox.json")))["away"], json.load(open(os.path.join(f10, "inbox.json")))["seq"]), (first10, 2))
c10.grumble("files", OSError(28, "no space"))
c10.publish()
check("trouble of another kind is not the server's", json.load(open(os.path.join(f10, "inbox.json")))["away"], first10)
c10.fine("commands")
c10.publish()
check("answering again: away 0 at once", json.load(open(os.path.join(f10, "inbox.json")))["away"], 0)

print("--- 11. photos left out: the slideshow's requests go up one at a time, the server's lists come down ---")
G1, G2, G3 = "0D6F3C1E-8B5A-4E7B-9C2D-1A2B3C4D5E6F", "7A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D", "C0FFEE00-1111-4222-8333-444455556666"


class HideWire:
    """A wire whose hide requests get these outcomes in turn: an answer, or an error to raise. It notes each request."""

    def __init__(self, *outcomes):
        self.outcomes, self.sent = list(outcomes), []

    def hide(self, photo, scope, on):
        self.sent.append((photo, scope, on))
        outcome = self.outcomes.pop(0) if self.outcomes else {"ok": True}
        if isinstance(outcome, BaseException):
            raise outcome
        return outcome


def answer_hide(client):
    """talk() sends the hide request that is waiting, and hands back how it went; the request, or None if none waited."""
    with client.lock:
        entry, client.hide_out = client.hide_out, None
    if entry is None:
        return None
    outcome, _ = client.send_hide(entry)
    with client.lock:
        client.hide_heard.append((entry["id"], outcome, fr.clock()))
    return entry


def lists_come(client, rev, asked=None, everywhere=(), here=()):
    """The long poll brings the server's lists, for a question asked just now or at `asked`."""
    with client.lock:
        client.hidden_heard.append(({"rev": rev, "all": list(everywhere), "device": list(here)},
                                    fr.clock() if asked is None else asked))


def kept_done(folder):
    return json.load(open(os.path.join(folder, "client.json"))).get("hides_done")


h1 = {"id": "h1", "photo": G1, "scope": "all", "on": True}
h2 = {"id": "h2", "photo": G1, "scope": "all", "on": False}
h3 = {"id": "h3", "photo": G2, "scope": "device", "on": True}
calls = []
wire11 = fr.Wire("http://127.0.0.1:9/api/v2/clients/frame", "token")
wire11.call = lambda method, path, body, patience=20.0, stamps=None: (calls.append((method, path, body)), (200, {"ok": True, "photo": body["photo"], "scope": body["scope"]}))[1]
wire11.hide(G1, "all", True)
wire11.hide(G2, "device", False)
check("H1: a hide goes up as POST /hide, a show-again as POST /unhide, with the photo and where",
      calls, [("POST", "/hide", {"photo": G1, "scope": "all"}), ("POST", "/unhide", {"photo": G2, "scope": "device"})])
wire11.call = lambda method, path, body, patience=20.0, stamps=None: (200, {})
try:
    wire11.hide(G1, "all", True)
    result = "taken"
except Exception as error:
    result = fr.reason(error)
check("H1: an answer of 200 without ok: true is not taken as done", result, "the server does not say it has the request")
outcomes11 = []
for head, body11 in ((b"HTTP/1.1 200 OK", b'{"ok": true, "photo": "%s", "scope": "all"}' % G1.encode()),
                     (b"HTTP/1.1 400 Bad Request", b'{"error": "no photo given", "code": "bad_request"}'),
                     (b"HTTP/1.1 503 Service Unavailable", b'{"error": "later", "code": "unavailable"}'),
                     (b"HTTP/1.1 404 Not Found", b'{"error": "no such route", "code": "not_found"}')):
    port = served(lambda c, head=head, body11=body11: c.sendall(head + b"\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n" % len(body11) + body11))
    probe = fr.Client(fr.Wire("http://127.0.0.1:%d/base" % port, "token"), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
    outcomes11.append(probe.send_hide(h1)[0])
probe = fr.Client(fr.Wire("http://127.0.0.1:9/base", "token"), tempfile.mkdtemp(prefix="remote-unit-"), "server-a")
outcomes11.append(probe.send_hide(h1)[0])                               # nothing listens there
check("H1: over the wire: 200 is done, 400 is dropped; 503, 404 and no server at all are tried again",
      outcomes11, ["done", "drop", "again", "again", "again"])

client, folder = fresh()
client.wire = HideWire()
app_says(client, folder, hide_queue=[h1, h2, h3])
turn(client)
check("H2: the oldest request is handed to talk(), one at a time", (client.hide_out, client.hide_busy), (h1, "h1"))
turn(client)
check("H2: no second one while the first is on its way", client.hide_out, h1)
before11 = fr.clock() - 1                                               # a question asked before h1 was answered
answer_hide(client)
turn(client)
check("D1: a hide taken is written down at once, not sent again, but not told before lists from after it come",
      (inbox(client.folder)["hide_done"], kept_done(client.folder), (client.hide_out or {}).get("id")), ([], ["h1"], "h2"))
lists_come(client, 1, asked=before11)
turn(client)
check("D2: lists for a question asked before the hide was answered do not tell it (they are taken all the same)",
      (inbox(client.folder)["hide_done"], inbox(client.folder)["hidden"]["rev"]), ([], 1))
lists_come(client, 2)
turn(client)
check("D3: lists for a question asked after it tell it, and the same inbox carries them",
      (inbox(client.folder)["hide_done"], inbox(client.folder)["hidden"]["rev"]), (["h1"], 2))
client.wire = HideWire(ConnectionRefusedError(errno.ECONNREFUSED, "refused"))
answer_hide(client)
turn(client)
check("H4: a request that met no server is not done and not lost: handed again",
      (client.hides_done, (client.hide_out or {}).get("id")), (["h1"], "h2"))
client.wire = HideWire(fr.Refusal(503, "unavailable"))
answer_hide(client)
turn(client)
check("H4: nor one the server could not take now (503)", (client.hides_done, (client.hide_out or {}).get("id")), (["h1"], "h2"))
client.wire = HideWire({"ok": True})
answer_hide(client)
lists_come(client, 3)                                                   # in the same turn, for a question asked after it
turn(client)
check("H4: taken at the next try; lists from after it in the same turn tell it at once",
      (inbox(client.folder)["hide_done"], client.wire.sent), (["h1", "h2"], [(G1, "all", False)]))
client.wire = HideWire(fr.Refusal(400, "bad_request"))
answer_hide(client)
turn(client)
check("H5: one the server refuses with 400 is dropped: not sent again", (client.hides_done, client.hide_out, client.hide_busy),
      (["h1", "h2", "h3"], None, None))
answer_report(client, {"hidden": {"rev": 4, "all": [], "device": []}}, asked=before11)   # the report sent at the start, answered now
turn(client)
check("D4: lists in the answer to a report sent before it do not tell it; a report goes up at once all the same, unchanged",
      (inbox(client.folder)["hide_done"], inbox(client.folder)["hidden"]["rev"], client.outgoing is not None and client.outgoing == client.told),
      (["h1", "h2"], 4, True))
answer_report(client, {"hidden": {"rev": 4, "all": [], "device": []}})   # that report, sent after it: the same revision
turn(client)
check("D4: lists in its answer tell it, even under the same revision", inbox(client.folder)["hide_done"], ["h1", "h2", "h3"])
seq_before = inbox(client.folder)["seq"]
app_says(client, folder, hide_queue=[h3])                               # the slideshow has dropped h1 and h2
turn(client)
check("H6: the inbox tells only what the slideshow still lists", (inbox(client.folder)["hide_done"], inbox(client.folder)["seq"] > seq_before), (["h3"], True))
again11 = fr.Client(HideWire(), folder, "server-a")                       # the client starts again; the slideshow lists h3 still
again11.look()
again11.turn()
check("H7: after a restart nothing taken is sent again; it waits for lists from after the start",
      (again11.hide_out, again11.hide_busy, inbox(folder)["hide_done"]), (None, None, []))
lists_come(again11, 5)
again11.turn()
check("H7: ... and is told with them", inbox(folder)["hide_done"], ["h3"])
other11 = fr.Client(HideWire(), folder, "server-b")                       # another server: it has heard of none of them
other11.look()
other11.turn()
check("H7: another server has taken none of them", (other11.hides_done, (other11.hide_out or {}).get("id")), ([], "h3"))

class PollBeforeHide:
    """A wire whose question for commands is out before the hide request is
    sent, and is answered only after the server took it: with lists it made before."""

    def __init__(self):
        self.out, self.go, self.count = threading.Event(), threading.Event(), 0

    def commands(self):
        self.count += 1
        if self.count > 1:
            time.sleep(3600)
        self.out.set()
        self.go.wait(10)
        return stamped({"commands": [], "hidden": {"rev": 30, "all": [], "device": []}})

    def hide(self, photo, scope, on):
        return {"ok": True}


client, folder = fresh()
client.wire = PollBeforeHide()
app_says(client, folder, hide_queue=[h1])
threading.Thread(target=client.listen, daemon=True).start()
client.wire.out.wait(5)                                                 # the question is out
turn(client)
answer_hide(client)                                                     # the server takes h1
client.wire.go.set()                                                    # the answer to the question, made before, comes in now
time.sleep(0.5)
turn(client)
check("D6: lists of a long poll asked before the hide was taken and arriving after it do not tell it (they are taken)",
      (inbox(folder)["hide_done"], inbox(folder)["hidden"]["rev"]), ([], 30))

client, folder = fresh()                                                # a server that sends no lists
client.wire = HideWire()
app_says(client, folder, hide_queue=[h1])
turn(client)
answer_hide(client)
real_clock11 = fr.clock
try:
    fr.clock = lambda: real_clock11() + fr.HIDE_SETTLE - 1
    turn(client)
    early = inbox(folder)["hide_done"]
    fr.clock = lambda: real_clock11() + fr.HIDE_SETTLE + 1
    turn(client)
    late = inbox(folder)["hide_done"]
finally:
    fr.clock = real_clock11
check("D5: with no lists at all, a request taken is told after a minute, not before", (early, late), ([], ["h1"]))

check("H8: the memory of what was taken holds more than the slideshow lists at once", fr.HIDES_REMEMBERED >= fr.MOST_HIDES, True)
fr.HIDES_REMEMBERED, was = 3, fr.HIDES_REMEMBERED
client, folder = fresh()
client.wire = HideWire()
many11 = [{"id": "m%d" % n, "photo": G1, "scope": "device", "on": n % 2 == 0} for n in range(5)]
left11 = list(many11)
for n in range(6):
    app_says(client, folder, hide_queue=left11)
    turn(client)
    answer_hide(client)
    lists_come(client, 10 + n)
    left11 = [entry for entry in left11 if entry["id"] not in inbox(folder)["hide_done"]]     # the slideshow drops what the inbox says
turn(client)
fr.HIDES_REMEMBERED = was
check("H8: what is remembered is bounded, the newest kept; each request sent once, in order",
      (client.hides_done, [on for _, _, on in client.wire.sent], [entry["id"] for entry in left11]),
      (["m2", "m3", "m4"], [True, False, True, False, True], []))

client, folder = fresh()


class Talker:
    """A wire for talk() in its own thread: reports answer at once, hide requests are noted."""

    def __init__(self):
        self.sent, self.reports = [], 0

    def report(self, body):
        self.reports += 1
        return {}

    def hide(self, photo, scope, on):
        self.sent.append((photo, scope, on))
        return {"ok": True}


client.wire = Talker()
app_says(client, folder, hide_queue=[h1, h2, h3])
threading.Thread(target=client.talk, daemon=True).start()
for n in range(16):
    turn(client)
    time.sleep(0.3)
    lists_come(client, 20 + n)                                          # the long poll, woken by each change
check("H9: talk() sends the requests in order beside the reports, and all are told done",
      (client.wire.sent, client.wire.reports >= 1, inbox(folder)["hide_done"]),
      ([(G1, "all", True), (G1, "all", False), (G2, "device", True)], True, ["h1", "h2", "h3"]))

print("--- 11b. what a hide request and the server's lists may be ---")
bad_queue = [h1, {"id": "a b", "photo": G1, "scope": "all", "on": True}, {"id": "x1", "photo": "../../etc/passwd", "scope": "all", "on": True},
             {"id": "x2", "photo": G1, "scope": "everywhere", "on": True}, {"id": "x3", "photo": G1, "scope": "all", "on": "yes"},
             {"id": "x4", "photo": G1, "scope": ["all"], "on": True}, {"id": "x5", "photo": "short", "scope": "all", "on": True},
             {"id": "x6", "photo": G1, "scope": "all", "on": 1}, "h9", None, dict(h1, scope="device"), h3]
check("only plain requests are taken, each id once", fr.plain_hides(bad_queue), [h1, h3])
check("a queue that is no list is none", (fr.plain_hides({"h1": h1}), fr.plain_hides(None)), ([], []))
client, folder = fresh()
client.wire = HideWire()
app_says(client, folder, hide_queue=bad_queue)
turn(client)
check("a state with nonsense in its queue: only its plain requests are taken up",[entry["id"] for entry in client.app["hide_queue"]], ["h1", "h3"])
check("the lists with plain photo ids are taken; other ids are left out of them, and each comes once",
      fr.plain_hidden({"rev": 5, "all": [G1, "bad id!", 7, None, G1, {"x": 1}], "device": ["../x", G2], "more": 1}),
      {"rev": 5, "all": [G1], "device": [G2]})
check("no revision, a revision that is no whole number, lists that are none or too long: nothing is taken",
      [fr.plain_hidden(value) for value in ({"all": [], "device": []}, {"rev": "3", "all": [], "device": []},
                                             {"rev": True, "all": [], "device": []}, {"rev": 1.5, "all": [], "device": []},
                                             {"rev": 3, "all": G1, "device": []}, {"rev": 3, "all": []},
                                             {"rev": 3, "all": [G1] * (fr.MOST_HIDDEN + 1), "device": []}, [3], None)],
      [None] * 9)

print("--- 11c. the server's lists of the photos left out reach the inbox by revision ---")
client, folder = fresh()
app_says(client, folder)
turn(client)
answer_report(client, {"hidden": {"rev": 1, "all": [G1], "device": [G2]}})
turn(client)
first11 = inbox(folder)
check("L1: a new revision goes into the inbox, beside what it had", (first11.get("hidden"), first11["form"], first11["for"], "commands" in first11),
      ({"rev": 1, "all": [G1], "device": [G2]}, 3, "server-a", True))
client.told_at -= fr.SAY_AGAIN + 1
turn(client)
answer_report(client, {"hidden": {"rev": 1, "all": [], "device": [G2, G3]}})
turn(client)
check("L2: the same revision again, even with other lists: the inbox is not written anew",
      (inbox(folder)["seq"], inbox(folder)["hidden"]), (first11["seq"], {"rev": 1, "all": [G1], "device": [G2]}))
client.told_at -= fr.SAY_AGAIN + 1
turn(client)
answer_report(client, {"hidden": {"rev": "2", "all": [], "device": []}})
turn(client)
check("L3: lists that are not plain are not taken: the inbox stays as it was", (inbox(folder)["seq"], inbox(folder)["hidden"]["rev"]), (first11["seq"], 1))
client.told_at -= fr.SAY_AGAIN + 1
turn(client)
answer_report(client, {"hidden": {"rev": 2, "all": [], "device": [G2, "no good"]}})
turn(client)
check("L4: a newer revision replaces it, its plain ids only", inbox(folder)["hidden"], {"rev": 2, "all": [], "device": [G2]})
client.told_at -= fr.SAY_AGAIN + 1
turn(client)
answer_report(client, {})
turn(client, fetched=fr.plain_commands([{"id": "n1", "name": "next"}]))
check("L5: an answer without lists changes nothing, and the next inbox still carries the last ones",
      ([command["id"] for command in inbox(folder)["commands"]], inbox(folder)["hidden"]["rev"]), (["n1"], 2))

client.told_at -= fr.SAY_AGAIN + 1
turn(client)
answer_report(client, {"hidden": {"rev": 1, "all": [G1, G3], "device": []}})
turn(client)
check("L6: an older revision arriving after a newer one (a report's answer crossed the long poll's) is not taken",
      inbox(folder)["hidden"], {"rev": 2, "all": [], "device": [G2]})

print("--- 11d. the long poll brings the lists too, also with no command ---")
poll_folder = tempfile.mkdtemp(prefix="remote-unit-")
poller = fr.Client(Answers({"commands": [], "hidden": {"rev": 7, "all": [G3], "device": [G1]}},
                           {"commands": [{"id": "p9", "name": "next"}], "hidden": {"rev": 6, "all": [], "device": []}}),
                   poll_folder, "server-a")
app_says(poller, poll_folder)
threading.Thread(target=poller.listen, daemon=True).start()
time.sleep(1.5)
turn(poller)
check("L7: lists that woke the question with no command reach the inbox; an older revision after them does not, its command does",
      (inbox(poll_folder).get("hidden"), [command["id"] for command in inbox(poll_folder)["commands"]]),
      ({"rev": 7, "all": [G3], "device": [G1]}, ["p9"]))

print()
print("FAILED: %s" % ", ".join(failed) if failed else "all checks passed")
sys.exit(1 if failed else 0)
