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

### Requirement: Clients managed by root

The service SHALL accept requests to add, list and remove clients only on a socket of their own and only from root, as reported by Linux. The owner socket SHALL stay at version 1 of its contract and offer none of these. No code or credential SHALL be accepted in place of the check of the account.

A name SHALL have at most one client or waiting code. Adding a name with a waiting code SHALL replace that code, and the command SHALL say so. Adding the name of a client SHALL be refused.

Before it shows a code, the command SHALL say that agents under one account can use each other's credentials.

#### Scenario: Owner adds a client

- **WHEN** root adds a client with a name that no current client has
- **THEN** the command says that agents under one account are not protected from each other, and shows one code

#### Scenario: Name added twice before the exchange

- **WHEN** root adds a name, and adds it again before the first code is exchanged
- **THEN** the command says that the first code no longer works, only the second one gives a credential, and there is one client

#### Scenario: Name of a client

- **WHEN** root adds a name that a client has
- **THEN** the command refuses, shows no code, and the client is unchanged

#### Scenario: Name with a waiting code removed

- **WHEN** root removes a name whose code is still waiting
- **THEN** the code no longer works

#### Scenario: Not root

- **WHEN** another account, including the owner's, asks to add, list or remove a client
- **THEN** it is refused before anything it sent is read, and nothing changes

#### Scenario: Credential on another socket

- **WHEN** an agent presents its credential on the owner socket or on the socket for root
- **THEN** it gets nothing that its account would not get without it, and no client is added, listed or removed

### Requirement: Single-use pairing

A pairing code SHALL have at least 128 random bits, expire after 10 minutes and give at most one credential. The service SHALL use it up before it creates the client, SHALL keep it only in memory and as a hash, and SHALL accept it only from the owner's account. Every other exchange SHALL get the same answer, without saying whether a code is waiting. The code MUST NOT appear in a log, an argument or the environment.

#### Scenario: Successful exchange

- **WHEN** the owner's account presents a waiting code in time
- **THEN** it gets one credential for the client that root named, and the code is gone

#### Scenario: Expired code

- **WHEN** a code is presented more than 10 minutes after it was shown
- **THEN** the exchange is refused and no client is added

#### Scenario: Used code

- **WHEN** a code is presented again
- **THEN** the exchange is refused and the first client is unchanged

#### Scenario: Two exchanges at once

- **WHEN** two programs present the same code at the same moment
- **THEN** exactly one gets a credential and there is one client

#### Scenario: Wrong code

- **WHEN** a wrong code is presented, once while another code is waiting and once while none is
- **THEN** both answers and both log entries are the same, and a waiting code still works

#### Scenario: Wrong account

- **WHEN** another account than the owner's connects to present a correct code
- **THEN** it is refused before the code is read, and the code still works for the owner's account

#### Scenario: Restart

- **WHEN** the service restarts while a code is waiting
- **THEN** the code no longer works

#### Scenario: Lost answer

- **WHEN** the connection closes after the code is used up and before the credential arrives
- **THEN** the code does not work again, and root can remove the client

### Requirement: Protected credential

A credential SHALL have at least 256 random bits and work until root removes its client. The service SHALL store only its hash. The credential MUST NOT appear in output, a log, an argument or the environment.

The command SHALL write it to a file that belongs to the account that paired, with mode 0600, in one step and without replacing another. It MUST NOT use a file or directory that is a link, belongs to somebody else or can be changed by others, or a file that others can read. The service SHALL accept the credential only from the account that paired.

#### Scenario: Unsafe file

- **WHEN** the credential's file is a link, belongs to another account, can be read by others or lies in a directory that others can change
- **THEN** the command refuses to use it and names the reason, but not the content

#### Scenario: Name in use

- **WHEN** there is already a credential of that name when an agent is paired
- **THEN** the command stops before it asks for the code, and the file is unchanged

#### Scenario: Copied to another account

- **WHEN** another account presents a copied credential
- **THEN** it is refused before the credential is read

#### Scenario: Copied within the account

- **WHEN** a program under the same account presents another agent's credential
- **THEN** the service cannot tell and treats it as that client, which the documentation says

### Requirement: Client records

The service SHALL give each client a random principal that is never used again, and SHALL send ExOS that principal and not the name. Adding a client SHALL be on the disk before the service answers. If it cannot be written, the service SHALL give no credential and the code stays used up.

The service SHALL record the hour in which a client was last used, and write that at most once an hour for each client. This is the only write that may fail without refusing anything: the call goes on, and the log says that the time was not stored.

A client SHALL have only the scopes `executions.read` and `executions.submit` and the permissions that root named when adding it. `executions.mutate` SHALL be refused.

#### Scenario: Name used again

- **WHEN** root removes a client and adds another with the same name
- **THEN** the new client has another principal and gets no grant or receipt of the old one

#### Scenario: Permission not named

- **WHEN** ExOS grants a client an operation whose permission root did not name
- **THEN** search does not show the operation and it cannot be executed

#### Scenario: Last used

- **WHEN** a client makes many calls within one hour
- **THEN** the service writes that hour once, and the list shows it also after the service was killed

#### Scenario: Last used cannot be written

- **WHEN** the disk is full at a client's first call in an hour
- **THEN** the call goes on, the log says that the time was not stored, and the file is as it was before

#### Scenario: New client cannot be written

- **WHEN** the disk is full when a code is exchanged
- **THEN** the exchange is refused, there is no new client, and the code does not work again

#### Scenario: Damaged file

- **WHEN** the file with the clients cannot be read as the service wrote it, or others can read or change it
- **THEN** no client is let in and none can be added or removed, the file is not replaced, the list names it and status goes on

#### Scenario: Recovery from a damaged file

- **WHEN** root stops the service, moves the damaged file away and starts the service
- **THEN** every earlier credential is refused, clients can be added again, and none gets a principal that an earlier one had

### Requirement: Removal of a client

Removing a client SHALL be on the disk before the service closes its connections and answers. If it cannot be written, the service SHALL still close them and refuse the client for as long as it runs, and the command SHALL fail and say that the removal is not stored. After either the service SHALL refuse its credential, sign nothing for it and withhold results that arrive later.

#### Scenario: Removed client

- **WHEN** a removed client presents its credential, also after a restart
- **THEN** it is refused, with the same answer as for a credential that never existed

#### Scenario: Removed during a call

- **WHEN** root removes a client after its call was sent to ExOS and before the result arrives
- **THEN** the client gets no result and its connection closes, while the receipt stays recorded and other clients go on

#### Scenario: Removal cannot be written

- **WHEN** the disk is full when root removes a client
- **THEN** its connections close and its credential is refused until the service restarts, and the command fails and says that the removal has to be repeated

#### Scenario: Two clients

- **WHEN** root removes one of two clients
- **THEN** the other keeps its credential, principal and connection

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
