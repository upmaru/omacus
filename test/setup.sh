#!/usr/bin/env bash
# Runs `omacus setup check` from the release on invented computers and compares
# everything on them before and after. It is not evidence for a real host.
#
#   MIX_ENV=prod mix release && test/setup.sh
set -euo pipefail
[ "${1:-}" = inside ] || exec "$(dirname "$0")/namespace.sh" "$0"

owner=101 router=103

as() { setpriv --reuid "$1" --regid "$1" --clear-groups env -i PATH="$PATH" HOME=/ LANG=C.UTF-8 "${@:2}"; }

# Every file, process and socket. /usr and /dev belong to the real computer.
snapshot() {
  find / /var/lib -xdev \( -path /proc -o -path /dev -o -path /usr \) -prune -o \
    -printf '%p %i %y %m %U:%G %s %T@ %C@ %l\n' | sort
  processes=$(for dir in /proc/[0-9]*; do
    mapfile -d '' -t words 2>/dev/null <"$dir/cmdline" && echo "${words[*]}"
  done)
  sort <<<"$processes"
  while read -r _ _ _ flags _ state inode path; do
    echo "$flags $state $inode $path"
  done </proc/net/unix | sort
}

passed=0
expect() { # name, account, expected exit code, expected text...
  local out code=0 before after text
  before=$(snapshot)
  out=$(as "$2" /opt/omacusd/bin/omacus setup check --json 2>&1) || code=$?
  after=$(snapshot)
  if [ "$before" != "$after" ]; then
    echo "FAILED  $1: something changed" >&2
    diff <(echo "$before") <(echo "$after") >&2 || true
    exit 1
  fi
  for text in "${@:4}"; do
    if [ "$code" != "$3" ] || [[ "$out" != *"$text"* ]]; then
      echo "FAILED  $1: exit $code, $out" >&2
      exit 1
    fi
  done
  echo "ok      $1"
  passed=$((passed + 1))
}

# Whoever connects leaves a mark, which the comparison then finds. For Incus,
# a connection would be what starts the daemon.
listen() { # account, path
  as "$1" python3 -Ic 'import socket,sys,os
s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); os.chmod(sys.argv[1],0o666); s.listen()
while True: s.accept(); open("/tmp/connected","a").write("x")' "$2" &
  for _ in $(seq 100); do [ -S "$2" ] && return; sleep 0.1; done
  exit 1
}

mkdir -p /run/systemd/system /sys/fs/cgroup /sys/class/net/examplebr0/bridge
chmod 1777 /tmp
echo 'cpuset cpu io memory pids' >/sys/fs/cgroup/cgroup.controllers
printf 'ID=omarchy\nVERSION_ID="4.0.0"\n' >/etc/os-release
echo 6.12.0-example >/tmp/osrelease
mount --bind /tmp/osrelease /proc/sys/kernel/osrelease
mkdir -p /var/lib/pacman/local
expect "nothing installed" 0 10 '"unsuitable"' "no Incus package" "/run/exos-router does not exist"

mkdir -p /var/lib/pacman/local/incus-7.7.0-1 /var/lib/incus/{storage-pools,containers,virtual-machines}
chmod 711 /var/lib/incus /var/lib/incus/*
expect "Incus that is stopped" 0 10 '"unsuitable"' "Incus 7.7.0-1 is stopped"
listen 0 /var/lib/incus/unix.socket
install -d -o "$router" -g "$router" -m 755 /run/exos-router
listen "$router" /run/exos-router/router.sock
expect "Incus without a storage pool" 0 10 '"unsuitable"' "no storage pool"

mkdir /var/lib/incus/storage-pools/example
expect "supported, as root" 0 0 '"suitable"' "pools example"
expect "supported, as the owner" "$owner" 11 '"unknown"' "could not read the Incus storage pools"

chmod 777 /run/exos-router
expect "unsafe router path" 0 10 '"unsuitable"' "other accounts can change /run/exos-router"
chmod 755 /run/exos-router

echo 'ID=arch' >/etc/os-release
expect "another distribution" 0 10 '"unsuitable"' "Only Omarchy is supported"

# The comparison itself has to notice a connection.
before=$(snapshot)
python3 -Ic 'import socket; socket.socket(socket.AF_UNIX).connect("/var/lib/incus/unix.socket")'
sleep 0.2
[ "$before" != "$(snapshot)" ] || { echo "FAILED  a connection goes unnoticed" >&2; exit 1; }
echo "ok      a connection would be noticed"

echo "$((passed + 1)) checks passed on $(uname -m)"
