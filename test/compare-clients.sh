#!/usr/bin/env bash
# Asks `omacus status` and the Linux desktop app about the same service at the
# same moments, and compares what they report. See docs/status.md.
#
#   MIX_ENV=prod mix release && test/compare-clients.sh DESKTOP
#
# DESKTOP is the `opsmaru-desktop` executable, built from the revision recorded
# in docs/status.md. Everything runs in a private namespace with its own
# accounts, mounts, processes and network. It needs no privileges and leaves the
# host alone. It is not evidence for an installation.
set -euo pipefail

if [ "${1:-}" != inside ]; then
  repo=$(cd "$(dirname "$0")/.." && pwd)
  desktop=$(realpath -e "${1:?usage: test/compare-clients.sh DESKTOP}")
  for tool in unshare newuidmap setpriv dbus-daemon busctl sway; do
    command -v "$tool" >/dev/null || { echo "$tool is missing" >&2; exit 2; }
  done
  /usr/bin/python3 -Ic 'import gi; gi.require_version("Atspi", "2.0")' ||
    { echo "Python needs the AT-SPI bindings" >&2; exit 2; }
  echo "Desktop  sha256 $(sha256sum "$desktop" | cut -d' ' -f1)"
  echo "Omacus   $(git -C "$repo" rev-parse HEAD), release built $(date -ur "$repo/_build/prod/rel/omacusd/bin/omacusd" +%FT%TZ)"
  echo "System   $(uname -m)"
  # A client that crashes here should not leave a core dump on the host.
  ulimit -c 0
  # The parts share nothing, so they run at the same time.
  logs=$(mktemp -d)
  trap 'rm -r "$logs"' EXIT
  parts=(conditions changes scripted)
  running=()
  for part in "${parts[@]}"; do
    timeout 300 unshare --user --map-auto --map-root-user --mount --pid --net --fork --kill-child \
      "$repo/test/compare-clients.sh" inside "$repo" "$desktop" "$part" >"$logs/$part" 2>&1 &
    running+=($!)
  done
  result=0
  for index in "${!parts[@]}"; do
    status=0
    wait "${running[index]}" || status=$?
    cat "$logs/${parts[index]}"
    [ "$status" = 0 ] || { echo "${parts[index]}: failed with $status"; result=1; }
  done
  exit "$result"
fi

mount -t tmpfs -o mode=755 tmpfs /mnt
cp "$2/test/compare_clients.py" /mnt/compare.py
cd /mnt
mkdir -p usr proc dev sys etc/omacus opt run tmp
chmod 1777 tmp
for name in bin sbin lib lib64; do [ ! -e "/$name" ] || ln -s "usr/$name" "$name"; done
mount --rbind /usr usr
mount --rbind /dev dev
mount --rbind /sys sys
mount -t proc proc proc
cp -r "$2/_build/prod/rel/omacusd" opt/omacusd
cp -r "$2/contracts/owner/v1" opt/samples
install -m 755 "$3" opt/opsmaru-desktop
cp -rL /etc/fonts etc/fonts
tr -d - </proc/sys/kernel/random/uuid >etc/machine-id
chmod -R a+rX opt etc compare.py
# The comparison adds the `omacus` account itself.
cat >etc/passwd <<'ACCOUNTS'
root:x:0:0::/:/bin/sh
owner:x:101:101::/:/bin/sh
router:x:103:103::/:/bin/sh
other:x:104:104::/:/bin/sh
ACCOUNTS
exec chroot . /usr/bin/python3 -I /compare.py "$4"
