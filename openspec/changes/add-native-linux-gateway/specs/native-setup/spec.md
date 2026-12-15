## ADDED Requirements

### Requirement: Independent desktop delivery

Omacus SHALL package a verified x86-64 Linux client separately from its headless CLI and service and SHALL keep shell integration optional. The package manager SHALL own upgrades.

#### Scenario: Incompatible desktop input

- **WHEN** the desktop archive fails its pinned digest, target, resource or protocol checks
- **THEN** packaging fails without replacing the last compatible package pair

#### Scenario: Desktop removal

- **WHEN** the owner removes only the desktop and shell components
- **THEN** the service, pairing state, receipt history and CLI remain usable without a graphical session

### Requirement: Review before setup

Omacus SHALL inspect the target without mutation, identify an existing isolated Incus installation and ExOS router, and require owner approval of exact setup changes on a supported x86-64 Omarchy host.

#### Scenario: Suitable host

- **WHEN** the owner requests a plan
- **THEN** the plan identifies target, service accounts, packages, directories, trust changes and units without modifying host state

#### Scenario: Missing prerequisite

- **WHEN** Incus is absent or the router path is unsafe
- **THEN** setup reports the failing prerequisite without initializing infrastructure

#### Scenario: Stale plan

- **WHEN** the target or affected resources change before apply
- **THEN** setup stops and requires a refreshed plan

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
