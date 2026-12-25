#!/usr/bin/env bash
# Runs `omacus setup plan` and `omacus setup review` from the release on an
# invented computer. Every run must leave it exactly as it was, whether the plan
# is approved, cancelled or stale. It is not evidence for a real host.
#
#   MIX_ENV=prod mix release && test/plan.sh
set -euo pipefail
[ "${1:-}" = inside ] || exec "$(dirname "$0")/namespace.sh" "$0"
. /test/support/host.sh

command=/opt/omacusd/bin/omacus
wants=/etc/systemd/system/multi-user.target.wants
make=("$command" setup plan --target exos-example-1 --domain example.internal --owner example)
review=("$command" setup review /tmp/plan.json)

has() { [[ "$out" == *"$2"* ]] || fail "$1: no \"$2\" in $out"; }

omarchy
unchanged "a computer that is not ready" 10 "${make[@]}" --json
has "a computer that is not ready" '"unsuitable"'
[[ "$out" != *'"resources"'* ]] || fail "a plan in spite of a finding that blocks"
pass "a computer that is not ready gets no plan"

incus
mkdir /var/lib/incus/storage-pools/example
listen 0 /var/lib/incus/unix.socket
chmod 660 /var/lib/incus/unix.socket
router 103

unchanged "as the owner" 11 as 1000 "$command" setup plan --target exos-example-1 --domain example.internal
has "as the owner" "NOT KNOWN, so this plan cannot be approved"
unchanged "as the owner" 11 as 1000 "$command" setup plan --target exos-example-1 --domain example.internal --json
echo "$out" >/tmp/plan.json
unchanged "as the owner" 11 as 1000 "${review[@]}"
pass "an ordinary account sees what is unknown and cannot approve"

unchanged "a plan" 0 "${make[@]}" --json
echo "$out" >/tmp/plan.json
id=$(python3 -Ic 'import json; print(json.load(open("/tmp/plan.json"))["id"][:16])')
unchanged "a plan to read" 0 "${make[@]}"
has "a plan to read" "Setup plan $id. Nothing has been changed."
pass "root gets the same plan as text and as JSON"

answer() { # name, expected exit code, answer, [--first command...]
  unchanged "$1" "$2" python3 -I /test/support/answer.py "${@:3}" -- "${review[@]}"
}
answer "approved" 0 "approve $id\n"
has "approved" "You approved plan $id, and it still holds."
has "approved" "Nothing was changed, and your approval is not kept."
pass "approved with the exact words, and still nothing changes"

for no in '\n' 'y\n' 'yes\n' 'approve\n' "approve $id \n" 'approve 0000000000000000\n' '^D' "approve $id^D^D"; do
  answer "answered with $no" 13 "$no"
  has "answered with $no" "Not approved. Nothing was changed."
done
pass "any other answer and the end of input are a no"
answer "Ctrl-C" 130 '^C'
pass "Ctrl-C is a no"

no_input() { "${review[@]}" </dev/null; }
piped_answer() { echo "approve $id" | "${review[@]}"; }
hidden_question() {
  python3 -I /test/support/answer.py "approve $id\n" -- bash -c "${review[*]} | cat; exit \${PIPESTATUS[0]}"
}
for way in no_input piped_answer hidden_question; do
  unchanged "$way" 13 "$way"
  has "$way" "A plan can only be approved in a terminal."
done
pass "without a terminal at both ends it is a no"

# Change something, see that the plan no longer holds and why, and put it back.
stale() { # what changed, expected text, change, undo
  bash -ec "$3"
  answer "$1" 12 "approve $id\n"
  has "$1" "$2"
  has "$1" "Make a new plan."
  bash -ec "$4"
  pass "stale: $1"
}
stale "a directory appeared" 'directory /etc/omacus was "absent"' "mkdir /etc/omacus" "rmdir /etc/omacus"
stale "a unit that replaces this one" "path /run/systemd/transient/omacus.service was" \
  "mkdir /run/systemd/transient; touch /run/systemd/transient/omacus.service" "rm -r /run/systemd/transient"
stale "a setting added to the unit" "path /etc/systemd/system.attached/omacus.service.d was" \
  "mkdir -p /etc/systemd/system.attached/omacus.service.d" "rm -r /etc/systemd/system.attached"
stale "a unit added to its start" "path /run/systemd/generator/omacus.service.wants was" \
  "mkdir -p /run/systemd/generator/omacus.service.wants" "rm -r /run/systemd/generator"
stale "settings for every service" "directory /run/systemd/system/service.d was" \
  "mkdir /run/systemd/system/service.d" "rmdir /run/systemd/system/service.d"
stale "an account appeared" 'account omacus was "absent"' \
  "cp /etc/passwd /tmp/passwd; echo 'omacus:x:960:960::/:/bin/sh' >>/etc/passwd" "cp /tmp/passwd /etc/passwd"
stale "a group appeared" 'group omacus was "absent"' \
  "cp /etc/group /tmp/group; echo 'omacus:x:960:' >>/etc/group" "cp /tmp/group /etc/group"
stale "a directory vanished" 'is now "absent"' "rmdir $wants" "mkdir $wants"
stale "another type" 'is now "file' "rmdir $wants; touch $wants" "rm $wants; mkdir $wants"
stale "a link in its place" 'is now "link' "mv $wants /tmp/wants; ln -s /tmp/wants $wants" "rm $wants; mv /tmp/wants $wants"
stale "another owner" "account 5" "chown 5 $wants" "chown 0 $wants"
stale "another group" "group 5" "chgrp 5 $wants" "chgrp 0 $wants"
stale "another mode" "mode 0775" "chmod 775 $wants" "chmod 755 $wants"
stale "the router vanished" "socket /run/exos-router/router.sock" \
  "mv /run/exos-router/router.sock /tmp/router.sock" "mv /tmp/router.sock /run/exos-router/router.sock"
stale "the router has another account" "account 104" \
  "chown 104 /run/exos-router/router.sock" "chown 103 /run/exos-router/router.sock"
stale "the owner has another ID" "ID 1001" \
  "cp /etc/passwd /tmp/passwd; sed -i s/1000:1000/1001:1001/ /etc/passwd" "cp /tmp/passwd /etc/passwd"
stale "the storage pool is gone" "the check of incus_storage" \
  "rmdir /var/lib/incus/storage-pools/example" "mkdir /var/lib/incus/storage-pools/example"
stale "another target in the file" "the plan was edited" \
  "cp /tmp/plan.json /tmp/kept.json; sed -i s/exos-example-1/exos-example-2/g /tmp/plan.json" "cp /tmp/kept.json /tmp/plan.json"

mkdir /run/systemd/system/service.d
unchanged "with settings for every service" 0 "${make[@]}"
has "with settings for every service" "directory /run/systemd/system/service.d (directory, account 0"
rmdir /run/systemd/system/service.d
mkdir -p /run/systemd/transient
touch /run/systemd/transient/omacus.service
unchanged "with another unit" 10 "${make[@]}"
has "with another unit" "/run/systemd/transient/omacus.service exists already"
rm -r /run/systemd/transient
pass "settings for every service show in a plan, and another unit prevents one"

# The router's group has a harmless name, but may open Incus as well.
socket=/run/exos-router/router.sock
cp /etc/group /tmp/group
echo 'exos-router-clients:x:951:' >>/etc/group
chgrp 951 $socket && chmod 660 $socket
unchanged "with a group for the router" 0 "${make[@]}"
has "with a group for the router" "SupplementaryGroups=exos-router-clients"
chgrp 951 /var/lib/incus/unix.socket
unchanged "with a group that opens Incus" 10 "${make[@]}"
has "with a group that opens Incus" "needs group 951, which can connect to Incus"
chgrp 0 /var/lib/incus/unix.socket
chgrp 103 $socket && chmod 666 $socket
cp /tmp/group /etc/group
pass "a group that also opens Incus prevents a plan"
stale "Incus open to every account" "socket /var/lib/incus/unix.socket was" \
  "chmod 666 /var/lib/incus/unix.socket" "chmod 660 /var/lib/incus/unix.socket"

answer "everything put back" 0 "approve $id\n"
pass "holds again once everything is put back"

# `unchanged` cannot be used here, since this makes a change in between.
code=0
out=$(python3 -I /test/support/answer.py "approve $id\n" --first mkdir /etc/omacus -- "${review[@]}") || code=$?
[ "$code" = 12 ] || fail "a change while the owner reads: exit $code, $out"
has "a change while the owner reads" "directory /etc/omacus"
pass "stale: a change while the owner reads"

echo "$passed checks passed on $(uname -m)"
