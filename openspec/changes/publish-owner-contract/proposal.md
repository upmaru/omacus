## Why

The Omacus desktop and CLI need to show which host is selected and whether its service works. The desktop already has the [client logic](https://github.com/upmaru/opsmaru-desktop/blob/a949e3b0104f9d542acb75f1db75cbfc5da586fe/docs/omacus.md), but it cannot connect to anything until Omacus says where the owner socket is, how to recognize the service and what the messages look like.

[The gateway plan](../add-native-linux-gateway/design.md) promises a versioned owner contract without defining one or giving it a task. This change defines it.

## What Changes

- Fix the socket at `/run/omacus/owner.sock` and state how a client recognizes the real service.
- Accept only the owner account recorded at setup, using the identity Linux reports for each connection.
- Define protocol version 1: a greeting, one request and a stream of status messages carrying the selected target and its health.
- Define how a client notices a restarted, replaced or silent service.
- Provide [sample messages](samples/README.md) that Omacus and the desktop can both test against.

Version 1 only reads status. Pairing, revocation, approvals, activity and projects are not part of it.

## Capabilities

### New Capabilities

- `owner-contract` — lets the owner's desktop and CLI verify the local service and follow its target and health.

### Modified Capabilities

None.

## Impact

This proposal adds documents and samples only. Once approved, it gives [the gateway plan](../add-native-linux-gateway/tasks.md) the contract its tasks 1.5, 2.1 and 2.3 rely on, and lets `upmaru/opsmaru-desktop` start its task 3.2 by pinning a revision of this repository. Setup must create an `omacus` system account and record the owner's user ID.
