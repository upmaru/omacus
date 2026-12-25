"""Compares `omacus status --json` with the desktop app. Run by compare-clients.sh.

The app is the production executable, in a window of a headless Wayland
compositor. Its report is the text it gives to assistive technology.
"""
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import threading
import time

OWNER, SERVICE, ROUTER, OTHER = 101, 102, 103, 104
DIRECTORY, SOCKET = Path("/run/omacus"), Path("/run/omacus/owner.sock")
ROUTER_SOCKET = Path("/run/router/router.sock")
SAMPLES = Path("/opt/samples")
LOG = "/tmp/log"

# How the app words each condition: its heading and its reason. The keys are the
# command's names for them. A verified status that is kept changes the heading.
WORDS = {
    "not_set_up": ("Setup required", "Omacus is not set up on this device"),
    "not_running": ("Offline", "The Omacus service is not running"),
    "unverified": ("Access denied", "Another program may be answering in place of the Omacus service"),
    "refused": ("Access denied", "This account is not the owner of the Omacus service"),
    "unsupported": ("Incompatible version", "The service uses another protocol version. Update Omacus."),
    "unreadable": ("Incompatible version", "Unreadable reply from the Omacus service"),
    "lost": ("Offline", "Waiting for the Omacus service"),
}
# After these the app keeps the last verified status and marks it as stale. The
# command has nothing to keep. After any other failure the app shows no status.
KEEPS = ("not_running", "lost")


def spawn(uid, *args, **env):
    env = {"PATH": "/usr/bin", "HOME": "/tmp", "LANG": "C.UTF-8", **env}
    drop = ["setpriv", "--reuid", str(uid), "--regid", str(uid), "--clear-groups"]
    log = open(LOG, "ab")
    return subprocess.Popen([*drop, *map(str, args)], env=env, stdout=subprocess.PIPE,
                            stderr=log, stdin=subprocess.DEVNULL)


def until(what, check, seconds=15):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if result := check():
            return result
        time.sleep(0.1)
    raise SystemExit(f"{what} did not happen\n{Path(LOG).read_text(errors='replace')[-3000:]}")


class Desktop:
    """The app in its own session, under one account."""

    def __init__(self, uid):
        run = Path(f"/run/session-{uid}-{time.monotonic_ns()}")
        run.mkdir(mode=0o700)
        os.chown(run, uid, uid)
        bus = f"unix:path={run}/bus"
        self.uid, self.last = uid, None
        self.env = {"XDG_RUNTIME_DIR": str(run), "DBUS_SESSION_BUS_ADDRESS": bus,
                    "WAYLAND_DISPLAY": "wayland-1"}
        # The other bus implementation needs systemd.
        daemon = spawn(uid, "dbus-daemon", "--session", f"--address={bus}", "--nofork", "--nopidfile",
                       XDG_RUNTIME_DIR=str(run), ATSPI_DBUS_IMPLEMENTATION="dbus-daemon")
        config = run / "sway"
        config.write_text("output HEADLESS-1 resolution 960x640\nxwayland disable\n")
        config.chmod(0o644)
        compositor = spawn(uid, "sway", "--unsupported-gpu", "-c", config, XDG_RUNTIME_DIR=str(run),
                           WLR_BACKENDS="headless", WLR_LIBINPUT_NO_DEVICES="1", WLR_RENDERER="pixman")
        until("The session", lambda: (run / "bus").exists() and (run / "wayland-1").exists())
        enable = spawn(uid, "busctl", f"--address={bus}", "set-property", "org.a11y.Bus",
                       "/org/a11y/bus", "org.a11y.Status", "IsEnabled", "b", "true", **self.env)
        if enable.wait(20):
            raise SystemExit("Accessibility could not be turned on")
        self.processes = [spawn(uid, "/opt/opsmaru-desktop", **self.env), compositor, daemon]
        until("The app's window", self.names)

    def names(self):
        out, _ = spawn(self.uid, sys.executable, "-I", __file__, "read", **self.env).communicate(timeout=20)
        return json.loads(out or "[]")

    def report(self):
        """What the app says now, in the command's words where it has one."""
        if self.processes[0].poll() is not None:
            return {"says": "the app has ended"}
        names = self.names()
        fact = lambda field: next((n[len(field) + 2:] for n in names if n.startswith(f"{field}: ")), None)
        spoken = next((n for n in names if "Freshness: " in n and ". " in n), "")
        heading, freshness = fact("Connection"), fact("Freshness")
        label = "Last known health" if freshness == "Stale" else "Service health"
        report = {"heading": heading, "target": fact("Target"), "freshness": freshness, "health": fact(label)}
        words = [word for word, (_, reason) in WORDS.items() if spoken.endswith(f" {reason}")]
        if heading == "Connected" and not words:
            words = ["current"]
        # Both the page and the announcement have to say it. The announcement
        # never names the target.
        same = f"{heading}. {label}: {report['health']}. Freshness: {freshness}. "
        if len(words) != 1 or not spoken.startswith(same):
            return {**report, "says": f"unknown: {spoken}"}
        return {**report, "says": words[0]}

    def close(self):
        for process in self.processes:
            process.terminate()
            process.wait(20)


def read():
    """Every name in the app's accessibility tree, as a JSON list."""
    import gi
    gi.require_version("Atspi", "2.0")
    from gi.repository import Atspi
    names = []

    def walk(node):
        if node is not None:
            names.append(node.get_name() or "")
            for index in range(node.get_child_count()):
                walk(node.get_child_at_index(index))

    try:
        root = Atspi.get_desktop(0)
        for index in range(root.get_child_count()):
            app = root.get_child_at_index(index)
            if app is not None and app.get_name() == "opsmaru-desktop":
                walk(app)
    except gi.repository.GLib.Error:
        names = []  # The tree changed underneath. The caller reads again.
    print(json.dumps(names))


def command(uid):
    """Start `omacus status --json`. Returns a function that waits for its report."""
    process = spawn(uid, "/opt/omacusd/bin/omacus", "status", "--json")

    def wait():
        out, _ = process.communicate(timeout=30)
        report = json.loads(out)
        if (process.returncode == 0) != ("health" in report):
            raise SystemExit(f"Exit code {process.returncode} does not fit {report}")
        return report
    return wait


def expected(report, last):
    """What the app has to show at the moment the command reports this."""
    if "health" in report:
        return {"says": "current", "heading": "Connected", "freshness": "Current",
                "target": report["target"], "health": report["health"].capitalize()}
    error = report["error"]
    if error in KEEPS and last:
        return {"says": error, "heading": "Connection lost", "freshness": "Stale",
                "target": f"Last known · {last['target']}", "health": last["health"].capitalize()}
    return {"says": error, "heading": WORDS[error][0], "freshness": "Unavailable",
            "target": "Unverified", "health": "Unknown"}


findings, passed = [], 0


def compare(name, desktop, wanted, seconds=15, differs=None):
    """Both have to report `wanted`, a health or an error, within `seconds`.

    A change takes a moment to arrive, so ask again until then. The app is read
    before and after the command, and only counts if it said the same twice.
    `differs` states an expected difference: why, and what the command would
    have to report for the app to be right.
    """
    global passed
    start = time.monotonic()
    while True:
        before = desktop.report()
        cli = command(desktop.uid)()
        after = desktop.report()
        app = expected(differs[1] if differs else cli, desktop.last)
        if cli.get("health", cli.get("error")) == wanted and before == after == app:
            break
        if time.monotonic() - start > seconds:
            findings.append(name)
            print(f"DIFFERS {name}\n        wanted  {wanted}\n        command {cli}\n"
                  f"        app     {before}\n        then    {after}\n        rule    {app}")
            return
    if after["says"] == "current":
        desktop.last = {"target": after["target"], "health": after["health"]}
    elif after["says"] not in KEEPS:
        desktop.last = None
    note = f" Expected difference: {differs[0]}." if differs else ""
    if after["freshness"] == "Stale":
        note += f" The app keeps {after['health'].lower()} for {desktop.last['target']}, marked stale."
    said = f"{cli['health']} for {cli['target']}" if "health" in cli else cli["error"]
    print(f"ok      {name}: {said}.{note}", flush=True)
    passed += 1


def check(name, holds):
    global passed
    print(f"{'ok     ' if holds else 'DIFFERS'} {name}", flush=True)
    if holds:
        passed += 1
    else:
        findings.append(name)


def directory():
    DIRECTORY.mkdir(exist_ok=True)
    os.chown(DIRECTORY, SERVICE, SERVICE)
    DIRECTORY.chmod(0o755)


def configure(target="exos-example-1"):
    config = {"version": 1, "owner_uid": OWNER, "router": {"socket": str(ROUTER_SOCKET), "uid": ROUTER}}
    if target:
        config["target"] = target
    Path("/etc/omacus/service.json").write_text(json.dumps(config))


def start_service(publishes=True):
    directory()
    service = spawn(SERVICE, "/opt/omacusd/bin/omacusd", "start")
    service.stdout.close()
    if publishes:
        until("The owner socket", SOCKET.exists)
    return service


def signal_service(number):
    subprocess.run(["pkill", f"-{number.name[3:]}", "-u", str(SERVICE), "beam.smp"], check=True)


def stop_service(service):
    signal_service(signal.SIGTERM)
    service.wait(20)


def play(uid, path, steps):
    """A program under `uid` that plays the service's side of `steps`."""
    process = spawn(uid, sys.executable, "-I", __file__, "play", path, json.dumps(steps))
    process.stdout.readline()
    return process


def player(path, steps):
    """Publish as the contract asks. Without steps, close at once."""
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(f"{path}.new")
    os.chmod(f"{path}.new", 0o666)
    listener.listen()
    os.rename(f"{path}.new", path)
    print("ready", flush=True)

    def serve(client):
        reader = client.makefile("rb")
        try:
            for step in steps:
                if step.get("from") == "service":
                    client.sendall(json.dumps(step["message"]).encode() + b"\n")
                elif step.get("from") == "client":
                    reader.readline()
                elif step.get("hold"):
                    reader.read()
        except OSError:
            pass
        reader.close()
        client.close()

    while True:
        threading.Thread(target=serve, args=(listener.accept()[0],), daemon=True).start()


def hear(path, health):
    """Watch as a client. Say when it listens and when it hears `health`."""
    with socket.socket(socket.AF_UNIX) as client:
        client.connect(path)
        lines = client.makefile("r")
        lines.readline()
        client.sendall(b'{"type":"watch"}\n')
        lines.readline()
        print("listening", flush=True)
        while (line := lines.readline()) and json.loads(line)["health"] != health:
            pass
        print("heard", flush=True)
        signal.pause()


def instead(uid, path, owner, steps=()):
    """Like `play`, but behind a socket that looks like it belongs to `owner`."""
    path.unlink(missing_ok=True)
    path.parent.chmod(0o777)
    process = play(uid, path, list(steps))
    os.chown(path, owner, owner)
    path.parent.chmod(0o755)
    return process


def end(process, path=None):
    process.kill()
    process.wait()
    if path:
        path.unlink()


def sample(name):
    return [json.loads(line) for line in (SAMPLES / f"{name}.jsonl").read_text().splitlines()]


def answer(why):
    """A conversation that ends with a line the contract says to reject."""
    case, = [case for case in sample("rejected") if case["why"] == why]
    greeting = sample("status")[:2] if case["expects"] == "status" else []
    return [*greeting, {"from": "service", "message": json.loads(case["line"])}, {"hold": True}]


def add_account():
    with open("/etc/passwd", "a") as accounts:
        accounts.write(f"omacus:x:{SERVICE}:{SERVICE}::/:/usr/bin/nologin\n")


def start_router():
    ROUTER_SOCKET.parent.mkdir(exist_ok=True)
    os.chown(ROUTER_SOCKET.parent, ROUTER, ROUTER)
    return play(ROUTER, ROUTER_SOCKET, [])


def conditions():
    """A missing service, the real service, other accounts and impostors."""
    app = Desktop(OWNER)
    compare("no omacus account", app, "not_set_up")
    add_account()
    compare("account created while the app is open", app, "not_running", differs=(
        "the app looks again only when the socket changes", {"error": "not_set_up"}))
    app.close()
    app = Desktop(OWNER)
    compare("account, but no service", app, "not_running")

    configure(target=None)
    service = start_service(publishes=False)
    time.sleep(2)
    compare("service without a target", app, "not_running")
    stop_service(service)

    configure()
    service = start_service()
    compare("service started, router missing", app, "failed")
    for name, uid, wanted in (("another account", OTHER, "refused"), ("root", 0, "refused"),
                              ("the service's own account", SERVICE, "unverified")):
        visitor = Desktop(uid)
        compare(name, visitor, wanted)
        visitor.close()
    stop_service(service)
    for name, uid in (("another account", OTHER), ("root", 0)):
        impostor = instead(uid, SOCKET, SERVICE, [*sample("status")[:3], {"hold": True}])
        compare(f"{name} in place of the service", app, "unverified")
        end(impostor, SOCKET)
    app.close()


def changes():
    """The real service, while its router and the service itself come and go."""
    add_account()
    configure()
    router = start_router()
    service = start_service()
    app = Desktop(OWNER)
    compare("service started, router available", app, "ready")
    end(router, ROUTER_SOCKET)
    compare("router lost", app, "failed", 25)
    router = instead(OTHER, ROUTER_SOCKET, ROUTER)
    # The health was already failed. Wait for a check to see the impostor.
    time.sleep(11)
    compare("another program in place of the router", app, "failed", 0)
    end(router, ROUTER_SOCKET)
    # The service tells every connection about a change at once and repeats it
    # after 10 seconds. Another listener shows when the app's silence begins.
    listener = spawn(OWNER, sys.executable, "-I", __file__, "hear", SOCKET, "ready")
    listener.stdout.readline()
    router = start_router()
    listener.stdout.readline()
    heard = time.monotonic()
    compare("router available again", app, "ready", 5)

    signal_service(signal.SIGSTOP)
    if time.monotonic() - heard > 9:
        raise SystemExit("The service was frozen too late to know when the silence began")
    end(listener)
    # The command gives up after 10 seconds.
    compare("service frozen for 10 seconds", app, "lost", 0, differs=(
        "the app waits for 30 seconds of silence", {**app.last, "health": app.last["health"].lower()}))
    until("The app's report of the silence", lambda: app.report()["says"] != "current", 40)
    waited = time.monotonic() - heard
    check(f"the app waited {waited:.1f} seconds, 30 expected", 29 <= waited <= 33)
    compare("service frozen for 30 seconds", app, "lost")
    signal_service(signal.SIGCONT)
    compare("service continues", app, "ready", 40)

    stop_service(service)
    compare("service stopped", app, "not_running")
    service = start_service()
    compare("service restarted", app, "ready")
    stop_service(service)
    configure("exos-example-2")
    service = start_service()
    compare("service restarted with another target", app, "ready")
    stop_service(service)
    app.close()


def scripted():
    """A script under the service's account speaks for the service."""
    add_account()
    directory()
    script = play(SERVICE, SOCKET, [*sample("status")[:3], {"hold": True}])
    app = Desktop(OWNER)
    compare("script: first check not finished", app, "starting")
    DIRECTORY.chmod(0o777)
    compare("script: other accounts can replace the socket", app, "unverified")
    DIRECTORY.chmod(0o755)
    compare("script: the directory is safe again", app, "starting")
    end(script, SOCKET)
    script = play(SERVICE, SOCKET, [])
    compare("script: closes every connection", app, "lost")
    end(script)
    compare("script: ended, its socket is left behind", app, "not_running")
    SOCKET.unlink()
    for name, wanted, steps in (
            ("another protocol version", "unsupported", [sample("unsupported")[0], {"hold": True}]),
            ("a greeting without a version", "unreadable", answer("No protocol")),
            ("an unknown health", "unreadable", answer("Unknown health")),
            ("bad_request in answer to watch", "unreadable", sample("bad-request")),
            ("refused in answer to watch", "refused", [*sample("status")[:2], sample("refused")[0]]),
            ("no greeting", "lost", [{"hold": True}])):
        script = play(SERVICE, SOCKET, steps)
        compare(f"script: {name}", app, wanted, 30)
        end(script, SOCKET)
    app.close()


def main(part):
    Path(LOG).touch()
    Path(LOG).chmod(0o666)
    part()
    print(f"{part.__name__}: {passed} as expected, {len(findings)} with another difference")
    if findings:
        print(Path(LOG).read_text(errors="replace")[-600:])
        raise SystemExit(1)


if __name__ == "__main__":
    if sys.argv[1:2] == ["read"]:
        read()
    elif sys.argv[1:2] == ["play"]:
        player(sys.argv[2], json.loads(sys.argv[3]))
    elif sys.argv[1:2] == ["hear"]:
        hear(*sys.argv[2:])
    else:
        main({"conditions": conditions, "changes": changes, "scripted": scripted}[sys.argv[1]])
