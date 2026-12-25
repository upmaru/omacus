# Owner contract samples, version 1

These samples show every message in [protocol version 1](../../../openspec/changes/publish-owner-contract/specs/owner-contract/spec.md). All names and versions are invented.

Clients outside this repository pin a commit and test against these files. Omacus checks them on every change with [samples_test.exs](../../../test/omacus/samples_test.exs). An added sample must follow the rules above. Changing an existing one needs a new protocol version.

## The messages

The service sends the first message. Its `type` and `protocol` fields stay the same in every version, as does the `refused` error below.

```json
{"type":"hello","protocol":1,"service_version":"0.1.0","capabilities":["status"]}
```

The client asks for status. This is the only request in version 1.

```json
{"type":"watch"}
```

The service sends the current status, then another after each change and at least every 10 seconds.

```json
{"type":"status","target":"exos-example-1","health":"ready"}
```

Before it closes a connection it will not serve, the service sends an error. The code is `refused` or `bad_request`.

```json
{"type":"error","code":"refused"}
```

## Conversations

Each file is one connection. Each line is one step. `from` and `message` are something one side sends. `wait_seconds` is time passing. `closes` names the side that closes the connection. `client` is what the client reports from then on.

| File | Shows |
| --- | --- |
| [status.jsonl](status.jsonl) | Starting, ready, a repeated status, then a lost and recovered router |
| [target-changed.jsonl](target-changed.jsonl) | The service moves to another target. The client clears the old one, closes, and shows the new one only after a new connection |
| [silent.jsonl](silent.jsonl) | The service freezes with its socket open |
| [refused.jsonl](refused.jsonl) | An account that is not the owner |
| [unsupported.jsonl](unsupported.jsonl) | A service with a newer protocol, whose greeting has none of the other version 1 fields |
| [bad-request.jsonl](bad-request.jsonl) | A request that version 1 does not have |

## Single lines

[accepted.jsonl](accepted.jsonl) and [rejected.jsonl](rejected.jsonl) test how a client reads one line. `line` is the exact text without its line feed, `expects` is the message the client is waiting for, and `why` explains the case. A line over 4,096 bytes must be rejected too. Tests should generate that one.
