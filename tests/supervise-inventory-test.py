#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The process sites of the frame's launcher and supervisor, as the design
note sets them (OPS ticket, note r10, sections 2 and 4).

Bash: the lines of picture-frame and shell-awake that start, signal or wait
for processes are extracted with the note's rule and must be exactly these.
Python: an ast walk of frame-supervise.py finds every call that starts,
signals, waits for or reaps a process, or sets up signals; each must carry its
site label from the note in a trailing comment (P1 … H4), each label its
calls and counts, and the forbidden calls must not appear. Then the
structure: the helper's group KILL before its reap in the finally right after
the helper starts, the flag-only signal handler, no SIGCHLD handling, and the
app's stop only in phase RUN.

usage: supervise-inventory-test.py <app folder>
"""
import ast
import os
import re
import sys

app = sys.argv[1]
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else "  | " + detail))
    fails += 0 if ok else 1


# ---- bash ----
RULE = re.compile(r"(^|[^a-z])(kill|wait|trap|jobs|exec|sleep|timeout|setsid)([^a-z_]|$)|&\s*$")


def bash_sites(path):
    sites = []
    for line in open(path):
        stripped = line.strip()
        if stripped.startswith("#") or not stripped:
            continue
        if RULE.search(line.rstrip("\n")):
            sites.append(stripped)
    return sites


launcher = bash_sites(os.path.join(app, "picture-frame"))
check("S: picture-frame keeps exactly the start, stop and supervisor exec lines",
      len(launcher) == 3
      and launcher[0].startswith("exec systemctl --user start picture-frame.service")
      and launcher[1].startswith("exec systemctl --user stop picture-frame.service")
      and launcher[2].startswith('exec python3 "$app/frame-supervise.py"'),
      repr(launcher))
helper = bash_sites(os.path.join(app, "shell-awake"))
check("S1: shell-awake has the one timed qs call and hold's 0.2 s poll, nothing else",
      len(helper) == 2 and "timeout --foreground -k 2 10 qs" in helper[0] and helper[1] == "sleep 0.2",
      repr(helper))

# ---- python ----
path = os.path.join(app, "frame-supervise.py")
source = open(path).read()
lines = source.split("\n")
tree = ast.parse(source)
parents = {}
for node in ast.walk(tree):
    for child in ast.iter_child_nodes(node):
        parents[child] = node

MODULE_CALLS = {("os", "pidfd_open"), ("signal", "pidfd_send_signal"), ("os", "killpg"), ("os", "kill"),
                ("os", "waitpid"), ("os", "waitid"), ("os", "wait"), ("select", "select"), ("signal", "signal"),
                ("signal", "set_wakeup_fd"), ("os", "pipe"), ("os", "set_blocking"), ("subprocess", "run"),
                ("subprocess", "call"), ("subprocess", "check_call"), ("subprocess", "check_output"),
                ("subprocess", "Popen")}
METHODS = {"kill", "terminate", "send_signal", "wait", "poll", "communicate"}
FORBIDDEN = {("os", "kill"), ("os", "waitpid"), ("os", "waitid"), ("os", "wait"), ("subprocess", "run"),
             ("subprocess", "call"), ("subprocess", "check_call"), ("subprocess", "check_output")}
FORBIDDEN_METHODS = {"terminate", "send_signal", "poll", "communicate"}


def name_of(call):
    func = call.func
    if isinstance(func, ast.Attribute) and isinstance(func.value, ast.Name):
        if (func.value.id, func.attr) in MODULE_CALLS:
            return func.value.id + "." + func.attr
    if isinstance(func, ast.Attribute) and func.attr in METHODS:
        return "." + func.attr
    return None


def label(call):
    match = re.search(r"#\s*(P1|P2k|P2|P3|P4|P6|P7|H1f|H1|H2|H3|H4)\b", lines[call.lineno - 1])
    return match.group(1) if match else None


def function_of(node):
    while node in parents:
        node = parents[node]
        if isinstance(node, ast.FunctionDef):
            return node.name
    return None


found = []
for node in ast.walk(tree):
    if isinstance(node, ast.Call):
        name = name_of(node)
        if name:
            found.append((label(node), name, node))
    if isinstance(node, ast.With):
        for item in node.items:
            expr = item.context_expr
            if isinstance(expr, ast.Call) and name_of(expr) == "subprocess.Popen":
                check("forbidden: Popen as a context manager", False, "line %d" % node.lineno)

unlabelled = [(name, node.lineno) for lab, name, node in found if lab is None]
check("every process call carries its site label", not unlabelled, repr(unlabelled))
forbidden = [(name, node.lineno) for lab, name, node in found
             if tuple(name.split(".")) in FORBIDDEN or name.lstrip(".") in FORBIDDEN_METHODS]
check("no forbidden call (poll, communicate, terminate, send_signal, os.kill/wait*, subprocess.run/call/check_*)",
      not forbidden, repr(forbidden))

EXPECTED = {
    "P1": {"subprocess.Popen": 1}, "P2": {"os.pidfd_open": 1}, "P2k": {".kill": 1, ".wait": 1},
    "P3": {"select.select": 1},
    "P4": {"os.pipe": 1, "os.set_blocking": 2, "signal.set_wakeup_fd": 1, "signal.signal": 2},
    "P6": {"signal.pidfd_send_signal": 2, "select.select": 1}, "P7": {".wait": 2},
    "H1": {"subprocess.Popen": 1}, "H1f": {"os.pidfd_open": 1}, "H2": {"select.select": 1},
    "H3": {"os.killpg": 1}, "H4": {".wait": 1},
}
counts = {}
for lab, name, node in found:
    counts.setdefault(lab, {}).setdefault(name, 0)
    counts[lab][name] += 1
check("each site has exactly the calls and counts the note gives it", counts == EXPECTED,
      "found %r" % counts)

kill_sites = sorted({lab for lab, name, node in found if name in (".kill", "os.killpg", "signal.pidfd_send_signal")})
check("the only signals: P2k, P6 and H3", kill_sites == ["H3", "P2k", "P6"], repr(kill_sites))

# H1 starts the helper in a session of its own; its try begins right after; the
# finally of that try does H3, then H4; H1f is inside that try.
by_label = {}
for lab, name, node in found:
    by_label.setdefault(lab, []).append(node)
h1 = by_label["H1"][0]
start_new = any(k.arg == "start_new_session" and isinstance(k.value, ast.Constant) and k.value.value is True
                for k in h1.keywords)
check("H1 starts the helper with start_new_session=True", start_new)
statement = h1
while not isinstance(parents.get(statement), (ast.FunctionDef, ast.Try)) or isinstance(statement, ast.expr):
    statement = parents[statement]
outer_try = parents[statement]
body = parents[outer_try].body if isinstance(outer_try, ast.Try) else None
following = None
if isinstance(outer_try, ast.Try) and statement in outer_try.body:
    block = parents[outer_try]
    siblings = block.body if hasattr(block, "body") else []
    index = siblings.index(outer_try)
    following = siblings[index + 1] if index + 1 < len(siblings) else None
ok_try = isinstance(following, ast.Try) and following.finalbody
h3, h4, h1f = by_label["H3"][0], by_label["H4"][0], by_label["H1f"][0]


def inside(node, statements):
    for top in statements:
        for sub in ast.walk(top):
            if sub is node:
                return True
    return False


check("right after H1 comes the try whose finally does H3, then H4",
      bool(ok_try) and inside(h3, following.finalbody) and inside(h4, following.finalbody) and h3.lineno < h4.lineno,
      "lines H1 %d, H3 %d, H4 %d" % (h1.lineno, h3.lineno, h4.lineno))
check("H1f sits inside that try", bool(ok_try) and inside(h1f, following.body))

handler = next(node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef) and node.name == "on_signal")
flag_only = (len(handler.body) == 2 and isinstance(handler.body[0], ast.Global)
             and isinstance(handler.body[1], ast.Assign)
             and [t.id for t in handler.body[1].targets] == ["stopping"])
check("the TERM/INT handler only sets the flag", flag_only, ast.dump(handler)[:200])
code_names = {node.attr for node in ast.walk(tree) if isinstance(node, ast.Attribute)} | \
    {node.id for node in ast.walk(tree) if isinstance(node, ast.Name)}
check("no SIGCHLD handling and no SIG_IGN in the code", not ({"SIGCHLD", "SIG_IGN"} & code_names))

p6_functions = {function_of(node) for node in by_label["P6"]}
check("P6 lives only in stop_app", p6_functions == {"stop_app"}, repr(p6_functions))
stop_calls = [node for node in ast.walk(tree) if isinstance(node, ast.Call)
              and isinstance(node.func, ast.Name) and node.func.id == "stop_app"]


# The two places the app may be stopped, both while it is unreaped:
#  - the `if stopping:` that directly follows the RUN loop (`while True:` with P3 in it), before f's P7;
#  - the `if phase == "RUN" ...` inside main's except handler.
main_fn = next(node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef) and node.name == "main")
run_loop = next(node for node in ast.walk(main_fn) if isinstance(node, ast.While) and inside(by_label["P3"][0], [node]))
block = parents[run_loop].body
after = block[block.index(run_loop) + 1] if block.index(run_loop) + 1 < len(block) else None
f_wait = next(node for node in by_label["P7"] if function_of(node) == "main")
stop_in_after = [call for call in stop_calls if isinstance(after, ast.If) and inside(call, after.body)]
p7_in_main = [node for node in by_label["P7"] if function_of(node) == "main"]
first_ok = (isinstance(after, ast.If) and ast.unparse(after.test) == "stopping" and len(stop_in_after) == 1
            and len(p7_in_main) == 1 and not inside(p7_in_main[0], [after])
            and stop_in_after[0].lineno < f_wait.lineno)
handlers = [node for node in ast.walk(main_fn) if isinstance(node, ast.ExceptHandler)]
second_ok = any(isinstance(node, ast.If)
                and ast.dump(node.test) == ast.dump(ast.parse("phase == 'RUN' and app is not None and app_fd is not None", mode="eval").body)
                and any(inside(call, node.body) for call in stop_calls)
                for handler in handlers for node in ast.walk(handler))
check("stop_app is called only where the app is unreaped: right after the RUN loop (before f's P7) and in the RUN branch of the exception path",
      len(stop_calls) == 2 and first_ok and second_ok,
      "calls %r, after-loop %s, except %s" % ([node.lineno for node in stop_calls], first_ok, second_ok))

# The tests' own process handling (their rule, in launcher-awake-test.sh's
# header): no signal by number except a process signalling itself ($$), and
# pidfd_send_signal only in ids.py.
tests_dir = os.path.dirname(os.path.abspath(__file__))
bad = []
sends = 0
for name in ("launcher-awake-test.sh", "unit-u1-test.sh"):
    for number, line in enumerate(open(os.path.join(tests_dir, name)), 1):
        code = line.split("#", 1)[0] if line.lstrip().startswith("#") else line
        for match in re.finditer(r"(?<![A-Za-z_.])(kill|killpg|os\.kill|pkill|killall)(?![A-Za-z_])", code):
            rest = code[match.end():]
            if not (match.group(1) == "kill" and re.match(r"\s+-[A-Z]+\s+\\?\$\\?\$", rest)):
                bad.append("%s:%d" % (name, number))
        sends += code.count("pidfd_send_signal") if name == "launcher-awake-test.sh" else 0
        if name == "unit-u1-test.sh" and "pidfd_send_signal" in code:
            bad.append("%s:%d" % (name, number))
check("T-sig: the tests signal no process by number (only themselves, $$)", not bad, repr(bad))
check("T-pidfd: in the launcher test, pidfd_send_signal sits only in ids.py (signal and clean)", sends == 2,
      "found %d" % sends)

sys.exit(1 if fails else 0)
