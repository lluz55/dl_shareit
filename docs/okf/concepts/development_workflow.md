---
type: Concept
title: "Development workflow"
description: "Nix environment, CLI vs Flutter front-ends, and version/tag alignment discipline."
tags: [nix, workflow, cli]
related: [transfer_protocol]
timestamp: 2026-07-04T00:00:00Z
---

## What It Is

Everything runs through Nix flakes; the Android SDK comes from
`github:tadfisher/android-nixpkgs/stable` rather than a manually-installed SDK.

## Comandos

```bash
nix develop -c flutter analyze
nix develop -c flutter test
nix develop -c flutter build linux
nix develop -c dart run bin/dl_shareit_cli.dart scan
nix develop -c dart run bin/dl_shareit_cli.dart info
nix develop -c dart run bin/dl_shareit_cli.dart send <target> <files...>
nix develop -c dart run bin/dl_shareit_cli.dart receive
```

## Agent Traps

- Installing anything globally (`apt`, `pip install`, `npm install -g`) instead of
  declaring it in `flake.nix` — this repo's `AGENTS.md` treats that as a hard rule.
- Hand-editing `flake.lock` — use `nix flake update` or
  `nix flake lock --update-input <input>`.
- Bumping the app version (`pubspec.yaml`) without also creating a matching `vX.Y.Z`
  git tag in the same change — this repo enforces the two stay identical; see
  `AGENTS.md` "Versionamento sincronizado" for the exact release sequence.
- Testing a protocol change against only one front-end — since the CLI
  (`bin/dl_shareit_cli.dart`) and the Flutter app share `lib/services/`, a change
  should be exercised from both `send`/`receive` CLI commands and the Flutter UI
  before being considered done.

## References

- [[transfer_protocol]]
- `AGENTS.md` for the full Nix/versioning contract
