# Local status

The service publishes the selected target and its health on `/run/omacus/owner.sock`. The `omacus status` command and the desktop read it. The [owner contract](../openspec/changes/publish-owner-contract/specs/owner-contract/spec.md) has the rules, and [contracts/owner/v1](../contracts/owner/v1/README.md) the sample messages.

**This cannot be installed yet.** Setup, the systemd unit and the packages are separate tasks in the [gateway plan](../openspec/changes/add-native-linux-gateway/tasks.md).

## The command

```sh
omacus status
omacus status --json
```

A status that was read exits with 0, also when the health is `failed`. With `--json`, a failure prints `{"error":"..."}`.

| Exit code | `error` | Meaning |
| --- | --- | --- |
| 2 | | Wrong arguments |
| 3 | `not_set_up` | There is no `omacus` account |
| 4 | `not_running` | The account exists, but nothing listens |
| 5 | `unverified` | The path is unsafe or another account answers |
| 6 | `refused` | This account is not the owner |
| 7 | `unsupported` | The service uses another protocol version |
| 8 | `unreadable` | The reply does not follow the contract |
| 9 | `lost` | The connection closed, or no status came within 10 seconds |

## What the service needs

The service runs as `omacus` and reads `/etc/omacus/service.json` when it starts. Setup will write this file. It must belong to root and only root may be able to change or replace it, because it says who the owner is. Otherwise the service does not start.

```json
{
  "version": 1,
  "owner_uid": 1000,
  "target": "exos-example-1",
  "router": {"socket": "/run/example/router.sock", "uid": 950}
}
```

Without a `target` the service starts but publishes no socket. A changed file takes effect after a restart. `/run/omacus` must already exist, belong to `omacus` and be closed to other accounts, which `RuntimeDirectory=omacus` provides.

Every 10 seconds the service checks the path to the router socket, connects, checks who listens there and disconnects. It sends no request. The log says why a check fails.

## Checks

| Check | Covers |
| --- | --- |
| `mise run check` | Formatting, warnings, the samples, and the service and command over real sockets under one account |
| `MIX_ENV=prod mix release`, then `test/accounts.sh` | The release with separate accounts for the service, owner, router and others, including root and impostors |

`test/accounts.sh` runs in a private namespace. It needs `newuidmap` and a range in `/etc/subuid`, no other privileges, and leaves the host alone. Neither check is evidence for an installed service.

A client that stops reading may still find a few older statuses that Linux had already accepted for it. The service itself keeps only the latest one.
