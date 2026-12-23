# Omacus

A proposed Linux desktop app, CLI and headless gateway for working with [ExOS](https://github.com/upmaru/exos). The first release targets native Omarchy workstations on both x86-64 and ARM64.

The first goal is to pair a client and complete one signed read over a protected local socket using [Opsmaru Gateway](https://github.com/upmaru/opsmaru-gateway). The service should keep running when the desktop closes.

## Project status

Planning only. Follow [open proposals](https://github.com/upmaru/omacus/pulls) and [active changes](openspec/changes). There is no installable release yet.

## Working with OpenSpec

Start a `feature/*` branch from `develop`. With Node.js and OpenSpec installed at the versions in [mise.toml](mise.toml), run

```sh
openspec list
openspec validate --all --strict --no-interactive
```

Keep proposals separate from implementation. Include a proposal, design, capability deltas and a numbered task list. Open pull requests against `develop`.
