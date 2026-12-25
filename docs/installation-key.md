# Installation key

Each installation of Omacus has its own key, so that ExOS can tell its requests from those of other gateways. The service makes the key. Whoever runs ExOS decides whether to trust it. **Omacus does not sign anything with it yet**, and changes nothing in ExOS.

```sh
omacus key
omacus key --json
```

It is an ML-DSA-65 key made with Teals 0.3.0, as the [gateway access document of ExOS](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/gateway-access.md) asks.

## The private part

The service makes the key after setup has finished, usually within seconds. It checks the [record of setup](setup-apply.md#making-the-changes) for that, and believes it only if nobody but root can change it. So an interrupted setup never has a key, and undoing one never deletes one.

| Path | What it is | Owner | Mode |
| --- | --- | --- | --- |
| `/var/lib/omacus/installation-key/` | Both parts, which appear there in one step | omacus | 0700 |
| `private.der` | The private part, not encrypted | omacus | 0600 |
| `public` | The public part, to recognize damage | omacus | 0600 |

- **Only the service's account and root can read it.** Omacus never prints it, logs it or passes it to another program. The commands that root runs do not use it, and the service refuses to handle it as root.
- **It is never replaced.** If a file is missing or was changed, or if others can read it, the service leaves everything as it is.
- **Crashes do not write it to the disk.** Crash dumps of Erlang are off, and the unit allows no core dumps.

Both parts are on the disk before the directory gets its name. So after a kill or a power loss there is a whole key or none, and anything incomplete there means damage.

If the whole directory is gone, the service makes another key. ExOS does not trust that one, so nothing opens by itself.

## The public part

The service writes it to `/run/omacus/installation-key.json` while it runs. **Every local account can read it there**, and only the service can change it. `omacus key` checks who owns the file and that every field follows the rules of ExOS before it prints anything.

| Field | Value |
| --- | --- |
| `host_id` | The target of this installation |
| `domain` | The routing domain from `--domain` |
| `targets` | Only that target |
| `gateways` | One gateway, `omacus`, with one key |
| `key_id` | `k-` and the start of the public part's SHA-256, so another key always has another ID |

`omacus key` exits with 3, 4, 5 or 8 in the same cases as [`omacus status`](status.md), and with 18 if the service has no key to show.

## Trust in ExOS

Whoever runs ExOS does this. Omacus does not.

1. Get the output of `omacus key` in a way that nobody else can change. A replaced key would give somebody else the trust.
2. Compare `host_id`, `domain` and `targets` with the seed of ExOS. If they differ, this installation was set up for another host.
3. Add the gateway to `gateways` in that seed. **Do not replace the seed with the output of `--json`**, because that ends the trust in every other gateway. If there is an `omacus` gateway already, add the key to its `keys`, since ExOS refuses a seed that has the same gateway twice.
4. Make ExOS load the seed, as its document describes.

To end the trust, remove the key from the seed and load it again.

## Grants

A trusted key alone allows nothing. What this installation may do is set separately in ExOS, with its [execution grants](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/execution-intake.md#host-authorization).

## When there is no key

The rest of the service runs without one. Its log says why, after `There is no installation key to use`:

```sh
sudo journalctl --unit omacus.service
```

| Reason | What to do |
| --- | --- |
| The Teals library is missing or does not load | Install the package again |
| The key is damaged, or others can read it | Restore it from a backup, or end the trust in it in ExOS and then remove the directory |
| The configuration has no routing domain | Setup always sets one, so somebody changed the file. The key is there, but not shown |

The service looks once, so restart it afterwards.

## Tests

| Check | Covers |
| --- | --- |
| `mise run check` | Making and reading the key, every kind of damage, every field of the public part, and that only one module uses Teals |
| `MIX_ENV=prod mix release`, then `test/key.sh` | The release with separate accounts on an invented computer: who can read the key, a kill at every point while it is made, the order in which it reaches the disk, restarts, crashes, a missing library, and a search for the private part everywhere else. It needs a C compiler and what [`test/accounts.sh`](status.md#checks) needs |
| `test/systemd.sh`, only on a disposable CI runner | The key and the limits on dumps with the real unit |

Every key in the tests is made by them and removed after. No ExOS has read the public part yet, and nothing here shows that ExOS refuses a trusted key without a grant.
