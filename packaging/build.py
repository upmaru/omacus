#!/usr/bin/env python3
"""Build the Arch packages of Omacus.

    build.py OUTPUT --release DIR --desktop ARCHIVE MANIFEST
    build.py OUTPUT --release DIR --headless-only

Everything is checked and packaged in a new directory first. Only then does
OUTPUT/ARCHITECTURE/current name it. Whatever fails before leaves the last packages
as they were. The rules are in docs/packages.md.
"""
import argparse
import fcntl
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
APP_ID = "com.upmaru.omacus.app"
# What docs/candidates.md of the desktop app says a product must ship.
LICENSES = ("HostGrotesk-OFL.txt", "JetBrainsMono-OFL.txt", "Lucide-LICENSE.txt")
MACHINES = {"x86_64": "Advanced Micro Devices X86-64", "aarch64": "AArch64"}

# The only link in the packages, and where it leads.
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
    for name in ("omacus", "omacusd"):
        require(os.access(release / "bin" / name, os.X_OK), f"the release has no command {name}")
    return version.replace("-", "_"), arch[0], packages(libraries, HEADLESS, "the service")


def make(name, work, variables, files):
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
    inspect(name, package, files)


def inspect(name, package, files):
    """The finished package has exactly these files, and nothing that runs on installing.

    `files` has the path of each in the package and where it comes from.
    """
    plain = package.parent.parent / "plain.tar"
    run("bsdtar", "--format", "pax", "-cf", str(plain), f"@{package}")
    missing = set(files)
    directories = {str(above) for path in files for above in Path(path).parents}
    with tarfile.open(plain) as archive:
        for entry in archive:
            path = entry.name
            if path in (".PKGINFO", ".BUILDINFO", ".MTREE"):
                continue
            require(path in (directories if entry.isdir() else files), f"{name} contains {path}")
            require(entry.uid == entry.gid == 0, f"{path} does not belong to root")
            missing.discard(path)
            mode = 0o755
            if entry.issym():
                require(LINKS.get(path) == entry.linkname, f"{path} is a link to {entry.linkname}")
                continue
            if not entry.isdir():
                require(entry.isreg() and path not in LINKS, f"{path} is not the expected kind of file")
                require(archive.extractfile(entry).read() == files[path].read_bytes(), f"{path} was changed")
                mode = 0o755 if files[path].stat().st_mode & 0o100 else 0o644
            require(entry.mode & 0o7777 == mode, f"{path} has the mode {entry.mode & 0o7777:04o}")
    require(not missing, f"{name} is without {', '.join(sorted(missing)[:3])}")
    plain.unlink()


def build(output, release, candidate):
    version, arch, libraries = check_release(release)
    number = str(RELEASE_NUMBER)
    place = output / arch
    place.mkdir(parents=True, exist_ok=True)
    # One build at a time, or a slower one could undo what this one found out. Linux ends
    # the lock with the program, in whatever way that ends.
    lock = os.open(place, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(lock)
        raise ValueError(f"another build is running in {place}") from None
    try:
        return build_locked(place, version, number, arch, libraries, release, candidate)
    finally:
        os.close(lock)


def build_locked(place, version, number, arch, libraries, release, candidate):
    final, current = place / f"{version}-{number}", place / "current"
    require(not final.exists(), f"{final} exists already, and packages are never replaced")
    work = Path(tempfile.mkdtemp(prefix=".new-", dir=place))
    try:
        common = {"OMACUS_VERSION": version, "OMACUS_RELEASE_NUMBER": number, "OMACUS_ARCH": arch,
                  "OMACUS_OWNER_PROTOCOL": str(OWNER_PROTOCOL)}
        if candidate:
            # Each architecture has its own, so that one can wait for its review.
            pin_file = HERE / f"omacus-desktop/pins/{arch}.json"
            require(pin_file.exists(), f"no desktop build for {arch} has been reviewed yet, so there is no pin for it")
            pin = json.loads(pin_file.read_bytes())
            archive, manifest = (path.read_bytes() for path in candidate)
            binary, icon = desktop.verify(archive, manifest, pin, arch, OWNER_PROTOCOL)
            checked = work / "checked"
            checked.mkdir()
            (checked / desktop.APP).write_bytes(binary)
            (checked / desktop.APP).chmod(0o755)
            (checked / desktop.ICON).write_bytes(icon)
            # The manifest also lists what the program loads later, which only it can tell.
            missing = sorted(linked(checked / desktop.APP, arch) - set(pin["libraries"]))
            require(not missing, f"the desktop needs libraries that it does not list: {', '.join(missing)}")
            source = HERE / "omacus-desktop"
            files = {
                "usr/bin/omacus-desktop": checked / desktop.APP,
                f"usr/share/icons/hicolor/scalable/apps/{APP_ID}.svg": checked / desktop.ICON,
                f"usr/share/applications/{APP_ID}.desktop": source / f"{APP_ID}.desktop",
                "usr/share/omacus-desktop/pin.json": pin_file,
                **{f"usr/share/licenses/omacus-desktop/{name}": source / "licenses" / name for name in LICENSES},
            }
            make("omacus-desktop", work, common | {
                "OMACUS_DESKTOP": str(checked),
                "OMACUS_LIBRARIES": " ".join(packages(pin["libraries"], DESKTOP, "the desktop"))}, files)
        else:
            require(not list(current.glob("omacus-desktop-*")),
                    "the last packages have a desktop, so new ones need one too")
        files = {f"usr/lib/omacus/{path.relative_to(release)}": path
                 for path in release.rglob("*") if path.is_file()}
        files["usr/bin/omacus"] = release / "bin/omacus"
        make("omacus", work, common | {
            "OMACUS_RELEASE": str(release.resolve()), "OMACUS_LIBRARIES": " ".join(libraries)}, files)
        source = HERE / "omacus-shell"
        files = {f"usr/share/omacus-shell/{path.relative_to(source)}": path
                 for path in source.glob("plugin/**/*") if path.is_file()}
        files["usr/share/omacus-shell/hyprland-shortcut.lua"] = source / "hyprland-shortcut.lua"
        files["usr/share/doc/omacus-shell/README.md"] = source / "README.md"
        make("omacus-shell", work, common, files)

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
