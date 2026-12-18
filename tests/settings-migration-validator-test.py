# SPDX-License-Identifier: AGPL-3.0-only
"""Exercise the offscreen migration check, including real tag corruption."""
import pathlib
import subprocess
import sys
import tempfile

here = pathlib.Path(__file__).resolve().parent
# Execute the actual embedded validator, so these checks cannot pass while a
# separate copy of the preservation check regresses.
script = (here / "settings-migration-test.sh").read_text()
validator = script.split("<<'PY' || app_failed=1\n", 1)[1].split("\nPY\n", 1)[0]
root = pathlib.Path(tempfile.mkdtemp(prefix="frame-settings-validator-"))
failed = 0


def changed(text, key, value):
    lines = text.splitlines()
    return "\n".join(key + "=" + value if line.startswith(key + "=") else line
                     for line in lines) + "\n"


def check(name, before, after, version, passno, expected):
    global failed
    original, saved = root / "before.conf", root / "after.conf"
    original.write_text(before)
    saved.write_text(after)
    result = subprocess.run([sys.executable, "-c", validator, str(original),
                             str(saved), version, str(passno)],
                            capture_output=True, text=True, check=False)
    ok = result.returncode == expected and not result.stderr
    print(("ok   " if ok else "FAIL ") + name)
    if not ok:
        failed += 1
        print(result.stdout, result.stderr)


for version in ("261209125245.0.0", "261218095812.0.0"):
    before = (here / f"fixtures/auto-settings-{version}.conf").read_text()
    after = before + "autoRefRaw=-1\n"
    if version == "261218095812.0.0":
        after = changed(after, "autoRefLux", "-1")
        after = changed(after, "autoRefRaw", "18954.176844")
    else:
        after += "autoRefMode=lux\n"
    # Qt 6.10.1 QSettings actually writes this unquoted form for the fixture.
    after = changed(after, "tags", r'{\"test-photo\":[\"A\"]}')
    for passno in (1, 2):
        saved = changed(after, "starts", str(17 + passno))
        check(f"{version} pass {passno}: Qt canonical quoting preserves exact tags",
              before, saved, version, passno, 0)
    saved = changed(after, "starts", "18")
    for name, key, value in (
        ("cleared labels", "tags", "{}"),
        ("changed photo key", "tags", r'{\"other-photo\":[\"A\"]}'),
        ("changed photo name", "tags", r'{\"test-photo\":[\"B\"]}'),
        ("changed JSON spacing", "tags", r'{\"test-photo\": [\"A\"]}'),
        ("reset unrelated setting", "albumView", "months"),
        ("incorrect anchor", "autoRefLux", "12345"),
    ):
        check(f"{version}: rejects {name}", before, changed(saved, key, value), version, 1, 1)

# Keep ordering and escaped characters inside JSON significant. This is not
# comparison of parsed JSON objects, which would mask a changed stored string.
version = "261209125245.0.0"
before = (here / f"fixtures/auto-settings-{version}.conf").read_text()
ordered = changed(before, "tags", r'"{\"a\":[\"A\",\"B\"],\"b\":[\"C\"]}"')
saved = changed(ordered + "autoRefRaw=-1\nautoRefMode=lux\n", "starts", "18")
check("accepts unchanged multi-photo tags in their saved order", ordered, saved, version, 1, 0)
check("rejects changed tag array order", ordered,
      changed(saved, "tags", r'"{\"a\":[\"B\",\"A\"],\"b\":[\"C\"]}"'), version, 1, 1)
check("rejects changed tag object order", ordered,
      changed(saved, "tags", r'"{\"b\":[\"C\"],\"a\":[\"A\",\"B\"]}"'), version, 1, 1)
sys.exit(1 if failed else 0)
