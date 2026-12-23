## ADDED Requirements

### Requirement: Optional desktop status

Omacus SHALL use the shared `upmaru/opsmaru-desktop` application for local status through the verified owner socket. The desktop SHALL require neither central sign-in nor a shell plugin. It MUST NOT use the agent or router connection as a fallback.

#### Scenario: Local status on Wayland

- **WHEN** the owner opens Omacus in a native Wayland session with no shell plugin or central account
- **THEN** the client shows the verified target and service health without requesting privileged access or showing unsupported VM actions

#### Scenario: Untrusted or disconnected service

- **WHEN** peer verification fails, the protocol is incompatible or the service disconnects
- **THEN** the client reports the condition, stops showing previous observations as current and makes no alternate connection

### Requirement: Independent local service

A headless service SHALL operate without a desktop session or central account. Authenticated owner controls SHALL remain separate from each paired client's scoped MCP access.

#### Scenario: Desktop closes

- **WHEN** the owner closes the desktop during a read
- **THEN** the service stays available and the owner CLI can inspect the selected host and service health

#### Scenario: Pairing boundary

- **WHEN** a client reuses an expired or consumed pairing exchange or presents an agent credential to owner controls
- **THEN** access is refused without issuing new authority

### Requirement: One governed route

The service SHALL expose only search and execute over one agent MCP connection and use Opsmaru Gateway to reach the pinned ExOS router through a protected Unix socket. Each call SHALL recheck client identity, grant and target.

#### Scenario: Registered read

- **WHEN** a paired authorized client selects a visible read
- **THEN** the service signs a request for the paired principal and returns the original result and ExOS receipt

#### Scenario: Revoked access

- **WHEN** a client reuses a discovered operation after client or key revocation
- **THEN** the operation is denied and no handler runs

#### Scenario: Unsafe route

- **WHEN** the socket disappears or peer identity differs from the pinned router
- **THEN** the service fails closed without direct Incus access or switching hosts

### Requirement: Recovery after interruption

The service SHALL persist dispatch bindings before submission and restrict status recovery to the same currently authorized identity and target. It SHALL exclude secret material and raw input and output from diagnostics.

#### Scenario: Reboot with known receipt

- **WHEN** an authorized client checks a saved receipt after restart
- **THEN** the service retrieves the original stage with a fresh assertion and reports missing output without a second invocation

#### Scenario: Lost response

- **WHEN** submission may have reached the router but there is no receipt ID
- **THEN** the service reports uncertainty and waits for an explicit new request
