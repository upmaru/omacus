Tasks 1 to 3 use fixtures. Only task 4 is evidence for an installed service.

Fixture results are described in [docs/status.md](../../../docs/status.md#checks). [CI run 51746172118](https://github.com/upmaru/omacus/actions/runs/51746172118) covers 1.2, and 2.2 on x86-64 and ARM64. The samples were merged in [`596cb97f87c7df87d3618232706f31fe736eae5a8942e5e6e98f92528ed43e0f`](https://github.com/upmaru/omacus/tree/596cb97f87c7df87d3618232706f31fe736eae5a8942e5e6e98f92528ed43e0f/contracts/owner/v1), the revision for `upmaru/opsmaru-desktop` to pin.

## 1. Publish the contract

- [x] 1.1 Copy the approved [samples](samples/README.md) to `contracts/owner/v1/` with a short introduction that links the requirements. Record the revision for `upmaru/opsmaru-desktop` to pin in its task 3.2.
- [x] 1.2 Check in CI that every sample follows the message rules and every rejected line breaks one. Show that a changed sample fails the check.

## 2. Serve status

- [x] 2.1 Publish the socket from the service. Test the order of bind, listen and rename, a leftover `owner.sock.new`, a restart, and a service without a target.
- [x] 2.2 Check the owner's user ID on x86-64 and ARM64. Test the owner, another account and root, and verify that a refused connection learns nothing else.
- [x] 2.3 Send the greeting, status and errors. Replay the samples and test the size, time and connection limits, a slow reader and two clients at once.
- [x] 2.4 Derive health from the pinned router socket. With a fixture router, test the first check, success, a missing socket, a wrong peer, a check that hangs, and recovery.

## 3. Read status

- [x] 3.1 Add `omacus status` with readable and JSON output and a distinct exit code for each condition in [design decision 6](design.md#6-what-a-client-reports). Test each one against a fixture service. This covers the target and health part of `add-native-linux-gateway` task 2.1.
- [ ] 3.2 Run the CLI and a pinned desktop candidate against the same service fixture and compare what they report. Record both revisions. This supplies fixtures for `add-native-linux-gateway` task 2.3.

## 4. Check an installed service

- [ ] 4.1 On isolated x86-64 and ARM64 Omarchy hosts, record what the CLI and desktop show while the service starts, runs, freezes, restarts and stops, and while the router is lost and restored. Repeat the owner check from a second account. Keep the evidence for each architecture separate.
