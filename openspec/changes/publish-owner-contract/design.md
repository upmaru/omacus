## Context

The [gateway plan](../add-native-linux-gateway/design.md) gives the desktop and CLI an owner socket, separate from agent MCP and from the private ExOS router. The [desktop adapter](https://github.com/upmaru/opsmaru-desktop/blob/a949e3b0104f9d542acb75f1db75cbfc5da586fe/crates/omacus/src/lib.rs) verifies the peer, then the protocol version, then reads one status after another. This contract supplies those three things in that order.

## Goals / Non-Goals

Define enough for two separate programs to agree on the selected target and its health, and to fail clearly when they cannot. Leave out every operation that changes something, the reason behind a failed health check, and anything about clients, receipts or projects.

## Trust boundaries

| Party | Trusted for | Checked by |
| --- | --- | --- |
| Service, running as `omacus` | Target and health | The client, from the user ID Linux reports for the listener |
| Owner's account | Reading status | The service, from the user ID Linux reports for the client |
| Other local accounts | Nothing | Refused before they learn the version or target |
| Root | Can replace either side | Outside this contract |

**A coding agent usually runs under the owner's account.** Linux cannot tell it apart from the owner's desktop, so it can read this status too. That is acceptable for a host name and a health value. It would not be for pairing or approvals. Any operation that changes something needs its own proposal that says how the service tells the owner from an agent.

## Decisions

### 1. One fixed socket, opened by the service

The service listens on `/run/omacus/owner.sock`. systemd creates `/run/omacus` through `RuntimeDirectory=`, owned by `omacus` with mode 0755, and removes it when the service stops. There is no setting or environment variable for another path, so nothing can point the desktop at a different service.

The service must call `listen()` itself. Linux tells a client who called `listen()`, not who accepted the connection. With systemd socket activation that would be root, and the client could not recognize the service.

To publish the socket, the service binds `owner.sock.new`, sets its mode, starts listening and renames it to `owner.sock`. A client watching the directory therefore never finds a socket that is not ready. The service publishes only after it has loaded a selected target.

### 2. Both sides check the user ID

The client looks up the local `omacus` account and compares its user ID with `SO_PEERCRED` before reading anything. It refuses root and its own user ID even if the account lookup returns one of them.

The service compares `SO_PEERCRED` of each connection with the owner's user ID recorded at setup. Anyone else, including root, gets `refused` and is disconnected.

| Way to limit access | Result |
| --- | --- |
| **Socket mode 0666 and the user ID check** | **Recommended.** Works as soon as setup finishes. The client gets a clear refusal. Other accounts can connect, but only to be refused. |
| Add an owner group and use mode 0660 | Linux stops other accounts earlier, but the owner has to log out and back in after setup. The user ID check would still be needed to name one owner. |
| Send a token | Adds a secret to store and rotate. Every program under the owner's account could read it anyway. |

The path checks, a real directory and socket owned by `omacus` that others cannot replace, find a broken installation early. The user ID check is what proves the identity.

### 3. JSON lines, with the service speaking first

```mermaid
sequenceDiagram
    participant C as Desktop or CLI
    participant S as Omacus service
    C->>S: connect
    Note over C,S: Each side checks the other's user ID
    S->>C: hello, protocol 1
    C->>S: watch
    S->>C: status
    S->>C: status on every change, and every 10 s
```

Each message is one JSON object on one line, at most 4,096 bytes. A person can read it with standard tools, and every likely client language can parse it. HTTP would add routes, headers and a streaming format for a single request.

The service speaks exactly one protocol version and names it in `hello`. The client either supports it or closes without asking for status. The client does not negotiate, because the package manager updates both sides together.

- New fields and new capabilities may be added to version 1. Clients ignore the ones they do not know.
- A new capability may bring its own request. Its messages go only to a client that sends that request.
- Anything else, such as a new health value, needs a new version.
- The line format, the `type` and `protocol` fields of `hello`, and the `refused` error stay the same in every version. An old client can always tell that a newer service is incompatible.

### 4. Health describes the route to ExOS

| `health` | Meaning |
| --- | --- |
| `starting` | The service runs, but its first check has not finished. |
| `ready` | The pinned router socket passed its path and identity checks and accepted a connection within the last 30 seconds. |
| `failed` | The service runs but cannot serve requests, for example because the router is missing or another program answers in its place. |

`ready` does not claim that a client is paired, that a grant exists or that a signed read would succeed. There is no `stopped` value, since a stopped service has no socket. The service log explains a failure. A reason field can be added later without a new version.

`target` is the ExOS [host ID](https://github.com/upmaru/exos/blob/98af380c9c180f3727e36b2c96bd18914c0dd5c6/docs/gateway-access.md) chosen at setup, in the format ExOS already enforces: 1 to 128 letters, digits, dots, underscores, colons and hyphens.

### 5. Silence means the service is gone

The service repeats the current status every 10 seconds. A client that hears nothing for 30 seconds closes the connection and marks what it shows as stale. This catches a frozen process that still holds its socket. The client itself stays silent after `watch`, so the service only gives up on it when a message cannot be delivered for 30 seconds. Repeating the status avoids a separate heartbeat message.

A client also watches `/run` and `/run/omacus`, so it reconnects as soon as the socket appears or is replaced.

### 6. What a client reports

| Condition | Report | Try again |
| --- | --- | --- |
| No `omacus` account | Omacus is not set up | When the socket appears |
| Account exists, but no socket or nothing listening | The service is not running | After 1 second, doubling up to 30, or when the socket changes |
| Unsafe path, or wrong user ID | Another program may be answering in place of the service | When the socket changes |
| `refused` | This account is not the owner | When the socket changes |
| Unsupported protocol | Update Omacus | When the socket changes |
| Unreadable message | The reply does not follow the contract | When the socket changes |
| Connection closed, or 30 seconds of silence | Connection lost, with the last status marked stale | After 1 second, doubling up to 30 |
| Another target | Nothing about either target until a new connection passes every check | After 1 second |

A changed target closes the connection so that a client never shows a target it has not verified from the start. The desktop adapter already works this way, and has the other states too. The desktop currently shows every missing socket as **Setup required**. Checking for the account lets it tell a stopped service from a missing installation. If removal leaves the account behind, a client reports that the service is not running.

## Risks / Trade-offs

- **Other accounts can open connections.** The service refuses them at once, so they hold no resources. It also limits accepted connections to 16.
- **Programs under the owner's account can read the host ID and health.** Accepted for status, and the reason version 1 has no other operation.
- **One owner per installation.** A second administrator needs a later change.
- **Erlang has no named option for `SO_PEERCRED`.** On Linux with OTP 28, `socket:getopt_native/3` returned the right user ID for a local connection. The implementation needs its own test on x86-64 and ARM64.

## Migration Plan

Nothing is installed yet, so there is nothing to migrate. After approval, publish the samples at a stable path and let the desktop pin that revision. To withdraw version 1 before a release, remove the samples and the desktop's pin. After a release, change it only as decision 3 allows.
