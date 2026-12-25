#!/usr/bin/env bash
# Sets up Omacus from the release under a real systemd and checks what the unit does.
# It adds accounts, files and a service to the computer, so it refuses to run anywhere
# but on a disposable CI runner. That is Ubuntu, and no evidence for Omarchy.
#
#   MIX_ENV=prod mix release && test/systemd.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. test/support/disposable.sh
[ "$(id -u)" = 0 ] || exec sudo --preserve-env=GITHUB_ACTIONS,RUNNER_ENVIRONMENT bash test/systemd.sh

unit=omacus.service
command=/usr/lib/omacus/bin/omacus
record=/var/lib/omacus-setup.json
work=$(mktemp -d)
passed=0
listeners=()
trap 'kill "${listeners[@]}" 2>/dev/null || true' EXIT

pass() { echo "ok      $1"; passed=$((passed + 1)); }
fail() {
  echo "FAILED  $*" >&2
  systemctl status --no-pager --full $unit >&2 || true
  journalctl --no-pager --unit $unit --lines 50 >&2 || true
  exit 1
}
expect() { # name, exit code, text, command...
  local code=0
  out=$("${@:4}" 2>&1) || code=$?
  [ "$code" = "$2" ] || fail "$1: exit $code, $out"
  [[ "$out" == *"$3"* ]] || fail "$1: no \"$3\" in $out"
}
as() { setpriv --reuid "$1" --regid "$1" --init-groups env -i PATH="$PATH" HOME=/ LANG=C.UTF-8 "${@:2}"; }
prop() { systemctl show --property="$1" --value $unit; }
listen() { # account, path, mode
  setpriv --reuid "$1" --regid "$1" --clear-groups python3 -Ic 'import socket,sys,os
s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); os.chmod(sys.argv[1],int(sys.argv[2],8)); s.listen()
while True: s.accept()[0].close()' "$2" "$3" &
  listeners+=($!)
  for _ in $(seq 100); do [ -S "$2" ] && return; sleep 0.1; done
  fail "nothing listens on $2"
}

# Setup itself is not told to skip anything. What it looks at is made to look like a
# supported computer: the distribution, the kernel version, Incus, a router and the
# packages. Only members of the router's group may connect to the router.
printf 'ID=omarchy\nVERSION_ID="4.0.0"\n' >"$work/os-release"
echo 6.12.0-example >"$work/osrelease"
chmod 755 "$work"
chmod 644 "$work"/*
echo "The kernel is $(uname -r), and systemd is $(systemctl --version | head -1)."
mount --bind "$work/os-release" /etc/os-release
mount --bind "$work/osrelease" /proc/sys/kernel/osrelease
mkdir -p /var/lib/pacman/local/{incus-7.7.0-1,omacus-0.1.0_dev-1} \
  /var/lib/incus/{storage-pools/example,containers,virtual-machines}
chmod 711 /var/lib/incus /var/lib/incus/*
listen root /var/lib/incus/unix.socket 660
useradd --no-create-home --user-group example
useradd --no-create-home --user-group other
useradd --system --no-create-home --user-group example-router
install -d -o example-router -g example-router -m 755 /run/exos-router
listen example-router /run/exos-router/router.sock 660
cp -r _build/prod/rel/omacusd /usr/lib/omacus
chmod -R a+rX,go-w /usr/lib/omacus
install -m 644 test/support/answer.py "$work/answer.py"

# Everything below /etc, the accounts, and whatever has the name of Omacus anywhere.
# Adding and removing an account rewrites the account files, so there the content counts.
state() {
  find /etc \( -path '/etc/passwd*' -o -path '/etc/group*' -o -path '/etc/shadow*' \
    -o -path '/etc/gshadow*' -o -path /etc/.pwd.lock \) -prune -o \
    -printf '%p %i %y %m %U:%G %s %l\n' | sort
  find /etc /run /tmp /usr/lib/systemd /var -name '*omacus*' -printf '%p %y %m %U:%G\n' | sort
  cat /etc/passwd /etc/group /etc/shadow /etc/gshadow
  systemctl show --property=LoadState,ActiveState $unit
  ls -d /sys/fs/cgroup/system.slice/$unit 2>/dev/null || true
}
same() { # name
  local after; after=$(state)
  [ "$after" = "$before" ] || { diff <(echo "$before") <(echo "$after") >&2 || true; fail "$1: not as it was"; }
}
ready() { # name. The service says so itself, to its owner.
  for _ in $(seq 60); do
    [[ "$(as example "$command" status --json 2>/dev/null)" != *'"ready"'* ]] || return 0
    sleep 0.5
  done
  fail "$1: not ready"
}

"$command" setup plan --target exos-example-1 --owner example --json >"$work/plan.json" ||
  fail "no plan: $("$command" setup plan --target exos-example-1 --owner example 2>&1 || true)"
id=$(python3 -Ic 'import json,sys; print(json.load(open(sys.argv[1]))["id"][:16])' "$work/plan.json")
apply() { python3 -I "$work/answer.py" "apply $id\n" -- "$command" setup apply "$work/plan.json"; }
before=$(state)
gone="Everything that setup created is gone again."

# systemd cannot start the program, and would go on trying.
chmod 700 /usr/lib/omacus/bin/omacusd
expect "a service that cannot start" 15 "$gone" apply
[[ "$out" == *"Setup failed: "* ]] || fail "a service that cannot start: $out"
chmod 755 /usr/lib/omacus/bin/omacusd
same "a service that cannot start"
pass "undoes everything when the service cannot start"

# Setup and its wrapper end at once while the service starts. Until then the service is
# held back, so that setup cannot finish, however slow this script is.
program=/usr/lib/omacus/bin/omacusd
go=/run/example-go
mv $program $program.real
cat >$program <<SH
#!/bin/sh
if [ "\$1" = start ]; then until [ -e $go ]; do sleep 0.1; done; fi
exec $program.real "\$@"
SH
chmod 755 $program
apply >"$work/out" 2>&1 &
for _ in $(seq 400); do [ "$(prop ActiveState)" != active ] || break; sleep 0.05; done
pkill -KILL -f "setup apply $work/plan.json" || true
wait $! || true
[ "$(prop ActiveState)" = active ] || fail "killed: the service did not start, $(cat "$work/out")"
grep -q '"unfinished"' $record || fail "killed: setup had finished, $(cat "$work/out")"
touch $go
ready "killed"
rm $go
mv $program.real $program
expect "killed" 0 "$gone" "$command" setup undo
same "killed"
pass "undo stops a running service and removes everything"

expect "setup" 0 "Omacus is set up" apply
ready "setup"
account=$(id -u omacus)
[ "$(prop UnitFileState)" = enabled ] || fail "the unit is $(prop UnitFileState)"
systemctl list-dependencies --plain multi-user.target | grep -q "$unit" || fail "the computer does not start it"
verified=$(systemd-analyze verify /etc/systemd/system/$unit 2>&1) || true
! grep -i omacus <<<"$verified" >&2 || fail "systemd objects to the unit"
pass "the service runs, answers its owner and starts with the computer"

# Every program of the service, as Linux sees it.
programs() {
  local pid
  for pid in $(cat /sys/fs/cgroup/system.slice/$unit/cgroup.procs); do
    python3 -I - "$pid" "$account" "$(id -g omacus)" "$(id -g example-router)" <<'PY' || return 1
import sys
pid, uid, gid, router = sys.argv[1:]
status = dict(line.split(":", 1) for line in open(f"/proc/{pid}/status"))
wrong = [name for name, right in {
    "Uid": status["Uid"].split() == [uid] * 4,
    "Gid": status["Gid"].split() == [gid] * 4,
    "Groups": router in status["Groups"].split() and set(status["Groups"].split()) <= {gid, router},
    "NoNewPrivs": status["NoNewPrivs"].strip() == "1",
    **{cap: int(status[cap], 16) == 0 for cap in ("CapInh", "CapPrm", "CapEff", "CapAmb")},
}.items() if not right]
if wrong:
    sys.exit(f"{status['Name'].strip()}: " + ", ".join(f"{name} is {status[name].strip()}" for name in wrong))
PY
  done
}
[ -n "$(cat /sys/fs/cgroup/system.slice/$unit/cgroup.procs)" ] || fail "the service has no programs"
programs || fail "a program of the service has other rights"
pass "every program has the service's account, the router's group and no other rights"

expect "another account" 6 refused as other "$command" status --json
expect "root" 6 refused "$command" status --json
pass "refuses other accounts and root"

# What the service sees. As root, so that only the unit's own limits can refuse this.
# In a directory of the computer, the same has to work outside.
inside() { nsenter --target "$(prop MainPID)" --mount "$@"; }
for directory in /etc /etc/omacus /usr/lib/omacus /var/lib /run /opt; do
  touch "$directory/omacus-probe" && rm "$directory/omacus-probe" || fail "$directory cannot be written at all"
  expect "$directory" 1 "Read-only file system" inside touch "$directory/omacus-probe"
done
touch /tmp/omacus-probe /home/omacus-probe
for path in /tmp/omacus-probe /home/omacus-probe; do
  ! inside test -e $path || fail "the service sees $path"
  rm $path
done
[ -z "$(inside ls -A /home /root 2>/dev/null | grep -v ':$' | tr -d '\n')" ] || fail "the service sees home directories"
pass "the rest of the computer is read-only, and home directories and /tmp are hidden"

service() { inside setpriv --reuid omacus --regid omacus --groups "$(id -g example-router)" --no-new-privs "$@"; }
service sh -c 'echo kept >/var/lib/omacus/probe && touch /run/omacus/probe && rm /run/omacus/probe' ||
  fail "the service cannot write its own directories"
[ "$(stat -c '%U:%G %a' /var/lib/omacus)" = "omacus:omacus 700" ] || fail "$(stat /var/lib/omacus)"
[ "$(stat -c '%U:%G %a' /run/omacus)" = "omacus:omacus 755" ] || fail "$(stat /run/omacus)"
expect "Incus" 1 "Permission denied" service python3 -Ic \
  'import socket; socket.socket(socket.AF_UNIX).connect("/var/lib/incus/unix.socket")'
service python3 -Ic 'import socket; socket.socket(socket.AF_UNIX).connect("/run/exos-router/router.sock")' ||
  fail "the service cannot connect to the router"
pass "the service has its own directories and the router, but not Incus"

directory=$(stat -c '%i %U:%G %a' /var/lib/omacus)
kept() { # name
  [ "$(stat -c '%i %U:%G %a' /var/lib/omacus)" = "$directory" ] && [ "$(cat /var/lib/omacus/probe)" = kept ] ||
    fail "$1: /var/lib/omacus is not as it was"
}
main=$(prop MainPID)
kill -KILL "$main"
for _ in $(seq 100); do [ "$(prop NRestarts)" = 1 ] && break; sleep 0.1; done
[ "$(prop NRestarts)" = 1 ] || fail "not started again after a crash"
ready "a crash"
[ "$(prop MainPID)" != "$main" ] || fail "a crash: the same program"
programs || fail "a crash: a program has other rights"
kept "a crash"
pass "systemd starts the service again after a crash"

systemctl restart $unit || fail "restart failed"
ready "a restart"
kept "a restart"
pass "a restart keeps the service's data"

SECONDS=0
systemctl stop $unit || fail "stop failed"
took=$SECONDS
[ "$took" -lt 15 ] || fail "stop took $took seconds"
[ "$(prop ActiveState) $(prop Result)" = "inactive success" ] || fail "stop: $(prop ActiveState) $(prop Result)"
[ ! -e /run/omacus ] || fail "stop left /run/omacus"
! pgrep -u omacus >/dev/null || fail "stop left $(pgrep -u omacus -a)"
kept "a stop"
expect "a stopped service" 4 not_running as example "$command" status --json
systemctl start $unit || fail "start failed"
ready "a start"
pass "stops within $((took + 1)) seconds, leaves nothing running and starts again"

expect "undo of a finished setup" 17 "cannot be undone" "$command" setup undo
ready "undo of a finished setup"
pass "undo leaves a finished setup alone"

echo "$passed checks passed on $(uname -m)"
