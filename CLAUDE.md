# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

This is a NixOS configuration repository using **flake-parts** + **import-tree** (dendritic pattern). Each feature/program lives in a single file under `modules/packages/<aspect>/` covering both NixOS system config and home-manager config. Auto-discovery via `import-tree` removes manual import wiring.

Desktop systems use the Niri window manager by default; Umbriel is an alternative (`dotfiles.windowManager.type`).

## Build Commands

### Building NixOS System Configuration
```bash
# Using the build script (recommended)
./build.sh [--local-secrets] [--local-private] [flake-name] [nix|boot|test|vm] [optional-label]

# Examples:
./build.sh mainpc nix          # Build and switch NixOS config for mainpc
./build.sh mainpc boot         # Build, activate on next boot
./build.sh mainpc vm           # Build a VM for testing
./build.sh --local-secrets mainpc test  # Use ~/nix-secrets as on disk (uncommitted edits), no lock bump
./build.sh --local-private mainpc test  # Use the ./nix-private submodule checkout as on disk

# Manual commands (from project root, no sudo — nh elevates itself):
nh os switch . -H mainpc
nh os switch . -H nucserver -a   # show diff, ask before activating
```

`build.sh` wraps [nh](https://github.com/nix-community/nh) (enabled on all hosts by `modules/packages/nh/nh.nix`, incl. weekly `nh clean`). See `docs/nh.md`.

### Deploying Remote Machines (deploy-rs)

Remote servers (evo, nucserver, vps) are deployed from mainpc with `./deploy.sh`, which builds the closure, signs it with mainpc's nix signing key (`sudo nix store sign`), then runs deploy-rs. Don't call bare `deploy`: it skips signing, so targets can reject the paths.

deploy-rs logs in as the `deploy` system user (`dotfiles.deploy.target.user`, keys = `ssh.authorizedKeys`, on evo/nucserver only `from` mainpc's IP); only that user has the passwordless activation sudo rules, the main user keeps password sudo. sshd is key-only on every host (`modules/packages/ssh/ssh.nix`).

```bash
./deploy.sh .#evo          # Deploy evo
./deploy.sh .#nucserver    # Deploy nucserver
./deploy.sh .#vps          # Deploy vps (public IP from private.nix)
./deploy.sh --safe .#evo   # Cap build parallelism for RAM-heavy from-source builds
./deploy.sh all            # All deploy nodes: build together, sign, deploy one by one, stop at first failure
./deploy.sh --local-private .#nucserver  # Use the ./nix-private checkout as on disk (also --local-secrets), no lock bump
```

Container image releases: hosts with `oci-containers` run `container-update-notify.timer` daily (`modules/packages/container-updates/`), which posts each new release once to Discord (webhook: shared sops secret `container-updates-discord-webhook`): newer version tags of the same shape for pinned tags (`ee-1.24.0` -> `ee-1.29.1`, via `./image-updates.sh`), new digests for `latest`. Update a `latest` container from a shell: `ssh -t <host> sudo container-update <name>` (or `--all`; no args lists them). Run the release check by hand with `./image-updates.sh vps` or `./image-updates.sh --image docker.io/traefik:v3.7.13`.

To add a machine as a deploy target, set `dotfiles.deploy.target.enable = true` in its options.nix. The hostname is auto-derived from `dotfiles.network.staticIP` or `dotfiles.network.hostname`; set `dotfiles.deploy.target.hostname` explicitly if neither is set.

SSH port: `ssh.port` in private.nix → `dotfiles.services.ssh.port` (sshd, firewall, fail2ban, deploy-rs `sshOpts`, ssh client `Port` + `HostKeyAlias` for the servers). Port change: set `dotfiles.services.ssh.keepPort22 = true` (default false) and deploy first, so 22 stays open too; deploy.sh falls back to 22 when a host doesn't answer on the new port yet. Drop it only after every server answers on the new port.

The `deploy` binary (called by `deploy.sh`) is installed on mainpc via `dotfiles.deploy.deployer.installTool = true`.

First deploy after switching to the `deploy` user: hosts don't have that user yet, so bootstrap each host once with `./deploy.sh .#<host> --ssh-user simon --magic-rollback false` (extra args go to deploy-rs). simon's old NOPASSWD rules still apply on the old generation; magic rollback's confirm would fail, since the new generation has no NOPASSWD for simon. Before that: simon's key login must work (sshd is key-only), simon needs a password on hosts without `hashedPasswordFile` (evo) for sudo, and mainpc must connect from `private.hosts.mainpc` (`from=` restriction on evo/nucserver). Afterwards plain `./deploy.sh` works.

### On-host pull + switch (pull-switch)

For testing a branch without deploy-rs (e.g. from the aarch64 MacBook or a phone): `ssh evo pull-switch [-a switch|test|boot] [-r repo] [branch]` (default `main`, `-s` = status/log, `-r` only from `pullSwitch.allowedRepos`). Builds `nixosConfigurations.<host>` on the host via `pull-switch.service`; refuses configs that drop pull-switch, rolls back if the unit or sshd is gone after switching. Enable with `dotfiles.services.pullSwitch.enable` (on for evo). Module: `modules/packages/pull-switch/pull-switch.nix`.

#### Nix Store Signing Key Setup

deploy-rs pushes store paths from mainpc to target machines. Target machines reject unsigned paths by default, so mainpc must sign them with a trusted key.

**One-time setup** (run on mainpc):

```bash
# Generate the signing key pair
sudo nix-store --generate-binary-cache-key mainpc /tmp/signing-key.sec /tmp/signing-key.pub

# Private key → mainpc's sops file (private nix-secrets repo)
./secrets.sh edit mainpc
# Add:
#   mainpc-nix-signing-key: "<contents of /tmp/signing-key.sec>"

# Public key → eval-time private.nix (not secret)
./secrets.sh edit private.nix
# Set:
#   nix.mainpcSigningPublicKey = "<contents of /tmp/signing-key.pub>";   # mainpc:base64=

# Clean up plain-text key files
rm /tmp/signing-key.sec /tmp/signing-key.pub
```

Then rebuild mainpc (loads the signing key) and deploy evo (trusts the public key).

### Server heartbeats (heartbeat)

nucserver, evo and vps watch each other with signed UDP heartbeats (`modules/packages/heartbeat/`, `dotfiles.services.heartbeat`). vps is a hub (`reply = true`): it answers heartbeats, so nuc/evo see it although it can't reach them. Down/back/reboot messages go to Discord (lowest `priority` live watcher posts); nuc and evo WoL each other (`peers.<name>.wol`). `sudo reboot`/`poweroff` announce themselves (reboot: quiet for `rebootWindow`; poweroff: no alerts/WoL until back). `heartbeat status`, `heartbeat maint 2h`, `heartbeat done`. Secrets in shared.yaml: `heartbeat-key` (`openssl rand -hex 32`), `heartbeat-discord-webhook`.

### Available Flake Configurations
- **Desktop**: `mainpc`, `macbook` (aarch64)
- **Servers**: `nucserver`, `evo`, `vps`

## Architecture

### Flake Structure

`flake.nix` uses `flake-parts` as orchestrator:
- `import-tree ./modules/packages` auto-discovers all aspect modules
- `import-tree ./modules/hosts` auto-discovers the host files
- Each host file instantiates `nixpkgs.lib.nixosSystem` referencing all `config.flake.nixosModules.*`

### Module Loading Pattern

Each aspect in `modules/packages/<aspect>/<aspect>.nix` is a **flake-parts module** exposing `flake.nixosModules.<aspect>`. It contains both NixOS system config and home-manager config for that feature, guarded by the relevant `dotfiles.*` option.

### Directory Structure

```
.
├── flake.nix                    # flake-parts entry + import-tree
├── options.nix                  # All dotfiles.* option definitions
│
├── modules/
│   ├── hosts/                   # Host instantiation (own import-tree call in flake.nix)
│   │   ├── mainpc.nix
│   │   ├── macbook.nix
│   │   ├── nucserver.nix
│   │   ├── evo.nix
│   │   └── vps.nix
│   │
│   ├── machines/                # Per-machine options + hardware (imported by each host file)
│   │   ├── mainpc/
│   │   ├── macbook/
│   │   ├── nucserver/
│   │   ├── evo/
│   │   └── vps/
│   │
│   └── packages/                # Auto-discovered aspect modules
│       ├── base/base.nix            # Locale, users, nix settings, base packages
│       ├── bootloader/bootloader.nix
│       ├── network/network.nix
│       ├── bluetooth/bluetooth.nix
│       ├── vpn/vpn.nix
│       ├── shares/shares.nix
│       ├── ssh/ssh.nix
│       ├── fail2ban/fail2ban.nix
│       ├── docker/docker.nix
│       ├── desktop/desktop.nix      # Desktop system + home-manager config
│       ├── git/git.nix
│       ├── nh/nh.nix                # nh CLI helper + weekly GC
│       ├── neovim/neovim.nix        # nixvim (LSP: pyright/ruff, nixd, lua_ls; theme: tokyonight-night)
│       ├── 1password/1password.nix
│       ├── bitwarden/bitwarden.nix  # Bitwarden desktop (SSH agent: dotfiles.programs.sshAgent)
│       ├── home-base/home-base.nix  # Sets home.username/homeDirectory/stateVersion
│       ├── kitty/kitty.nix
│       ├── fish/fish.nix
│       ├── bash/bash.nix
│       ├── mpv/mpv.nix
│       ├── yazi/yazi.nix
│       ├── zed/zed.nix
│       ├── swappy/swappy.nix
│       ├── udiskie/udiskie.nix
│       ├── plezy/plezy.nix          # Plex/Jellyfin/Emby client
│       ├── orca-slicer/orca-slicer.nix
│       ├── easyeffects/easyeffects.nix
│       ├── niri/niri.nix
│       ├── umbriel/umbriel.nix      # Umbriel compositor (niri alternative)
│       ├── waybar/waybar.nix        # Waybar + mako
│       ├── wofi/wofi.nix            # Wofi launcher/menu styling (WM/statusbar-independent)
│       ├── noctalia/noctalia.nix
│       └── vr/vr.nix
│
└── shells/                      # Dev shells
```

**Key convention**: `modules/machines/` is never scanned top-level; each host file pulls in its own dir via `import-tree ../machines/<name>`. Inside it, `_`-prefixed files (e.g. `_home.nix`) are skipped by import-tree and imported explicitly (home-manager).

### Aspect File Pattern

Every file in `modules/packages/` is a **flake-parts module**:

```nix
{ ... }: {
  flake.nixosModules.<aspect> = { config, lib, pkgs, ... }:
    lib.mkIf config.dotfiles.programs.<aspect>.enable {
      # System config here
      home-manager.users.${config.dotfiles.user.name} = { ... }: {
        # Home-manager config here
      };
    };
}
```

### Custom Options System

Machine-specific settings are defined via custom `dotfiles.*` options in `options.nix`:

- **`dotfiles.desktop.enable`**: Enable desktop environment (audio, printing, flatpak, GUI programs, WM)
- **`dotfiles.desktop.fileManager`**: `"yazi"` (default), `"luciole"` or `"dolphin"` — mime default, `Mod+E`, udiskie
- **`dotfiles.desktop.greeter`**: `"noctalia"` (default, nixpkgs `services.displayManager.noctalia-greeter`) or `"tuigreet"` — `modules/packages/greetd/greetd.nix`; noctalia greeter uses `dotfiles.wallpapers.greeter`, pinned to `windowManager.mainMonitor`
- **`dotfiles.windowManager.type`**: `"niri"` (default) or `"umbriel"`
- **`dotfiles.windowManager.*`**: Monitor layouts, statusbar, keybindings (QWERTY/Colemak), mouse settings
- **`dotfiles.services.ssh.enable`**: Enable OpenSSH (server machines)
- **`dotfiles.services.fail2ban.enable`**: Enable fail2ban (server machines)
- **`dotfiles.programs.*`**: Per-program enable flags
  - Shell: `fish`, `bash`, `tmux` (default true)
  - Utilities: `udiskie`, `plezy` (default `desktop.enable`)
  - Specialized: `vr`, `steam`, `thonny`, `blog`, `yeetmouse`, `motorizedFaders`, `gnirehtet` (default false)
  - Desktop GUI programs (kitty, mpv, yazi, zed, swappy, orca-slicer) have no per-program flag — they install whenever `desktop.enable` is set (yazi installs everywhere, it's a TUI)
- **`dotfiles.programs.arma`**: modded Arma 3 (`modules/packages/arma/`): Nimble syncs each repo in private.nix `arma.repos.<id> = { url; name?; }` to `<driveC>/nimble/<id>` (user timer `arma-sync-<id>`, `syncCalendar`), one launcher entry per repo (joins the first server of the repo.json: `autoConnect`, -connect/-port/-password); CLI `arma-mods sync|launch <id>`; launch hands the mod args via a one-shot file in `$XDG_RUNTIME_DIR` to `arma-steam-wrap`, which must prefix Arma's Steam launch options (`PROTON_ENABLE_WAYLAND=1 arma-steam-wrap %command%` with GE-Proton 11 from `proton-ge-bin`: Wine's Wayland driver keeps the pointer in Arma, X11 via xwayland-satellite doesn't; Proton Experimental has no Wayland driver; TS3 crashes under GE-Proton10; no gamescope: TS3 beside Arma in gamescope dies with X BadWindow; TS3 audio via `teamspeak.sink`/`.source` = PULSE_SINK/PULSE_SOURCE, its named Wine devices show red) (steam://run custom args trigger a confirmation dialog that breaks on long mod lists); `teamspeak.enable`: Windows TS3 in Arma's Proton prefix via protontricks-launch (TFAR/ACRE need the same wineserver), installed once from `~/Downloads/TeamSpeak3-Client-win64-*.exe` (download is behind Cloudflare, so not fetched by nix), `arma-ts3 start|install|plugin <file>`, `teamspeak.autoStart`: arma-steam-wrap starts it once Arma runs, via Arma's own `_v2-entry-point --verb=run -- proton run` (Steam's FHS has a private /tmp, so protontricks gets its own wineserver and ACRE/TFAR can't reach Arma)
- **`dotfiles.programs.sshAgent`**: `"bitwarden"` (default), `"1password"` or `"none"` (servers: whatever agent the session has, `ssh -A` when signing commits there; client ForwardAgent is off) — ssh IdentityAgent, `SSH_AUTH_SOCK`, git signing (`modules/packages/git/git.nix`)
- **`dotfiles.vpn`**: Enable/disable, WireGuard account list
- **`dotfiles.bluetooth.enable`**
- **`dotfiles.bootloader`**: `"systemd"` (default) or `"grub"`
- **`dotfiles.network`**: hostname, interface, staticIP, gateway, nameservers

### Adding a New Machine

1. Create `modules/machines/{machine-name}/` with:
   - `options.nix` - Set `dotfiles.*` options
   - `configuration.nix` - NixOS system config
   - `hardware-configuration.nix` - Hardware config
   - `_home.nix` - Home-manager config (`_` keeps it out of import-tree)
2. Create `modules/hosts/{machine-name}.nix` instantiating `nixpkgs.lib.nixosSystem` with all shared `config.flake.nixosModules.*`, `import-tree ../machines/{machine-name}` and `home-manager.users.<user>.imports = [ ../machines/{machine-name}/_home.nix ]` (auto-discovered, no `flake.nix` change)

### Adding a New Aspect/Program

1. Create `modules/packages/<aspect>/<aspect>.nix` as a flake-parts module
2. Optionally add a `dotfiles.programs.<aspect>.enable` option in `options.nix`
3. No changes needed to `flake.nix` — import-tree auto-discovers it

### Secrets Management

Uses `sops-nix` with age encryption. Secrets live in the private repo `Ilosariph/nix-secrets`, consumed as the non-flake input `nix-secrets` (fetched via `git+ssh`, so the user's SSH key/agent authenticates — no PAT). Secrets are split per host so each host can only decrypt its own: `modules/packages/sops/sops.nix` defaults `dotfiles.sops.defaultSecretsFile` to `${inputs.nix-secrets}/hosts/${dotfiles.sops.host}.yaml` (each machine's options.nix sets `dotfiles.sops.host`). Secrets every host needs set `sopsFile = config.dotfiles.sops.sharedSecretsFile` (`shared.yaml`). Repo layout:
- `.sops.yaml` — sops config (recipients: editor/YubiKey, backup and host keys; one creation rule per host file)
- `hosts/<host>.yaml` — that host's secrets (encrypted to that host + you)
- `shared.yaml` — secrets all hosts need
- `groups/<name>.yaml` — secrets for a subset of hosts (`dotfiles.sops.groupSecretsDir`): `smb.yaml` = SMB credentials of evo + nucserver (`smbSecretsFile`), `smb-p.yaml` = projects share, evo + mainpc + macbook

New secret: declare it in the host's module (default file) and add it with `./secrets.sh edit <host>`; for a shared one also set `sopsFile` and use `./secrets.sh edit shared`.

`private.nix` in the same repo holds private-but-not-secret values (LAN IPs, domains, docker registry, public keys, Discord IDs), imported at eval time into `config.dotfiles.private` by `modules/packages/private/private.nix`. They land in the nix store, so never put passwords/tokens there. Use `config.dotfiles.private.*` instead of hard-coding IPs/domains in this public repo.

Edit secrets with `./secrets.sh edit <host|shared|private.nix>` (pulls clone at `~/nix-secrets`, runs sops, commits + pushes, bumps `flake.lock`). Secrets changed elsewhere → `./secrets.sh update`. See `docs/secrets.md`.

Keys: hosts decrypt with a post-quantum age key (`age-keygen -pq`) at `/var/lib/sops-nix/key.txt`, generated at activation (`dotfiles.sops.ageKeyFile`). Editing uses a PQ age key stored encrypted to the YubiKeys (`~/.config/sops/age/editor-pq.age`, fed to sops via `SOPS_AGE_KEY_CMD=sops-age-pq-key`), plus an offline PQ backup key. Recipients are in `nix-secrets/.sops.yaml`; `./secrets.sh recipient <host>` prints a host's recipient, `./secrets.sh rekey` re-encrypts after changing them. A reinstalled host has a new host key → re-key (see `docs/secrets.md`).

## Special Machines

### Macbook (Apple Silicon)
- Uses `aarch64-linux` architecture
- Hardware support via the `apple-silicon` flake input (`nixos-apple-silicon`, module `apple-silicon-support`); machine extras (kernel, touchbar, firmware) in `modules/machines/macbook/`
- Requires manual WireGuard configuration files (`/etc/wireguard/<account>.conf`, imported into NetworkManager by `modules/packages/vpn/vpn.nix`)

### VPS
- Public server: Pangolin/Gerbil/Traefik as nix-declared containers (`modules/machines/vps/pangolin.nix`), other stacks via docker compose in `/docker`, CrowdSec, restic backup; installed with nixos-anywhere + disko
- SSH tarpit (endlessh-go, `tarpit.nix`) on 22 when sshd isn't on it; CrowdSec `vps/ssh-tarpit` bans on the 10th connection/~1h
- Operation, pre-switch checklist and the Ubuntu → NixOS switch: `docs/vps.md`

### Mainpc
- Includes VR support via `nixpkgs-xr` (`dotfiles.programs.vr.enable = true`)
- Steam via `modules/packages/steam/steam.nix` (`dotfiles.programs.steam.enable`)

## Window Manager Configuration

### Niri
- Aspect file: `modules/packages/niri/niri.nix`
- Self-guarded: only activates when `dotfiles.windowManager.type == "niri"`
- Config generated from `dotfiles.windowManager` options
- See `SHORTCUTS.md` for the full keybinding list

### Umbriel
- Aspect file: `modules/packages/umbriel/umbriel.nix`
- Self-guarded: only activates when `dotfiles.windowManager.type == "umbriel"`
- Uses nixpkgs `programs.umbriel` (session for greetd, xdg-desktop-portal-umbriel); Xwayland started on demand by Umbriel itself
- `~/.config/umbriel/config.toml` generated from the same `dotfiles.windowManager` options as niri (monitors, keys, execOnce, window rules); "tools" is a scratchpad (OpenDeck opens hidden there, `Mod+F1` toggles, like Hyprland's old `special:tools`); keybinds mirror niri's
- Waybar uses `ext/workspaces` under Umbriel instead of `niri/workspaces`
- Validate generated config: `umbriel validate`

### Status Bars & Notifications
- Waybar + mako: `modules/packages/waybar/waybar.nix` (guarded by `statusbar == "waybar"`)
- Wofi launcher/menu styling: `modules/packages/wofi/wofi.nix` (guarded by `desktop.enable`, so it applies under any statusbar — used by the launcher and the audio-output switcher)
- Noctalia: `modules/packages/noctalia/noctalia.nix` (guarded by `statusbar == "noctalia"`)
