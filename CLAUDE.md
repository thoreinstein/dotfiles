# Dotfiles — Agent Notes

Personal macOS dotfiles: **nix-darwin + home-manager**, flake-based. See `README.md` for user-facing install, keybinds, and troubleshooting — this file is orientation for agents.

## Commands

Run from repo root. Hostname auto-detected via `scutil --get LocalHostName`.

```bash
make bootstrap # first switch on a fresh Mac (no darwin-rebuild, flakes off yet)
make check    # nix flake check — run this before switch
make build    # darwin-rebuild build (no apply) — use to surface errors
make switch   # sudo darwin-rebuild switch — applies config
make fmt      # nix fmt (nixpkgs-fmt)
make update   # nix flake update
make golden   # regenerate tests/pi goldens
```

Verification loop for any change: `make check` → `make build` → `make switch`.

## Architecture

- `flake.nix` — single entry point. `hosts` table feeds `mkDarwinHost` and the `pi-config` check; three hosts today (`Jims-Mac-mini` / user `myers`, `mac-1QFL40HG` / user `jimmyers`, `Jims-MacBook-Air` / user `myers`), all `aarch64-darwin`. `nixosConfigurations.chicago` (user `myers`, `x86_64-linux`) is the gaming PC.
- `modules/darwin/` — shared system config (users, fonts, nix settings, `homebrew.nix`, macOS defaults in `system.nix`).
- `modules/home/` — shared home-manager config (zsh, tmux, git, starship, ghostty, CLI tools, `bin.nix`).
- `modules/home/darwin.nix` — Mac-only home config (Raycast, launchd agents, Homebrew paths, pinentry_mac), imported by `mkDarwinHost`. Keep `modules/home/default.nix` and its imports portable: they must evaluate on Linux.
- `modules/home/linux.nix` — the Linux counterpart (Obsidian, pinentry-qt, git credentials), imported by `chicago`.
- `modules/home/nixvim/` — Neovim config split across 16 submodules (lsp, completion, formatting, treesitter, keymaps, ui, …). Add Neovim features here, not in a monolith.
- `modules/home/work.nix` — everything work-only (pi, Polaris, work MCP servers and plugins, gcloud, k9s, gauth). Personal config goes in shared modules; work config goes here, with no host flags.
- `modules/home/personal.nix` — personal machines only: the claude.ai Engram connector's permissions. Everything for the local engram is in `work.nix`, except the Homebrew formula in `hosts/darwin/mac-1QFL40HG.nix`.
- `hosts/<hostname>.nix` — per-host home-manager overrides. `mac-1QFL40HG.nix` carries `omlx` and imports `work.nix`.
- `hosts/darwin/<hostname>.nix` — optional per-host nix-darwin config, imported by `mkDarwinHost` when present. `Jims-Mac-mini.nix` enables AdGuard Home (`modules/darwin/adguardhome.nix`, a launchd root daemon; web password hash from the sops secret `adguard_password_hash`) and never-sleep power settings.
- `hosts/nixos/chicago.nix` — the gaming PC's NixOS config: Plasma on Wayland, Steam, and a `cinnamon` specialisation (Cinnamon on X11) as a second boot entry. `chicago-hardware.nix` has its disks, boot loader and CPU settings.
- `bin/` — custom scripts (`ts`, `ghclone`) wired in via `modules/home/bin.nix`.
- `tests/` — golden files asserted by `flake.checks`, e.g. `tests/pi/` for
  `checks.aarch64-darwin.pi-config`. Enforced by local `make check` and the macOS CI job; see each
  subdirectory's README for what it covers.

## Conventions & Gotchas

- **Formatter is `nixpkgs-fmt`** (set in `flake.nix` `formatter`). Don't swap for alejandra/nixfmt.
- **Pre-commit hooks** run via `nix flake check`: `nixpkgs-fmt`, `statix`, `deadnix`, `shellcheck`, and `actionlint`. CI (`.github/workflows/check.yml`) runs `tests/ci.sh` on every pull request and on push to `main`, once on Linux and once on macOS. Linux runs the checks for `x86_64-linux`, including `chicago`, which builds that whole system, its home included. macOS runs the `aarch64-darwin` checks, `pi-config` included, and builds every host. CI can't fetch the private inputs (`crate`, `office-daemon`, `workbench`), so it swaps in `tests/stubs/private`: a new package used from any of them needs a stub there.
- **direnv**: `.envrc` is globally gitignored, so it isn't in the repo; a local one with `use flake` (or `nix develop`) loads the devShell (deadnix, jq, nixpkgs-fmt, prettier, shellcheck, statix).
- **Two usernames**: `myers` on Mac mini, `jimmyers` on MacBook. Any path like `/Users/<user>` must respect the active host.
- **Git identity** lives in `~/.gitconfig.local` (untracked); GPG signing is enabled in `git.nix`.
- **Indent**: 2 spaces everywhere (`.editorconfig`). Lua uses `stylua.toml` (120-char, double quotes, spaces).
- **Changing pi settings** (`modules/home/pi/`, `hosts/*.nix`'s `programs.pi-coding-agent`)
  requires regenerating `tests/pi/*` or `make check` fails with `FAIL <host> settings` /
  `models` / `AGENTS.md`. Regenerate with `make golden` (see `tests/pi/README.md`).

## Most-touched files

`flake.nix` · `modules/home/default.nix` · `modules/home/<tool>.nix` · `modules/home/nixvim/*.nix` · `hosts/<hostname>.nix`
