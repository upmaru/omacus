## ADDED Requirements

### Requirement: Independent desktop delivery

Omacus SHALL package a verified Linux client for each of x86-64 and ARM64 separately from its headless CLI and service and SHALL keep shell integration optional. The package manager SHALL own upgrades.

#### Scenario: Incompatible desktop input

- **WHEN** the desktop archive fails its pinned digest, target, resource or protocol checks
- **THEN** packaging fails without replacing the last compatible package pair

#### Scenario: Pin for one architecture only

- **WHEN** a desktop archive has been reviewed for one of x86-64 and ARM64 but not for the other
- **THEN** the desktop is packaged for the first and refused for the second, which can still get its headless packages

#### Scenario: Pin for the other architecture

- **WHEN** the pin or the desktop program is for another architecture than the package
- **THEN** packaging fails without replacing the last compatible package pair

#### Scenario: Desktop removal

- **WHEN** the owner removes only the desktop and shell components
- **THEN** the service, pairing state, receipt history and CLI remain usable without a graphical session

### Requirement: Optional bar widget

Omacus SHALL offer a separate package with a widget for the Omarchy bar that shows the state of the local service as an icon and a word. The state SHALL come only from the installed `omacus status --json`. The widget SHALL NOT show a host, credential, approval or task detail. No other package SHALL need it, and installing it SHALL NOT run anything or change a home directory.

#### Scenario: Same words as the desktop

- **WHEN** the command reports a state
- **THEN** the widget shows the word that a newly opened desktop shows for it, and the tooltip explains it

#### Scenario: No usable answer

- **WHEN** the command is missing, fails, hangs, prints too much or prints something that it does not define
- **THEN** the widget shows a state of its own for that, never a healthy one and never the output

#### Scenario: Old answer

- **WHEN** the last answer is too old, for example after sleep or a locked session
- **THEN** the widget says that it is asking again and does not show the old state

#### Scenario: Several monitors

- **WHEN** the bar is on several monitors, or the owner points and clicks repeatedly
- **THEN** at most one call of the command runs at a time

#### Scenario: Widget goes away

- **WHEN** the owner turns the widget off or the shell ends during a call
- **THEN** the call ends too

#### Scenario: Open the desktop

- **WHEN** the owner clicks the widget
- **THEN** the installed desktop opens once, or the widget says that it is not installed and opens nothing

#### Scenario: Turning it on

- **WHEN** the package is installed
- **THEN** the bar is unchanged until the owner turns the widget on, and the shortcut has no effect until the owner copies it

### Requirement: Review before setup

Omacus SHALL inspect the target without mutation, identify an existing isolated Incus installation and ExOS router, and require owner approval of exact setup changes on a supported x86-64 or ARM64 Omarchy host.

#### Scenario: Suitable host

- **WHEN** the owner requests a plan
- **THEN** the plan identifies target, service accounts, packages, directories, trust changes and units without modifying host state

#### Scenario: Missing prerequisite

- **WHEN** Incus is absent or the router path is unsafe
- **THEN** setup reports the failing prerequisite without initializing infrastructure

#### Scenario: Stale plan

- **WHEN** the target or affected resources change before apply
- **THEN** setup stops and requires a refreshed plan

### Requirement: Supported architectures

Every Omacus release SHALL include x86-64 and ARM64 builds of the service and CLI from the same source revision, and an optional desktop package for each, with the same capabilities. Setup SHALL install only the build that matches the host.

#### Scenario: Either architecture

- **WHEN** the owner sets up Omacus on a supported x86-64 or ARM64 host
- **THEN** setup installs the matching build and offers the same pairing, permissions and recovery

#### Scenario: Wrong or unsupported architecture

- **WHEN** the build does not match the host or the host has another architecture
- **THEN** setup reports the mismatch without changing the host

### Requirement: Least privilege installation

Only a trusted installer SHALL apply an approved plan. The gateway SHALL run unprivileged with a protected installation key and no Incus administration access. ExOS grants SHALL be provisioned independently.

#### Scenario: Successful installation

- **WHEN** the owner applies the unchanged plan
- **THEN** the service can reach its approved router and the provisioner receives only public trust material

#### Scenario: Trust without a grant

- **WHEN** the installation key is trusted but there is no read grant
- **THEN** a paired client cannot execute a read or acquire the private key

### Requirement: Recoverable lifecycle

Setup, upgrades and removal SHALL preserve unrelated projects, pools, bridges, workspaces, credentials and journal history. Service removal SHALL revoke installation trust and limit cleanup to owned service resources. Data deletion SHALL require separate consent.

#### Scenario: Upgrade fails

- **WHEN** the replacement fails its service checks
- **THEN** the owner can restore the previous compatible version with its identity and receipt bindings intact

#### Scenario: Uninstall

- **WHEN** the owner removes Omacus without data deletion consent
- **THEN** owned units and active trust are removed and stored data remains protected
