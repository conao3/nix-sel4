# AGENTS.md

A Nix library flake that builds seL4 Microkit systems. `README.md` is the user-facing specification; keep it in step with the code.

## Layout

- `flake.nix`: overlay, packages, apps, template, checks and development shell
- `lib/`: `buildProtectionDomain`, `buildSystem`, `mkSystemDescription` and the board table
- `pkgs/microkit-sdk.nix`: the official pre-built SDK
- `pkgs/update.sh`: updates the SDK version, its hashes and the version in `README.md`
- `pkgs/microkit-release-keys.asc`: public keys allowed to sign an SDK release
- `examples/`: systems booted by the checks
- `templates/default/`: the `nix flake init` template, booted by the checks
- `tests/system-description.nix`: evaluation and rendering tests

## Commands

```sh
git ls-files -z '*.nix' | xargs -0 nix fmt --            # format
git ls-files -z '*.nix' | xargs -0 nix fmt -- --check    # what CI runs
nix flake check -L                                       # tests and QEMU boots
nix flake check --no-build --all-systems                 # evaluate every platform
```

Nix ignores untracked files in a Git checkout. Run `git add -N <path>` on a new file before evaluating.

## Conventions

- Keep `nixpkgs` as the only flake input. Consumers inherit every input of a library flake, so `flake-parts` and `treefmt-nix` stay out.
- The product name in prose is `sel4`. Use `nix-sel4` for repository references and as the prefix of error messages.
- Report invalid input with `lib.throwIf` during evaluation, and add a negative case to `tests/system-description.nix`.
- `mkSystemDescription` rejects unknown attributes. A new attribute needs an entry in the allowed list, validation, rendering, a test and a row in the `README.md` table.
- `lib/boards.nix` lists every board in the SDK; the `boards-sync` check compares the two. x86-64 boards are listed but out of scope.

## Updating the SDK

Run `pkgs/update.sh` (needs `curl`, `jq`, `gpg` and `nix`). It stops when a release is not signed by a pinned key. Release managers rotate, so a new signer is expected from time to time: confirm the key with upstream, then add it to `pkgs/microkit-release-keys.asc`.

## GitHub Actions

Workflows refer to actions by tag, and `.github/workflows/actions.lock` pins the commits. After changing an action, run `gh actions-lock`; do not edit the lock file by hand.
