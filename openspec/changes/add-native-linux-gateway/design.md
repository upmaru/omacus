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
    O[Owner CLI with sudo] -->|Client socket for root| G
    D[Omacus desktop] -->|Owner socket| G
    G -->|Signed Unix socket request| R[ExOS router]
    R --> X[ExOS policy and execution]
    X --> J[Receipt and journal]
```

Run an unprivileged systemd service. Desktop and CLI use a separate owner socket with OS access checks and verified peer identity. It only shows status. The CLI manages clients over a third socket, only for root. Pair each agent with an expiring single-use exchange and issue a revocable scoped credential. The owner can inspect the target, revoke a client and check service health without a desktop session. Use one agent MCP connection with `search` and `execute`. [Decision 7](#7-pair-an-agent-as-root) has the details.

### 3. Bind the installation to one target

Follow [gateway access](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/gateway-access.md). Generate a per-installation key and keep it in protected service storage available after reboot. Export the public key, host, routing domain and target allowlist to a trusted provisioner. Configure the ExOS intake and resource grants separately. Pin the router socket and verify its parent directories and peer before use. Keep the core socket private to the router. No app or gateway account receives Incus administration access.

Embed a compatible [Opsmaru Gateway](https://github.com/upmaru/opsmaru-gateway) release for request logic. Bind the principal to the paired client. An agent cannot supply a target path or borrow owner authority. Resist implementing a second signer while waiting for the library. A test adapter can exercise pairing and service lifecycle independently.

### 4. Give a precise answer after disconnect

For a registered test read, store the dispatch binding before sending and the receipt ID as soon as available. A known receipt can be queried using fresh authorization on the same host. Follow [execution intake](https://github.com/upmaru/exos/blob/6ae1ecec23dfaa3bd497558985df45a92f0bf33b/docs/execution-intake.md). Show a recovered stage separately from missing output. Preserve an unknown outcome when no receipt can be located. Repeating the read requires a new explicit request.

### 5. Use the shared desktop as an owner client

The upstream Rust and GPUI Kit application owns navigation, view state, subscriptions and the Linux adapter. Omacus publishes a versioned owner contract and tests the packaged client against its service. Verify the owner socket and peer before reading version, capabilities, selected target and service health. Render only supported local status. Pairing, revocation and recovery remain available in the CLI. No VM controls, privileged setup, private router connection, signing key, agent credential or Incus administration socket belongs in the desktop.

If the peer or protocol is incompatible, stop and explain the failure. When the service disconnects mark old data stale. On a target change clear the selection and discard late responses. Keep design fixtures out of the packaged client. A future Opsmaru session uses a separate managed API and identity. Signing in must never enroll the workstation or allow a failed managed request to run locally. Managed operation remains outside this change.

### 6. Package for Omarchy without a shell dependency

Omacus owns the Arch packages, dependencies, upgrades and rollback. The CLI and systemd gateway install and run without graphics libraries or a desktop session. An optional desktop package consumes versioned x86-64 and ARM64 Linux archives with their resources. Build a package for each architecture from its own archive. For each archive, record the reviewed SHA-256, upstream revision, target, required libraries and supported owner protocol in a pin of its own. The pins are reviewed one at a time, so an architecture without one gets no desktop package, and the other is packaged as before. A pin for another architecture is refused. Check the digest before extraction and reject missing resources, target mismatches or incompatible versions before publishing. Test the exact package pair. Update through the distribution package manager and preserve a compatible rollback pair.

Use native Wayland for the workspace. An embedded browser is unnecessary. The desktop can map the Omarchy palette to accessible theme colors and fall back to its own theme. Test without the plugin or a custom theme. Closing or uninstalling the desktop leaves the service, grants and running work intact.

#### The bar widget

A third package, `omacus-shell`, has a plugin for the Omarchy bar and an example of a Hyprland shortcut. Neither the service nor the desktop needs it. It only adds files below `/usr/share`. The owner turns the plugin on with Omarchy's own commands, which change the owner's files, and copies the shortcut by hand.

- **What it shows.** One icon and one word for the state of Omacus, with an explanation in the tooltip. The words and meanings are those of the desktop's Now screen. The host ID stays out of the bar, like credentials, approvals and tasks.
- **Where it gets that.** Only from `/usr/bin/omacus status --json`. The command already verifies the service, so the widget has no socket code. Its exit code and its output have to agree. Anything else is an unreadable answer, and no output is ever displayed.
- **Each call stands alone.** The widget says what a newly opened app would say. An open app that loses the service keeps the last status and says "Not answering", where the widget says "Offline", because the command keeps nothing.
- **How often it asks.** Every 60 seconds, because each call starts a whole Erlang system. It also asks when the pointer reaches the widget and the last call is more than 10 seconds old, so that what the owner looks at is recent. It does not ask while the session is locked.
- **One call at a time.** The plugin has one background part for all monitors, which owns the call. The command gives up after 10 seconds. The widget ends it after 15, or once it prints more than 4 KiB. The call also ends when the widget is turned off or the shell stops.
- **No old state.** An answer older than 85 seconds, for example after sleep, gives way to "Connecting". If the computer slept during a call, its answer is not used, and the widget asks again.
- **Opening the desktop.** A click runs `/usr/bin/omacus-desktop`, or focuses its window if there is one. Without the program the tooltip says that it is not installed, and nothing opens.

The package depends on Omarchy and not on `omacus` or `omacus-desktop`. As with the desktop, a dependency would let the removal of the widget remove the service too.

### 7. Pair an agent as root

**Two parts are open until the maintainer decides: that pairing needs `sudo`, and how long a credential lives.** Both are written here as recommended.

An agent usually runs under the owner's account, and Linux cannot tell the two apart. So the service cannot take a request from that account as the owner's decision, and a question in the terminal proves nothing, because the agent could answer it.

| Socket in `/run/omacus` | Accepts | Offers |
| --- | --- | --- |
| `owner.sock` | The owner's account | Status, as in [version 1 of the owner contract](../publish-owner-contract/specs/owner-contract/spec.md), which stays unchanged |
| `admin.sock` | Root | Adding, listing and removing clients |
| `agent.sock` | The owner's account | Exchanging a code, and MCP with a credential |

Each end checks the other's user ID before it reads anything. The commands of root check the path and the `omacus` account as they do for status, limit what they read and print only checked fields.

#### Who may pair (open)

| Option | Result |
| --- | --- |
| **`sudo`, on a socket for root** | **Recommended.** `sudo` asks for the password, and setup needs it already. The owner contract stays at version 1. |
| polkit | Could ask in a window, but adds D-Bus, a policy file and a program that has to run to ask. Harder without a desktop. |
| The owner socket | Every agent could pair and remove clients. It would also need version 2 of the owner contract, with new samples and a new desktop. |

The documented command is `sudo -k omacus client add NAME`. With a command, `-k` [ignores a remembered password and does not remember the new one](https://www.sudo.ws/docs/man/sudo.man/#k). So pairing never leaves a password behind that an agent could use.

**This does not stop an agent that can already become root.** That is the case if the account needs no password for `sudo`, or if an earlier `sudo` in the same terminal is still remembered, usually for five minutes. The agent would leave out `-k`. Omacus cannot prevent this, because such an agent could also change Omacus itself. The documentation says so, and advises not to start an agent in a terminal where `sudo` was just used.

#### The exchange

```mermaid
sequenceDiagram
    participant O as Owner
    participant S as Omacus service
    participant A as omacus pair
    participant M as omacus mcp
    O->>S: sudo -k omacus client add NAME
    S-->>O: Code
    O->>A: Enters the code
    A->>S: Code
    Note over S: Uses up the code, then stores the client
    S-->>A: Credential
    Note over A: Writes a file only this account can read
    M->>S: Credential from that file, then MCP
```

The code has 128 random bits, lives for 10 minutes and works once. The service keeps only its SHA-256, in memory, so a restart ends it. It handles exchanges one after another and uses up the code before it creates the client. If two arrive at once, one gets a credential. If the answer is lost, nobody has the credential, and the owner removes the client and starts again.

A name has at most one waiting code. If root adds the name again before the exchange, the new code replaces the old one, and the command says so. That helps an owner who lost the code. A name that a client already has is refused. Removing a name also ends its waiting code.

Every failed exchange gets the same answer, whether the code is wrong, used or expired, or no code is waiting. The log does not say which either, because an agent may be able to read it.

`omacus pair NAME` checks first that it can write the file and that there is none of that name. It then asks for the code, which is never an argument. The agent's configuration starts `omacus mcp --client NAME`. MCP offers only `search` and `execute`, so a code never goes through it.

#### The credential

It has 256 random bits. The service stores only its SHA-256, which is enough for a random value. The credential never appears in output, a log, an argument or the environment.

`omacus pair` writes it below the home directory that the account list names, not the environment. The rules match those of the [installation key](../../../docs/installation-key.md): it belongs to the account, has mode 0600, and neither it nor its directory is a link or can be changed by others. It gets its name in one step, and an existing file is never replaced. `omacus mcp` refuses to use a file that breaks these rules.

**Two agents under one account are not protected from each other.** Each can read the other's file and use its credential, and ExOS would then see the wrong client. Only separate Linux accounts could prevent that, and the first release has one. `omacus client add` says this before it shows the code, and so does the documentation.

#### How long a credential lives (open)

| Option | Result |
| --- | --- |
| **Until the owner removes the client** | **Recommended.** An agent that works unattended does not stop one day. The list shows when each client was last used. |
| 90 days | Limits how long a forgotten or copied credential works. Every agent has to be paired again four times a year. |

#### What the service stores

One file, `/var/lib/omacus/clients.json`, with mode 0600. Adding or removing a client replaces it as a whole and is on the disk before the service answers. For each client it has the name, the account, the principal, the hash of the credential, the permissions, and when it was added, last used and removed.

- **The principal is random**, such as `client-` and 16 hex digits. ExOS gives grants and receipts to a principal. If it were the name, a new client with an old name would get the old one's. A removed client stays in the file without its hash, so its principal is never given out again.
- **Last used is exact to the hour.** The service writes it at the first call in each hour, so at most once an hour for each client. If that write fails, the call goes on and the log says so.
- **A damaged file is not replaced.** No client is let in and none can be added, while status goes on. The log and `omacus client list` name the file and the way out below.

##### Getting out of a damaged file

Root decides this, because it **ends the access of every client**:

1. Stop the service, move the file out of `/var/lib/omacus`, and start the service. Without a file there are no clients.
2. Remove the grants in ExOS for every principal of this gateway. All of their clients are gone, also those that nobody can read in the file any more.
3. Pair each agent again. It gets a new principal, which then needs its own grants.

Do not put an old copy of the file back. Clients that were removed since would work again. A principal that was lost with the file is still never given out again, because each one is random and none is made from a name or a count.

#### What a client may do

Every client gets the scopes `executions.read` and `executions.submit`. The permission of an operation, such as `fixture.read`, has to be named with `--allow` when the client is added. ExOS shows and runs an operation only if the signed scopes have its permissions and a grant for the principal exists. So neither Omacus nor ExOS alone can widen what a client may do. `--allow` refuses `executions.mutate`, which ExOS requires for every write. To change the permissions, the owner removes the client and adds it again.

#### Removing a client

The removal is on the disk before the connections of that client are closed. If it cannot be written, for example because the disk is full, the service still closes them and refuses the client for as long as it runs. The command then fails and says that the client works again after a restart unless the removal is repeated. A result that arrives afterwards is withheld. ExOS may already have started the work, and that cannot be undone. The command says so, and names the principal whose grants in ExOS should go too.

## Risks / Trade-offs

An agent that can become root can pair itself, and two agents under one account can use each other's credentials. Decision 7 explains why Omacus cannot prevent either.

A local process may replace a socket or present stale credentials. Fail closed and expose a diagnostic to the owner. No native fallback runs when the router is down. A package upgrade may change service permissions. Repeat the socket and revocation checks after reboot and update.

## Migration Plan

Test on isolated x86-64 and ARM64 Omarchy hosts with no central account. Evidence from one architecture does not qualify the other. Record the architecture, package versions, target identity and redacted evidence. Disable the service on failed setup, undo owned changes and retain recovery data. Restore a compatible previous release on upgrade failure. Uninstall revokes service trust and removes owned units while retaining user data and keys for explicit disposal. Qualify any later distribution, further architecture, workspace access or VM mode separately.
