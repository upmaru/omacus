"""Builds the packages from the release and an invented desktop, and checks that every
wrong input is refused without touching the last packages. No real desktop is involved.
It runs for the architecture of this computer.

    MIX_ENV=prod mix release && python3 -B test/packages.py

Leaves the packages in _build/packages for test/packages.sh.
"""
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import time

REPO = Path(__file__).resolve().parent.parent
WORK = REPO / "_build/packages"
RELEASE = REPO / "_build/prod/rel/omacusd"
ARCH = platform.machine()
OTHER = {"x86_64": "aarch64", "aarch64": "x86_64"}[ARCH]
# The number of each in the header of a program.
MACHINES = {"x86_64": 62, "aarch64": 183}
passed = 0


def ok(name):
    global passed
    passed += 1
    print(f"ok      {name}")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def tar(entries):
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode="w", format=tarfile.USTAR_FORMAT) as archive:
        for entry, data in entries:
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))
    return output.getvalue()


def entry(name="opsmaru-desktop", mode=0o755, **fields):
    info = tarfile.TarInfo(name)
    info.mode = mode
    for key, value in fields.items():
        setattr(info, key, value)
    return info


def program(path, *libraries):
    """A small program that needs empty libraries with these names."""
    path.parent.mkdir(parents=True, exist_ok=True)
    stubs = WORK / "stubs"
    stubs.mkdir(exist_ok=True)
    for name in libraries:
        subprocess.run(["gcc", "-shared", "-nostdlib", f"-Wl,-soname,{name}", "-o", stubs / name,
                        "-x", "c", "/dev/null"], check=True)
    subprocess.run(["gcc", "-x", "c", "-", "-x", "none", "-o", path, "-Wl,--no-as-needed",
                    *(stubs / name for name in libraries)],
                   input=b"int main(void) { return 0; }\n", check=True)
    return path.read_bytes()


def definitions(name, change=None):
    """A copy of packaging/, so that no pin for a test is ever in the real one."""
    copy = WORK / name
    shutil.copytree(REPO / "packaging", copy, ignore=shutil.ignore_patterns("__pycache__"))
    for file, old, new in change or []:
        text = (copy / file).read_text()
        assert text.count(old) == 1, (file, old)
        (copy / file).write_text(text.replace(old, new))
    return copy


def build(copy, output, release, *candidate):
    which = ["--desktop", *candidate] if candidate else ["--headless-only"]
    return subprocess.run([sys.executable, "-B", copy / "build.py", output, "--release", release, *which],
                          capture_output=True, text=True)


def state(directory):
    """Every path below it. The time of a directory is left out, because a build works in one there."""
    found = []
    for path in sorted(directory.rglob("*")):
        info = path.lstat()
        content = os.readlink(path) if path.is_symlink() else path.is_file() and sha(path.read_bytes())
        found.append((str(path), info.st_ino, info.st_mode, 0 if path.is_dir() and not path.is_symlink() else info.st_mtime_ns, content))
    return found


def refused(name, message, copy, release, *candidate, output=None):
    output = output or WORK / "good"
    before = state(output)
    result = build(copy, output, release, *candidate)
    assert result.returncode == 1, (name, result)
    assert result.stderr.startswith("Nothing was replaced: ") and message in result.stderr, (name, result.stderr)
    assert state(output) == before, f"{name}: the last packages changed"


def depends(package):
    text = subprocess.run(["bsdtar", "-xOf", package, ".PKGINFO"], check=True, capture_output=True, text=True).stdout
    return re.findall(r"^depend = (.*)$", text, re.M)


def example_package(name, provides):
    """Stands in for the packages of the distribution. It is empty."""
    directory = WORK / "example" / name
    directory.mkdir(parents=True)
    (directory / "PKGBUILD").write_text(
        f"pkgname={name}\npkgver=1\npkgrel=1\narch=(any)\nprovides=({' '.join(provides)})\npackage() {{ :; }}\n")
    subprocess.run(["makepkg", "--config", REPO / "packaging/makepkg.conf", "--nodeps"], cwd=directory, check=True,
                   capture_output=True, env={"PATH": os.environ["PATH"], "HOME": str(directory), "LC_ALL": "C",
                                             "OMACUS_ARCH": ARCH, "PKGDEST": str(WORK / "example")})


# The files in the invented program, as the manifest of a real one lists them.
FILES = {"mark.svg": b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"/>', "icons/example.svg": b"<svg/>",
         "example.json": b'{"example":true}'}
LIBRARIES = ["libc.so.6", "libfontconfig.so.1", "libvulkan.so.1", "libwayland-client.so.0", "libxkbcommon.so.0"]
LINKED = ("libfontconfig.so.1", "libxkbcommon.so.0")


def write_pin(copy, arch, pin):
    (copy / "omacus-desktop/pins").mkdir(exist_ok=True)
    (copy / f"omacus-desktop/pins/{arch}.json").write_text(json.dumps(pin))


class Desktop:
    """An invented archive with its manifest and pin. `write` gives both the right digests."""

    def __init__(self, binary):
        self.binary, resources = binary, {}
        for name, content in FILES.items():
            resources[name] = {"offset": len(self.binary), "size": len(content), "sha256": sha(content)}
            self.binary += content
        self.archive = tar([(entry(), self.binary)])
        self.manifest = {
            "schema": 1, "version": "0.0.1", "revision": "0" * 40, "target": f"{ARCH}-unknown-linux-gnu",
            "minimum_platform": "Ubuntu 24.04 / glibc 2.39, Wayland, Vulkan", "libraries": list(LIBRARIES),
            "protocols": {"omacus-owner": {"min": 1, "max": 1}}, "resources": resources,
            "executable_size": len(self.binary)}
        self.pin = {"version": "0.0.1", "revision": "0" * 40, "target": f"{ARCH}-unknown-linux-gnu",
                    "protocol": "omacus-owner-v1", "libraries": list(LIBRARIES), "resources": list(FILES)}

    def write(self, copy, digests=True):
        files = WORK / "desktop.tar", WORK / "desktop.json"
        if digests:
            self.manifest["sha256"] = self.pin["sha256"] = sha(self.archive)
            self.pin["manifest_sha256"] = sha(json.dumps(self.manifest).encode())
        files[0].write_bytes(self.archive)
        files[1].write_text(json.dumps(self.manifest))
        write_pin(copy, ARCH, self.pin)
        return files


if WORK.exists():
    shutil.rmtree(WORK)
WORK.mkdir(parents=True)
assert not (REPO / "packaging/omacus-desktop/pins").exists(), "a pin needs its own review and test"

# A release of another version, so that nothing here is refused for being there already.
small = WORK / "release"
(small / "releases/0.2.0").mkdir(parents=True)
(small / "releases/start_erl.data").write_text("1 0.2.0")
(small / "releases/0.2.0/env.sh").write_text(f"build={ARCH}\n")
program(small / "bin/example")
for name in ("omacus", "omacusd"):
    (small / "bin" / name).write_text("#!/bin/sh\n")
    (small / "bin" / name).chmod(0o755)

real = definitions("real")
result = build(real, WORK / "none", RELEASE, "/dev/null", "/dev/null")
unreviewed = f"no desktop build for {ARCH} has been reviewed yet"
assert result.returncode == 1 and unreviewed in result.stderr, result
assert not list((WORK / "none").rglob("*.zst"))
ok("without a reviewed pin there is no desktop package")

binary = program(WORK / "bin/desktop", *LINKED)

def invented():
    return Desktop(binary)

good = invented().write(real)
result = build(real, WORK / "good", RELEASE, *good)
assert result.returncode == 0, result.stderr
current = WORK / "good" / ARCH / "current"
names = sorted(path.name.rsplit("-", 3)[0] for path in current.iterdir())
assert names == ["omacus", "omacus-desktop", "omacus-shell"], names
versions = {tuple(path.name.rsplit("-", 3)[1:3]) for path in current.iterdir()}
assert len(versions) == 1, versions
app = next(current.glob("omacus-desktop-*"))

def packaged(path):
    return subprocess.run(["bsdtar", "-xOf", app, path], check=True, capture_output=True).stdout

assert packaged("usr/bin/omacus-desktop") == invented().binary
assert packaged("usr/share/icons/hicolor/scalable/apps/com.upmaru.omacus.app.svg") == FILES["mark.svg"]
assert packaged("usr/share/omacus-desktop/pin.json") == (real / f"omacus-desktop/pins/{ARCH}.json").read_bytes()
ok("a good archive and the release become packages with one version, and the program is unchanged")

# `real` has no pin for the other architecture, and that did not matter. Now the reverse.
copy = definitions("reverse")
files = invented().write(copy)
(copy / f"omacus-desktop/pins/{ARCH}.json").rename(copy / f"omacus-desktop/pins/{OTHER}.json")
refused("only a pin for the other architecture", unreviewed, copy, small, *files)
result = build(copy, WORK / "reverse-packages", small)
assert result.returncode == 0, result.stderr
write_pin(copy, ARCH, {"not": "valid"})
result = build(copy, WORK / "invalid-packages", small)
assert result.returncode == 0, result.stderr
made = [sorted(path.name.rsplit("-", 3)[0] for path in (WORK / name / ARCH / "current").iterdir())
        for name in ("reverse-packages", "invalid-packages")]
assert made == [["omacus", "omacus-shell"]] * 2, made
write_pin(real, OTHER, {"not": "valid"})
result = build(real, WORK / "beside-packages", small, *invented().write(real))
assert result.returncode == 0, result.stderr
(real / f"omacus-desktop/pins/{OTHER}.json").unlink()
ok("each architecture needs only its own pin, and none for the service and the widget")


def bad(name, message, change, digests=True):
    copy = WORK / "bad"
    shutil.rmtree(copy, ignore_errors=True)
    definitions("bad")
    item = invented()
    change(item)
    refused(name, message, copy, small, *item.write(copy, digests))

def set_in(field, key, value):
    return lambda item: getattr(item, field).__setitem__(key, value)

def both(key, value):
    def change(item):
        item.manifest[key] = item.pin[key] = value
    return change

def with_archive(*entries):
    def change(item):
        item.archive = tar([(made, item.binary if data is None else data) for made, data in entries])
    return change

def digest(field):
    def change(item):
        item.write(WORK / "bad")
        if field == "archive":
            item.archive = item.archive[:-1] + b"x"
        else:
            item.manifest["extra"] = 1
    return change

bad("a changed archive", "the archive has another digest", digest("archive"), digests=False)
bad("a changed manifest", "the manifest has another digest", digest("manifest"), digests=False)

def unreadable(item):
    digest("archive")(item)
    item.archive = b"not an archive"
bad("a digest is checked first", "the archive has another digest", unreadable, digests=False)
ok("a wrong digest is refused before anything is read")

mac = "aarch64-apple-darwin"
bad("another target", "another target than the pin", set_in("manifest", "target", mac))
other = f"{OTHER}-unknown-linux-gnu"
bad("the other architecture", "another target than the pin", set_in("manifest", "target", other))
for target in (mac, other):
    bad(f"a pin for {target}", f"the pin is not for {ARCH}", both("target", target))
bad("another revision", "another revision", set_in("manifest", "revision", "1" * 40))
bad("another version", "another version", set_in("manifest", "version", "0.0.2"))
bad("another platform", "unknown minimum platform", set_in("manifest", "minimum_platform", "Example 1"))
bad("another schema", "unknown schema", set_in("manifest", "schema", 2))

def foreign(item):
    item.binary = item.binary[:18] + MACHINES[OTHER].to_bytes(2, "little") + item.binary[20:]
    item.archive = tar([(entry(), item.binary)])
bad("a program for the other architecture", f"opsmaru-desktop is not for {ARCH}", foreign)
ok("a wrong target, revision, version, platform, schema or program is refused")

def without(name):
    return lambda item: item.manifest["resources"].pop(name)
bad("a missing resource", "missing resource: example.json", without("example.json"))
bad("a missing icon", "missing resource: mark.svg", without("mark.svg"))
bad("an unlisted resource", "unlisted resource: example.json", lambda item: item.pin["resources"].remove("example.json"))

def damaged(item):
    start = item.manifest["resources"]["example.json"]["offset"]
    item.binary = item.binary[:start] + b"X" + item.binary[start + 1:]
    item.archive = tar([(entry(), item.binary)])
bad("a damaged resource", "damaged resource: example.json", damaged)

def outside(item):
    item.manifest["resources"]["example.json"]["offset"] = len(item.binary)
bad("a resource outside of the program", "damaged resource: example.json", outside)
ok("a missing, damaged or unlisted resource is refused by name")

bad("other libraries", "other libraries than the pin", set_in("manifest", "libraries", LIBRARIES[:-1]))
bad("an unknown library", "no review has allowed: libexample.so.1", both("libraries", LIBRARIES + ["libexample.so.1"]))
short = [name for name in LIBRARIES if name != "libxkbcommon.so.0"]
bad("a library that is not listed", "that it does not list: libxkbcommon.so.0", both("libraries", short))
ok("libraries that differ, are unknown or are not listed are refused")

exactly = "does not speak exactly version 1"
bad("a newer protocol", exactly, set_in("manifest", "protocols", {"omacus-owner": {"min": 2, "max": 2}}))
bad("a wider protocol range", exactly, set_in("manifest", "protocols", {"omacus-owner": {"min": 1, "max": 2}}))
bad("another protocol", exactly, set_in("manifest", "protocols", {"macus-live": {"min": 1, "max": 1}}))
bad("a pin for another protocol", exactly, set_in("pin", "protocol", "omacus-owner-v2"))
ok("an incompatible protocol is refused")

one = "is not exactly one file"
link = {"type": tarfile.SYMTYPE, "linkname": "/etc/passwd"}
bad("an extra entry", one, with_archive((entry(), None), (entry("extra"), b"x")))
bad("an extra entry before it", one, with_archive((entry("extra"), b"x"), (entry(), None)))
bad("an extra link", one, with_archive((entry(), None), (entry("link", **link), b"")))
bad("an extra hard link", one, with_archive((entry(), None), (entry("link", type=tarfile.LNKTYPE, linkname="opsmaru-desktop"), b"")))
bad("a link in its place", "the program has an invalid size", with_archive((entry(**link), b"")))
bad("a path above", one, with_archive((entry("../opsmaru-desktop"), None)))
bad("an absolute path", one, with_archive((entry("/usr/bin/opsmaru-desktop"), None)))
bad("a set-user-ID mode", one, with_archive((entry(mode=0o4755), None)))
bad("another owner", one, with_archive((entry(uid=1000), None)))

def appended(item):
    item.archive += b"\0" * 512
bad("something after the end", one, appended)
ok("extra entries, links and other paths, modes or owners in the archive are refused")

bad("a pin with an extra field", "other fields", set_in("pin", "note", "x"))
bad("a short revision", "no valid revision", both("revision", "0" * 7))
ok("a pin that is not complete is refused")

refused("the desktop left out", "so new ones need one too", real, small)
ok("a pair is not replaced by the service alone")


def candidate(copy):
    return invented().write(copy)


refused("the same version again", "packages are never replaced", real, RELEASE, *candidate(real))
ok("the same version is not packaged again")


def release(name, message, change):
    copy = WORK / "bad-release"
    shutil.rmtree(copy, ignore_errors=True)
    shutil.copytree(small, copy)
    change(copy)
    refused(name, message, real, copy, *candidate(real))


def foreign_program(copy):
    path = copy / "bin/example"
    path.write_bytes(path.read_bytes()[:18] + MACHINES[OTHER].to_bytes(2, "little") + path.read_bytes()[20:])


release("a graphics library", "no review has allowed: libwayland-client.so.0",
        lambda copy: program(copy / "bin/window", "libwayland-client.so.0"))
release("a program for the other architecture", f"example is not for {ARCH}", foreign_program)
release("no command", "has no command omacus", lambda copy: (copy / "bin/omacus").unlink())
release("a link", "something else than files", lambda copy: (copy / "bin/link").symlink_to("/etc/passwd"))
ok("a release with a graphics library, a foreign program, a link or no command is refused")


def definition(name, message, *change):
    shutil.rmtree(WORK / "bad", ignore_errors=True)
    copy = definitions("bad", change)
    refused(name, message, copy, small, *candidate(copy))


build_file, copied = "omacus/PKGBUILD", '  ln -s ../lib/omacus/bin/omacus "$pkgdir/usr/bin/omacus"\n'
definition("makepkg fails", "makepkg failed", (build_file, copied, copied + "  false\n"))
definition("a unit file", "omacus contains usr/lib/systemd", (
    build_file, copied, copied + '  install -Dm644 /dev/null "$pkgdir/usr/lib/systemd/system/omacus.service"\n'))
definition("a writable directory", "has the mode 0777", (build_file, copied, copied + '  chmod 777 "$pkgdir/usr/lib/omacus"\n'))
without = copied + '  rm "$pkgdir/%s"\n'
definition("no command", "omacus is without usr/bin/omacus", (build_file, copied, ""))
definition("no program", "omacus is without usr/lib/omacus/bin/example", (build_file, copied, without % "usr/lib/omacus/bin/example"))
definition("a changed program", "usr/lib/omacus/bin/example was changed", (
    build_file, copied, copied + '  echo >>"$pkgdir/usr/lib/omacus/bin/example"\n'))
definition("a program that cannot run", "usr/lib/omacus/bin/omacusd has the mode 0644", (
    build_file, copied, copied + '  chmod 644 "$pkgdir/usr/lib/omacus/bin/omacusd"\n'))
definition("another account's file", "does not belong to root", (
    build_file, copied, copied + '  chown 1 "$pkgdir/usr/lib/omacus/bin/example"\n'))
definition("an install script", "omacus contains .INSTALL", (
    build_file, "pkgname=omacus\n", 'pkgname=omacus\ninstall=x.install\necho "post_install() { :; }" >x.install\n'))
last = '  install -Dm644 "$startdir"/licenses/*.txt -t "$pkgdir/usr/share/licenses/omacus-desktop"\n'
for path in ("usr/bin/omacus-desktop", "usr/share/omacus-desktop/pin.json",
             "usr/share/licenses/omacus-desktop/Lucide-LICENSE.txt"):
    definition(f"no {path}", f"omacus-desktop is without {path}", (
        "omacus-desktop/PKGBUILD", last, last + f'  rm "$pkgdir/{path}"\n'))
widget = '  install -Dm644 "$startdir/README.md" -t "$pkgdir/usr/share/doc/omacus-shell"\n'
for name, message, extra in (
        ("a widget without a part", "omacus-shell is without usr/share/omacus-shell/plugin/Service.qml",
         'rm "$pkgdir/usr/share/omacus-shell/plugin/Service.qml"'),
        ("a widget that turns itself on", "omacus-shell contains etc", 'install -Dm644 /dev/null "$pkgdir/etc/skel/.config/omarchy/shell.json"'),
        ("a changed widget", "Status.js was changed", 'echo >>"$pkgdir/usr/share/omacus-shell/plugin/Status.js"')):
    definition(name, message, ("omacus-shell/PKGBUILD", widget, f"{widget}  {extra}\n"))
ok("a definition that fails, leaves something out, adds something or changes it replaces nothing")

shells = list((WORK / "good" / ARCH / "current").glob("omacus-shell-*-any.pkg.tar.zst"))
assert len(shells) == 1, shells
others = [path for path in (WORK / "good" / ARCH / "current").iterdir() if path not in shells]
assert not any("omacus" in need for need in depends(shells[0])), depends(shells[0])
assert not any("omacus" in need or "omarchy" in need for path in others for need in depends(path))
ok("no package needs the widget, and the widget needs none of the others")

shutil.rmtree(WORK / "bad")
copy = definitions("bad", [(build_file, copied, copied + '  touch "$HOME/waiting"\n  sleep 60\n')])
which = ["--desktop", *invented().write(copy)]
before = state(WORK / "good")
process = subprocess.Popen([sys.executable, "-B", copy / "build.py", WORK / "good", "--release", small, *which],
                           start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not (waiting := list((WORK / "good" / ARCH).glob(".new-*/waiting"))):
    assert process.poll() is None, "it ended before it was killed"
    time.sleep(0.05)
refused("a second build", "another build is running", real, small)
os.killpg(process.pid, signal.SIGKILL)
process.wait()
left = str(waiting[0].parent)
now = [item for item in state(WORK / "good") if not item[0].startswith(left)]
assert now == before
shutil.rmtree(left)
refused("after it was killed", "packages are never replaced", real, RELEASE, *candidate(real))
ok("a second build at the same time is refused, and one that is killed replaces nothing and blocks nothing")

# For the installation test: a service that speaks another protocol, and the distribution.
newer = definitions("newer", [("build.py", "OWNER_PROTOCOL = 1", "OWNER_PROTOCOL = 2"),
                              ("build.py", "RELEASE_NUMBER = 1", "RELEASE_NUMBER = 2")])
result = build(newer, WORK / "newer", RELEASE)
assert result.returncode == 0, result.stderr
system = depends(next(current.glob("omacus-[0-9]*")))
graphics = [name for path in current.glob("omacus-desktop-*") for name in depends(path) if name not in system]
print("The service depends on", *system)
example_package("example-system", system)
example_package("example-graphics", graphics)
needs = [name for name in depends(shells[0]) if name not in system]
assert "omarchy>=4.6" in needs, needs
example_package("example-omarchy", [name.replace(">=", "=") for name in needs])
example_package("example-old-omarchy", ["omarchy=4.5" if name.startswith("omarchy") else name for name in needs])
print(f"{passed} checks passed on {ARCH}")
