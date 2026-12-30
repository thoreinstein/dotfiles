# Dotfiles

Personal dotfiles for macOS, managed with [Nix](https://nixos.org/), [nix-darwin](https://github.com/LnL7/nix-darwin), and [home-manager](https://github.com/nix-community/home-manager).

## Quick Install

Requires [Nix](https://nixos.org/download/) with flakes enabled.

```bash
git clone git@github.com:thoreinstein/dotfiles.git ~/src/thoreinstein/dotfiles
cd ~/src/thoreinstein/dotfiles
make bootstrap
```

`make bootstrap` is for the first switch only. It enables flakes for that one run, creates the vault directory, and runs the `darwin-rebuild` pinned in `flake.lock`. If activation stops on unrecognized files in `/etc` (the Nix installer writes `/etc/zshrc`, `/etc/bashrc` and `/etc/nix/nix.conf`), rename each to `<file>.before-nix-darwin` as the error says and run it again.

Subsequent rebuilds:

```bash
make switch    # Applies config (auto-detects hostname)
make build     # Build without applying
make update    # Update flake inputs
make check     # Run flake checks
make fmt       # Format nix files
make golden    # Regenerate tests/pi goldens (after pi settings changes)
```

## Setting Up a Mac

The full runbook is in the vault, and vaults don't sync between machines, so this is the version every Mac can read.

Before the first switch:

1. Check `brew list` on a Mac that already has Homebrew. `homebrew.onActivation.cleanup = "zap"` removes undeclared brews and casks, with their data. Declare or back up what you want to keep.
2. Make sure the Mac can reach GitHub over SSH. The clone below and the `thoreinstein-plugins` marketplace both use `git@github.com`.
3. Create this Mac's own vault: `mkdir -p ~/Documents/second_brain`. obsidian-mcp reads it, and on the work Mac the engram launchd agents write there. (`make bootstrap` does this for you.)

Apply the config:

4. On a new checkout, run the Quick Install commands (`make bootstrap`). On an existing one, run `git pull`, then `make switch`.

After the switch, in a new terminal:

5. Restore `~/.gitconfig.local` (git identity) and, on a work Mac, `~/.envrc.local` (work tokens, never commit). Run `direnv allow ~`, and import your GPG key.
6. Log in: `claude`, then `/login`.

Work machines also import `modules/home/work.nix`. That adds `gcloud auth login` and `gcloud auth application-default login`.

## Hosts

| Host | User | Description |
|------|------|-------------|
| `Jims-Mac-mini` | `myers` | Mac mini |
| `mac-1QFL40HG` | `jimmyers` | MacBook |
| `Jims-MacBook-Air` | `myers` | MacBook Air |
| `chicago` | `myers` | Gaming PC (NixOS) |

Adding a new host:

1. Add it to the `hosts` table in `flake.nix` and create `hosts/<hostname>.nix`. System-level (nix-darwin) config for one host goes in `hosts/darwin/<hostname>.nix`, which the flake picks up when it exists.
2. If it runs pi (imports `modules/home/work.nix`), run `make golden` to create its pi goldens in `tests/pi/<hostname>/`. Until they exist, `make check` fails.
3. On the new Mac, generate its sops key with `age-keygen -o ~/.config/sops/age/keys.txt`. Add the public key to `.sops.yaml`, then run `sops updatekeys sops/secrets.yaml` on a Mac that can already decrypt. Without this, the new host can't decrypt the shared secrets.

## Install chicago

This erases the 1TB Samsung 980 PRO. The 2TB WD (`/mnt/data`) is never touched; don't mount it during the install.

Turn off Secure Boot, then boot a current NixOS unstable installer USB in UEFI mode and get online. In a terminal:

1. Become root and find the Samsung. NVMe numbers can change between boots, so go by model, and stop unless this shows one 931.5G Samsung:

   ```bash
   sudo -i
   DISK=$(lsblk -dnpo NAME,MODEL | awk '/980 PRO/ {print $1}')
   lsblk -o NAME,SIZE,MODEL,LABEL "$DISK"
   ```

2. Erase and format it. **This can't be undone:**

   ```bash
   sgdisk --zap-all "$DISK"
   sgdisk -n1:0:+2G -t1:ef00 -n2:0:0 -t2:8300 "$DISK"
   partprobe "$DISK" && udevadm settle
   mkfs.fat -F 32 -n NIXBOOT "${DISK}p1"
   mkfs.ext4 -L nixos "${DISK}p2"
   udevadm settle
   ```

3. Mount it:

   ```bash
   mount /dev/disk/by-label/nixos /mnt
   mkdir /mnt/boot
   mount -o umask=0077 /dev/disk/by-label/NIXBOOT /mnt/boot
   ```

4. Install. The installer can't reach the private repos, so this uses the CI stubs for them. It asks for a root password at the end:

   ```bash
   git clone https://github.com/thoreinstein/dotfiles /root/dotfiles
   cd /root/dotfiles
   nixos-install --flake .#chicago \
     --override-input crate "path:$PWD/tests/stubs/private" \
     --override-input office-daemon "path:$PWD/tests/stubs/private" \
     --override-input workbench "path:$PWD/tests/stubs/private"
   ```

5. Set your password, or you can't log in. Then reboot:

   ```bash
   nixos-enter --root /mnt -c 'passwd myers'
   reboot
   ```

After the first boot:

6. Get GitHub SSH access working, clone this repo, and add the host's sops key (step 3 under Hosts). Do this before the next switch, which fails without the key.
7. Switch to the real private packages: `nixos-rebuild switch --sudo --flake .#chicago`.

The boot menu has a second entry, `cinnamon`, for games that won't run under Plasma's Wayland session.

## What's Included

| Tool | Description |
| ------ | ------------- |
| **Neovim** | Managed via [NixVim](https://github.com/nix-community/nixvim) — LSP, Treesitter, Telescope, conform |
| **Zsh** | Autosuggestions, syntax highlighting, cached completions |
| **Tmux** | Rose Pine theme, vim-tmux-navigator, nix-managed plugins |
| **Starship** | Minimal prompt with git status & cmd duration |
| **Git** | GPG signing, delta diffs, worktree aliases |
| **Ghostty** | Rose Pine theme, JetBrains Mono Nerd Font |
| **CLI Tools** | bat, eza, fd, ripgrep, fzf, atuin, zoxide, direnv |

## Structure

```
dotfiles/
├── flake.nix              # Flake entry point with mkDarwinHost helper
├── flake.lock
├── Makefile               # bootstrap, switch, build, check, fmt, update, golden
├── hosts/
│   ├── darwin/
│   │   └── Jims-Mac-mini.nix # Mac mini system config (AdGuard Home, power)
│   ├── Jims-Mac-mini.nix  # Mac mini overrides (officed, cloudflared, MCP HTTP agents)
│   ├── mac-1QFL40HG.nix   # MacBook overrides (omlx, imports work.nix)
│   └── Jims-MacBook-Air.nix # MacBook Air overrides (none yet)
├── modules/
│   ├── darwin/
│   │   ├── default.nix    # Users, fonts, nix settings
│   │   ├── adguardhome.nix # services.adguardhome (launchd daemon)
│   │   ├── homebrew.nix   # Casks managed by nix-darwin
│   │   ├── sops.nix       # System secrets in /run/secrets
│   │   └── system.nix     # macOS defaults (dock, keyboard, finder)
│   └── home/
│       ├── default.nix    # Home-manager entry point
│       ├── zsh.nix        # Shell config, aliases, completions
│       ├── tmux.nix       # Tmux config
│       ├── git.nix        # Git + delta
│       ├── starship.nix   # Prompt
│       ├── ghostty.nix    # Terminal
│       ├── bin.nix        # Custom scripts (ts, ghclone)
│       ├── engram-vault-sync.nix  # Engram vault sync launchd agents (work only)
│       ├── personal.nix   # Personal machines only (claude.ai Engram connector)
│       ├── claude.nix     # Claude Code
│       ├── mcp.nix        # MCP server files
│       ├── work.nix       # Work-only config, imported by the MacBook
│       ├── nixvim/        # Neovim config (16 modules)
│       │   ├── lsp.nix
│       │   ├── completion.nix
│       │   ├── formatting.nix
│       │   ├── treesitter.nix
│       │   └── ...
│       ├── pi/            # pi agent config, model helpers, guard hooks
│       └── ...            # atuin, bat, eza, fd, ripgrep, etc.
├── bat/                   # Bat themes (Rose Pine)
├── bin/                   # Custom shell scripts
└── tests/
    └── pi/                # pi config golden files (see tests/pi/README.md)
```

## Key Bindings

### Neovim

| Key | Action |
| ----- | -------- |
| `<Space>` | Leader key |
| `<leader>ff` | Find files |
| `<leader>fw` | Live grep |
| `<leader>fb` | Buffers |
| `gd` | Go to definition |
| `gr` | References |
| `<leader>ca` | Code action |
| `<leader>cr` | Rename |
| `<leader>rf` | Format buffer |
| `<leader>rt` | Toggle format on save |
| `S-h` / `S-l` | Previous/Next buffer |

### Tmux

| Key | Action |
| ----- | -------- |
| `C-Space` | Prefix |
| `<prefix>f` | Tmux session switcher (ts) |
| `<prefix>\|` | Split vertical |
| `<prefix>-` | Split horizontal |
| `C-h/j/k/l` | Navigate panes (vim-style) |
| `Cmd-1..9` | Switch windows (Ghostty sends `M-1..9`; AeroSpace owns `Alt`) |

## Git Workflow

Identity is stored in `~/.gitconfig.local` (not tracked):

```gitconfig
[user]
  name = Your Name
  email = your@email.com
  signingkey = 0xYOURKEYID
```

Useful aliases:

```bash
git wl          # List worktrees
git wa <new> <base> # Add worktree <new> branched from origin/<base>
git pr <number> # Checkout PR in worktree
git l           # Pretty log
git s           # Short status
```

## Custom Scripts

### `ts` - Tmux Session Switcher

Fuzzy-find and switch between git repos as tmux sessions:

```bash
ts              # Interactive picker
<prefix>f       # From within tmux
```

### `ghclone` - GitHub Clone Helper

Clone repos into organized directory structure:

```bash
ghclone https://github.com/user/repo
# Clones to ~/src/user/repo
```

## Troubleshooting

### Rebuild fails

```bash
make build    # Build without switching to see errors
```

### GPG signing fails

```bash
gpgconf --kill gpg-agent && gpg-agent --daemon
```

### Tmux plugins not loading

Plugins are nix-managed; `make switch` rebuilds them. Check `tmux show -g @plugin`
or rebuild with `make build` to surface errors.
