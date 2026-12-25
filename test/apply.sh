#!/usr/bin/env bash
# Sets up Omacus from the release on invented computers, and undoes it after a failure
# or a kill at every point between two changes. Everything but Omacus must be as it was.
# systemd is a stand-in, so this is no evidence for the unit or for a real host.
#
#   MIX_ENV=prod mix release && test/apply.sh
set -euo pipefail

if [ "${1:-}" != inside ]; then
  logs=$(mktemp -d)
  trap 'rm -rf "$logs"' EXIT
  parts=$(($(nproc) < 8 ? $(nproc) : 8))
  run() { PART="$1" "$(dirname "$0")/namespace.sh" "$0" >"$logs/$1" 2>&1 || echo failed >>"$logs/$1"; }
  for part in cases changed incus interrupted $(seq "$parts" | sed "s|$|-of-$parts|"); do run "$part" & done
  wait
  cat "$logs"/*
  ! grep -qx failed "$logs"/*
  exit
fi
. /test/support/host.sh
# The computer, with things that are none of Omacus's business.
omarchy
incus
router 951
mkdir -p /var/lib/incus/storage-pools/example /var/lib/incus/containers/{one,other-project_two} /etc/example
listen 0 /var/lib/incus/unix.socket
incus_listener=$!
chmod 660 /var/lib/incus/unix.socket
echo 'keep me' | tee /etc/example/file /var/lib/incus/containers/one/file >/etc/systemd/system/example.service
ln -s ../example.service /etc/systemd/system/multi-user.target.wants/example.service
echo 'other:x:998:998::/:/usr/bin/nologin' >>/etc/passwd
printf 'example:x:1000:\nother:x:998:example\n' >>/etc/group
(umask 077; sed 's/:.*/:!:20000::::::/' /etc/passwd >/etc/shadow; sed 's/:.*/:!::/' /etc/group >/etc/gshadow)

# With this, which is usual, removing an account also removes its group. Try both.
case "$PART" in [13579]* | cases) echo 'USERGROUPS_ENAB yes' >/etc/login.defs ;; esac

# The package, and commands of its own so that some can be replaced.
cp -r /opt/omacusd /usr/lib/omacus
# Many of these run at once.
echo "+S 2" | tee -a /usr/lib/omacus/releases/*/vm.args >/dev/null
mkdir /var/lib/pacman/local/omacus-0.1.0_dev-1
mkdir /usr/links
find /host/bin -mindepth 1 -maxdepth 1 -printf '%p\0' | xargs -0 ln -s -t /usr/links
rm /usr/bin
/host/bin/mv /usr/links /usr/bin
ln -sf /test/support/systemctl /usr/bin/systemctl

command=/usr/lib/omacus/bin/omacus
plan=/tmp/plan.json
setup() { /usr/lib/omacus/bin/omacusd eval 'Code.eval_file("/test/support/faults.exs")' "$@"; }

# Everything on the computer. Adding and removing an account rewrites the account files,
# so for those only the content counts, and for a directory not when it changed.
state() {
  find / /var/lib -xdev \( -path /proc -o -path /dev -o -path /host -o -path /tmp \) -prune -o \
    \( -path '/etc/passwd*' -o -path '/etc/group*' -o -path '/etc/shadow*' -o -path '/etc/gshadow*' \
    -o -path /etc/.pwd.lock \) -prune -o -type d -printf '%p %i %y %m %U:%G\n' -o \
    -printf '%p %i %y %m %U:%G %s %T@ %n %l\n' | sort
  cat /etc/passwd /etc/group /etc/shadow /etc/gshadow
  pgrep -u omacus -a 2>/dev/null || true
}
same() { # name
  local after; after=$(state)
  [ "$after" = "$before" ] || { diff <(echo "$before") <(echo "$after") >&2 || true; fail "$1: not as it was"; }
}
expect() { # name, exit code, text, command...
  local code=0
  out=$("${@:4}" 2>&1) || code=$?
  [ "$code" = "$2" ] || fail "$1: exit $code, $out"
  [[ "$out" == *"$3"* ]] || fail "$1: no \"$3\" in $out"
  [[ "$out" != *"NOT ON THE DISK"* && "$out" != *"ROOT LOADED TEALS"* ]] || fail "$1: $out"
}
gone="Everything that setup created is gone again."
undo() { expect "$1" 0 "$gone" "$command" setup undo; same "$1"; }

"$command" setup plan --target exos-example-1 --domain example.internal --owner example --json >$plan
before=$(state)
paths=(/etc/omacus /etc/omacus/service.json /var/lib/omacus /etc/systemd/system/omacus.service
  /etc/systemd/system/multi-user.target.wants/omacus.service)
last=(omacus.service named)

points() { # Every point of a setup and its undoing, one per line.
  expect "a failure at the end" 15 "$gone" setup "${last[@]}" fail -- setup apply $plan
  cat /tmp/points
}

# One part of all points: fail there, end there, and end while undoing there.
if [[ "$PART" == *-of-* ]]; then
  number=0
  while read -r name stage; do
    number=$((number + 1))
    [ $((number % ${PART#*-of-} + 1)) = "${PART%-of-*}" ] || continue
    if [[ "$stage" == undo* ]]; then
      expect "killed while undoing at $name $stage" 137 "" setup "${last[@]}" fail "$name" "$stage" kill -- setup apply $plan
      undo "killed while undoing at $name $stage"
      pass "killed while undoing at $name $stage"
      continue
    fi
    expect "failed at $name $stage" 15 "Setup failed: injected" setup "$name" "$stage" fail -- setup apply $plan
    same "failed at $name $stage"
    expect "killed at $name $stage" 137 "" setup "$name" "$stage" kill -- setup apply $plan
    if [ "$stage" = before ]; then
      expect "killed at $name $stage" 0 "nothing to undo" "$command" setup undo
      same "killed at $name $stage"
    else
      undo "killed at $name $stage"
    fi
    pass "failed and killed at $name $stage"
  done < <(points | sort -u)
  [ "$number" -gt 40 ] || fail "only $number points"
  echo "$passed checks passed on $(uname -m), part $PART"
  exit
fi

# Somebody changes something after Omacus created it, or takes a name just before.
if [ "$PART" = changed ]; then
  kept() { # name, change, what is named, undo of the change, everything that is left
    expect "$1" 16 "$3" setup "$1" done "$2" "${last[@]}" fail -- setup apply $plan
    expect "$1, a second undo" 16 "$3" "$command" setup undo
    local left wanted
    # In the order of the current language, like what it is compared with.
    wanted=$(printf '%s\n' $5 /var/lib/omacus-setup.json | sort | tr '\n' ' ')
    left=$(comm -13 <(sort <<<"$before") <(state | sort) | sed '/invented-systemd/d; s/[: ].*//' | sort -u | tr '\n' ' ')
    [ "$left" = "$wanted" ] || fail "$1, $2: left $left"
    bash -ec "$4"
    undo "$1"
    pass "left and named: $1, $2"
  }
  config=${paths[1]} unit=${paths[3]} link=${paths[4]}
  kept /etc/omacus "echo mine >/etc/omacus/other" "/etc/omacus: something else is in it" \
    "rm /etc/omacus/other" "/etc/omacus /etc/omacus/other"
  kept /etc/omacus "chmod 750 /etc/omacus" "/etc/omacus: it was changed" "chmod 755 /etc/omacus" /etc/omacus
  kept "$config" "echo >>$config" "$config: it was changed" "rm $config" "/etc/omacus $config"
  kept "$unit" "sed -i s/on-failure/always/ $unit" "$unit: it was changed" "rm $unit" "$unit"
  kept "$unit" "cp $unit /tmp/unit; rm $unit; cp /tmp/unit $unit" "$unit: it was changed or replaced" "rm $unit" "$unit"
  kept "$link" "ln -sfn /dev/null $link" "$link: it was changed" "rm $link" "$link"
  kept /var/lib/omacus "echo mine >/var/lib/omacus/file" "account omacus: /var/lib/omacus still belongs to it" \
    "rm /var/lib/omacus/file" "omacus /var/lib/omacus /var/lib/omacus/file"
  kept omacus "usermod --shell /bin/sh omacus" "account omacus: it was changed" \
    "usermod --shell /usr/bin/nologin omacus" omacus
  kept omacus "usermod --append --groups other omacus" "account omacus: it was added to a group" \
    "gpasswd --delete omacus other >/dev/null" "omacus other"

  # Undo stops the service although somebody changed its unit.
  expect "a unit changed later" 16 "$unit: it was changed" setup omacus.service named "echo >>$unit" "${last[@]}" fail -- \
    setup apply $plan
  ! pgrep beam.smp >/dev/null || fail "a unit changed later: the service still runs"
  rm "$unit"
  undo "a unit changed later"
  pass "stops the service of a unit that was changed"

  # What setup made must stay as it made it, up to the end.
  edited="sed -i s/exos-example-1/exos-example-2/ $config"
  for change in "$config:done:$edited" "$link:done:$edited" "omacus.service:named:$edited" \
    "$link:done:chmod 755 /var/lib/omacus" "$link:done:ln -sfn /dev/null $link" "$link:done:rm $link" \
    "$link:done:usermod --home /tmp omacus" "$link:done:groupmod --gid 990 omacus"; do
    IFS=: read -r name stage action <<<"$change"
    code=0
    setup "$name" "$stage" "$action" -- setup apply $plan >/tmp/out 2>&1 || code=$?
    [ "$code" = 16 ] || { [ "$code" = 15 ] && [ "$action" = "rm $link" ]; } || fail "$change: exit $code, $(cat /tmp/out)"
    grep -q "Setup failed: something changed meanwhile: " /tmp/out || fail "$change: $(cat /tmp/out)"
    [ "$stage" = named ] || ! grep -q "^omacus.service " /tmp/points || fail "$change: started the service"
    # Remove what was left by hand, as the owner would.
    rm -f "$config" "$link"
    [ ! -d /var/lib/omacus ] || chmod 700 /var/lib/omacus
    if grep -q ^omacus: /etc/passwd; then usermod --home / omacus; groupmod --gid "$(grep ^omacus: /etc/passwd | cut -d: -f3)" omacus; fi
    [ "$code" = 15 ] || undo "$change"
    same "$change"
    pass "stops when something it made changes: $name $stage, $action"
  done

  # The change must be found before the next step, not only when undoing.
  for change in "chmod 775 /etc/systemd" "mkdir /run/systemd/system/omacus.service.d" "chown 5 /run/exos-router/router.sock" \
    "rmdir /var/lib/incus/storage-pools/example" "chgrp 951 /var/lib/incus/unix.socket; chmod 666 /var/lib/incus/unix.socket"; do
    expect "$change" 15 "something changed meanwhile" setup /etc/omacus done "$change" -- setup apply $plan
    [[ "$(state)" != "$before" ]] || fail "$change: nothing changed"
    grep -q "^${paths[1]} " /tmp/points && fail "$change: went on"
    chmod 755 /etc/systemd; rmdir /run/systemd/system/omacus.service.d 2>/dev/null || true
    chown 951 /run/exos-router/router.sock; mkdir -p /var/lib/incus/storage-pools/example
    chgrp 0 /var/lib/incus/unix.socket; chmod 660 /var/lib/incus/unix.socket
    # A directory that was made again is another one.
    before=$(state)
    pass "stops when something else changes: $change"
  done

  # The package has the same name as the account, which setup has just made.
  package=/var/lib/pacman/local/omacus-0.1.0_dev
  for change in "mv $package-1 $package-2" "mv $package-1 /var/lib/pacman/gone"; do
    expect "$change" 15 "something changed meanwhile: package omacus was" setup omacus done "$change" -- setup apply $plan
    grep -q "^/etc/omacus " /tmp/points && fail "$change: went on"
    mv $package-2 $package-1 2>/dev/null || mv /var/lib/pacman/gone $package-1
    same "$change"
    pass "stops when the package changes after the account was made: $change"
  done

  echo precious >/tmp/precious
  for path in "${paths[@]}"; do
    for take in "echo mine >$path" "mkdir $path" "ln -s /tmp/precious $path" "ln -s /tmp/nowhere $path"; do
      code=15
      [ "$path" != "$config" ] || code=16
      expect "$path taken" $code "something else appeared at $path" setup "$path" identified "$take" -- setup apply $plan
      [ -e "$path" ] || [ -L "$path" ] || fail "$path: \"$take\" was undone"
      if [ "${take%% *}" = echo ]; then [ "$(cat "$path")" = mine ] || fail "$path was overwritten"; fi
      [ "$(cat /tmp/precious)" = precious ] && [ ! -e /tmp/nowhere ] || fail "$path was followed"
      rm -r "$path"
      # Setup's own directory could not go while that was in it.
      [ "$path" != "$config" ] || undo "$path taken"
      same "$path taken"
    done
    pass "never replaces or follows what took the name $path"
  done
  expect "an account that took the name" 15 "useradd ended with 9" setup omacus recorded \
    "useradd --system --no-create-home --home-dir / --comment mine omacus" -- setup apply $plan
  grep -q '^omacus:.*:mine:' /etc/passwd || fail "somebody's account was removed"
  userdel omacus; groupdel omacus 2>/dev/null || true
  same "an account that took the name"
  pass "never takes over an account that took the name"
  echo "$passed checks passed on $(uname -m), part $PART"
  exit
fi

answer() { python3 -I /test/support/answer.py "$@"; }
id=$(python3 -Ic 'import json; print(json.load(open("/tmp/plan.json"))["id"][:16])')

# The separate question whether setup may ask Incus. This Incus writes down what it is
# asked, and does what /tmp/incus says instead of answering, if that exists.
if [ "$PART" = incus ]; then
  kill "$incus_listener"
  rm /var/lib/incus/unix.socket
  python3 -I /test/support/incus.py /var/lib/incus/unix.socket &
  for _ in $(seq 100); do [ -S /var/lib/incus/unix.socket ] && break; sleep 0.1; done
  before=$(state)
  question="If Incus is stopped, asking starts it. Incus can then also start its networks and instances."
  may_have="Incus was asked for its projects, which can have started it."
  apply() { # name, exit code, text, answer, answer about Incus, [--first command...]
    : >/tmp/requests
    expect "$1" "$2" "$3" answer "$4" --incus "$5" "${@:6}" -- "$command" setup apply $plan
    [[ "$out" == *"$question"* ]] || fail "$1: no question in $out"
  }
  asked() { [ "$(cat /tmp/requests)" = "$2" ] || fail "$1: Incus was asked \"$(cat /tmp/requests)\""; }
  request="GET /1.0/projects HTTP/1.0"

  # Not even a connection, since that is what starts Incus.
  for no in '\n' 'y\n' 'yes\n' 'Ask incus\n' 'ask incus \n' ' ask incus\n' '^D' "apply $id\n"; do
    apply "answered with $no" 13 "Not approved. Nothing was changed." "no\n" "$no"
    [[ "$out" == *"Setup plan $id."*"Incus   not asked for its projects"* ]] || fail "answered with $no: $out"
    [[ "$out" != *"$may_have"* ]] || fail "answered with $no: $out"
    asked "answered with $no" ""
    same "answered with $no"
  done
  pass "any other answer is a no, and Incus is left alone"
  apply "Ctrl-C at the question" 130 "" "@\n" '^C'
  asked "Ctrl-C at the question" ""
  same "Ctrl-C at the question"
  code=0
  out=$("$command" setup apply $plan </dev/null 2>&1) || code=$?
  [ "$code" = 13 ] && [ "$(grep -c "only be approved in a terminal" <<<"$out")" = 1 ] || fail "no terminal: exit $code, $out"
  asked "no terminal" ""
  pass "Ctrl-C ends setup, and without a terminal Incus is not asked"

  names="Incus   has these projects: default, empty one, other-project"
  apply "asked" 13 "$names" "no\n" "@\n"
  asked "asked" "$request"
  [[ "$out" == *"$may_have"* ]] || fail "asked: $out"
  [[ "$out" != *"Setup plan $id."* ]] || fail "asked: the plan has the same ID"
  same "asked"
  apply "the ID of the plan without the answer" 13 "Not approved" "apply $id\n" "@\n"
  same "the ID of the plan without the answer"
  pass "after a yes it asks once, only reads, and the plan's ID covers the answer"

  for trouble in "echo 'hello'" "echo 'HTTP/1.0 500 Internal Server Error'; echo" true; do
    echo "$trouble" >/tmp/incus
    apply "Incus says $trouble" 13 "Incus   asked for its projects, but " "no\n" "@\n"
    [[ "$out" == *"To make exactly these changes now, type: apply "* ]] || fail "Incus says $trouble: $out"
    same "Incus says $trouble"
  done
  echo "printf 'HTTP/1.0 503 Service Unavailable\r\n\r\n'; rm /tmp/incus" >/tmp/incus
  apply "Incus that starts" 13 "$names" "no\n" "@\n"
  asked "Incus that starts" "$request"$'\n'"$request"
  pass "goes on without an answer, and waits for Incus to start"

  # Starting Incus changes something the plan depends on.
  echo "chmod 666 /var/lib/incus/unix.socket; rm /tmp/incus" >/tmp/incus
  apply "Incus changes the computer" 12 "socket /var/lib/incus/unix.socket was" "@\n" "@\n"
  [[ "$out" != *"To make exactly these changes"* ]] || fail "Incus changes the computer: $out"
  chmod 660 /var/lib/incus/unix.socket
  same "Incus changes the computer"
  pass "looks again after asking"

  apply "a yes to both" 0 "Omacus is set up" "@\n" "@\n"
  asked "a yes to both" "$request"
  shown=$(grep -o "Setup plan [0-9a-f]*" <<<"$out" | cut -d' ' -f3)
  [[ "$(python3 -Ic 'import json; print(json.load(open("/var/lib/omacus-setup.json"))["plan"])')" == "$shown"* ]] ||
    fail "a yes to both: the record is of another plan"
  pass "sets up after a yes to both, and records that plan"
  echo "$passed checks passed on $(uname -m), part $PART"
  exit
fi

# System programs that fail, and setups that end early in other ways.
if [ "$PART" = interrupted ]; then
  broken() { # name, text, change, undo of the change
    bash -ec "$3"
    expect "$1" 15 "$2" setup -- setup apply $plan
    bash -ec "$4"
    same "$1"
    pass "undoes everything: $1"
  }
  tool() { echo "printf '#!/bin/sh\n$2\n' >/tmp/$1; chmod +x /tmp/$1; ln -sf /tmp/$1 /usr/bin/$1"; }
  back() { echo "ln -sf /host/bin/$1 /usr/bin/$1"; }
  # Links in /usr/bin that can point at something else without a trace.
  for name in useradd mv; do
    printf '#!/bin/sh\nif [ -e /tmp/%s ]; then . /tmp/%s; fi\nexec /host/bin/%s "$@"\n' $name $name $name >/tmp/run-$name
    [ -e /host/bin/$name ] || sed -i "s|/host/bin|/host/sbin|" /tmp/run-$name
    chmod +x /tmp/run-$name
    ln -sf /tmp/run-$name /usr/bin/$name
  done
  before=$(state)
  broken "useradd fails" "useradd ended with 3: no luck" "echo 'echo no luck; exit 3' >/tmp/useradd" "rm /tmp/useradd"
  broken "a name cannot be given" "mv ended with 1" "echo 'exit 1' >/tmp/mv" "rm /tmp/mv"
  broken "systemd cannot start the service" "systemctl ended with 1: start is broken" "touch /tmp/broken-start" "rm /tmp/broken-start"
  broken "the service never answers" "does not answer" "touch /tmp/broken-service" "rm /tmp/broken-service"

  # Nothing below /var/lib can change any more, not even the record.
  expect "a disk that became read-only" 16 "/var/lib/omacus: read-only file system" setup "${paths[4]}" done \
    "mount -o remount,bind,ro /var/lib" -- setup apply $plan
  for path in /etc/omacus "${paths[3]}" "${paths[4]}"; do [ ! -e "$path" ] || fail "$path was not undone"; done
  mount -o remount,bind,rw /var/lib
  undo "a disk that became read-only"
  pass "undoes the rest when the record cannot be written, and all of it later"

  touch /tmp/broken-show
  expect "systemd cannot stop the service" 16 "The service could not be stopped" setup "${last[@]}" fail -- setup apply $plan
  for path in "${paths[@]}"; do [ -e "$path" ] || fail "$path was removed below a running service"; done
  rm /tmp/broken-show
  undo "systemd cannot stop the service"
  pass "removes nothing below a service that may still run"

  # The computer restarts after setup was killed, and systemd starts the unit.
  expect "killed before a restart" 137 "" setup "${paths[4]}" done kill -- setup apply $plan
  systemctl daemon-reload
  systemctl start omacus.service
  for _ in $(seq 100); do [ -S /run/omacus/owner.sock ] && break; sleep 0.1; done
  undo "killed before a restart"
  pass "undoes a unit that started with the computer"

  echo 'pkill -KILL beam.smp; sleep 1' >/tmp/useradd
  expect "killed" 137 "$gone" answer "apply $id\n" -- "$command" setup apply $plan
  rm /tmp/useradd
  same "killed"
  pass "undoes everything after a kill"

  # The same without the command's own undo, so that `undo` starts while useradd still works.
  echo 'pkill -KILL beam.smp; sleep 3' >/tmp/useradd
  expect "a program that goes on" 137 "" setup -- setup apply $plan
  rm /tmp/useradd
  ! grep -q ^omacus: /etc/passwd || fail "useradd has finished already"
  undo "a program that goes on"
  sleep 3
  same "a program that goes on, later"
  pass "waits for a program that an ended setup had started"

  # Everyone can read the record, and pretend to be such a program.
  expect "somebody in the way" 137 "" setup "${last[@]}" kill -- setup apply $plan
  read -r run mark < <(python3 -Ic 'import json; r=json.load(open("/var/lib/omacus-setup.json")); print(r["run"], r["mark"])')
  pretenders=()
  for account in 1000 0; do
    as $account env OMACUS_SETUP="$mark" python3 -Ic 'import time; time.sleep(60)' "$run" "$mark" &
    pretenders+=($!)
  done
  SECONDS=0
  expect "somebody in the way" 0 "$gone" "$command" setup undo
  [ $SECONDS -lt 10 ] || fail "somebody in the way: took $SECONDS seconds"
  kill "${pretenders[@]}"
  wait "${pretenders[@]}" 2>/dev/null || true
  same "somebody in the way"
  pass "is not held up by programs that only look like its own"

  record=/var/lib/omacus-setup.json
  expect "a draft that cannot go" 137 "" setup $record made kill -- setup apply $plan
  [ -e $record.new ] && [ ! -e $record ] || fail "there is no draft"
  mount -o remount,bind,ro /var/lib
  expect "a draft that cannot go" 16 "Undoing stopped. $record.new: read-only file system" "$command" setup undo
  mount -o remount,bind,rw /var/lib
  undo "a draft that cannot go"
  pass "explains why a draft cannot be removed"

  # A record of another setup, which lists something that is still as it says.
  python3 -I - >/tmp/foreign.json <<'PY'
import hashlib, json, os
path = "/etc/example/file"
stat = os.lstat(path)
print(json.dumps({"version": 1, "omacus": "0", "plan": "0", "run": "f" * 32, "mark": "0", "state": "unfinished",
  "entries": [{"kind": "file", "name": path, "temporary": path + ".none", "inode": stat.st_ino, "type": "regular",
    "uid": 0, "gid": 0, "mode": stat.st_mode & 0o7777, "sha256": hashlib.sha256(open(path, "rb").read()).hexdigest()}]}))
PY
  for case in "before $record" "made $record" "before $record.new"; do
    read -r stage path <<<"$case"
    expect "a foreign record, $case" 15 "$path is from another setup, so it was left and nothing was undone" \
      setup $record "$stage" "cp /tmp/foreign.json $path" -- setup apply $plan
    cmp /tmp/foreign.json "$path" || fail "$path was changed"
    rm "$path"
    same "a foreign record, $case"
  done
  pass "leaves the record of another setup and what it lists"

  # Ended before it could even see that there is a record already.
  expect "an earlier record" 137 "" setup "${paths[4]}" done kill -- setup apply $plan
  earlier=$(state)
  code=0
  "$command" setup apply $plan >/tmp/out 2>&1 &
  until pkill -KILL beam.smp; do :; done
  { wait $! || code=$?; } 2>/dev/null
  [ "$code" = 137 ] && [ "$(state)" = "$earlier" ] || fail "an earlier record: exit $code, $(cat /tmp/out)"
  undo "an earlier record"
  pass "a signal does not undo an earlier setup"

  # The same when the other record appears only after this command has started.
  expect "another record meanwhile" 137 "$record is from another setup, so it was left" answer "yes\n" \
    --first sh -c "cp /tmp/foreign.json $record; pkill -KILL beam.smp" -- "$command" setup apply $plan
  cmp /tmp/foreign.json $record || fail "another record meanwhile: it was changed"
  rm $record
  same "another record meanwhile"
  pass "a signal does not undo another setup that began meanwhile"

  # Ctrl-C and other signals while useradd is at work, which goes on by itself.
  for key in INT HUP TERM; do
    echo 'sleep 1' >/tmp/useradd
    code=0
    if [ $key = INT ]; then action='^C'; else action="$key"; fi
    out=$(answer "apply $id\n" --then "$action" -- "$command" setup apply $plan) || code=$?
    rm /tmp/useradd
    [ "$code" -gt 128 ] && [[ "$out" == *"Interrupted. Undoing what was done."*"$gone"* ]] || fail "$key: exit $code, $out"
    same "$key"
    pass "undoes everything after SIG$key"
  done
  echo "$passed checks passed on $(uname -m), part $PART"
  exit
fi

refused() { # name, exit code, text, command...
  : >/tmp/systemctl.log
  expect "$@"
  same "$1"
  [ ! -s /tmp/systemctl.log ] || fail "$1: used systemctl"
  pass "changes nothing: $1"
}
refused "an ordinary account" 17 "Only root can do this" as 1000 "$command" setup apply $plan
refused "an ordinary account that undoes" 17 "Only root can do this" as 1000 "$command" setup undo
refused "another copy of the program" 17 "installed omacus package" /opt/omacusd/bin/omacus setup apply $plan
refused "another copy that undoes" 17 "installed omacus package" /opt/omacusd/bin/omacus setup undo
refused "a umask that lets others write" 17 "The umask" bash -c "umask 0; /usr/lib/omacus/bin/omacusd eval 'Omacus.CLI.main(System.argv())' setup undo"
refused "without a terminal" 13 "in a terminal" "$command" setup apply $plan
for no in '\n' 'yes\n' "approve $id\n" "apply $id \n" '^D'; do
  refused "answered with $no" 13 "Not approved" answer "$no" -- "$command" setup apply $plan
done
refused "Ctrl-C at the question" 130 "" answer '^C' -- "$command" setup apply $plan
refused "nothing to undo" 0 "nothing to undo" "$command" setup undo

mv /var/lib/pacman/local/omacus-0.1.0_dev-1 /var/lib/pacman
expect "without the package" 12 "package omacus" "$command" setup apply $plan
expect "without the package" 10 "the omacus package is not installed" "$command" setup plan --target exos-example-1 --domain example.internal --owner example
mv /var/lib/pacman/omacus-0.1.0_dev-1 /var/lib/pacman/local
same "without the package"
mkdir /run/systemd/system/omacus.service.d
expect "a stale plan" 12 "no longer holds" "$command" setup apply $plan
rmdir /run/systemd/system/omacus.service.d
same "a stale plan"
expect "a change while the owner reads" 12 "no longer holds" \
  answer "apply $id\n" --first mkdir /etc/omacus -- "$command" setup apply $plan
rmdir /etc/omacus
same "a change while the owner reads"
pass "changes nothing without the package or with a stale plan"

answer "yes\n" --first sh -c "'$command' setup undo >/tmp/second 2>&1; echo \$? >>/tmp/second" -- "$command" setup apply $plan >/dev/null || true
[[ "$(cat /tmp/second)" == *"Another omacus setup is running"*17 ]] || fail "two at once: $(cat /tmp/second)"
same "two at once"
pass "only one setup runs at a time"

# From a directory where somebody has put code of the same name. The plan is there too.
/usr/lib/omacus/bin/omacusd eval 'Code.eval_file("/test/support/stand_ins.exs")' /tmp/planted /usr/lib/omacus/lib/*/ebin
cp $plan "/tmp/planted/my plan.json"
cd /tmp/planted
expect "a setup" 0 "Omacus is set up, and its service runs" answer "apply $id\n" -- "$command" setup apply "./my plan.json"
cd /
[[ "$out$(cat /tmp/service.log)" != *PLANTED* ]] || fail "a setup ran somebody else's code"
for _ in $(seq 100); do [ -e /run/omacus/installation-key.json ] && break; sleep 0.1; done
expect "the key" 0 '"domain":"example.internal"' as 998 "$command" key --json
owner=$(grep '^omacus:' /etc/passwd | cut -d: -f3)
[ "$owner" -gt 0 ] && [ "$owner" -lt 1000 ] || fail "account $owner"
grep -Eqx "omacus:x:$owner:$owner:Omacus setup [0-9a-f]{32}:/:/usr/bin/nologin" /etc/passwd || fail "$(cat /etc/passwd)"
grep -qx "omacus:x:$owner:" /etc/group || fail "$(cat /etc/group)"
[ "$(stat -c '%n %F %a %u:%g' "${paths[@]}" /var/lib/omacus-setup.json /run/omacus)" = "/etc/omacus directory 755 0:0
/etc/omacus/service.json regular file 644 0:0
/var/lib/omacus directory 700 $owner:$owner
/etc/systemd/system/omacus.service regular file 644 0:0
/etc/systemd/system/multi-user.target.wants/omacus.service symbolic link 777 0:0
/var/lib/omacus-setup.json regular file 644 0:0
/run/omacus directory 755 $owner:$owner" ] || fail "$(stat -c '%n %F %a %u:%g' "${paths[@]}")"
[ "$(readlink "${paths[4]}")" = "${paths[3]}" ] || fail "the link"
python3 -I - <<'PY' || fail "not what the plan says"
import json
plan = json.load(open("/tmp/plan.json"))
files = {r["name"]: r["content"] for r in plan["resources"] if r.get("content")}
assert len(files) == 2 and all(open(name).read() == text for name, text in files.items())
record = json.load(open("/var/lib/omacus-setup.json"))
assert record["state"] == "complete" and record["plan"] == plan["id"]
PY
# Apart from what the plan lists, and the key that the service makes, everything is as it was.
after=$(state | grep -v '^/etc/omacus\|/omacus.service \|^/var/lib/omacus\(-setup.json\)\? \|^/var/lib/omacus/installation-key\|^/run/omacus\|^/run/invented-systemd\(.session\)\? \|^omacus:\|^[0-9]')
[ "$after" = "$before" ] || { diff <(echo "$before") <(echo "$after") >&2 || true; fail "a setup changed something else"; }
pass "makes exactly what the plan lists"

expect "the owner" 0 '"target":"exos-example-1"' as 1000 "$command" status --json
expect "another account" 6 "not the owner" as 998 "$command" status
pass "the service answers its owner and nobody else"

before=$(state)
expect "a second setup" 12 "no longer holds" "$command" setup apply $plan
expect "a second plan" 10 "Omacus was set up already" "$command" setup plan --target exos-example-1 --domain example.internal --owner example
expect "undoing a finished setup" 17 "Setup finished" "$command" setup undo
same "a finished setup"
pass "a finished setup is neither repeated nor undone"
systemctl stop omacus.service
echo "$passed checks passed on $(uname -m), part $PART"
