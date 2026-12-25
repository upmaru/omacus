#!/usr/bin/env bash
# Runs `omacus setup check` from the release on invented computers and compares
# everything on them before and after. It is not evidence for a real host.
#
#   MIX_ENV=prod mix release && test/setup.sh
set -euo pipefail
[ "${1:-}" = inside ] || exec "$(dirname "$0")/namespace.sh" "$0"
. /test/support/host.sh

expect() { # name, account, expected exit code, expected text...
  local text
  unchanged "$1" "$3" as "$2" /opt/omacusd/bin/omacus setup check --json
  for text in "${@:4}"; do [[ "$out" == *"$text"* ]] || fail "$1: $out"; done
  pass "$1"
}

# The guard of test/systemd.sh, on a computer that looks like a runner but for one thing.
# Only the guard runs here.
maker=/sys/class/dmi/id/sys_vendor
mkdir -p "${maker%/*}" /opt/hostedtoolcache
cp /etc/passwd /tmp/passwd
echo 'runner:x:1001:1001::/:/bin/sh' >>/etc/passwd
touch /etc/group
echo ID=ubuntu >/etc/os-release
guard() { env GITHUB_ACTIONS=true RUNNER_ENVIRONMENT=github-hosted "$@" bash -c '. /test/support/disposable.sh'; }
refused() { # name, [variable...]
  local code=0
  out=$(guard "${@:2}" 2>&1) || code=$?
  [ "$code" = 1 ] && [[ "$out" == "This changes the computer it runs on"* ]] || fail "the guard, $1: exit $code, $out"
}
for name in "Microsoft Corporation" "Amazon EC2"; do
  echo "$name" >$maker
  guard || fail "the guard refuses a runner made by $name"
  refused "$name, no hosted runner" RUNNER_ENVIRONMENT=self-hosted
  refused "$name, not in CI" GITHUB_ACTIONS=
  sed -i s/1001/1002/ /etc/passwd; refused "$name, another account"; sed -i s/1002/1001/ /etc/passwd
  echo ID=omarchy >/etc/os-release; refused "$name, Omarchy"; echo ID=ubuntu >/etc/os-release
  rmdir /opt/hostedtoolcache; refused "$name, no tools"; mkdir /opt/hostedtoolcache
  for path in /usr/lib/omacus /var/lib/incus /run/exos-router /var/lib/pacman; do
    mkdir $path; refused "$name, $path"; rmdir $path
  done
done
for name in "" " " "Amazon" "Amazon EC2 " "Amazon EC2 x" "x Amazon EC2" "amazon ec2" "Amazon.EC2" "Microsoft" \
  "Microsoft Corporation x" "QEMU" $'Amazon EC2\nMicrosoft Corporation'; do
  echo "$name" >$maker
  refused "made by \"$name\""
  [[ "$out" == *"is made by \"$name"* ]] || fail "the guard does not name the maker: $out"
done
rm $maker
refused "no maker"
mv /tmp/passwd /etc/passwd
rm -r /sys/class /opt/hostedtoolcache /etc/os-release /etc/group
pass "the guard of the systemd checks knows two makers exactly, and refuses the rest"

omarchy
expect "nothing installed" 0 10 '"unsuitable"' "no Incus package" "/run/exos-router does not exist"

incus
expect "Incus that is stopped" 0 10 '"unsuitable"' "Incus 7.7.0-1 is stopped"
listen 0 /var/lib/incus/unix.socket
router 103
expect "Incus without a storage pool" 0 10 '"unsuitable"' "no storage pool"

mkdir /var/lib/incus/storage-pools/example
expect "supported, as root" 0 0 '"suitable"' "pools example"
expect "supported, as the owner" 1000 11 '"unknown"' "could not read the Incus storage pools"

chmod 777 /run/exos-router
expect "unsafe router path" 0 10 '"unsuitable"' "other accounts can change /run/exos-router"
chmod 755 /run/exos-router

echo 'ID=arch' >/etc/os-release
expect "another distribution" 0 10 '"unsuitable"' "Only Omarchy is supported"

# The comparison itself has to notice a connection.
before=$(snapshot)
python3 -Ic 'import socket; socket.socket(socket.AF_UNIX).connect("/var/lib/incus/unix.socket")'
sleep 0.2
[ "$before" != "$(snapshot)" ] || fail "a connection goes unnoticed"
pass "a connection would be noticed"

# test/systemd.sh changes the computer it runs on. These variables alone must not start it.
unchanged "the systemd checks" 1 env GITHUB_ACTIONS=true RUNNER_ENVIRONMENT=github-hosted bash /test/systemd.sh
[[ "$out" == "This changes the computer it runs on"* ]] || fail "the systemd checks: $out"
pass "the systemd checks refuse to run outside of a CI runner"

echo "$passed checks passed on $(uname -m)"
