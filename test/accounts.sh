#!/usr/bin/env bash
# Runs the release with separate accounts for the service, owner, router and
# others. Everything happens in a private user and mount namespace, so it needs
# no privileges and leaves the host alone. It is not evidence for an installation.
#
#   MIX_ENV=prod mix release && test/accounts.sh
set -euo pipefail

owner=101 service=102 router=103 other=104

if [ "${1:-}" != inside ]; then
  repo=$(cd "$(dirname "$0")/.." && pwd)
  exec unshare --user --map-auto --map-root-user --mount --pid --fork --kill-child \
    "$repo/test/accounts.sh" inside "$repo"
fi

# A small root filesystem that belongs to this namespace's root, as on a real
# host. The host's own would appear to belong to nobody.
if [ "$2" != ready ]; then
  mount -t tmpfs -o mode=755 tmpfs /mnt
  cd /mnt
  mkdir -p usr proc dev etc/omacus opt run tmp
  for name in bin sbin lib lib64; do [ ! -e "/$name" ] || ln -s "usr/$name" "$name"; done
  mount --rbind /usr usr
  mount --rbind /dev dev
  mount -t proc proc proc
  cp -r "$2/_build/prod/rel/omacusd" opt/omacusd
  cp "$0" opt/accounts.sh
  chmod -R a+rX opt
  echo 'root:x:0:0::/:/bin/sh' >etc/passwd
  exec chroot . /opt/accounts.sh inside ready
fi
cd /
log=/tmp/log

as() { setpriv --reuid "$1" --regid "$1" --clear-groups env -i PATH="$PATH" HOME=/ LANG=C.UTF-8 "${@:2}"; }
omacus() { as "$1" "/opt/omacusd/bin/omacus" status --json 2>/dev/null; }

passed=0
expect() { # name, expected exit code, expected text, account
  local out code=0
  out=$(omacus "$4") || code=$?
  if [ "$code" != "$2" ] || [[ "$out" != *"\"$3\""* ]]; then
    echo "FAILED  $1: exit $code, $out" >&2
    cat "$log" >&2 || true
    exit 1
  fi
  echo "ok      $1"
  passed=$((passed + 1))
}
wait_for() { for _ in $(seq 100); do [ -S "$1" ] && return; sleep 0.1; done; cat "$log" >&2; exit 1; }
start() {
  install -d -o "$service" -g "$service" -m 755 /run/omacus
  as "$service" "/opt/omacusd/bin/omacusd" start >>"$log" 2>&1 &
  wait_for /run/omacus/owner.sock
}
stop() { pkill -TERM -u "$service" beam.smp; while pgrep -u "$service" beam.smp >/dev/null; do sleep 0.1; done; }
listen() { # account, path
  as "$1" python3 -Ic 'import socket,sys,os
s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); os.chmod(sys.argv[1],0o666); s.listen()
while True: s.accept()[0].close()' "$2" &
  listener=$!
  wait_for "$2"
}
router_up() { install -d -o "$router" -g "$router" -m 755 /run/router; listen "$router" /run/router/router.sock; }

expect "no omacus account" 3 not_set_up "$owner"
echo "omacus:x:$service:$service::/:/usr/bin/nologin" >>/etc/passwd
expect "account, but no service" 4 not_running "$owner"

cat >/etc/omacus/service.json <<JSON
{"version":1,"owner_uid":$owner,"target":"exos-example-1","router":{"socket":"/run/router/router.sock","uid":$router}}
JSON
chmod 644 /etc/omacus/service.json

# Whoever owns this file could name another owner.
chown "$service" /etc/omacus/service.json
install -d -o "$service" -g "$service" -m 755 /run/omacus
if as "$service" timeout 20 "/opt/omacusd/bin/omacusd" start >/tmp/refused 2>&1 ||
  ! grep -q "other accounts can change it" /tmp/refused; then
  echo "FAILED  a configuration that root does not own" >&2
  cat /tmp/refused >&2
  exit 1
fi
echo "ok      a configuration that root does not own"
passed=$((passed + 1))
chown 0 /etc/omacus/service.json

start
sleep 0.5
expect "owner, router missing" 0 failed "$owner"
expect "another account" 6 refused "$other"
expect "root" 6 refused 0
expect "the service's own account" 5 unverified "$service"
stop
expect "service stopped" 4 not_running "$owner"
[ ! -e /run/omacus/owner.sock ] || { echo "FAILED  the socket is left behind" >&2; exit 1; }

router_up
start
sleep 0.5
expect "owner, router ready" 0 ready "$owner"
stop
kill "$listener"; rm /run/router/router.sock

# Put `account` behind a socket that looks like it belongs to `real`. Only the
# check of who listens can tell.
impersonate() { # account, real, path
  rm -f "$3"
  chmod 777 "$(dirname "$3")"
  listen "$1" "$3"
  chmod 755 "$(dirname "$3")"
  chown "$2:$2" "$3"
}

impersonate "$other" "$router" /run/router/router.sock
start
sleep 0.5
expect "another program in place of the router" 0 failed "$owner"
stop
kill "$listener"

for impostor in "$other" 0; do
  impersonate "$impostor" "$service" /run/omacus/owner.sock
  expect "account $impostor in place of the service" 5 unverified "$owner"
  kill "$listener"
done

echo "$passed checks passed on $(uname -m)"
