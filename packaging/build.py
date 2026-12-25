#!/usr/bin/env python3
"""Build the Arch packages of Omacus.

    build.py OUTPUT --release DIR --desktop ARCHIVE MANIFEST
    build.py OUTPUT --release DIR --headless-only

Everything is checked and packaged in a new directory first. Only then does
OUTPUT/ARCHITECTURE/current name it. Whatever fails before leaves the last packages
as they were. The rules are in docs/packages.md.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

import desktop
from desktop import require

HERE = Path(__file__).resolve().parent
# The version of the owner protocol that the service speaks, see Omacus.Owner.Protocol.
OWNER_PROTOCOL = 1
# Raise this to package the same version of Omacus again, for example with another desktop.
RELEASE_NUMBER = 1

# What Arch calls the packages with these libraries. One that is not here is refused, so
# that nobody adds a dependency, such as a graphics library, without a review.
BASE = {
    **dict.fromkeys(("libc.so.6", "libm.so.6", "libdl.so.2", "libpthread.so.0", "librt.so.1",
                     "ld-linux-x86-64.so.2", "ld-linux-aarch64.so.1"), "glibc"),
    "libgcc_s.so.1": "libgcc_s.so=1-64",
    "libstdc++.so.6": "libstdc++.so=6-64",
}
HEADLESS = BASE | {
    "libcrypto.so.3": "libcrypto.so=3-64",
    "libcrypto.so.4": "libcrypto.so=4-64",
    "libncursesw.so.6": "libncursesw.so=6-64",
    "libtinfo.so.6": "ncurses",
    "libz.so.1": "libz.so=1-64",
}
DESKTOP = BASE | {
    "libfontconfig.so.1": "libfontconfig.so=1-64",
    "libfreetype.so.6": "libfreetype.so=6-64",
    "libvulkan.so.1": "libvulkan.so=1-64",
    "libwayland-client.so.0": "libwayland-client.so=0-64",
    "libxkbcommon.so.0": "libxkbcommon.so=0-64",
}
MACHINES = {"x86_64": "Advanced Micro Devices X86-64", "aarch64": "AArch64"}

# Everything each package may contain. A directory ends in a slash and stands for all in it.
CONTENTS = {
    "omacus": ["usr/bin/omacus", "usr/lib/omacus/"],
    "omacus-desktop": [
        "usr/bin/omacus-desktop",
        "usr/share/applications/com.upmaru.omacus.app.desktop",
        "usr/share/icons/hicolor/scalable/apps/com.upmaru.omacus.app.svg",
        "usr/share/licenses/omacus-desktop/",
        "usr/share/omacus-desktop/pin.json",
    ],
}
LINKS = {"usr/bin/omacus": "../lib/omacus/bin/omacus"}


def run(*args, **options):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **options)
    require(result.returncode == 0, f"{args[0]} failed: {result.stderr.decode(errors='replace')[-2000:]}")
    return result.stdout


def linked(path, arch):
    """The libraries a program needs. Fails if it is for another architecture."""
    text = run("readelf", "-hdW", str(path), env={"PATH": os.environ["PATH"], "LC_ALL": "C"}).decode()
    machine = re.search(r"^\s*Machine:\s+(.+?)\s*$", text, re.M)
    require(machine and machine[1] == MACHINES[arch], f"{path.name} is not for {arch}")
    return set(re.findall(r"\(NEEDED\).*?\[(.+?)\]", text))


def packages(libraries, known, name):
    unknown = sorted(set(libraries) - set(known))
    require(not unknown, f"{name} needs libraries that no review has allowed: {', '.join(unknown)}")
    return sorted({known[library] for library in libraries})


def check_release(release):
    """The version and architecture of a release from `mix release`, and its libraries."""
    version = (release / "releases/start_erl.data").read_text().split()[1]
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?", version), "the release has no valid version")
    arch = re.findall(r"^build=(.*)$", (release / f"releases/{version}/env.sh").read_text(), re.M)
    require(len(arch) == 1 and arch[0] in MACHINES, "the release names no known architecture")
    libraries = set()
    for path in sorted(release.rglob("*")):
        require(not path.is_symlink() and (path.is_dir() or path.is_file()),
                f"the release has something else than files: {path.name}")
        if path.is_file():
            with path.open("rb") as file:
                program = file.read(4) == b"\x7fELF"
            if program:
                libraries |= linked(path, arch[0])
    require(libraries, "the release has no programs")
    return version.replace("-", "_"), arch[0], packages(libraries, HEADLESS, "the service")


def make(name, work, variables):
    """Run makepkg on a copy of the definition, as an ordinary user."""
    definition = work / name
    shutil.copytree(HERE / name, definition)
    environment = {"PATH": os.environ["PATH"], "HOME": str(work), "LC_ALL": "C",
                   "BUILDDIR": str(work / "build"), "PKGDEST": str(work / "packages"),
                   "SRCDEST": str(work), "PACKAGER": "Omacus", **variables}
    (work / "packages").mkdir(exist_ok=True)
    # It would only look for the dependencies on the computer that builds.
    run("makepkg", "--config", str(HERE / "makepkg.conf"), "--nodeps", cwd=definition,
        env=environment, stdin=subprocess.DEVNULL)
    package, = (work / "packages").glob(f"{name}-{variables['OMACUS_VERSION']}-*")
    inspect(name, package)


def inspect(name, package):
    """The finished package has only what is listed above, and nothing that runs on installing."""
    plain = package.parent.parent / "plain.tar"
    run("bsdtar", "--format", "pax", "-cf", str(plain), f"@{package}")
    with tarfile.open(plain) as archive:
        entries = archive.getmembers()
    allowed = CONTENTS[name]
    for entry in entries:
        path = entry.name
        if path in (".PKGINFO", ".BUILDINFO", ".MTREE"):
            continue
        inside = any(path == item or (item.endswith("/") and (path + "/").startswith(item))
                     for item in allowed)
        above = entry.isdir() and any(item.startswith(path + "/") for item in allowed)
        require(inside or above, f"{name} contains {path}")
        require(entry.uid == entry.gid == 0, f"{path} does not belong to root")
        if entry.issym():
            require(LINKS.get(path) == entry.linkname, f"{path} is a link to {entry.linkname}")
        else:
            require(entry.isreg() or entry.isdir(), f"{path} is no plain file")
            require(entry.mode & 0o7777 in ((0o755,) if entry.isdir() else (0o644, 0o755)),
                    f"{path} has the mode {entry.mode & 0o7777:04o}")
    plain.unlink()


def build(output, release, candidate):
    version, arch, libraries = check_release(release)
    number = str(RELEASE_NUMBER)
    place = output / arch
    place.mkdir(parents=True, exist_ok=True)
    final, current = place / f"{version}-{number}", place / "current"
    require(not final.exists(), f"{final} exists already, and packages are never replaced")
    work = Path(tempfile.mkdtemp(prefix=".new-", dir=place))
    try:
        common = {"OMACUS_VERSION": version, "OMACUS_RELEASE_NUMBER": number, "OMACUS_ARCH": arch,
                  "OMACUS_OWNER_PROTOCOL": str(OWNER_PROTOCOL)}
        if candidate:
            pin_file = HERE / "omacus-desktop/pin.json"
            require(pin_file.exists(), "no desktop build has been reviewed yet, so there is no pin.json")
            pin = json.loads(pin_file.read_bytes())
            archive, manifest = (path.read_bytes() for path in candidate)
            binary, icon = desktop.verify(archive, manifest, pin, arch, OWNER_PROTOCOL)
            checked = work / "checked"
            checked.mkdir()
            (checked / desktop.APP).write_bytes(binary)
            (checked / desktop.ICON).write_bytes(icon)
            # The manifest also lists what the program loads later, which only it can tell.
            missing = sorted(linked(checked / desktop.APP, arch) - set(pin["libraries"]))
            require(not missing, f"the desktop needs libraries that it does not list: {', '.join(missing)}")
            make("omacus-desktop", work, common | {
                "OMACUS_DESKTOP": str(checked),
                "OMACUS_LIBRARIES": " ".join(packages(pin["libraries"], DESKTOP, "the desktop"))})
        else:
            require(not list(current.glob("omacus-desktop-*")),
                    "the last packages have a desktop, so new ones need one too")
        make("omacus", work, common | {
            "OMACUS_RELEASE": str(release.resolve()), "OMACUS_LIBRARIES": " ".join(libraries)})

        (work / "packages").rename(final)
        (work / "current").symlink_to(final.name)
        os.replace(work / "current", current)
    finally:
        shutil.rmtree(work)
    return final


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output", type=Path)
    parser.add_argument("--release", type=Path, required=True, help="from `mix release`")
    which = parser.add_mutually_exclusive_group(required=True)
    which.add_argument("--desktop", type=Path, nargs=2, metavar=("ARCHIVE", "MANIFEST"))
    which.add_argument("--headless-only", action="store_true")
    args = parser.parse_args()
    try:
        final = build(args.output.absolute(), args.release, args.desktop)
    except (OSError, ValueError, TypeError, KeyError, IndexError) as error:
        sys.exit(f"Nothing was replaced: {error if not isinstance(error, KeyError) else f'no {error}'}")
    print(f"Packages in {final}:", *sorted(path.name for path in final.iterdir()), sep="\n  ")


if __name__ == "__main__":
    main()
