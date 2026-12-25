#!/usr/bin/env bash
# Runs the release as the service on an invented computer and checks the installation key:
# who can read it, what a kill, a restart, damage or a missing library does to it, and that
# it shows up nowhere else. Every key is made here and goes with the computer.
#
#   MIX_ENV=prod mix release && test/key.sh
set -euo pipefail

if [ "${1:-}" != inside ]; then
  cc -shared -fPIC -o "$(dirname "$0")/../_build/disk.so" "$(dirname "$0")/support/disk.c"
  exec "$(dirname "$0")/namespace.sh" "$0"
fi
. /test/support/host.sh

owner=101 service=102 other=104
release=/opt/omacusd
state=/var/lib/omacus
key=$state/installation-key
public=/run/omacus/installation-key.json
record=/var/lib/omacus-setup.json
log=/tmp/log/service
mkdir -p /etc/omacus /tmp/log
chmod 1777 /tmp
echo "omacus:x:$service:$service::/:/usr/bin/nologin" >>/etc/passwd
install -d -o $service -g $service -m 700 $state
install -d -o $service -g $service -m 755 /run/omacus

config() { # more JSON
  echo "{\"version\":1,\"owner_uid\":$owner,\"target\":\"exos-example-1\",\"router\":{\"socket\":\"/run/router.sock\",\"uid\":103}$1}" \
    >/etc/omacus/service.json
}
finished() { # state
  echo "{\"version\":1,\"run\":\"$(printf '0%.0s' {1..32})\",\"mark\":\"\",\"state\":\"$1\",\"entries\":[]}" >$record
}
# Whoever starts it asks for a crash dump, in a place where the service can write, and
# for another way to load code. Neither may have an effect.
dump=/run/omacus/erl_crash.dump
asks=(ERL_CRASH_DUMP=$dump ERL_CRASH_DUMP_BYTES=1000000000 RELEASE_MODE=embedded)
start() { # release
  as $service env "${asks[@]}" "${1:-$release}/bin/omacusd" start >>$log 2>&1 &
  for _ in $(seq 100); do [ -S /run/omacus/owner.sock ] && return; sleep 0.1; done
  cat $log >&2
  fail "the service does not start"
}
ended() { while pgrep -u $service beam.smp >/dev/null; do sleep 0.1; done; rm -f /run/omacus/owner.sock; }
stop() { pkill "-${1:-TERM}" -u $service beam.smp; ended; }
omacus() { as "$1" $release/bin/omacus "${@:2}"; }
expect() { # name, exit code, text, command...
  local code=0
  out=$("${@:4}" 2>&1) || code=$?
  [ "$code" = "$2" ] || fail "$1: exit $code, $out"
  [[ "$out" == *"$3"* ]] || fail "$1: no \"$3\" in $out"
}
serves() { expect "$1" 0 '"target":"exos-example-1"' omacus $owner status --json; }
published() { for _ in $(seq 100); do [ -e $public ] && return; sleep 0.1; done; fail "$1: no key, $(cat $log)"; }
says() { for _ in $(seq 100); do grep -q "$2" $log && return; sleep 0.1; done; fail "$1: $(cat $log)"; }
# Everything about the key but its content.
detail() { (cd $state && find . -printf '%P %i %y %m %U:%G %s %T@\n' | sort && cd $key && sha256sum ./*); }

# Setup starts the service before it has finished, and other installations have no record.
config ',"domain":"example.internal"'
start
serves "without a record"
finished unfinished
sleep 3
serves "an unfinished setup"
[ -z "$(ls -A $state)" ] || fail "an unfinished setup: $(ls -A $state)"
expect "an unfinished setup" 18 "no installation key" omacus $owner key
chown $other $record
finished complete
sleep 3
[ -z "$(ls -A $state)" ] || fail "somebody else's record: $(ls -A $state)"
pass "without a finished setup there is no key, and the service runs"

chown 0 $record
published "a finished setup"
serves "a finished setup"
[ "$(cd $state && find . -printf '%P %y %m %U:%G %s\n' | sort)" = " d 700 $service:$service $(stat -c %s $state)
installation-key d 700 $service:$service $(stat -c %s $key)
installation-key/private.der f 600 $service:$service 54
installation-key/public f 600 $service:$service 1952" ] || fail "$(ls -laR $state)"
for account in $owner $other; do
  for path in $key/private.der $key/public $key; do
    ! as $account cat $path >/dev/null 2>&1 || fail "$account can read $path"
    ! as $account ls $path >/dev/null 2>&1 || fail "$account can see $path"
  done
done
pass "the running service makes the key once setup has finished, and only its account can read it"

for account in $owner $other 0; do
  expect "account $account" 0 '"host_id":"exos-example-1"' omacus $account key --json
  echo "$out" >"/tmp/log/key-$account"
  expect "account $account" 0 "Replacing all of it" omacus $account key
  echo "$out" >"/tmp/log/text-$account"
done
# As ExOS reads a seed, in lib/exos/gateway/seed.ex. The public part is the one in the store.
python3 -I - $key/public /tmp/log/key-$owner <<'PY' || fail "not a seed for ExOS"
import base64, hashlib, json, re, sys
raw = open(sys.argv[1], "rb").read()
seed = json.load(open(sys.argv[2]))
name = re.compile(r"[A-Za-z0-9._:-]{1,128}")
[gateway] = seed["gateways"]
[key] = gateway["keys"]
assert seed["version"] == 1 and seed["domain"] == "example.internal"
assert seed["host_id"] == "exos-example-1" and seed["targets"] == ["exos-example-1"]
assert name.fullmatch(gateway["id"]) and name.fullmatch(key["key_id"])
assert len(key["public_key"]) == 2603 and len(raw) == 1952
assert key["public_key"] == base64.urlsafe_b64encode(raw).decode().rstrip("=")
assert key["key_id"] == "k-" + hashlib.sha256(raw).hexdigest()[:16]
PY
pass "omacus key shows every account the public part as ExOS reads it"

before=$(detail)
stop
[ ! -e $public ] || fail "a stop leaves $public"
start
published "a restart"
stop KILL
[ -e $public ] || fail "a kill removed $public"
start
published "a kill"
[ "$(detail)" = "$before" ] || fail "a restart changed the key"
pass "the key survives a restart and a kill"

# This signal makes Erlang write a crash dump. The same release without its setting shows
# that there would be one.
stop USR1
[ ! -e $dump ] || fail "a crash dump"
cp -r $release /opt/dumping
sed -i /ERL_CRASH_DUMP/d /opt/dumping/releases/*/env.sh
start /opt/dumping
stop USR1
[ -s $dump ] || fail "this crash leaves no dump anywhere, so it shows nothing"
rm $dump
# The same for what `omacus` runs.
for from in $release /opt/dumping; do
  as $service env "${asks[@]}" $from/bin/omacusd eval ':erlang.halt(~c"a crash")' >/dev/null 2>&1 || true
  if [ $from = $release ]; then [ ! -e $dump ] || fail "a crash dump of a command"; fi
done
[ -s $dump ] || fail "this command leaves no dump anywhere, so it shows nothing"
rm -r $dump /opt/dumping
start
published "a crash"
[ "$(detail)" = "$before" ] || fail "a crash changed the key"
pass "a crash of the service or a command leaves no dump, even if the caller asks for one"

# Root reads every place, while the service runs.
python3 -I /test/support/leaks.py $key/private.der /etc /run /tmp /var/lib || fail "the private part is elsewhere"
python3 -Ic 'print(", ".join(map(str, open("'$key'/private.der","rb").read()[-32:])))' >/tmp/planted
! python3 -I /test/support/leaks.py $key/private.der /etc /run /tmp /var/lib >/dev/null || fail "a planted copy was not found"
rm /tmp/planted
pass "the private part is in no log, output, argument, environment, record or other file"

# Whatever root runs, even with a service that has the library.
grep -q teals "/proc/$(pgrep -u $service beam.smp)/maps" || fail "the service has no library, so this shows nothing"
$release/bin/omacus setup plan --target exos-example-1 --domain example.internal --owner nobody-here --json >/tmp/plan.json || true
for command in status "status --json" key "key --json" "setup check" "setup undo" "setup review /tmp/plan.json" \
  "setup apply /tmp/plan.json" "setup plan --target exos-example-1 --domain example.internal --owner example"; do
  # shellcheck disable=SC2086
  expect "$command" 0 "NOT LOADED" $release/bin/omacusd eval 'Code.eval_file("/test/support/loaded.exs")' $command
done
expect "root" 1 "none: root must not handle it" $release/bin/omacusd eval 'Code.eval_file("/test/support/key_points.exs")'
[ "$(detail)" = "$before" ] || fail "root changed the key"
stop
pass "no command of root loads the library, and root cannot open the key"

open() { as $service env LD_PRELOAD="${preload:-}" DISK_LOG=/tmp/disk $release/bin/omacusd eval 'Code.eval_file("/test/support/key_points.exs")' "$@"; }
rm -r $key
expect "a new key" 0 "key k-" open
points=$(sed -n 's/^point //p' <<<"$out")
[ "$(wc -l <<<"$points")" = 5 ] || fail "points: $points"
for point in $points; do
  rm -rf $key
  expect "killed at $point" 137 "point $point" open "$point"
  id=
  if [ "$point" = named ]; then
    id=$(sha256sum <$key/public | cut -c1-16)
  else
    [ ! -e $key ] || fail "killed at $point: there is a key"
    [ "$(ls -A $state)" != "" ] || fail "killed at $point: nothing is left, so this shows nothing"
  fi
  expect "after a kill at $point" 0 "key k-$id" open
  [ "$(ls -A $state)" = installation-key ] || fail "killed at $point: $(ls -A $state)"
  [ "$(ls -A $key | tr '\n' ' ')" = "private.der public " ] || fail "killed at $point: $(ls -A $key)"
  pass "a kill at $point leaves a whole key or none"
done

# What a power loss leaves depends on the order of these.
rm -r $key
preload=/test/disk.so
expect "the disk" 0 "key k-" open
sed -E 's/installation-key-[0-9a-f]+/new/' /tmp/disk | grep -E "^(sync|name) $state" >/tmp/order || true
[ "$(cat /tmp/order)" = "sync $state/.new/private.der
sync $state/.new/public
sync $state/.new
name $key
sync $state
sync $state" ] || fail "order: $(cat /tmp/order)"
preload=
pass "both parts are on the disk before the key gets its name"

before=$(detail)
broken() { # name
  : >$log
  rm -rf $public
  start /opt/broken
  says "$1" "There is no installation key to use: the Teals library is missing or does not load"
  serves "$1"
  expect "$1" 18 "no installation key" omacus $owner key
  stop
}
cp -r $release /opt/broken
library=$(echo /opt/broken/lib/teals-*/priv/native/*.so)
rm "$library"
broken "a missing library"
[ "$(detail)" = "$before" ] || fail "a missing library changed the key"
echo "not a library" >"$library"
broken "a broken library"
[ "$(detail)" = "$before" ] || fail "a broken library changed the key"
mv $key /tmp/key
broken "a broken library without a key"
[ -z "$(ls -A $state)" ] || fail "a broken library made $(ls -A $state)"
mv /tmp/key $key
pass "without its library the service runs, says so and leaves the key alone"

: >$log
mv $key/public /tmp/public
start
says "damage" "installation-key is damaged"
serves "damage"
expect "damage" 18 "no installation key" omacus $owner key
stop
[ "$(ls -A $key)" = private.der ] || fail "damage: $(ls -A $key)"
mv /tmp/public $key/public
[ "$(sha256sum $key/*)" = "$(tail -2 <<<"$before" | sed "s| \./| $key/|")" ] || fail "damage: the key was changed"
pass "a damaged key is named and not replaced, and the service runs"

config ''
: >$log
start
says "no domain" "no routing domain"
serves "no domain"
expect "no domain" 18 "no installation key" omacus $owner key
stop
pass "without a domain the service runs and publishes no key"

echo "$passed checks passed on $(uname -m)"
