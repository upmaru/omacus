## Context

The [ExOS Linux release](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/linux-bootstrap.md) provides a starting point. An Omarchy package, service permissions and a working signed read still need independent qualification. Begin on a disposable workstation with existing Incus and separately provisioned ExOS.

## Goals / Non-Goals

Prove native operation with a single selected host, explicit pairing, unattended restart and a recoverable receipt. Leave the desktop toolkit open. Native operation shares the workstation kernel. Workloads requiring a distinct kernel need a future VM target. A host administrator can operate outside ExOS, so the UI claims evidence only for ExOS requests.

## Decisions

### 1. Start with a reviewed local installation

Check architecture, service manager, kernel, confinement, storage, networking, existing projects and router access without changing the host. Show affected paths, packages, accounts, units, trust changes and target. The privileged setup step rechecks the plan, applies only approved changes and records ownership. Automatic Incus initialization could replace a developer's networking. Stop with a prerequisite report if the host is unsuitable.

### 2. Keep the gateway alive independently

```mermaid
flowchart LR
    A[Paired agent] -->|MCP| G[Omacus service]
    C[Owner CLI] -->|Owner socket| G
    D[Optional desktop] -->|Owner socket| G
    G -->|Signed Unix socket request| R[ExOS router]
    R --> X[ExOS policy and execution]
    X --> J[Receipt and journal]
```

Run an unprivileged systemd service. Desktop and CLI use a separate owner socket with OS access checks and verified peer identity. Pair each agent with an expiring single-use exchange and issue a revocable scoped credential. The owner can inspect the target, revoke a client and check service health without a desktop session. Use one agent MCP connection with `search` and `execute`.

### 3. Bind the installation to one target

Follow [gateway access](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/gateway-access.md). Generate a per-installation key and keep it in protected service storage available after reboot. Export the public key, host, routing domain and target allowlist to a trusted provisioner. Configure the ExOS intake and resource grants separately. Pin the router socket and verify its parent directories and peer before use. Keep the core socket private to the router. No app or gateway account receives Incus administration access.

Embed a compatible [Opsmaru Gateway](https://github.com/upmaru/opsmaru-gateway) release for request logic. Bind the principal to the paired client. An agent cannot supply a target path or borrow owner authority. Resist implementing a second signer while waiting for the library. A test adapter can exercise pairing and service lifecycle independently.

### 4. Give a precise answer after disconnect

For a registered test read, store the dispatch binding before sending and the receipt ID as soon as available. A known receipt can be queried using fresh authorization on the same host. Follow [execution intake](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/execution-intake.md). Show a recovered stage separately from missing output. Preserve an unknown outcome when no receipt can be located. Repeating the read requires a new explicit request.

## Risks / Trade-offs

A local process may replace a socket or present stale credentials. Fail closed and expose a diagnostic to the owner. No native fallback runs when the router is down. A package upgrade may change service permissions. Repeat the socket and revocation checks after reboot and update.

## Migration Plan

Test on an isolated x86-64 Omarchy host with no central account. Record package versions, target identity and redacted evidence. Disable the service on failed setup, undo owned changes and retain recovery data. Restore a compatible previous release on upgrade failure. Uninstall revokes service trust and removes owned units while retaining user data and keys for explicit disposal. Qualify any later distribution, architecture, workspace access or VM mode separately.
