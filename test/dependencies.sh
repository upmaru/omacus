#!/usr/bin/env bash
# Checks with the package lists of the distribution that the service brings no graphics
# library or desktop, also not through its dependencies. It installs and downloads
# nothing, and needs a computer with pacman that has its lists already.
#
#   python3 -B test/packages.py && test/dependencies.sh _build/packages/good/x86_64/current
set -euo pipefail
lists=$(mktemp -d)
trap 'rm -r "${lists:?}"' EXIT
mkdir "$lists/sync"
cp /var/lib/pacman/sync/*.db* "$lists/sync/"

# The database for installed packages is empty, so everything that is needed shows.
closure() { # package
  local needs
  mapfile -t needs < <(bsdtar -xOf "$1" .PKGINFO | sed -n 's/^depend = //p')
  pacman -Sp --print-format %n --noconfirm --dbpath "$lists" "${needs[@]}" | sort -u
}
graphics='.*desktop.*|wayland|libx11|libxcb|libxext|libxkbcommon.*|xorg-.*|mesa.*|libglvnd|libdrm|vulkan-.*|egl-.*'
graphics+='|freetype2|fontconfig|cairo|pango|harfbuzz|gtk[0-9]|qt[56]-.*|sdl.*|ttf-.*|noto-.*|hyprland|quickshell'

service=$(closure "$1"/omacus-[0-9]*)
if found=$(grep -xE "$graphics" <<<"$service"); then
  echo "FAILED  the service brings $found" >&2
  exit 1
fi
echo "ok      the service needs $(wc -l <<<"$service") packages, and none is for graphics"
# The same search has to find something for the desktop, or it would show nothing.
desktop=$(closure "$1"/omacus-desktop-*)
for name in wayland vulkan-icd-loader libxkbcommon fontconfig; do
  grep -xE "$graphics" <<<"$desktop" | grep -qx "$name" || { echo "FAILED  no $name for the desktop" >&2; exit 1; }
done
echo "ok      the same search finds $(grep -cxE "$graphics" <<<"$desktop") of them for the desktop"
echo "2 checks passed on $(uname -m)"
