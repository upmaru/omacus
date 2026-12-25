#!/usr/bin/env bash
# Runs a script as root of a small, private computer: its own accounts, mounts,
# processes and network. It needs no privileges and leaves the host alone. The
# script finds the release in /opt/omacusd and a real disk below /var/lib.
#
#   test/namespace.sh SCRIPT
set -euo pipefail

if [ "$1" != inside ]; then
  repo=$(cd "$(dirname "$0")/.." && pwd)
  disk=$(mktemp -d "$repo/_build/disk.XXXXXX")
  trap 'rm -rf "$disk"' EXIT
  unshare --user --map-auto --map-root-user --mount --pid --net --fork --kill-child \
    "$repo/test/namespace.sh" inside "$1" "$repo" "$disk"
  exit
fi

# The root filesystem belongs to this namespace's root, as on a real computer.
# The host's own would appear to belong to nobody.
mount -t tmpfs -o mode=755 tmpfs /mnt
cp "$2" /mnt/test.sh
cd /mnt
mkdir -p usr proc dev etc opt run tmp var/lib
for name in bin sbin lib lib64; do [ ! -e "/$name" ] || ln -s "usr/$name" "$name"; done
mount --rbind /usr usr
mount --rbind /dev dev
mount -t proc proc proc
mount --bind "$4" var/lib
chmod 755 var/lib
cp -r "$3/_build/prod/rel/omacusd" opt/omacusd
chmod -R a+rX opt test.sh
echo 'root:x:0:0::/:/bin/sh' >etc/passwd
exec chroot . /usr/bin/env bash -c 'cd / && exec bash /test.sh inside'
