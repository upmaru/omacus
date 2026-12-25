#!/usr/bin/env bash
# Checks that the release is for one architecture, and that it refuses to do anything on a
# computer of another one. The build for the other one is a copy of this one, whose programs
# say in their headers that they are for the other. It is not a build made there.
#
#   MIX_ENV=prod mix release && test/architecture.sh
set -euo pipefail

[ "${1:-}" = inside ] || exec "$(dirname "$0")/namespace.sh" "$0"
. /test/support/host.sh

machine=$(cat /proc/sys/kernel/arch)
case "$machine" in
  x86_64) other=aarch64 ;;
  aarch64) other=x86_64 ;;
  *) fail "no build for $machine" ;;
esac
release=/usr/lib/omacus
foreign=/opt/foreign
cp -r /opt/omacusd $release

# Prints the architecture of each program and library, after changing it if one is given.
programs() { # directory, [architecture]
  python3 -I - "$@" <<'PY'
import pathlib, sys
known = {"x86_64": 62, "aarch64": 183}
for path in sorted(pathlib.Path(sys.argv[1]).rglob("*")):
    if path.is_symlink() or not path.is_file():
        continue
    with open(path, "r+b") as file:
        head = file.read(20)
        if head[:4] != b"\x7fELF":
            continue
        if sys.argv[2:]:
            file.seek(18)
            file.write(known[sys.argv[2]].to_bytes(2, "little"))
            file.seek(0)
            head = file.read(20)
    number = int.from_bytes(head[18:20], "little")
    print({v: k for k, v in known.items()}.get(number, number), path.name)
PY
}
found=$(programs $release)
for name in beam.smp erlexec crypto.so libteals_nif; do
  grep -q " $name" <<<"$found" || fail "no $name in the release: $found"
done
[ "$(cut -d' ' -f1 <<<"$found" | sort -u)" = "$machine" ] || fail "not only for $machine: $found"
grep -qx "build=$machine" $release/releases/*/env.sh || fail "the release does not name $machine"
pass "all $(wc -l <<<"$found") programs and libraries in the release are for $machine, as it says"

# A computer where setup would work, and a plan that holds.
omarchy
incus
router 951
listen 0 /var/lib/incus/unix.socket
chmod 660 /var/lib/incus/unix.socket
mkdir -p /var/lib/incus/storage-pools/example /var/lib/pacman/local/omacus-0.1.0_dev-1
input=(--target exos-example-1 --domain example.internal --owner example)
$release/bin/omacus setup plan "${input[@]}" --json >/tmp/plan.json || fail "no plan: $($release/bin/omacus setup plan "${input[@]}" | tail -5)"
unchanged "a plan that holds" 13 $release/bin/omacus setup apply /tmp/plan.json

refuses() { # name, release, its architecture, the computer's
  local words account
  for words in "setup check" "setup check --json" "setup plan ${input[*]}" "setup review /tmp/plan.json" \
    "setup apply /tmp/plan.json" "setup undo" "status --json" key help; do
    for account in 0 1000; do
      # shellcheck disable=SC2086
      unchanged "$1, account $account, $words" 10 as $account "$2/bin/omacus" $words
      [ "$out" = "This Omacus is for $3, but this computer is $4. Nothing was changed." ] || fail "$1, $words: $out"
    done
  done
  unchanged "$1, the service" 10 as 1000 "$2/bin/omacusd" start
  pass "$1: every command and the service refuse, and nothing changes"
}

cp -r $release $foreign
programs $foreign $other >/dev/null
out=$($foreign/bin/omacus help 2>&1) && fail "the other build runs here, so it shows nothing"
[[ "$out" != "This Omacus is for"* ]] || fail "the other build knows already: $out"
sed -i "s/^build=$machine$/build=$other/" $foreign/releases/*/env.sh
refuses "a build for $other on $machine" $foreign $other "$machine"

for name in $other riscv64; do
  echo "$name" >/tmp/arch
  mount --bind /tmp/arch /proc/sys/kernel/arch
  refuses "this build on $name" $release "$machine" "$name"
  umount /proc/sys/kernel/arch
done
unchanged "the right computer again" 13 $release/bin/omacus setup apply /tmp/plan.json

echo "$passed checks passed on $(uname -m)"
