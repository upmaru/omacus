# Project instructions

## Git Flow

Use `develop` for integration and `main` for released history. Before creating a branch, check existing branches, open PRs and concurrent work for overlap. When updating an existing PR, keep its branch and base unless the user requests a change.

- For features, routine fixes, documentation and OpenSpec changes, create `feature/<description>` from the latest `develop`. Push the feature branch and target `develop` in the PR.
- Start `release/<version>` from `develop` and `hotfix/<description>` from `main`. Target `main` first, then bring the released changes back to `develop`.

Use these names even when an agent defaults to a prefix such as `codex/` or `pi/`. Include the branch and PR base in handoffs. Leave merges, release tags and publication of releases to the user unless explicitly authorized.
