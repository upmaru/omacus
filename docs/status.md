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
| `MIX_ENV=prod mix release`, then `test/compare-clients.sh DESKTOP` | What the command and the desktop app report at the same moments |

The two scripts run in private namespaces. They need `newuidmap` and a range in `/etc/subuid`, no other privileges, and leave the host alone. No check here is evidence for an installed service.

A client that stops reading may still find a few older statuses that Linux had already accepted for it. The service itself keeps only the latest one.

## The command and the desktop

`test/compare-clients.sh` runs the production desktop app in a window of a headless compositor and reads the text it gives to assistive technology. It does not look at the pixels. Each comparison reads the app, runs `omacus status --json` under the same account, and reads the app again.

It needs `sway`, D-Bus, `busctl` and Python with the AT-SPI bindings, and takes about 80 seconds. CI does not run it, because it would have to build the desktop first. Run it when the contract or either client changes. `DESKTOP` is `target/release/opsmaru-desktop` in a checkout of [upmaru/opsmaru-desktop](https://github.com/upmaru/opsmaru-desktop), after:

```sh
cargo build --locked --release -p opsmaru-desktop
```

The last run, on 25 December 2026, found no difference other than the expected ones below in 31 comparisons:

| | |
| --- | --- |
| Omacus | `5f3d7ac2a6934b4700426c67759cd4a8481634723e5c6da6235dadfbc2ad3f30` |
| Desktop | `004b5398325397b3de3a7877b20342dfcf728118`, a local release build, not the candidate that its CI retains |
| Architecture | x86-64. ARM64 did not run |

| Conditions | Produced by |
| --- | --- |
| Not set up, not running, ready, failed, not the owner, unverified, lost, and a restart with the same and another target | The real service, a fixture router and impostors |
| Starting, incompatible and unreadable, and more cases of the others | A script that plays the samples under the service's account. The real service finishes its first check too soon to compare |

The two are meant to differ in three cases. The script checks each one:

- When a service that was verified stops or falls silent, the app keeps the last target and health and marks them as stale. The command has nothing to keep.
- When the service freezes, the command reports `lost` after 10 seconds. The app reports it after 30 seconds without a status, which the script measures.
- When the `omacus` account appears while the app is open, the app says it is not set up until the socket changes. A newly opened app and the command say it is not running.
