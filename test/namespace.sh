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
  # Some of what is on it can belong to other accounts of the namespace.
  trap 'unshare --user --map-auto --map-root-user rm -rf "$disk"' EXIT
  unshare --user --map-auto --map-root-user --mount --pid --net --fork --kill-child \
    "$repo/test/namespace.sh" inside "$1" "$repo" "$disk"
  exit
fi

# The root filesystem belongs to this namespace's root, as on a real computer.
# The host's own would appear to belong to nobody.
mount -t tmpfs -o mode=755 tmpfs /mnt
cp -r "$3/test" /mnt/test
[ ! -e "$3/_build/disk.so" ] || cp "$3/_build/disk.so" /mnt/test/disk.so
[ ! -e "$3/_build/packages" ] || cp -r "$3/_build/packages" /mnt/test/packages
cd /mnt
mkdir -p host usr/lib proc dev etc opt run tmp var/lib
for name in bin sbin lib lib64; do [ ! -e "/$name" ] || ln -s "usr/$name" "$name"; done
# /usr and /usr/lib are real directories here, and what is in them is the host's.
mount --rbind /usr host
for path in /usr/*; do [ "$path" = /usr/lib ] || ln -s "/host/${path##*/}" "usr/${path##*/}"; done
find /usr/lib -mindepth 1 -maxdepth 1 -printf '/host/lib/%f\0' | xargs -0 ln -s -t usr/lib
mount --rbind /dev dev
mount -t proc proc proc
mount --bind "$4" var/lib
chmod 755 var/lib
cp -r "$3/_build/prod/rel/omacusd" opt/omacusd
chmod -R a+rX opt test
echo 'root:x:0:0::/:/bin/sh' >etc/passwd
# Scripts that change a computer look for this first. See test/support/host.sh.
touch invented-computer
exec chroot . /usr/bin/env bash -c "cd / && exec bash /test/$(basename "$2") inside"
