# Arch packages

**Nothing is published yet, and there is no reviewed desktop build.** The definitions in [`packaging`](../packaging) are tested with an invented desktop. They have not been installed on Omarchy.

| Package | For | Contains |
| --- | --- | --- |
| `omacus` | x86-64, ARM64 | The service and the command in `/usr/lib/omacus`, and the link `/usr/bin/omacus` |
| `omacus-desktop` | x86-64, ARM64 | The optional desktop as `/usr/bin/omacus-desktop`, its menu entry, icon, license texts and pin |
| `omacus-shell` | any | An optional widget for the Omarchy bar and an example of a shortcut, in `/usr/share/omacus-shell` |

`omacus` needs no graphics library and never depends on the desktop.

## What installing does

It only adds the files above. No package has an install script. No account, configuration or trust is created, and no service starts. [Setup](setup-apply.md) does that after the owner has approved it.

**The package contains an Erlang cookie**, `releases/COOKIE`, that every account can read and that is the same in each installation. It opens nothing, because the release always turns the connection to other Erlang nodes off, whatever the environment says. `test/packages.sh` checks that the packaged service listens on no network port.

**The systemd unit is not a file in the package.** Setup writes it, because its text depends on the router's group. Setup also refuses a computer that already has an `omacus.service` in any directory of systemd, so a packaged unit would block it.

- **Removing `omacus-desktop`** leaves the service running, with the command and all data.
- **Removing `omacus`** leaves everything that setup and the service made: the account, `/etc/omacus`, `/var/lib/omacus` with its key, the record and the unit. Stop the service first with `systemctl disable --now omacus`. Otherwise the unit stays enabled without its program.
- **Removing `omacus-shell`** leaves the owner's own configuration alone. Turn the widget off first, as its [README](../packaging/omacus-shell/README.md#turn-it-off) says. Otherwise a link to nothing stays in the home directory.
- **Upgrading `omacus`** does not restart the service. Run `systemctl restart omacus` right after. Until then the old service can load parts of the new version.

## Build them

This needs an ordinary account, Python, `makepkg` with `fakeroot` and `bsdtar`, and `readelf`. It installs nothing. Build the release on the architecture that the package is for.

```sh
MIX_ENV=prod mix release
packaging/build.py OUTPUT --release _build/prod/rel/omacusd --desktop ARCHIVE MANIFEST
```

This always builds `omacus-shell` too. Use `--headless-only` in place of `--desktop` where there is no desktop build. If the last packages have a desktop, that is refused.

The packages are built and checked in a new directory. Then they get their place in `OUTPUT/ARCHITECTURE/VERSION`, and the link `current` is moved to them in one step. If anything fails before that, `current` still names the last packages, and their files are unchanged. Older versions stay for a rollback and are never replaced. Only one build at a time can use the same directory. To package the same version again, raise `RELEASE_NUMBER` in `build.py`. A build that is killed can leave a directory `.new-…`, which can be deleted.

If a build is stopped in its last moment, `OUTPUT/ARCHITECTURE/VERSION` can exist while `current` still names the last pair. The next build then refuses that version as existing already. Nothing uses the directory yet, so check that `current` names another one, delete it and build again.

makepkg records the path of the build directory and the names of all installed packages in each package. So build what will be published on a computer that has no private names in either.

## Which desktop works with which service

All packages have the version of Omacus, because they are reviewed and tested together. The version of the desktop app itself is in the pin.

What decides is the [owner protocol](status.md). `omacus` provides `omacus-owner=1`. `omacus-desktop` conflicts with any other version of it, so pacman refuses a pair that cannot work together. It is not a dependency, because removing the desktop with its dependencies could then remove the service too. Omarchy's own command for removing packages does that, with `pacman -Rns --noconfirm`.

## The bar widget

Its [README](../packaging/omacus-shell/README.md) says how to turn it on and off, what each word means and when it asks. The reasons are in [design decision 6](../openspec/changes/add-native-linux-gateway/design.md#the-bar-widget).

- It is a plugin in the format of Omarchy 4.6, with a `service` that asks and a `bar-widget` that shows the answer.
- It depends on `omarchy`, and only suggests the other two packages. The reason is the same as above: removing the widget with its dependencies must not remove the service. No other package needs it.
- `Status.js` repeats the exit codes of `omacus status`. A test compares them with the command.
- The words are repeated from the [Now screen](https://github.com/upmaru/opsmaru-desktop/blob/abf39d7f0edb2b26d36ff428f3a13742853f9588/docs/overview.md#now-on-omacus) of the desktop app at `abf39d7`. **Nothing compares them automatically**, so change both together.

## The pin

Each architecture has a pin of its own, `packaging/omacus-desktop/pins/x86_64.json` and `pins/aarch64.json`. In the package it is `/usr/share/omacus-desktop/pin.json`.

**Gap: neither exists yet.** Without a pin, no desktop package can be built for that architecture. The other one is not affected, and neither are the packages of the service and the widget. Each first pin needs its own review, and is never made from the files that it is there to check.

| Field | Meaning |
| --- | --- |
| `version`, `revision`, `target` | The version, full Git revision and target of [the desktop app](https://github.com/upmaru/opsmaru-desktop) |
| `sha256`, `manifest_sha256` | The digests of the archive and its manifest, from a trusted build of that revision |
| `protocol` | `omacus-owner-v1` |
| `libraries` | Every library that the manifest names |
| `resources` | The name of every file that the manifest lists in the program |

To add or change it:

1. Take the archive and the manifest from a trusted CI build of a merged revision of the desktop app.
2. Review the revision, and compare both digests with the record of that build.
3. Compare the three texts in `packaging/omacus-desktop/licenses` with those of that revision.
4. Compare the libraries that the manifest names with those that `build.py` allows, which has the Arch package of each. A new one needs a reason there.
5. Change the pin in a pull request that names the build.

**The libraries of the real ARM64 candidate have not been looked at.** The desktop app has built one in its CI since [`eab6a22`](https://github.com/upmaru/opsmaru-desktop/commit/eab6a22a799089547fd102a9d2098724d42b766c), with the same platform, protocol and archive format as for x86-64. So step 4 is due when its pin is reviewed. The same step must confirm that Arch Linux ARM has packages that provide them.

The current texts are from revision [`835892a`](https://github.com/upmaru/opsmaru-desktop/tree/835892a63ee8fcd4d6f84072c1be0c8909233381/crates/workspace-ui/assets).

## What is checked

In this order, for the desktop:

1. The digests of the archive and the manifest, before anything in them is read.
2. The target, revision, version and platform. A pin for another architecture is refused before the digests.
3. That the archive is exactly one plain file, byte for byte. Extra entries, links, and other paths, modes or owners are refused.
4. Every file in the program that the manifest lists. A missing, damaged or unlisted one is named.
5. The libraries of the manifest against the pin and the allowed list, and the protocol.
6. The program itself: its architecture, and that it links to no library that is not listed.

For the service, every program in the release must be for the architecture that the release names, and may link only to allowed libraries. No graphics library is among them.

At the end, all finished packages are read again and compared with what went into them. A file that is missing, changed or does not belong there, an install script, another owner or another mode stops the build.

## Tests

| Test | Covers |
| --- | --- |
| `test/packages.py` | Every refusal above, with invented archives. Each time the last pair must be unchanged, also after a build was killed |
| `test/packages.sh` | Installing and removing with pacman in a private directory: files, owners and modes, a plan that recognizes the package, a running service while the desktop or the widget is removed, kept data, and incompatible pairs |
| `test/shell.sh` | The widget in the real bar of Omarchy, with an invented command: every state in a dark and a light theme, commands that hang, fail, flood or are missing, the pointer, two monitors, a bar at the side, sleep, a locked session, and turning it off during a call |
| `test/dependencies.sh` | That the service brings no graphics library or desktop through any dependency, with the real package lists of Arch for x86-64 |

`test/shell.sh` runs in a headless compositor in a private namespace, with its own home, processes and network. It leaves the desktop of whoever runs it alone, and takes pictures if it gets the name of a new directory. There is no Hyprland, so the test only sees which window the widget asks for, and does not try the shortcut. In CI it runs on x86-64, in an Arch container with the shell of Omarchy 4.6.3. [CI run 51856977580](https://github.com/upmaru/omacus/actions/runs/51856977580) at `c38978bd` is the first with the finished widget.

In `test/packages.sh`, empty packages stand in for those of the distribution. The invented desktop is for the architecture of the computer that runs the tests, so CI covers both.

[CI run 51824285445](https://github.com/upmaru/omacus/actions/runs/51824285445) passes on both architectures. The service needs the same libraries on each. [Arch Linux ARM](https://archlinuxarm.org/packages) lists packages with the same names that provide them, which was looked up by hand on 26 December 2026. Its dependencies behind those are not checked.

A release needs the OpenSSL that it was built with. The ones from the Ubuntu runners need version 3, which Arch has in the package `openssl-3`.

## Proposed, not decided

- The names `omacus`, `omacus-desktop` and `omacus-shell`, and `omacus-desktop` for the program.
- One version for all packages, and compatibility through `omacus-owner`.

## Still open

- The first reviewed desktop build and its pin, for each architecture.
- Installing, upgrading and rolling back on Omarchy, on both architectures.
- The widget and the shortcut on a real desktop with Hyprland, a pointer and a screen reader.
- **Licenses.** Omacus and the desktop app have none yet, so no package names one. The texts for what is built into them are missing too: Erlang, Elixir and Teals in the service, and the Rust libraries in the desktop.
- pacman counts `0.1.0_dev` as newer than `0.1.0`. A development version must never be published.
