## ADDED Requirements

### Requirement: Published owner socket

The service SHALL listen on `/run/omacus/owner.sock` as the unprivileged `omacus` account. It SHALL call `listen()` itself and publish the socket by renaming it into place once it is listening and a target is selected. `/run/omacus` SHALL be writable only by that account.

#### Scenario: Service starts

- **WHEN** the service starts with a selected target
- **THEN** a client watching the directory finds the socket only once it accepts connections

#### Scenario: No target

- **WHEN** the service has no selected target
- **THEN** it publishes no owner socket

### Requirement: Verified service

Before reading any data, a client SHALL check that `/run/omacus` is a directory and `owner.sock` a socket, that neither is a symbolic link, that both belong to the local `omacus` account and that no other unprivileged account can replace them. It SHALL then check that Linux reports that account's user ID for the peer. It MUST NOT accept root or its own user ID as the service, or try another endpoint.

#### Scenario: Genuine service

- **WHEN** the path is safe and the peer has the user ID of the `omacus` account
- **THEN** the client reads the greeting

#### Scenario: Another program answers

- **WHEN** the path is unsafe, or the peer has another user ID or none
- **THEN** the client closes without reading, sends nothing and reports that the service could not be verified

### Requirement: Verified owner

The service SHALL accept only connections whose user ID, as reported by Linux, equals the owner's user ID recorded at setup. It SHALL send any other connection the `refused` error and close it. It MUST NOT accept a credential in place of that check.

#### Scenario: Owner connects

- **WHEN** a program under the owner's account connects
- **THEN** the service sends its greeting

#### Scenario: Another account connects

- **WHEN** a program under another account connects, including root
- **THEN** it receives only `refused`, without the protocol version, target or health

### Requirement: One protocol version

The first message to an accepted owner SHALL be `hello` with the single `protocol` version the service speaks, as an integer from 1 to 65535. A client SHALL check `protocol` before any other field. If it does not support the version, it SHALL close without sending a request.

In version 1, `hello` SHALL also have both of these fields:

- `service_version`, a string of 1 to 64 printable ASCII characters.
- `capabilities`, an array of strings that includes `status`.

The line format, the `type` and `protocol` fields of `hello`, and the `refused` error SHALL stay the same in every version. Within a version, only new fields and capabilities SHALL be added. The messages of a new capability SHALL go only to a client that requests it.

#### Scenario: Supported version

- **WHEN** the client supports the version in `hello`
- **THEN** it can send `watch`

#### Scenario: Unsupported version

- **WHEN** `hello` names a version the client does not support
- **THEN** the client closes, reports the incompatibility and shows no target or health, whatever other fields `hello` has

#### Scenario: Added field

- **WHEN** a message has a field or capability the client does not know
- **THEN** the client ignores it and uses the rest

### Requirement: Bounded messages

Each message SHALL be one JSON object in UTF-8 on one line, ending in a line feed and at most 4,096 bytes long including it. A client SHALL send exactly one request. The `status` capability has one request, `watch`. The service SHALL answer a request it does not list a capability for, or any further input, with the `bad_request` error and close. It SHALL serve at most 16 connections at once and keep at most one unsent status for each.

The service SHALL close a connection in two cases of delay: when no complete request arrives within 10 seconds of `hello`, and when a message it is sending makes no progress for 30 seconds because the client does not read. It MUST NOT close a connection because the client sends nothing after `watch`.

A client SHALL close and report an unreadable reply when a message is too long, is not a JSON object, lacks a required field, arrives out of order, or has an unknown type, error code or value.

#### Scenario: Unknown request

- **WHEN** the owner's program sends anything other than `watch`
- **THEN** it receives `bad_request`, the connection closes and nothing else happens

#### Scenario: Endless line

- **WHEN** either side receives 4,096 bytes without a line feed
- **THEN** it stops reading and closes the connection

#### Scenario: Slow reader

- **WHEN** a client reads more slowly than the status changes
- **THEN** it receives the latest status next, and other clients are not delayed

#### Scenario: Quiet watcher

- **WHEN** a client sends nothing after `watch` but keeps reading
- **THEN** the service keeps the connection open and continues to send status

#### Scenario: Stalled client

- **WHEN** a client sends no request for 10 seconds after `hello`, or stops reading for 30 seconds while a message is waiting
- **THEN** the service closes that connection

### Requirement: Target and health

After `watch`, the service SHALL send the current `status` at once and another after every change. `target` SHALL be the selected ExOS host ID, 1 to 128 characters from `A-Z`, `a-z`, `0-9`, `.`, `_`, `:` and `-`. `health` SHALL be `starting`, `ready` or `failed`.

The service SHALL report `ready` only if the pinned ExOS router socket passed its path and peer checks and accepted a connection within the last 30 seconds. A check that takes longer than 5 seconds SHALL count as failed.

One connection SHALL show at most one target. When a status names another target, the client SHALL clear everything about the old one, close the connection and connect again after 1 second. It SHALL show the new target only after the new connection passes every check.

#### Scenario: Router available

- **WHEN** the router check succeeds
- **THEN** the service reports `ready` for the selected target

#### Scenario: Check still running

- **WHEN** a client asks for status before the first check has finished
- **THEN** the service reports `starting` without making the client wait

#### Scenario: Router lost

- **WHEN** the router socket disappears or another program answers on it
- **THEN** the service reports `failed` for the same target and does not switch to another route

#### Scenario: Target changed

- **WHEN** a status names another target than the previous one on the same connection
- **THEN** the client clears the old target, closes, and shows the new target only once a new connection has passed every check

### Requirement: Detectable loss

The service SHALL repeat the current status at least every 10 seconds. A client SHALL treat a closed connection or 30 seconds without a message as a lost connection and mark the last status as stale. It SHALL show a status as current again only after a new connection passes every check.

#### Scenario: Frozen service

- **WHEN** the service stops answering but its socket stays open
- **THEN** the client marks the status as stale after 30 seconds

#### Scenario: Service restarts

- **WHEN** the service restarts and publishes a new socket
- **THEN** the client drops the old connection and verifies the new one from the start

#### Scenario: Not running or not set up

- **WHEN** there is no owner socket
- **THEN** the client reports that Omacus is not running if the `omacus` account exists, and that it is not set up otherwise

### Requirement: Status only

Version 1 SHALL offer no operation that changes the service, its target, its clients or ExOS. Its messages MUST NOT contain credentials, keys, socket paths, client names, receipts, or project or task details.

#### Scenario: Agent under the owner's account

- **WHEN** a coding agent running under the owner's account opens the owner socket
- **THEN** it can read the target and health and can change nothing

### Requirement: Shared samples

Omacus SHALL publish sample messages for each protocol version at a stable path, containing only invented values. The service and every packaged client SHALL be tested against the same revision of them.

#### Scenario: Compatible pair

- **WHEN** the service and the desktop pass the samples of the same protocol version
- **THEN** they can be packaged as a compatible pair

#### Scenario: Samples differ

- **WHEN** a client reads a sample differently from its recorded result
- **THEN** its check fails and the pair is not published
