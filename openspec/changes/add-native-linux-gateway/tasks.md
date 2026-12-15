## 1. Plan and provision the host

- [ ] 1.1 Document the isolated x86-64 Omarchy baseline and build a read-only preflight. Compare before and after snapshots for supported and missing prerequisites.
- [ ] 1.2 Render an owner-reviewed setup plan with resource ownership and revalidation. Test cancellation and stale target rejection with zero mutations.
- [ ] 1.3 Provision the approved service identity, protected directories and systemd unit. Inject failure at each step and verify owned changes unwind without disturbing unrelated infrastructure.
- [ ] 1.4 Provision an installation key and document public trust setup and separate grants. Test service-only key access, restart and denial without grants.

## 2. Separate owner and agent access

- [ ] 2.1 Implement the owner CLI for target inspection, pairing, revocation and health. Verify peer checks and denial of owner operations to agent credentials.
- [ ] 2.2 Add single-use pairing and scoped client records. Test expiration, replay, revocation and two-client isolation with a fixture adapter.
- [ ] 2.3 Add the optional desktop status view through owner controls. Close it mid-request and verify the service and CLI remain available without a desktop or central session.

## 3. Connect the native gateway

- [ ] 3.1 Pin a compatible opsmaru-gateway revision and implement the private socket adapter. Test unsafe parents, wrong peer, missing socket and lack of Incus administration access.
- [ ] 3.2 Expose search and execute on one authenticated MCP connection. Test an authorized read, target substitution and rejection of a cached selection after revocation.
- [ ] 3.3 Persist dispatch bindings and recover known receipts. Test restart and lost replies before and after receipt capture, checking one submission and redacted diagnostics.

## 4. Qualify on Omarchy

- [ ] 4.1 On an isolated physical host, record exact versions and demonstrate pairing and one signed read against a registered ExOS handler with no central connection.
- [ ] 4.2 Disconnect, reconnect and check the original stage without output replay. Revoke client and signing key independently and verify no further handler calls.
- [ ] 4.3 Repeat after reboot and a distribution update. Exercise compatible rollback and uninstall, recording trust removal and preservation of unrelated projects, credentials and journal history.
