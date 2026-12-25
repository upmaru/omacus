# Looks for the private part of the installation key everywhere it must not be, in every
# form that a program could have written it. Never prints it, only where it was found.
#
#   leaks.py PRIVATE_KEY PATH...
import base64
import os
import sys

private = open(sys.argv[1], "rb").read()
assert len(private) == 54
forms = []
for part in (private, private[-32:]):
    forms += [
        part,
        part.hex().encode(),
        part.hex().upper().encode(),
        base64.b64encode(part).rstrip(b"="),
        base64.urlsafe_b64encode(part).rstrip(b"="),
        ", ".join(map(str, part)).encode(),
        ",".join(map(str, part)).encode(),
    ]

files = [f"/proc/{pid}/{name}" for pid in os.listdir("/proc") if pid.isdigit() for name in ("environ", "cmdline")]
for path in sys.argv[2:]:
    files += [path] if not os.path.isdir(path) else [
        os.path.join(top, name) for top, _, names in os.walk(path) for name in names]
found = read = 0
for path in files:
    if os.path.realpath(path) == os.path.realpath(sys.argv[1]):
        continue
    try:
        if not path.startswith("/proc/") and not os.path.isfile(path):
            continue
        content = open(path, "rb").read()
    except OSError:
        continue
    read += 1
    if any(form in content for form in forms):
        print("found in", path)
        found += 1
print("looked at", read, "files")
sys.exit(1 if found or read < 10 else 0)
