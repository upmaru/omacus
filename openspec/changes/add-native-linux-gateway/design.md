## Context

The [ExOS Linux release](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/linux-bootstrap.md) provides a starting point. An Omarchy package, service permissions and a working signed read still need independent qualification. Begin on a disposable workstation with existing Incus and separately provisioned ExOS.

## Goals / Non-Goals

Prove native operation on x86-64 and ARM64, each with a single selected host, explicit pairing, unattended restart and a recoverable receipt. Use the Linux build of `upmaru/opsmaru-desktop` for the optional status window. Native operation shares the workstation kernel. Workloads requiring a distinct kernel need a future VM target. A host administrator can operate outside ExOS, so the UI claims evidence only for ExOS requests.

## Decisions

### 1. Start with a reviewed local installation

Check architecture, service manager, kernel, confinement, storage, networking, existing projects and router access without changing the host. Show affected paths, packages, accounts, units, trust changes and target. The privileged setup step rechecks the plan, applies only approved changes and records ownership. Automatic Incus initialization could replace a developer's networking. Stop with a prerequisite report if the host is unsuitable.

Build the service and CLI for x86-64 and ARM64 from the same revision and release them together. Setup selects the build that matches the host and refuses any other. Pairing, permissions and receipts behave the same on both.

### 2. Keep the gateway alive independently

```mermaid
flowchart LR
    A[Paired agent] -->|MCP| G[Omacus service]
    C[Owner CLI] -->|Owner socket| G
    D[Omacus desktop] -->|Owner socket| G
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

### 5. Use the shared desktop as an owner client

The upstream Rust and GPUI Kit application owns navigation, view state, subscriptions and the Linux adapter. Omacus publishes a versioned owner contract and tests the packaged client against its service. Verify the owner socket and peer before reading version, capabilities, selected target and service health. Render only supported local status. Pairing, revocation and recovery remain available in the CLI. No VM controls, privileged setup, private router connection, signing key, agent credential or Incus administration socket belongs in the desktop.

If the peer or protocol is incompatible, stop and explain the failure. When the service disconnects mark old data stale. On a target change clear the selection and discard late responses. Keep design fixtures out of the packaged client. A future Opsmaru session uses a separate managed API and identity. Signing in must never enroll the workstation or allow a failed managed request to run locally. Managed operation remains outside this change.

### 6. Package for Omarchy without a shell dependency

Omacus owns the Arch packages, dependencies, upgrades and rollback. The CLI and systemd gateway install and run without graphics libraries or a desktop session. An optional desktop package consumes versioned x86-64 and ARM64 Linux archives with their resources. Build a package for each architecture from its own archive. For each archive, record the reviewed SHA-256, upstream revision, target, required libraries and supported owner protocol. Check the digest before extraction and reject missing resources, target mismatches or incompatible versions before publishing. Test the exact package pair. Update through the distribution package manager and preserve a compatible rollback pair.

Use native Wayland for the workspace. An embedded browser is unnecessary. An optional Quickshell plugin and Hyprland shortcut can open the trusted window. Expose only minimal status in the shell. Never place credentials, approvals or private task details there. The desktop can map the Omarchy palette to accessible theme colors and fall back to its own theme. Test without the plugin or a custom theme. Closing or uninstalling the desktop leaves the service, grants and running work intact.

## Risks / Trade-offs

A local process may replace a socket or present stale credentials. Fail closed and expose a diagnostic to the owner. No native fallback runs when the router is down. A package upgrade may change service permissions. Repeat the socket and revocation checks after reboot and update.

## Migration Plan

Test on isolated x86-64 and ARM64 Omarchy hosts with no central account. Evidence from one architecture does not qualify the other. Record the architecture, package versions, target identity and redacted evidence. Disable the service on failed setup, undo owned changes and retain recovery data. Restore a compatible previous release on upgrade failure. Uninstall revokes service trust and removes owned units while retaining user data and keys for explicit disposal. Qualify any later distribution, further architecture, workspace access or VM mode separately.
