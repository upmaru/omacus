# Ends the script that reads this, unless it runs on a hosted CI runner, which is a new
# virtual machine for each job and is deleted afterwards. Read it before anything else.
#
# The two variables can be set anywhere, so the machine itself has to match as well:
# its distribution, which Omacus does not support, its maker and what is installed.
# GitHub's runners are on Azure or AWS, so there are two makers.
disposable() {
  local maker path
  maker=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null) || return 1
  [ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] &&
    grep -qx ID=ubuntu /etc/os-release &&
    { [ "$maker" = "Microsoft Corporation" ] || [ "$maker" = "Amazon EC2" ]; } &&
    [ -d /opt/hostedtoolcache ] && [ "$(id -u runner 2>/dev/null)" = 1001 ] || return 1
  # Whatever this is, somebody uses Omacus, Incus or ExOS on it.
  for path in /usr/lib/omacus /etc/omacus /var/lib/omacus /var/lib/omacus-setup.json \
    /var/lib/omacus-setup.json.new /etc/systemd/system/omacus.service /var/lib/incus \
    /run/exos-router /var/lib/pacman; do
    [ ! -e "$path" ] && [ ! -L "$path" ] || return 1
  done
  ! grep -q ^omacus: /etc/passwd /etc/group
}
if ! disposable; then
  echo "This changes the computer it runs on, so it only runs on a disposable CI runner." >&2
  echo "This one has $(grep -x 'ID=.*' /etc/os-release || echo 'no ID'), is made by" \
    "\"$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)\", and its account runner has the ID" \
    "\"$(id -u runner 2>/dev/null)\"." >&2
  exit 1
fi
