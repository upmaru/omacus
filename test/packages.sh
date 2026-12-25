#!/usr/bin/env bash
# Installs and removes the packages with pacman in a directory of its own, on an invented
# computer. The packages of the distribution are empty stand-ins, and the desktop is
# invented. It is no evidence for an installation on Omarchy.
#
#   MIX_ENV=prod mix release && python3 -B test/packages.py && test/packages.sh
set -euo pipefail
[ "${1:-}" = inside ] || exec "$(dirname "$0")/namespace.sh" "$0"
. /test/support/host.sh

target=/var/lib/target
packages=/test/packages
machine=$(uname -m)
good=("$packages/good/$machine/current"/omacus-[0-9]*)
newer=("$packages/newer/$machine/current"/omacus-[0-9]*)
desktop=("$packages/good/$machine/current"/omacus-desktop-*)
shell=$(echo "$packages/good/$machine/current"/omacus-shell-*-any.pkg.tar.zst)
[ -e "${desktop[0]}" ] || desktop=()
[ "$machine" != x86_64 ] || [ ${#desktop[@]} = 1 ] || fail "no desktop package"

mkdir -p $target/var/lib/pacman /tmp/hooks
chmod 755 $target
printf '[options]\nArchitecture = %s\nSigLevel = Never\nHookDir = /tmp/hooks\n' "$machine" >/tmp/pacman.conf
pac() { pacman --root $target --dbpath $target/var/lib/pacman --config /tmp/pacman.conf --noconfirm "$@"; }
works() { out=$(pac "$@" 2>&1) || fail "pacman $*: $out"; }
refuses() { # name, text, command...
  local before after
  before=$(files)
  if out=$(pac "${@:3}" 2>&1); then fail "$1: pacman agreed: $out"; fi
  [[ "$out" == *"$2"* ]] || fail "$1: no \"$2\" in $out"
  after=$(files)
  [ "$before" = "$after" ] || fail "$1: something changed"
}
# Everything but pacman's own records, and then the packages that it knows.
files() {
  find $target -path $target/var/lib/pacman -prune -o -type f -printf '%P %i %m %U:%G %s %T@\n' -o \
    -printf '%P %y %m %U:%G %l\n' | sort
  pac -Q 2>/dev/null || true
}
listed() { pac -Qlq "$1" | sed "s|^$target/||"; }

refuses "without the distribution" "could not satisfy dependencies" -U "${good[0]}"
works -U $packages/example/example-system-*
empty=$(files)
works -U "${good[0]}"
[[ "$out" != *scriptlet* ]] || fail "it runs a script: $out"
works -Qkk omacus
[[ "$out" == *" 0 altered files"* ]] || fail "not as packaged: $out"
other=$(listed omacus | grep -vxE 'usr/|usr/bin/|usr/bin/omacus|usr/lib/|usr/lib/omacus/.*' || true)
[ -z "$other" ] || fail "the package also has $other"
wrong=$(find $target -path $target/var/lib/pacman -prune -o \( ! -uid 0 -o ! -gid 0 -o -perm /7022 ! -type l \) -print)
[ -z "$wrong" ] || fail "wrong owner or mode: $wrong"
[ "$(readlink -f $target/usr/bin/omacus)" = $target/usr/lib/omacus/bin/omacus ] || fail "the command leads elsewhere"
[ ! -e $target/etc ] && [ ! -e $target/usr/share ] && [ "$(ls $target/var/lib)" = pacman ] ||
  fail "installing made something that setup has to make"
pass "the service installs without a graphics library, a desktop, a script, an account or a unit"

# The program and pacman's own records, where `omacus setup` looks for them.
mkdir -p /usr/lib/omacus
mount --bind $target/usr/lib/omacus /usr/lib/omacus
omarchy
mount --bind $target/var/lib/pacman /var/lib/pacman
# Pacman knows nothing of this one, but the check only looks at the name.
incus
mkdir /var/lib/incus/storage-pools/example
listen 0 /var/lib/incus/unix.socket
chmod 660 /var/lib/incus/unix.socket
router 951
command=/usr/lib/omacus/bin/omacus
unchanged "a plan" 0 $command setup plan --target exos-example-1 --domain example.internal --owner example --json
echo "$out" >/tmp/plan.json
python3 -Ic 'import json
package, = [item for item in json.load(open("/tmp/plan.json"))["resources"] if item["kind"] == "package"]
assert package["action"] == "keep" and package["now"].startswith("version 0."), package' || fail "the plan does not know the package"
id=$(python3 -Ic 'import json; print(json.load(open("/tmp/plan.json"))["id"][:16])')
unchanged "its review" 0 python3 -I /test/support/answer.py "approve $id\n" -- $command setup review /tmp/plan.json
rmdir /var/lib/pacman/local/incus-7.7.0-1
pass "setup recognizes the package, and its plan can be approved"

# What setup and the service would have made.
service=952
echo "omacus:x:$service:$service::/:/usr/bin/nologin" >>/etc/passwd
mkdir -p /etc/omacus $target/etc/{omacus,systemd/system}
cat >$target/etc/omacus/service.json <<JSON
{"version":1,"owner_uid":1000,"target":"exos-example-1","router":{"socket":"/run/exos-router/router.sock","uid":951}}
JSON
echo "[Unit]" >$target/etc/systemd/system/omacus.service
echo "{}" >$target/var/lib/omacus-setup.json
install -d -o $service -g $service -m 700 $target/var/lib/omacus
echo "example" >$target/var/lib/omacus/example
chown $service:$service $target/var/lib/omacus/example
mount --bind $target/etc/omacus /etc/omacus
kept() { find $target/etc $target/var/lib/omacus* -printf '%p %i %y %m %U:%G %s %T@\n' | sort; }
data=$(kept)
install -d -o $service -g $service -m 755 /run/omacus
# Everybody can read the cookie in the package. So the service must not talk to other
# Erlang nodes, even if its environment asks for it. It could, over this private loopback.
ip link set lo up
grep -qx 'export RELEASE_DISTRIBUTION=none' /usr/lib/omacus/releases/*/env.sh || fail "nothing turns distribution off"
as $service env RELEASE_DISTRIBUTION=name RELEASE_NODE=omacusd@127.0.0.1 /usr/lib/omacus/bin/omacusd start >/tmp/log 2>&1 &
for _ in $(seq 100); do [ -S /run/omacus/owner.sock ] && break; sleep 0.1; done
running() { # name
  out=$(as 1000 $command status --json 2>&1) || fail "$1: $out $(cat /tmp/log)"
  [[ "$out" == *'"ready"'* ]] || fail "$1: $out"
}
running "the packaged service"
process=$(pgrep -u $service beam.smp)
ports=$(tail -qn +2 /proc/net/{tcp,tcp6,udp,udp6})
[ -z "$ports" ] || fail "something listens on the network: $ports"
! pgrep epmd >/dev/null || fail "epmd runs"
pass "the packaged service runs and listens on no network port, whatever its environment says"

if [ ${#desktop[@]} = 1 ]; then
  refuses "the desktop without its libraries" "could not satisfy dependencies" -U "${desktop[0]}"
  # As if the service came along with something else, so that pacman may remove it again.
  works -D --asdeps omacus
  before=$(files)
  works -U $packages/example/example-graphics-*
  works -U "${desktop[0]}"
  works -Qkk omacus-desktop
  [[ "$out" == *" 0 altered files"* ]] || fail "not as packaged: $out"
  listed omacus-desktop | grep -v '/$' | sort >/tmp/listed
  diff /tmp/listed - <<'LIST' || fail "the desktop has other files"
usr/bin/omacus-desktop
usr/share/applications/com.upmaru.omacus.app.desktop
usr/share/icons/hicolor/scalable/apps/com.upmaru.omacus.app.svg
usr/share/licenses/omacus-desktop/HostGrotesk-OFL.txt
usr/share/licenses/omacus-desktop/JetBrainsMono-OFL.txt
usr/share/licenses/omacus-desktop/Lucide-LICENSE.txt
usr/share/omacus-desktop/pin.json
LIST
  pass "the desktop installs beside it, with its icon, entry, licenses and pin"

  refuses "a service with another protocol" "conflict" -U "${newer[0]}"
  running "after the refusal"
  pass "pacman refuses a service whose protocol the installed desktop does not speak"

  works -Rns omacus-desktop
  works -Rns example-graphics
  [ "$(files)" = "$before" ] || fail "removing the desktop changed more: $(diff <(echo "$before") <(files))"
  running "without the desktop"
  [ "$(pgrep -u $service beam.smp)" = "$process" ] || fail "the service was restarted"
  [ "$(kept)" = "$data" ] || fail "the data changed"
  pass "removing the desktop with its dependencies leaves the service, the command and the data"
fi

works -D --asdeps omacus
refuses "the widget without Omarchy" "could not satisfy dependencies" -U "$shell"
works -U $packages/example/example-old-omarchy-*
refuses "the widget with an old Omarchy" "could not satisfy dependencies" -U "$shell"
works -Rns example-old-omarchy
works -U $packages/example/example-omarchy-*
before=$(files)
works -U "$shell"
[[ "$out" != *scriptlet* ]] || fail "it runs a script: $out"
works -Qkk omacus-shell
[[ "$out" == *" 0 altered files"* ]] || fail "not as packaged: $out"
listed omacus-shell | grep -v '/$' | LC_ALL=C sort >/tmp/listed
diff /tmp/listed - <<'LIST' || fail "the widget has other files"
usr/share/doc/omacus-shell/README.md
usr/share/omacus-shell/hyprland-shortcut.lua
usr/share/omacus-shell/plugin/BarWidget.qml
usr/share/omacus-shell/plugin/Service.qml
usr/share/omacus-shell/plugin/Status.js
usr/share/omacus-shell/plugin/i18n/en.json
usr/share/omacus-shell/plugin/manifest.json
LIST
more=$(diff <(echo "$before") <(files) | grep '^[<>]' | grep -vE '^> (usr/share/(doc/)?omacus-shell[/ ]|usr/share(/doc)? d|omacus-shell )') || true
[ -z "$more" ] || fail "installing the widget changed more: $more"
works -Rns omacus-shell
[ "$(files)" = "$before" ] || fail "removing the widget changed more: $(diff <(echo "$before") <(files))"
running "without the widget"
[ "$(pgrep -u $service beam.smp)" = "$process" ] || fail "the service was restarted"
[ "$(kept)" = "$data" ] || fail "the data changed"
works -Rns example-omarchy
pass "the widget installs only its own files, and removing it with its dependencies leaves the service"

pkill -TERM -u $service beam.smp
while pgrep -u $service beam.smp >/dev/null; do sleep 0.1; done
if [ ${#desktop[@]} = 1 ]; then
  works -U "${newer[0]}"
  works -U $packages/example/example-graphics-*
  refuses "a desktop with another protocol" "conflict" -U "${desktop[0]}"
  pass "pacman refuses a desktop that does not speak the protocol of the installed service"
  works -R example-graphics
fi

umount /usr/lib/omacus
umount /etc/omacus
works -Rns omacus
[ "$(kept)" = "$data" ] || fail "removing the service changed the data: $(diff <(echo "$data") <(kept))"
left=$(files | grep -vE '^(etc|var/lib/omacus)([/ -]|$)')
[ "$left" = "$empty" ] || fail "removing the service left something: $(diff <(echo "$empty") <(echo "$left"))"
pass "removing the service leaves what setup and the service made, and nothing else"

echo "$passed checks passed on $machine"
