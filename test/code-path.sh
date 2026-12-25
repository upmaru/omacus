#!/usr/bin/env bash
# Runs the release where somebody else has put code: in the current directory, and in
# every place that the environment can name. None of it may run, for the owner, for root
# or for the service. The code is harmless and only says that it ran.
#
#   MIX_ENV=prod mix release && test/code-path.sh
set -euo pipefail

[ "${1:-}" = inside ] || exec "$(dirname "$0")/namespace.sh" "$0"
. /test/support/host.sh

omarchy
incus
router 951
listen 0 /var/lib/incus/unix.socket
mkdir -p /var/lib/incus/storage-pools/example
chmod 660 /var/lib/incus/unix.socket
release=/usr/lib/omacus
command=$release/bin/omacus
cp -r /opt/omacusd $release
mkdir /var/lib/pacman/local/omacus-0.1.0_dev-1

# What somebody could leave in a directory, in one for each kind of module.
planted=/tmp/planted
stand_ins() { $release/bin/omacusd eval 'Code.eval_file("/test/support/stand_ins.exs")' "$planted/$1" "${@:2}"; }
stand_ins omacus $release/lib/omacus-*/ebin
stand_ins elixir $release/lib/{elixir,logger}-*/ebin
stand_ins erlang $release/lib/{kernel,stdlib,crypto,compiler,sasl}-*/ebin
stand_ins library $release/lib/{teals,rustler_precompiled}-*/ebin
for kind in omacus elixir erlang library; do
  [ "$(find $planted/$kind -name '*.beam' | wc -l)" -gt 10 ] || fail "no stand-ins for $kind"
done
"$command" setup plan --target exos-example-1 --domain example.internal --owner example --json >/tmp/plan.json ||
  fail "no plan: $(cat /tmp/plan.json)"
cp /tmp/plan.json $planted/erlang/plan.json
chmod -R a+rX $planted

# In all of these a stand-in would run if Erlang started there. Otherwise the rest shows nothing.
cp -r $release /opt/unsafe
sed -i '/^cd /d' /opt/unsafe/releases/*/env.sh
for kind in omacus elixir erlang; do
  out=$(cd $planted/$kind && /opt/unsafe/bin/omacusd eval 'Omacus.CLI.main(System.argv())' help 2>&1) || true
  [[ "$out" == *PLANTED* ]] || fail "the stand-ins for $kind would not run: $out"
done
for module in Teals.MLDSA65 RustlerPrecompiled; do
  out=$(cd $planted/library && /opt/unsafe/bin/omacusd eval "$module.module_info()" 2>&1) || true
  [[ "$out" == *PLANTED* ]] || fail "the stand-in for $module would not run: $out"
done
pass "stand-ins for modules of Omacus, Elixir and Erlang run where nothing prevents it"

# The same command has to do the same as in a directory without them.
result() { # account, command...
  local code=0
  if [ "$1" = 0 ]; then "${@:2}" 2>&1 || code=$?; else as "$1" "${@:2}" 2>&1 || code=$?; fi
  echo "exit $code"
}
commands=("help" "status" "status --json" "setup check" "setup check --json" "setup review /tmp/plan.json"
  "setup apply /tmp/plan.json" "setup undo" "setup plan --target exos-example-1 --domain example.internal --owner example" key "key --json" "nothing")
for account in 0 1000; do
  for words in "${commands[@]}"; do
    # shellcheck disable=SC2086
    wanted=$(cd / && result $account $command $words)
    for kind in omacus elixir erlang library; do
      # shellcheck disable=SC2086
      out=$(cd $planted/$kind && result $account $command $words)
      [ "$out" = "$wanted" ] || fail "account $account, omacus $words, beside stand-ins for $kind: $out"
    done
  done
  pass "account $account: ${#commands[@]} commands do the same beside each kind of stand-in"
done

# Everything that a caller's environment can name. Without the fix, all but the first do harm.
hostile=/tmp/hostile
mkdir -p $hostile/{bin,home,version,library/evil-1} $hostile/cd/bin
cp -r $planted/omacus $hostile/library/evil-1/ebin
echo "-pa $planted/omacus" >$hostile/vm.args
echo 'erlang:display_string("PLANTED\n"), halt(99).' >$hostile/home/.erlang
echo 'echo PLANTED; exit 99' >$hostile/version/env.sh
for tool in readlink dirname env tr cut cat; do
  printf '#!/bin/sh\necho PLANTED >&2\nexit 99\n' >$hostile/bin/$tool
done
chmod -R a+rX $hostile
chmod a+x $hostile/bin/*
[ "$($release/bin/omacusd eval 'IO.write(System.otp_release())')" = 28 ] || fail "another Erlang: look at its variables"
variables=(ERL_LIBS=$hostile/library HOME=$hostile/home XDG_CONFIG_HOME=$hostile/home PATH="$hostile/bin:$PATH" CDPATH=$hostile/cd
  ERL_{,A,Z}FLAGS="-pa $planted/omacus" ERL_OTP28_FLAGS="-pa $planted/omacus" ELIXIR_ERL_OPTIONS="-pa $planted/omacus"
  ERL_ROOTDIR=$hostile RELEASE_VSN=../../../..$hostile/version RELEASE_NAME=../evil RELEASE_MODE=evil
  RELEASE_VM_ARGS=$hostile/vm.args RELEASE_SYS_CONFIG=$hostile/none RELEASE_BOOT_SCRIPT_CLEAN=../../../../..$hostile/none
  RELEASE_DISTRIBUTION=evil RELEASE_TMP=$hostile RUN_ERL_PIPE=$hostile/pipe ELIXIR_CLI_DRY_RUN=1
  "BASH_FUNC_"{readlink,dirname,cd}"%%=() { echo PLANTED; exit 99; }")
for account in 0 1000; do
  wanted=$(cd / && result $account $command help)
  for variable in "${variables[@]}"; do
    out=$(cd / && result $account env "$variable" $command help)
    [ "$out" = "$wanted" ] || fail "account $account, $variable: $out"
  done
done
[ ! -e $hostile/pipe ] || fail "a variable chose where to write"
pass "${#variables[@]} variables of the caller change nothing, for root and the owner"

# omacusd itself is Mix's script, which reads three of these before env.sh can clear them.
# systemd starts it for the service, without any of them.
wanted=$($release/bin/omacusd eval 'IO.puts(:hello)')
for variable in "${variables[@]}"; do
  case "$variable" in PATH=* | CDPATH=* | RELEASE_VSN=* | BASH_FUNC_*) continue ;; esac
  out=$(result 0 env "$variable" $release/bin/omacusd eval 'IO.puts(:hello)')
  [ "$out" = "$wanted"$'\nexit 0' ] || fail "omacusd, $variable: $out"
done
pass "omacusd starts nothing else either"

# A file is still found from the caller's directory. Without a terminal, 13 means that the
# plan was read and holds, and 14 that it is none.
line=$'/tmp/a line\n'
mkdir -p "$line" "/tmp/two  spaces/below" /tmp/closed /tmp/gone
for name in plan.json "my  plan.json" -plan.json '$(id).json' '*'; do cp /tmp/plan.json "/tmp/two  spaces/$name"; done
cp /tmp/plan.json "$line/plan.json"
file() { # exit code, directory, file
  for word in review apply; do
    out=$(cd "$2" && result 0 $command setup $word "$3")
    [[ "$out" == *"exit $1" ]] || fail "setup $word $3 in $2: $out"
  done
}
for name in plan.json ./plan.json "my  plan.json" "./my  plan.json" ./-plan.json '$(id).json' '*' below/../plan.json \
  "/tmp/two  spaces/plan.json" "../two  spaces/plan.json"; do
  file 13 "/tmp/two  spaces" "$name"
done
file 13 "$line" plan.json
file 13 / tmp/plan.json
file 14 "/tmp/two  spaces" other.json
file 14 /tmp/closed plan.json
for wrong in "" -plan.json; do file 2 "/tmp/two  spaces" "$wrong"; done
pass "a plan is found from the caller's directory, whatever its name"

chmod 700 /tmp/closed
wanted=$(cd / && result 1000 $command status)
for directory in /tmp/closed /tmp/gone; do
  out=$(cd $directory && { [ $directory != /tmp/gone ] || rmdir /tmp/gone; } && result 1000 $command status)
  # The shell itself may complain about the directory before the command can leave it.
  [ "$(grep -Ev 'getcwd: cannot access parent directories|: getcwd\(\) failed: ' <<<"$out")" = "$wanted" ] || fail "in $directory: $out"
done
mkdir /tmp/gone
# A file of that name in / must not be taken instead.
cp /tmp/plan.json /plan.json
out=$(cd /tmp/gone && rmdir /tmp/gone && result 0 $command setup review plan.json)
[ "$(grep -Ev 'getcwd: cannot access parent directories|: getcwd\(\) failed: ' <<<"$out")" = $'The current directory cannot be read. Name the plan with its whole path.\nexit 2' ] || fail "a directory that is gone: $out"
pass "a directory that is closed or gone does not matter to the other commands"

# The service, started by hand from the worst directory. The unit names its own. It loads
# the library for the key only when it makes or reads one, so setup has finished here.
service=102
echo "omacus:x:$service:$service::/:/usr/bin/nologin" >>/etc/passwd
mkdir -p /etc/omacus
echo '{"version":1,"owner_uid":1000,"target":"exos-example-1","domain":"example.internal","router":{"socket":"/run/exos-router/router.sock","uid":951}}' \
  >/etc/omacus/service.json
echo "{\"version\":1,\"run\":\"$(printf '0%.0s' {1..32})\",\"mark\":\"\",\"state\":\"complete\",\"entries\":[]}" \
  >/var/lib/omacus-setup.json
start() { # directory, release
  rm -rf /run/omacus /var/lib/omacus
  install -d -o $service -g $service -m 755 /run/omacus
  install -d -o $service -g $service -m 700 /var/lib/omacus
  (cd "$1" && as $service "$2/bin/omacusd" start >/tmp/log 2>&1) &
}
start $planted/library /opt/unsafe
wait $! || true
grep -q PLANTED /tmp/log || fail "the service would not load the library from its directory: $(cat /tmp/log)"
for kind in omacus elixir erlang library; do
  start $planted/$kind $release
  for _ in $(seq 100); do [ -e /run/omacus/installation-key.json ] && break; sleep 0.1; done
  for words in "status --json" "key --json"; do
    # shellcheck disable=SC2086
    out=$(as 1000 $command $words 2>&1) || fail "omacus $words, service beside stand-ins for $kind: $out, $(cat /tmp/log)"
  done
  pid=$(pgrep -u $service beam.smp)
  [ "$(readlink "/proc/$pid/cwd")" = / ] || fail "the service runs in $(readlink "/proc/$pid/cwd")"
  ! grep -q PLANTED /tmp/log || fail "$(cat /tmp/log)"
  kill "$pid"
  while pgrep -u $service beam.smp >/dev/null; do sleep 0.1; done
done
pass "the service loads nothing from the directory it is started from, not even the library for the key"

echo "$passed checks passed on $(uname -m)"
