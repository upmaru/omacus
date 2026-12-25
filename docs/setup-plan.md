# Setup plan

`omacus setup plan` shows the exact changes setup would make to this computer, for the owner to review. `omacus setup review` checks a saved plan again and asks for approval. **Neither changes anything.** [`omacus setup apply`](setup-apply.md) does, after asking again. It needs the omacus package, which does not exist yet.

```sh
omacus setup plan --target exos-example-1 --domain example.internal
omacus setup plan --target exos-example-1 --domain example.internal --owner example --json > plan.json
omacus setup review plan.json
```

| Option | Meaning |
| --- | --- |
| `--target` | The ExOS host ID. Whoever runs ExOS knows it |
| `--domain` | The routing domain in the seed of ExOS, in lower case. Whoever runs ExOS knows it too |
| `--owner` | The account that will own the installation. The default is the account that runs the command. Root must name one |
| `--router` | The router socket, if it is not at `/run/exos-router/router.sock` |

Omacus never writes the plan to a file. The owner saves it if they want to approve it.

## When there is a plan

There is none if the [setup check](setup-check.md) finds something that blocks setup, or if anything of Omacus exists already without its package. Omacus cannot tell who made it, so it will not use it or claim it.

If something is `unknown`, there is a plan, but it says so at the top and **cannot be approved**. An ordinary account always gets this, because only root can list the Incus storage pools and projects. To approve, make and review the plan as root. Both only read.

## What it lists

Every resource has one of four actions:

| `action` | Meaning |
| --- | --- |
| `create` | Not there now. Omacus would make it and own it, so undoing setup may remove it |
| `keep` | There already. Omacus relies on it, but does not change, own or remove it |
| `absent` | Must not appear, because systemd would use it to change the unit |
| `watch` | May exist, and Omacus leaves it alone. The plan depends on its state |

| Omacus would create | Owner | Mode |
| --- | --- | --- |
| Package `omacus` in `/usr/lib/omacus` | The package manager | |
| System group and account `omacus`, without a login | | |
| `/var/lib/omacus-setup.json`, the record of what setup created | root | 0644 |
| `/etc/omacus` | root | 0755 |
| `/etc/omacus/service.json`, with the owner, target, domain and router | root | 0644 |
| `/var/lib/omacus` | omacus | 0700 |
| `/etc/systemd/system/omacus.service`, and the link that starts it with the computer | root | 0644 |
| `/run/omacus`, while the service runs | omacus | 0755 |

The plan has the full text of both files. It uses the same names as the service, and the service's own rules check the configuration.

The service itself makes the [installation key](installation-key.md) in `/var/lib/omacus` after setup has finished, and shows its public part in `/run/omacus`.

`absent` covers every directory in the system search path of `systemd.unit(5)`, including those for transient, attached and generated units. In each one it lists:

- `omacus.service`, which could replace the unit
- `omacus.service.d`, whose settings count from any directory
- `omacus.service.wants`, `.requires` and `.upholds`, since every unit linked there starts with this one, without a change to its file

`watch` covers two things:

- **`service.d` in each of those directories.** Its settings apply to every service, so also to this one. A distribution may ship one, so it does not prevent a plan. The owner should look at what is in it, because the plan records only that it exists.
- **The two Incus sockets**, `/var/lib/incus/unix.socket` and `unix.socket.user`. The service must not reach them.

`trust` says who gets which rights. If the router socket is closed to other accounts, the unit adds the socket's group to the service, and the group itself stays unchanged. There is no plan if that group, or every account, can connect to an Incus socket, or if the group is known to give power over the computer, such as `wheel` or `docker`. If who can connect to Incus is not known, there is no plan either. What else the group can open is not checked, and `limits` says so. ExOS is not changed: trust in the installation key and grants are separate steps there.

`limits` says what the plan cannot tell. One of them is Incus projects without instances. Finding them means asking Incus, which can start it, so only `apply` does that, [after asking you](setup-apply.md#asking-incus).

## When it no longer holds

For each resource, `now` records what is there: nothing, or its type, account, group and mode, or the ID of an account or group. `review` looks again, before it asks and once more after the answer. It refuses the plan and names the reason if:

- a resource appeared or vanished, changed its type, account, group or mode, or became a link
- the owner, the router's account or the installed version changed
- a finding of the setup check has another result
- the plan was edited, or made by another version of Omacus

Other changes do not matter, such as a new network bridge or a newer kernel.

## Approval

`review` shows the whole plan and asks for `approve` and the first 16 characters of the plan's ID. The ID is the SHA-256 of what the plan binds. Any other answer is a no, and so are Ctrl-C, the end of input, and a command without a terminal for both input and output.

The approval is not kept, and `omacus setup apply` asks for its own. It shows what the owner agreed to, not who typed it: a program under the same account can open a terminal too.

| Exit code | Meaning |
| --- | --- |
| 0 | `plan`: a plan without anything unknown. `review`: approved, and the plan still holds |
| 2 | Wrong arguments |
| 10 | No plan, because something blocks setup |
| 11 | Something is unknown. There may be a plan, but it cannot be approved |
| 12 | The plan no longer holds |
| 13 | Not approved |
| 14 | The file is not a plan |
| 130 | Ended with Ctrl-C |

## Tests

| Check | Covers |
| --- | --- |
| `mise run check` | The contents, every reason for not making a plan, every kind of change and every kind of answer, on invented hosts |
| `MIX_ENV=prod mix release`, then `test/code-path.sh` | Every command, as the owner and as root, and the service, in a directory with stand-ins for modules of Omacus, Elixir, Erlang and the library for the installation key, and with each variable that could add code. |
| `MIX_ENV=prod mix release`, then `test/plan.sh` | The release in a real terminal on an invented host. Compares every file, process and Unix socket before and after approval, each way to cancel and each stale plan |

The unit itself is covered by the [tests of setup](setup-apply.md#tests).
