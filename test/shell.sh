#!/usr/bin/env bash
# Shows the widget of omacus-shell in the real bar of Omarchy and checks what it says and
# does. The `omacus` command and the desktop are invented.
#
#   python3 -B test/packages.py && test/shell.sh [PICTURES]
#
# The bar runs in a headless compositor in private namespaces, with its own home, account,
# processes, buses and network. It needs no privileges and leaves the desktop of whoever
# runs this alone. It is no evidence for a real desktop.
#
# It needs Omarchy's files in /usr/share/omarchy, and quickshell, sway, grim, D-Bus, socat,
# jq, inotifywait, Python with the AT-SPI bindings and a Nerd Font. PICTURES is a new
# directory for pictures of all states.
set -euo pipefail

if [ "${1:-}" != inside ]; then
  repo=$(cd "$(dirname "$0")/.." && pwd)
  for tool in unshare newuidmap setpriv quickshell sway swaymsg grim dbus-daemon busctl socat jq inotifywait bsdtar; do
    command -v "$tool" >/dev/null || { echo "$tool is missing" >&2; exit 2; }
  done
  [ -f /usr/share/omarchy/shell/shell.qml ] || { echo "Omarchy is missing" >&2; exit 2; }
  /usr/bin/python3 -Ic 'import gi; gi.require_version("Atspi", "2.0")' ||
    { echo "Python needs the AT-SPI bindings" >&2; exit 2; }
  [ -z "${1:-}" ] || mkdir "$1"
  # What crashes in here should not leave a core dump outside.
  ulimit -c 0
  results=$(mktemp -d)
  trap 'rm -r "${results:?}"' EXIT
  # The parts share nothing, so they run at the same time.
  parts=(states pointer time sleep ends)
  running=()
  for part in "${parts[@]}"; do
    timeout 400 unshare --user --map-auto --map-root-user --mount --pid --net --ipc --fork --kill-child \
      "$repo/test/shell.sh" inside "$repo" "$part" >"$results/$part" 3>"$results/$part.tar" 2>&1 &
    running+=($!)
  done
  result=0
  for index in "${!parts[@]}"; do
    status=0
    wait "${running[index]}" || status=$?
    cat "$results/${parts[index]}"
    [ "$status" = 0 ] || { echo "${parts[index]}: failed with $status"; result=1; }
  done
  if [ -n "${1:-}" ]; then
    for pictures in "$results"/*.tar; do [ ! -s "$pictures" ] || tar -xf "$pictures" -C "$1"; done
  fi
  [ "$result" != 0 ] || echo "$(cat "$results"/{states,pointer,time,sleep,ends} | grep -c '^ok ') checks passed on $(uname -m)"
  exit "$result"
fi

# Only in the namespaces from above, where this is the first process.
[ $$ = 1 ] || { echo "run test/shell.sh without arguments" >&2; exit 2; }
repo=$2
mount -t tmpfs -o mode=755 tmpfs /mnt
cd /mnt
mkdir -p usr proc dev sys etc run opt tmp layer/{usr,work}
chmod 1777 tmp
for name in bin sbin lib lib64; do [ ! -e "/$name" ] || ln -s "usr/$name" "$name"; done
# The programs of this computer, with the package and the invented ones on top.
bsdtar -xf "$repo"/_build/packages/good/*/current/omacus-shell-*-any.pkg.tar.zst -C layer usr
mkdir -p layer/usr/bin
for name in omacus omacus-desktop; do ln -s "/run/test/bin/$name" "layer/usr/bin/$name"; done
# There is no Hyprland and no systemd here. `clients` is what the first one would know.
printf '#!/bin/sh\n[ "$1" != clients ] || exec cat /run/test/clients\necho "hyprctl $*" >>/run/test/log\n' >layer/usr/bin/hyprctl
printf '#!/bin/sh\nshift\nexec "$@"\n' >layer/usr/bin/uwsm-app
chmod 755 layer/usr/bin/{hyprctl,uwsm-app}
mount -t overlay -o userxattr,lowerdir=/usr,upperdir=/mnt/layer/usr,workdir=/mnt/layer/work overlay usr
# Only the devices that every program may expect, and none of this computer's.
mount -t tmpfs -o mode=755 tmpfs dev
mkdir dev/shm
chmod 1777 dev/shm
for name in null zero full random urandom; do touch "dev/$name"; mount --bind "/dev/$name" "dev/$name"; done
ln -s /proc/self/fd dev/fd
mount -t proc proc proc
cp -rL /etc/fonts etc/fonts
cp -r "$repo/_build/prod/rel/omacusd" opt/omacusd
cp "$repo/test/shell.py" opt/shell.py
chmod -R a+rX opt
tr -d - </proc/sys/kernel/random/uuid >etc/machine-id
printf 'root:x:0:0::/:/bin/sh\nowner:x:1000:1000::/home/owner:/bin/bash\n' >etc/passwd
printf 'root:x:0:\nowner:x:1000:\n' >etc/group
install -d -o 1000 -g 1000 -m 700 home/owner run/user/1000 run/test run/test/bin
exec chroot . /usr/bin/setpriv --reuid 1000 --regid 1000 --clear-groups /usr/bin/env -i \
  PATH=/usr/share/omarchy/bin:/usr/bin HOME=/home/owner XDG_RUNTIME_DIR=/run/user/1000 LANG=C.UTF-8 \
  OMARCHY_PATH=/usr/share/omarchy OMARCHY_SHELL_IPC_TIMEOUT=20s DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
  /usr/bin/python3 -I /opt/shell.py "$3"
