# Omacus

A proposed Linux desktop app, CLI and headless gateway for working with [ExOS](https://github.com/upmaru/exos). The first release targets native Omarchy workstations on both x86-64 and ARM64.

The first goal is to pair a client and complete one signed read over a protected local socket using [Opsmaru Gateway](https://github.com/upmaru/opsmaru-gateway). The service should keep running when the desktop closes.

## Project status

There is no installable release yet. The first parts of the service and command, [local status](docs/status.md), a read-only [setup check](docs/setup-check.md), a [setup plan](docs/setup-plan.md) to review and [setup](docs/setup-apply.md) itself, can be built and tested from this repository. Follow [open proposals](https://github.com/upmaru/omacus/pulls) and [active changes](openspec/changes) for the rest.

## Development

Tools are pinned in [mise.toml](mise.toml). Run `mise trust && mise install` once, then

```sh
mise run check
```

## Working with OpenSpec

Start a `feature/*` branch from `develop`. With Node.js and OpenSpec installed at the versions in [mise.toml](mise.toml), run

```sh
openspec list
openspec validate --all --strict --no-interactive
```

Keep proposals separate from implementation. Include a proposal, design, capability deltas and a numbered task list. Open pull requests against `develop`.
