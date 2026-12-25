# Shell helpers for scripts that run inside test/namespace.sh.

# Some of these scripts set up Omacus. That must never reach a real computer, even if
# somebody passes `inside` by hand.
if [ ! -e /invented-computer ] || [ ! -d /host ] || [ "$(stat -f -c %T /)" != tmpfs ]; then
  echo "This only runs inside test/namespace.sh." >&2
  exit 1
fi

as() { setpriv --reuid "$1" --regid "$1" --clear-groups env -i PATH="$PATH" HOME=/ LANG=C.UTF-8 "${@:2}"; }

# Every file, process and socket. /host and /dev belong to the real computer.
snapshot() {
  local processes
  find / /var/lib -xdev \( -path /proc -o -path /dev -o -path /host \) -prune -o \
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
fail() { echo "FAILED  $*" >&2; exit 1; }
pass() { echo "ok      $1"; passed=$((passed + 1)); }

# Run a command that must change nothing. Leaves its output in `out`.
unchanged() { # name, expected exit code, command...
  local code=0 before after
  before=$(snapshot)
  out=$("${@:3}" 2>&1) || code=$?
  after=$(snapshot)
  if [ "$before" != "$after" ]; then
    diff <(echo "$before") <(echo "$after") >&2 || true
    fail "$1: something changed"
  fi
  [ "$code" = "$2" ] || fail "$1: exit $code, $out"
}

# Whoever connects leaves a mark, which the comparison then finds. For Incus,
# a connection would be what starts the daemon.
listen() { # account, path
  as "$1" python3 -Ic 'import socket,sys,os
s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); os.chmod(sys.argv[1],0o666); s.listen()
while True: s.accept(); open("/tmp/connected","a").write("x")' "$2" &
  for _ in $(seq 100); do [ -S "$2" ] && return; sleep 0.1; done
  fail "nothing listens on $2"
}

# What an Omarchy computer has before Incus and ExOS are set up.
omarchy() {
  mkdir -p /run/systemd/system /sys/fs/cgroup /sys/class/net/examplebr0/bridge \
    /etc/systemd/system/multi-user.target.wants /var/lib/pacman/local
  chmod 1777 /tmp
  echo 'cpuset cpu io memory pids' >/sys/fs/cgroup/cgroup.controllers
  printf 'ID=omarchy\nVERSION_ID="4.0.0"\n' >/etc/os-release
  echo 'root:x:0:' >/etc/group
  echo 'example:x:1000:1000::/:/bin/sh' >>/etc/passwd
  echo 6.12.0-example >/tmp/osrelease
  mount --bind /tmp/osrelease /proc/sys/kernel/osrelease
}

incus() { # without a storage pool
  mkdir -p /var/lib/pacman/local/incus-7.7.0-1 \
    /var/lib/incus/{storage-pools,containers,virtual-machines}
  chmod 711 /var/lib/incus /var/lib/incus/*
}

router() { # account
  install -d -o "$1" -g "$1" -m 755 /run/exos-router
  listen "$1" /run/exos-router/router.sock
}
