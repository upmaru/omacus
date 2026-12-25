"""Checks the widget in the real bar of Omarchy. Run by shell.sh, which has the rules."""
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import struct
import subprocess
import sys
import time

TEST, HOME, RUN = Path("/run/test"), Path.home(), Path(os.environ["XDG_RUNTIME_DIR"])
OMARCHY = Path(os.environ["OMARCHY_PATH"])
CONFIG = HOME / ".config/omarchy"
ID = "upmaru.omacus"
READY = '{"target":"exos-example-1","health":"ready"}'
# Follows the call that the widget makes, and says if a second one runs beside it.
COMMAND = """#!/bin/bash
exec 9>>/run/test/lock
flock -n 9 || echo overlap >>/run/test/log
echo "call $(date +%s.%N) $*" >>/run/test/log
. /run/test/mode
"""
spawned = []


def ok(name):
    print(f"ok      {name}", flush=True)


def fail(text):
    log = TEST / "shell.log"
    lines = log.read_text(errors="replace").splitlines() if log.exists() else []
    about = [line for line in lines if "omacus" in line.lower()][-20:]
    sys.exit(f"FAILED  {text}\n" + "\n".join(about))


def until(what, check, seconds=20):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if result := check():
            return result
        time.sleep(0.05)
    fail(f"{what}: not within {seconds} seconds, but {seen()}")


def run(*args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=30)
    if result.returncode:
        fail(f"{' '.join(args)}: {result.stdout} {result.stderr}")
    return result.stdout


def spawn(*args, log="log.txt", **env):
    process = subprocess.Popen(args, env=os.environ | env, stdin=subprocess.DEVNULL,
                               stdout=open(TEST / log, "ab"), stderr=subprocess.STDOUT)
    spawned.append(process)
    return process


def program(name, text):
    path = TEST / "bin" / name
    path.unlink(missing_ok=True)
    path.write_text(text)
    path.chmod(0o755)


def answers(script):
    """What the invented command does from now on."""
    new = TEST / "mode.new"
    new.write_text(script + "\n")
    new.rename(TEST / "mode")


def prints(text, code=0):
    return f"printf '%s\\n' '{text}'\nexit {code}"


def logged(word):
    path = TEST / "log"
    return [line for line in path.read_text().splitlines() if line.startswith(word)] if path.exists() else []


def calling():
    """The processes of the call, which all hold the lock."""
    found = []
    for path in Path("/proc").glob("[0-9]*"):
        try:
            if any(os.readlink(fd) == "/run/test/lock" for fd in (path / "fd").iterdir()):
                found.append(int(path.name))
        except OSError:
            pass
    return found


def session(outputs=1, scale=1, height=300):
    global Atspi
    program("omacus", COMMAND)
    (TEST / "clients").write_text("[]")
    spawn("dbus-daemon", "--session", f"--address={os.environ['DBUS_SESSION_BUS_ADDRESS']}", "--nofork",
          "--nopidfile", ATSPI_DBUS_IMPLEMENTATION="dbus-daemon")
    (TEST / "sway").write_text(f"output * resolution 1280x{height} scale {scale}\nxwayland disable\n"
                               "output * background #808080 solid_color\n")
    spawn("sway", "--unsupported-gpu", "-c", str(TEST / "sway"), WLR_BACKENDS="headless",
          WLR_LIBINPUT_NO_DEVICES="1", WLR_RENDERER="pixman", WLR_HEADLESS_OUTPUTS=str(outputs))
    os.environ["WAYLAND_DISPLAY"] = "wayland-1"
    until("the compositor", lambda: (RUN / "bus").exists() and list(RUN.glob("sway-ipc.*")) and (RUN / "wayland-1").exists())
    os.environ["SWAYSOCK"] = str(next(RUN.glob("sway-ipc.*")))
    run("busctl", f"--address={os.environ['DBUS_SESSION_BUS_ADDRESS']}", "set-property", "org.a11y.Bus",
        "/org/a11y/bus", "org.a11y.Status", "IsEnabled", "b", "true")
    import gi
    gi.require_version("Atspi", "2.0")
    from gi.repository import Atspi
    # A dark theme as Omarchy ships it, and a bar that does not show the wallpaper.
    theme("tokyo-night")
    CONFIG.mkdir(parents=True)
    config = json.loads((OMARCHY / "config/omarchy/shell.json").read_text())
    config["bar"]["background"] = "opaque"
    # Nobody touches this desktop for minutes, and a lock would hide what the widget does.
    config["idle"] = {"screensaver": 0, "lock": 0}
    (CONFIG / "shell.json").write_text(json.dumps(config))


def theme(name):
    current = HOME / ".local/state/omarchy/current/theme"
    current.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(OMARCHY / "themes" / name / "colors.toml", current / "colors.toml")


def shell():
    process = spawn("quickshell", "-n", "-p", str(OMARCHY / "shell"), "--no-color", log="shell.log",
                    QS_DISABLE_FILE_WATCHER="1", QS_NO_RELOAD_POPUP="1", QS_DISABLE_CRASH_HANDLER="1")
    until("the shell", lambda: subprocess.run(["omarchy-shell", "shell", "ping"], capture_output=True).returncode == 0)
    until("the bar", lambda: "omarchy.clock" in run("omarchy-shell", "shell", "listPlugins"))
    return process


def buttons():
    """Every named object of the shell, for assistive technology."""
    found = []

    def walk(node, depth=0):
        try:
            if node is None or depth > 40:
                return
            if node.get_name():
                found.append(node)
            for index in range(node.get_child_count()):
                walk(node.get_child_at_index(index), depth + 1)
        except Exception:  # It can go away at any time.
            pass

    Atspi.get_desktop(0).clear_cache()
    walk(Atspi.get_desktop(0))
    return found


def widgets():
    return [node for node in buttons() if (node.get_name() or "").startswith("Omacus: ")]


def seen():
    try:
        return [(node.get_name(), node.get_description()) for node in widgets()]
    except Exception:
        return []


def says(word, *texts, count=1):
    names = seen()
    return len(names) == count and all(name == f"Omacus: {word}" and all(text in about for text in texts)
                                       for name, about in names)


def turn_on():
    """As in packaging/omacus-shell/README.md."""
    plugins = CONFIG / "plugins"
    plugins.mkdir(exist_ok=True)
    (plugins / ID).symlink_to("/usr/share/omacus-shell/plugin")
    run("omarchy-shell", "shell", "rescanPlugins")
    until("the shell finds it", lambda: ID in run("omarchy-shell", "shell", "listPlugins"))
    run("omarchy-plugin-enable", ID, "--section", "right")


def reload():
    run("omarchy-shell", "shell", "reloadPlugins")


def widget():
    node = until("the widget", widgets)[0]
    box = node.get_extents(Atspi.CoordType.WINDOW)
    return box.x, box.y, box.width, box.height


def picture(name, x, y, width, height):
    pictures = TEST / "pictures"
    pictures.mkdir(exist_ok=True)
    run("grim", "-g", f"{x},{y} {width}x{height}", str(pictures / f"{name}.png"))


def colors(x, y, width, height):
    """The colors of the pixels there."""
    data = subprocess.run(["grim", "-t", "ppm", "-g", f"{x},{y} {width}x{height}", "-"],
                          capture_output=True, check=True).stdout
    pixels = data.split(b"\n", 3)[3]
    return {tuple(pixels[at:at + 3]) for at in range(0, len(pixels), 3)}


def pixels(start, end):
    return subprocess.run(["grim", "-t", "ppm", "-g", f"{start},0 {end - start}x26", "-"],
                          capture_output=True, check=True).stdout


def color(name, key):
    for line in (OMARCHY / "themes" / name / "colors.toml").read_text().splitlines():
        if line.split("=")[0].strip() == key:
            value = line.split('"')[1].lstrip("#")
            return tuple(bytes.fromhex(value))
    fail(f"{name} has no {key}")


def one_at_a_time():
    if logged("overlap"):
        fail("two calls ran at the same time")
    wrong = [line for line in logged("call") if not line.endswith(" status --json")]
    if wrong:
        fail(f"another call: {wrong}")


def gone(what, seconds=3):
    until(f"{what} ends the call", lambda: not calling(), seconds)


def states():
    """Every answer, in a dark and a light theme."""
    markup = '<img src="file:///etc/passwd">'
    listed = [
        # name, answer, word, explanation, in the color for trouble
        ("ready", prints(READY), "Ready", "Omacus is ready", False),
        ("starting", prints(READY.replace("ready", "starting")), "Starting", "Omacus is starting", False),
        ("failed", prints(READY.replace("ready", "failed")), "Failed", "can't reach ExOS", True),
        ("connecting", "sleep 6\n" + prints(READY), "Connecting", "Nothing has been verified yet", False),
        ("not-set-up", prints('{"error":"not_set_up"}', 3), "Not set up", "isn't set up", False),
        ("not-running", prints('{"error":"not_running"}', 4), "Offline", "isn't running", True),
        ("unverified", prints('{"error":"unverified"}', 5), "Not verified", "can't be verified", True),
        ("refused", prints('{"error":"refused"}', 6), "No access", "isn't its owner", True),
        ("unsupported", prints('{"error":"unsupported"}', 7), "Incompatible", "don't match", True),
        ("unreadable", prints('{"error":"unreadable"}', 8), "Incompatible", "unreadable reply", True),
        ("lost", prints('{"error":"lost"}', 9), "Offline", "didn't answer in time", True),
        ("no-command", None, "Not checked", "is missing or can't start", False),
        # The rest look like one of those above.
        (None, "kill -SEGV $$", "Not checked", "ended without a known answer", False),
        (None, "kill -KILL $$", "Not checked", "ended without a known answer", False),
        (None, prints("", 1), "Not checked", "ended without a known answer", False),
        (None, prints(READY, 2), "Not checked", "ended without a known answer", False),
        (None, prints(READY, 3), "Incompatible", "unreadable reply", True),
        (None, prints('{"error":"lost"}', 4), "Incompatible", "unreadable reply", True),
        (None, prints('{"error":"not_running"}'), "Incompatible", "unreadable reply", True),
        (None, prints(READY.replace("ready", "fine")), "Incompatible", "unreadable reply", True),
        (None, prints(READY.replace("ready", markup.replace('"', '\\\\"'))), "Incompatible", "unreadable reply", True),
        (None, prints('{"health":"ready"}'), "Incompatible", "unreadable reply", True),
        (None, prints("null"), "Incompatible", "unreadable reply", True),
        (None, prints(READY + READY), "Incompatible", "unreadable reply", True),
        (None, prints(READY[:-1]), "Incompatible", "unreadable reply", True),
        (None, prints(""), "Incompatible", "unreadable reply", True),
        (None, prints(markup), "Incompatible", "unreadable reply", True),
        # A good answer with fewer than 4096 characters, but more bytes.
        (None, prints(READY.replace("exos-example-1", "\u20ac" * 1500)), "Incompatible", "unreadable reply", True),
        # Too much, with and without lines, and with a good answer in front. They never stop.
        (None, "exec yes", "Incompatible", "unreadable reply", True),
        (None, "exec tr '\\0' a </dev/zero", "Incompatible", "unreadable reply", True),
        (None, f"echo '{READY}'\nexec yes ''", "Incompatible", "unreadable reply", True),
    ]
    session(scale=2, height=1400)
    for name, kind in (("tokyo-night", "dark"), ("catppuccin-latte", "light")):
        theme(name)
        program("omacus", COMMAND)
        answers(prints(READY))
        running = shell()
        if kind == "dark":
            time.sleep(2)
            if widgets() or logged("call"):
                fail("the widget runs before the owner turned it on")
            ok("installing the package leaves the bar alone")
            text = Path("/usr/share/omacus-shell/hyprland-shortcut.lua").read_text()
            lines = [line for line in text.splitlines() if line and not line.startswith("--")]
            if len(lines) != 1 or not lines[0].startswith('o.bind("SUPER + ALT + O", "Omacus", {'):
                fail(f"the example has other lines: {lines}")
            used = [path.name for path in (OMARCHY / "default/hypr").rglob("*.lua")
                    if '"SUPER + ALT + O"' in path.read_text()]
            if used:
                fail(f"Omarchy uses the keys of the example in {used}")
            ok("the example of a shortcut binds one key, which Omarchy does not use")
            turn_on()
        until("the widget", lambda: says("Ready"))
        trouble = color(name, "red")
        for shot, script, word, about, alert in listed:
            if kind == "light" and not shot:
                continue
            program("omacus", COMMAND)
            if script is None:
                (TEST / "bin/omacus").unlink()
            else:
                answers(script)
            reload()
            until(f"{shot or script!r} shows {word}", lambda: says(word, about))
            if shot != "connecting":
                gone(shot or script)
            until(f"the color of {shot or script!r}", lambda: (trouble in colors(*widget())) == alert, 5)
            if shot:
                x, y, width, height = widget()
                picture(f"{kind}-{shot}", x, y, width, height)
            shown = " ".join(f"{node.get_name()} {node.get_description()}" for node in buttons())
            if "exos-example-1" in shown or "img" in shown:
                fail(f"the bar shows something of the answer: {shown}")
            gone("the answer", 10)
        ok(f"{len(listed) if kind == 'dark' else len([1 for item in listed if item[0]])} answers have the right word, "
           f"explanation and color in a {kind} theme, and nothing of them is shown")
        if kind == "dark":
            program("omacus", COMMAND)
            (TEST / "bin/omacus").chmod(0o644)
            reload()
            until("a command that cannot start", lambda: says("Not checked", "can't start"))
            (TEST / "bin/omacus").unlink()
            (TEST / "bin/omacus").symlink_to("/opt/omacusd/bin/omacus")
            reload()
            until("the real command", lambda: says("Not set up", "isn't set up"))
            ok("the real command, on this computer without an account for Omacus, gives Not set up")
        else:
            program("omacus", COMMAND)
            answers(prints('{"error":"not_running"}', 4))
            run("omarchy-bar", "position", "left")
            reload()
            until("a bar at the side", lambda: says("Offline"))
            x, y, width, height = widget()
            if width > 40:
                fail(f"the widget is {width} wide in a bar at the side")
            picture("light-side", 0, max(y - 60, 0), width + 20, height + 120)
            ok("a bar at the side shows the icon, and the word to screen readers")
        running.terminate()
        running.wait(10)
    one_at_a_time()


class Pointer:
    """A mouse. The compositor has none until some program brings one."""

    def __init__(self):
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.connect(str(RUN / os.environ["WAYLAND_DISPLAY"]))
        self.send(1, 1, struct.pack("=I", 2))  # wl_display.get_registry
        self.send(1, 0, struct.pack("=I", 3))  # wl_display.sync
        name, data = None, b""
        wanted = "zwlr_virtual_pointer_manager_v1"
        while name is None:
            data += self.socket.recv(65536)
            while len(data) >= 8 and len(data) >= (size := struct.unpack_from("=I", data, 4)[0] >> 16):
                target, opcode = struct.unpack_from("=II", data)
                if target == 2 and opcode & 0xFFFF == 0:  # wl_registry.global
                    length = struct.unpack_from("=I", data, 12)[0]
                    if data[16:16 + length - 1].decode() == wanted:
                        name = struct.unpack_from("=I", data, 8)[0]
                data = data[size:]
        text = wanted.encode() + b"\0"
        text += b"\0" * (-len(text) % 4)
        self.send(2, 0, struct.pack("=II", name, len(wanted) + 1) + text + struct.pack("=II", 1, 4))  # bind
        self.send(4, 0, struct.pack("=II", 0, 5))  # create_virtual_pointer, for any seat
        until("the mouse", lambda: json.loads(run("swaymsg", "-rt", "get_seats"))[0]["capabilities"])

    def send(self, target, opcode, body):
        self.socket.sendall(struct.pack("=II", target, (len(body) + 8) << 16 | opcode) + body)

    def move(self, x, y):
        run("swaymsg", "seat - cursor set", str(x), str(y))

    def click(self, button=1):
        run("swaymsg", f"seat - cursor press button{button}, seat - cursor release button{button}")


def calls():
    return [float(line.split()[1]) for line in logged("call")]


def pointing():
    """The mouse, on two monitors."""
    session(outputs=2)
    answers("sleep 2\n" + prints(READY))
    program("omacus-desktop", "#!/bin/sh\necho opened >>/run/test/log\nsleep 1000\n")
    shell()
    turn_on()
    until("both widgets", lambda: says("Ready", "Click to open the app", count=2))
    time.sleep(1)
    if len(calls()) != 1:
        fail(f"two bars made {len(calls())} calls")
    ok("the bars of two monitors share one call")

    x, y, width, height = widget()
    below = x - 60, y + height + 8, 120, 30

    def tip():
        """The pixels below the bar, if a tooltip is there."""
        found = colors(*below)
        return found if len(found) > 1 else None

    mouse = Pointer()
    aside, there = (400, 200), (x + width // 2, y + height // 2)
    mouse.move(*aside)
    if tip():
        fail("there is a tooltip already")
    until("ten seconds", lambda: time.time() - calls()[-1] > 10.5)
    answers("sleep 3\n" + prints(READY.replace("ready", "failed")))
    mouse.move(*there)
    until("a call for the pointer", lambda: len(calls()) == 2, 3)
    until("the tooltip", tip, 3)
    picture("tooltip", x - 450, 0, 640, 100)
    before = (TEST / "pictures/tooltip.png").read_bytes()
    until("the new answer", lambda: says("Failed", count=2))
    time.sleep(0.5)
    picture("tooltip-later", x - 450, 0, 640, 100)
    if not tip() or before == (TEST / "pictures/tooltip-later.png").read_bytes():
        fail("the open tooltip did not follow the new answer")
    for _ in range(10):
        mouse.move(*aside)
        mouse.move(*there)
    time.sleep(0.5)
    if len(calls()) != 2:
        fail(f"pointing again and again made {len(calls())} calls")
    ok("pointing asks again, at most every ten seconds, and an open tooltip follows the answer")

    mouse.click(3)
    mouse.click(2)
    time.sleep(1)
    if logged("opened"):
        fail("another button opened the desktop")
    for _ in range(10):
        mouse.click()
    until("the desktop", lambda: logged("opened"), 5)
    time.sleep(2)
    if len(logged("opened")) != 1:
        fail(f"ten quick clicks opened {len(logged('opened'))} windows")
    if json.loads((CONFIG / "shell.json").read_text())["bar"]["background"] != "opaque":
        fail("the bar took the clicks as its own and changed its background")
    ok("ten quick clicks open the desktop once and do nothing to the bar, and neither do other buttons")
    time.sleep(2)
    (TEST / "clients").write_text('[{"class":"com.upmaru.omacus.app","title":"Omacus","address":"0xabc"}]')
    mouse.click()
    until("its window", lambda: [line for line in logged("hyprctl dispatch") if "0xabc" in line], 5)
    if len(logged("opened")) != 1:
        fail("it was opened again")
    ok("a click brings the window of an open desktop to the front")

    (TEST / "bin/omacus-desktop").unlink()
    (TEST / "clients").write_text("[]")
    time.sleep(3)
    focused = len(logged("hyprctl dispatch"))
    mouse.click()
    until("the missing desktop", lambda: says("Failed", "The desktop app isn't installed", count=2), 5)
    until("the tooltip about it", tip, 3)
    time.sleep(0.5)
    picture("tooltip-no-desktop", x - 450, 0, 640, 100)
    if len(logged("opened")) != 1 or len(logged("hyprctl dispatch")) != focused:
        fail("something opened")
    ok("without the desktop a click says so and opens nothing")

    program("omacus-desktop", "#!/bin/sh\necho opened >>/run/test/log\nsleep 1000\n")
    time.sleep(3)
    node = widgets()[0]
    if node.get_role() != Atspi.Role.BUTTON or not node.do_action(0):
        fail("assistive technology finds no button to press")
    until("the desktop again", lambda: len(logged("opened")) == 2, 5)
    ok("assistive technology finds a button with a name, and can press it")
    one_at_a_time()


def timing():
    """The real times, so this part waits a lot."""
    session()
    answers("exec sleep 1000")
    shell()
    turn_on()
    until("a call", calls)
    asked = calls()[0]
    until("the end of its patience", lambda: says("Offline", "didn't answer in time"))
    if not 14 < time.time() - asked < 18:
        fail(f"it waited {time.time() - asked} seconds")
    gone("the time limit")
    ok("a command that hangs is ended after 15 seconds")

    answers(prints(READY))
    until("the next call", lambda: len(calls()) == 2, 70)
    if not 59 < calls()[1] - asked < 67:
        fail(f"the next call came after {calls()[1] - asked} seconds")
    until("its answer", lambda: says("Ready"))
    ok("the next call comes a minute after the last one")
    one_at_a_time()


def sleeping():
    """As if the computer had slept."""
    session()
    answers("sleep 6\n" + prints(READY.replace("ready", "failed")))
    running = shell()
    turn_on()
    until("the first word", lambda: says("Connecting"))
    time.sleep(2)
    # Pictures, because assistive technology can lose sight of a program that did not answer
    # for so long. Only the word, as the edges of the icon are not always drawn the same.
    x, _, width, _ = widget()
    word = x - 20, x + width - 24
    connecting = pixels(*word)
    until("an answer", lambda: says("Failed"))
    time.sleep(1)
    failed = pixels(*word)
    answers(prints(READY))
    reload()
    until("another answer", lambda: says("Ready"))
    time.sleep(1)
    ready = pixels(*word)
    if len({connecting, failed, ready}) != 3:
        fail("the bar looks the same with another word")

    def sleep():
        os.kill(running.pid, signal.SIGSTOP)
        answers("sleep 10\n" + prints(READY))
        time.sleep(90)
        os.kill(running.pid, signal.SIGCONT)

    # First during a call, while assistive technology still sees the widget.
    answers("sleep 4\n" + prints(READY.replace("ready", "failed")))
    reload()
    until("a call", calling)
    time.sleep(1)
    sleep()

    def answered():
        now = pixels(*word)
        if now == failed:
            fail("it shows the answer from before the sleep")
        return now == ready

    until("a new answer", answered, 30)
    ok("an answer that arrived while the computer slept is not shown, and it asks again")

    sleep()
    until("the end of the old answer", lambda: pixels(*word) == connecting, 9)
    until("a new answer", lambda: pixels(*word) == ready, 20)
    ok("after 90 seconds of sleep the old state is not shown, until there is a new answer")
    one_at_a_time()


LOCK = """
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root
  QtObject { id: invented; property bool sessionLocked: false }
  property var service: Qt.createComponent("file:///usr/share/omacus-shell/plugin/Service.qml").createObject(root, { shell: invented })
  // As in a bar that offers no service.
  property var widget: Qt.createComponent("file:///usr/share/omacus-shell/plugin/BarWidget.qml").createObject(root)
  IpcHandler {
    target: "test"
    function words(): string { return root.widget.word + "\\n" + root.widget.explanation + root.widget.action }
    function lock(value: bool): void { invented.sessionLocked = value }
    function situation(): string { return root.service.situation }
  }
}
"""


def ending():
    """What is left when the widget goes away, and what happens behind a locked screen."""
    session()
    answers(prints(READY))
    running = shell()
    turn_on()
    until("the widget", lambda: says("Ready"))
    config = json.loads((CONFIG / "shell.json").read_text())
    if [entry["id"] for entry in config["bar"]["layout"]["right"]].count(ID) != 1:
        fail("the widget is not in the owner's configuration")

    def hang():
        gone("the last answer")
        answers("exec sleep 1000")
        reload()
        until("a call", calling)

    hang()
    run("omarchy-plugin-disable", ID)
    until("a bar without it", lambda: not widgets())
    gone("turning the widget off")
    count = len(calls())
    run("omarchy-plugin-enable", ID, "--section", "left")
    until("the widget again", lambda: says("Connecting"))
    until("another call", lambda: calling() and len(calls()) > count)
    if len(calls()) != count + 1:
        fail("it went on asking while it was off")
    run("omarchy-plugin-remove", ID, "--yes")
    until("a bar without it", lambda: not widgets())
    gone("removing the plugin")
    if ID in (CONFIG / "shell.json").read_text() or list((CONFIG / "plugins").iterdir()):
        fail("turning it off left something")
    if not Path("/usr/share/omacus-shell/plugin/manifest.json").exists():
        fail("removing the plugin removed the package's files")
    ok("turning the widget off or removing it ends the call, and leaves nothing in the home directory")

    turn_on()
    for name, number in (("a crash", signal.SIGKILL), ("a stop", signal.SIGTERM)):
        until("a call", calling)
        os.kill(running.pid, number)
        running.wait(10)
        gone(f"{name} of the shell")
        running = shell()
    ok("a call ends with the shell, also if that is killed")
    running.terminate()
    running.wait(10)

    here = HOME / "invented"
    here.mkdir()
    for name in ("Commons", "Ui"):
        (here / name).symlink_to(OMARCHY / "shell" / name)
    (here / "shell.qml").write_text(LOCK)
    (TEST / "log").unlink()
    answers(prints(READY))
    spawn("quickshell", "-n", "-p", str(here), "--no-color", log="shell.log")

    def ask(*args):
        result = subprocess.run(["quickshell", "ipc", "-p", str(here), "call", "test", *args],
                                capture_output=True, text=True)
        return result.stdout.strip()

    until("the answer", lambda: ask("situation") == "ready")
    words = ask("words")
    if words.splitlines() != ["Not checked", "This widget can't ask Omacus", "Only the bar that comes with Omarchy can run it."]:
        fail(f"without a service it says {words}")
    ok("in a bar that offers no service it says Not checked")
    ask("lock", "true")
    answers("sleep 2\n" + prints(READY))
    if ask("situation") != "checking":
        fail(f"behind the lock it still says {ask('situation')}")
    time.sleep(65)
    if len(calls()) != 1:
        fail("it asks while the session is locked")
    ask("lock", "false")
    until("a call after the lock", lambda: len(calls()) == 2, 2)
    if ask("situation") != "checking":
        fail(f"after the lock it says {ask('situation')} at once")
    until("the new answer", lambda: ask("situation") == "ready")
    ok("it does not ask while the session is locked, and shows no old state afterwards")
    one_at_a_time()


PARTS = {"states": states, "pointer": pointing, "time": timing, "sleep": sleeping, "ends": ending}
if __name__ == "__main__":
    if os.getpid() != 1 or HOME != Path("/home/owner"):
        sys.exit("This only runs inside test/shell.sh.")
    PARTS[sys.argv[1]]()
    pictures = TEST / "pictures"
    if pictures.exists():
        subprocess.run(["tar", "-cf", "-", "-C", str(pictures), "."], stdout=3, check=True)
