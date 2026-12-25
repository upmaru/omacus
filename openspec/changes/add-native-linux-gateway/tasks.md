## 1. Plan and provision the host

Task 1.1 is described in [docs/setup-check.md](../../../docs/setup-check.md). [CI run 51750028267](https://github.com/upmaru/omacus/actions/runs/51750028267) compares the snapshots on x86-64 and ARM64 with invented hosts. Running the check on isolated hosts is part of task 4.1.

Task 1.2 is described in [docs/setup-plan.md](../../../docs/setup-plan.md). [CI run 51752877330](https://github.com/upmaru/omacus/actions/runs/51752877330) covers approval, cancellation and stale plans on x86-64 and ARM64 with invented hosts.

Task 1.3 is split. Its first part, applying a plan and undoing it, is described in [docs/setup-apply.md](../../../docs/setup-apply.md). [CI run 51759990489](https://github.com/upmaru/omacus/actions/runs/51759990489) covers it on x86-64 and ARM64 with invented hosts and a stand-in for systemd. The second part runs the unit under a real systemd. [CI run 51761032000](https://github.com/upmaru/omacus/actions/runs/51761032000) covers its account, directories, hardening, restart and stop on x86-64 and ARM64. The runners are Ubuntu with systemd 255, so this is no evidence for Omarchy, and they were not restarted. The third part is the separate question whether Incus may be asked for projects without instances, described in [docs/setup-apply.md](../../../docs/setup-apply.md#asking-incus). [CI run 51764325795](https://github.com/upmaru/omacus/actions/runs/51764325795) covers it on x86-64 and ARM64 with an invented Incus. No real Incus has been asked. Still open are the points that task 1.2 left, below.

Task 1.2 leaves these points to task 1.3:

- Removing Omacus keeps `/var/lib/omacus`, but a plan refuses a state directory that exists already. Setting up again after such a removal needs its own rule. **Proposed, not decided:** removal gives the directory to root with mode 0700 and notes that in the record. A later plan lists it for reuse only if it still matches the record, and setup asks about it separately before the new account gets it. Until this is decided, setup keeps refusing.
- An approval shows which plan was agreed to. It is no proof that a person typed it.
- This change chose the package path, the unit path, the hardening options and the state directory. The unit works with them under systemd 255 in CI, but has not run on Omarchy.

Task 1.4 is described in [docs/installation-key.md](../../../docs/installation-key.md). [CI run 51772024955](https://github.com/upmaru/omacus/actions/runs/51772024955) covers access, restarts, kills and damage with separate accounts on x86-64 and ARM64, and the key with the real unit under systemd 255. Still open are:

- Denial without grants. That needs the adapter from task 3.1 and an ExOS that trusts the key.
- An ExOS that has loaded the public part. The tests only apply its rules.
- Whether a later installation may use a key that a removed one left. That is part of the undecided rule for kept data above.

Task 1.6: each CI run builds the service and the command on x86-64 and on ARM64 from the same commit, and runs the automated tests on both. `test/architecture.sh` checks that everything in a release is for the architecture it names, and that a build for the other one is [refused](../../../docs/setup-check.md#the-wrong-build) before anything changes. The other build in that test is a changed copy of the right one. [CI run 51774404575](https://github.com/upmaru/omacus/actions/runs/51774404575) passes on both. Choosing the matching build and releasing both together is still open, because it needs published packages from task 1.5.

Task 1.5 is described in [docs/packages.md](../../../docs/packages.md). The definitions of both packages, the check before packaging and their tests are done with an invented desktop. [CI run 51824285445](https://github.com/upmaru/omacus/actions/runs/51824285445) passes on x86-64 and ARM64. **The names, the common version, `omacus-owner` and a separate package for shell integration are proposed, not decided.** Still open are:

- The first reviewed desktop build for x86-64 and for ARM64. There is no pin for either yet, and without one no desktop package can be built. The libraries of the real ARM64 candidate have not been compared with the allowed list.
- Installation on Omarchy, which is part of tasks 4.1 to 4.5.
- The licenses of Omacus and the desktop app, and the texts for what is built into both.

Task 1.7 is described in [docs/packages.md](../../../docs/packages.md#the-bar-widget). [CI run 51856977580](https://github.com/upmaru/omacus/actions/runs/51856977580) at `c38978bd` runs the widget in the bar of Omarchy 4.6.3 on x86-64, and checks the files of the package on x86-64 and ARM64. It does not cover a bar that offers no service, which `test/shell.sh` has checked since then. The desktop, the command and the mouse in that test are invented, and there is no Hyprland. A real desktop is part of task 4.4.

- [x] 1.1 Document the isolated x86-64 and ARM64 Omarchy baselines and build a read-only preflight. Compare before and after snapshots for supported and missing prerequisites.
- [x] 1.2 Render an owner-reviewed setup plan with resource ownership and revalidation. Test cancellation and stale target rejection with zero mutations.
- [ ] 1.3 Provision the approved service identity, protected directories and systemd unit. Inject failure at each step and verify owned changes unwind without disturbing unrelated infrastructure. Before the final approval, ask the owner separately whether setup may query Incus for projects without instances, because connecting can start its daemon, and show the answer with the plan.
- [ ] 1.4 Provision an installation key and document public trust setup and separate grants. Test service-only key access, restart and denial without grants.
- [ ] 1.5 Define separate Arch desktop and optional shell packages for x86-64 and ARM64. Check each pinned archive digest, resources, target, runtime libraries and owner contract. Exercise rejection cases and prove a headless install pulls no desktop dependencies.
- [ ] 1.6 Build the service and CLI for x86-64 and ARM64 from one revision. Run the automated tests on both and verify setup refuses a build for the wrong architecture before changing the host.
- [x] 1.7 Build the optional package `omacus-shell` with the bar widget and the example shortcut, as described in [design decision 6](design.md#the-bar-widget). Run it in the real Omarchy bar in a private namespace with an invented command. Test every state, commands that hang, fail or print too much, a missing command, quick clicks, removal during a call, several monitors, light and dark themes, and the files of the package. Trying it on a real desktop is part of task 4.4.

## 2. Separate owner and agent access

Tasks 2.1 and 2.2 follow [design decision 7](design.md#7-pair-an-agent-as-root). Two parts of it wait for the maintainer's decision: that pairing needs `sudo`, and that a credential works until it is removed. Neither task starts before that. The owner contract stays at version 1.

- [ ] 2.1 Implement the owner CLI for target inspection, pairing, revocation and health. Add, list and remove clients as root on a socket of their own, and store them as the design says. Verify peer checks, denial of owner operations to agent credentials, a damaged file, the way out of one, a full disk, and a kill at every point of a change. Document pairing and that way out, and what pairing cannot prevent: an agent that can become root, and two agents under one account.
- [ ] 2.2 Add single-use pairing with `omacus pair` and scoped client records. Test every refusal in the specification, two exchanges at once, unsafe credential files, revocation during a call and two-client isolation with a fixture adapter. Search output, logs, arguments and environments for codes and credentials.
- [ ] 2.3 Qualify the pinned `upmaru/opsmaru-desktop` status client against owner socket fixtures. Test wrong peer, version mismatch, stale replies and disconnection. Close the view mid-request and verify service and CLI continuity without a central session.

## 3. Connect the native gateway

- [ ] 3.1 Pin a compatible opsmaru-gateway revision and implement the private socket adapter. Test unsafe parents, wrong peer, missing socket and lack of Incus administration access.
- [ ] 3.2 Expose search and execute on one authenticated MCP connection, which an agent starts with `omacus mcp`. Test an authorized read, target substitution and rejection of a cached selection after revocation.
- [ ] 3.3 Persist dispatch bindings and recover known receipts. Test restart and lost replies before and after receipt capture, checking one submission and redacted diagnostics.

## 4. Qualify on Omarchy

Complete each task on x86-64 and on ARM64, and record the evidence separately.

- [ ] 4.1 On an isolated physical host of each architecture, record exact versions and demonstrate pairing and one signed read against a registered ExOS handler with no central connection.
- [ ] 4.2 Disconnect, reconnect and check the original stage without output replay. Revoke client and signing key independently and verify no further handler calls.
- [ ] 4.3 Repeat after reboot and a distribution update. Exercise compatible rollback and uninstall, recording trust removal and preservation of unrelated projects, credentials and journal history.
- [ ] 4.4 Record the desktop and service versions on x86-64 and ARM64 Omarchy. Exercise native Wayland without XWayland, keyboard navigation, Orca and theme fallback. Repeat with optional shell integration. Remove the desktop during a read and verify CLI recovery and unchanged service trust.
- [ ] 4.5 Test package manager upgrade and rollback of a compatible pair and refusal of an incompatible combination. Keep package evidence separate from publishing a release.
