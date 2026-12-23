## Why

An Omarchy user should be able to connect a coding agent to ExOS on the workstation and close the desktop without losing the connection. A single local read can prove the service and permission boundaries before any project directory is shared.

## What Changes

- Support x86-64 and ARM64 from the first release. Start on each with an isolated Omarchy host with an existing Incus installation and a native ExOS router. Require a reviewed setup plan.
- Run an unprivileged systemd gateway independent of the desktop. Give the owner CLI and optional desktop a separate control path from agent MCP.
- Package a pinned Linux build of `upmaru/opsmaru-desktop` as Omacus. The shared Rust and GPUI Kit application supplies the workspace. This change exposes local status only. Keep Quickshell and Hyprland integration optional.
- Use [Opsmaru Gateway](https://github.com/upmaru/opsmaru-gateway) for signed discovery, one registered read and receipt recovery over a private Unix socket.
- Test restart, revocation, rollback and removal on both architectures. Defer provisioning Incus, workspace mounts, command execution, VM and remote targets.

## Capabilities

### New Capabilities

- `native-setup` — inspect the workstation, apply an approved setup and preserve existing data through recovery.
- `local-gateway` — pair clients and route a scoped read independently of desktop and cloud sessions.

### Modified Capabilities

None.

## Impact

The proposed first installation adds a local service, owner controls and an ExOS trust entry. It depends on a compatible gateway library, a separately configured ExOS read and explicit grants. Omacus owns the Arch packages and their updates. The desktop depends on a compatible binary and owner contract. This change defines the plan and acceptance criteria only.
