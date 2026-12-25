# Setup check

`omacus setup check` says whether Omacus can be set up on this computer. It changes nothing and asks for nothing. It covers the inspection in [design decision 1](../openspec/changes/add-native-linux-gateway/design.md#1-start-with-a-reviewed-local-installation). If nothing blocks setup, [`omacus setup plan`](setup-plan.md) shows what it would change. [`omacus setup apply`](setup-apply.md) makes those changes.

```sh
omacus setup check
omacus setup check --json
omacus setup check --router /run/example/router.sock
```

Each finding says what was found, whether it blocks setup, and why.

| Finding | Meaning |
| --- | --- |
| `ok` | Does not block setup |
| `blocks` | Setup cannot work until this is resolved |
| `unknown` | Could not tell, for example because only root may look. Never counts as a pass |

| Exit code | `result` | Meaning |
| --- | --- | --- |
| 0 | `suitable` | Every finding is `ok` |
| 2 | | Wrong arguments |
| 10 | `unsuitable` | At least one finding blocks setup. For a build for another architecture there is only a message, also with `--json` |
| 11 | `unknown` | Nothing is known to block setup, but something could not be told |

**An ordinary account gets `unknown` at best.** Incus lets only root list its storage pools and projects. Root gets a full answer from the same command.

## What it checks

| Check | Blocks setup when |
| --- | --- |
| `architecture` | The computer is neither x86-64 nor ARM64, or this build is for the other one |
| `distribution` | The `ID` in `/etc/os-release` is not `omarchy` |
| `service_manager` | systemd is not running |
| `kernel` | Linux is older than 6.12 |
| `confinement` | cgroup v2 with `cpuset`, `io`, `memory` and `pids`, a namespace type, or seccomp is missing, or user namespaces are turned off |
| `storage` | `/var/lib` is in memory or read-only. It is `unknown` if `/var` or `/var/lib` is a link |
| `networking` | Never. It lists the bridges that setup must leave alone |
| `incus` | No Incus package is installed, or neither Incus nor its systemd socket is listening |
| `incus_storage` | Incus has no storage pool |
| `incus_projects` | Never. It lists projects that have instances. Others do not show without [asking Incus](setup-apply.md#asking-incus) |
| `router` | The socket or a directory above it is missing or unsafe |

The kernel and confinement limits are the [requirements of Incus 7.7](https://github.com/lxc/incus/blob/v7.7.0/doc/requirements.md). AppArmor is optional there, so its absence is shown but does not block setup.

The router is expected at `/run/exos-router/router.sock`, the path in the [ExOS router design](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/openspec/changes/add-routed-workload-providers/specs/workload-router/spec.md). The path is unsafe if:

- a directory on it is a link, or belongs to an account other than root and the router's own
- other accounts can change a directory on it
- the socket belongs to a person's account, because an agent runs under one

`ok` for the router does not say who answers there. The service checks that each time, and whether its account will be let in can only be checked once the account exists.

## The wrong build

A build contains its own Erlang, which does not start on another architecture. So `omacus` compares the two before it starts Erlang. **Every command and the service then stop with exit code 10**, name both architectures and change nothing.

## Why it changes nothing

The check reads files, directory listings and file details below `/etc`, `/proc`, `/run`, `/sys` and `/var/lib`. It runs no other program and opens no socket. A connection to the Incus socket can start its daemon, and the same may be true of a router socket.

## Tests

| Check | Covers |
| --- | --- |
| `mise run check` | Every finding on invented x86-64 and ARM64 hosts, and on invented hosts as files |
| `MIX_ENV=prod mix release`, then `test/setup.sh` | The release on invented hosts, as root and as an ordinary account, compared before and after: a supported one, and ones without Incus, with Incus stopped, and without a storage pool or a safe router path |
| `MIX_ENV=prod mix release`, then `test/architecture.sh` | That everything in the release is for the architecture it names, and that every command and the service refuse another one and change nothing |

`test/setup.sh` compares every file's details, every process and every Unix socket. A stand-in for Incus leaves a mark when anything connects to it. The time a file was last read is left out, because Linux may update it on any read. The script needs what [`test/accounts.sh`](status.md#checks) needs.

## Host baselines

Acceptance needs an isolated Omarchy computer of each architecture with nothing on it that matters, an existing Incus with a storage pool, and a separately provisioned ExOS router. **Neither has been tested yet.**

| | x86-64 | ARM64 |
| --- | --- | --- |
| Omarchy | `ID=omarchy` seen in its 4.6 package | Omarchy has [package lists for ARM64](https://github.com/omacom/omarchy/tree/237a63e28ade66c18bbd4c624eb3b7a1d72c27fb/install). Its `ID` is not confirmed |
| Kernel | 6.12 or later. The kernel of a fresh installation is to be recorded | The same |
| Incus | The Arch package layout of 7.7, seen in the package and the [Incus source](https://github.com/lxc/incus/tree/v7.7.0) | Expected to be the same, not confirmed |
| ExOS router | Path from its design. No router has been checked | The same |
| The check itself | Passes on invented hosts in [CI](https://github.com/upmaru/omacus/actions/runs/51750028267) | The same |

On each isolated host, record:

1. The versions of Omarchy, Linux, systemd and Incus, and the Omacus revision.
2. The result as the owner and as root, before and after Incus and the router are provisioned.
3. That Incus, its projects, bridges and units are the same before and after a run.

Remove host names, account names and addresses from the record. Results for one architecture do not count for the other.
