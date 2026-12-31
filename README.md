# Shortcuts

See [SHORTCUTS.md](./SHORTCUTS.md) for a full list of keybindings.

---

# If grub, set grub device in {desktop}/machines/{machine}/options.nix
```nix
  dotfiles.bootloader = "grub";
  dotfiles.grubDevice = "/dev/nvme0n1";
```

# For macbook
Put wireguard conf into `/etc/wireguard/home.conf` and `/etc/wireguard/proton.conf`

# Build nixos config
From project root:
```bash
./build.sh <host> nix   # or: nh os switch . -H <host>
```
See [docs/nh.md](./docs/nh.md).

# Build home-manager config
From project root:
```bash
home-manager switch --flake .#simon
```

# Create cred files:
## SMB
`/etc/nixos/smb-p`, `/etc/nixos/smb-s` and `/etc/nixos/smb-scan`
```
username=username
password=password
```
# sops keys
Hosts decrypt with their SSH host key, editing uses a YubiKey. Nothing to copy
onto a new machine; see `docs/secrets.md` (re-key after reinstall).

# Ollama (evo)

Ollama runs on `127.0.0.1:11435` internally. nginx proxies port `11434` externally and requires an OpenAI-style Bearer token.

Create `/etc/nixos/secrets/ollama-nginx-auth.conf` with your API key:
```bash
sudo mkdir -p /etc/nixos/secrets
sudo nano /etc/nixos/secrets/ollama-nginx-auth.conf
```
```nginx
map $http_authorization $ollama_auth_ok {
    "Bearer YOUR_API_KEY_HERE" 1;
    default                   0;
}
```
```bash
sudo chmod 600 /etc/nixos/secrets/ollama-nginx-auth.conf
```

Test:
```bash
curl http://localhost:11434/api/tags -H "Authorization: Bearer YOUR_API_KEY_HERE"
```

# YubiKey

## sudo / polkit (system auth prompts)

Keys are stored as `yubikey-u2f-keys` in nix-secrets `hosts/mainpc.yaml` and deployed to
`/etc/u2f_keys` automatically on rebuild.

### Adding a key

1. Generate the key entry (touch YubiKey when prompted):
   ```bash
   # First key for a user:
   pamu2fcfg -u simon

   # Additional key (produces a bare entry to append):
   pamu2fcfg -n
   ```

2. Add/append the output to `yubikey-u2f-keys` in secrets:
   ```bash
   ./secrets.sh edit mainpc
   ```
   Each line is one user; multiple keys for the same user are separated by `:`.

3. Rebuild affected machines:
   ```bash
   ./build.sh mainpc nix
   ```

### Removing a key

Edit `yubikey-u2f-keys` via `./secrets.sh edit mainpc`, delete the
relevant entry, then rebuild.

## LUKS (disk unlock at boot)

Enroll a key (run once per physical key):
```bash
systemd-cryptenroll --fido2-device=auto /dev/<partition>
```

List enrolled tokens and their slot numbers:
```bash
systemd-cryptenroll /dev/<partition>
```

Remove a specific key by its slot number:
```bash
systemd-cryptenroll --wipe-slot=<N> /dev/<partition>
```

Also add the partition to `boot.initrd.luks.devices` in `hardware-configuration.nix` and set `dotfiles.security.yubikey.luks.enable = true`.

---

# Modded Arma 3 (mainpc)

`dotfiles.programs.arma` (`modules/packages/arma/`). Manual steps on a fresh install:

1. Repos: `arma.repos.<id> = { url = "https://…/"; name = "…"; };` in private.nix (`./secrets.sh edit private.nix`).
2. Steam: install Arma 3, Properties → Compatibility → force **GE-Proton** (nixpkgs `proton-ge-bin`, added by the
   arma module; the native Linux build never creates the prefix the mods and TS3 live in), start it once.
   Launch options (`arma-steam-wrap` passes the repo's mods; Steam's confirmation dialog for custom launch args
   breaks on the long mod list):
   `PROTON_ENABLE_WAYLAND=1 arma-steam-wrap %command%`
   - Wine's Wayland driver keeps the mouse in Arma on several monitors; X11 via xwayland-satellite doesn't.
     Proton Experimental has no Wayland driver (the variable does nothing there).
   - TS3 crashes at startup under GE-Proton10 (Wine 10); GE-Proton 11 works.
   - No gamescope: TS3 has to share Arma's Wine and display (TS3 beside Arma in gamescope dies with X BadWindow).
   - TS3 lists Wine's named audio devices as unavailable (red): keep its default devices and set
     `dotfiles.programs.arma.teamspeak.sink`/`.source` (PULSE_SINK/PULSE_SOURCE for TS3 only).
3. TeamSpeak 3 (Windows client in Arma's prefix, for TFAR/ACRE): download the Windows 64-bit client from
   teamspeak.com to `~/Downloads` (behind Cloudflare, so nix can't fetch it), then:
   ```bash
   arma-ts3 install                         # or: arma-ts3 install <installer.exe>
   arma-ts3 plugin <file.ts3_plugin>        # TFAR plugin (ACRE copies its own)
   ```
4. Start Arma from a repo's launcher entry: syncs mods, launches Arma with them and joins the repo's server (`dotfiles.programs.arma.autoConnect`), starts TS3 once Arma has run 30 s
   (from `arma-steam-wrap`, inside Steam's sandbox, so it shares Arma's wineserver: needed for ACRE/TFAR) and
   closes TS3 when Arma exits (else Steam keeps the game "running" and the next launch waits for TS3).
   `arma-mods sync|launch <id>`, `arma-mods list`. The "TeamSpeak 3 (Arma)" entry / `arma-ts3 start` runs TS3
   alone via protontricks (own wineserver): setup only, a running one is restarted when Arma starts.
   Log: `$XDG_RUNTIME_DIR/arma-mods/ts3.log`.

---

# Pangolin (evo)
Create `/etc/nixos/secrets/pangolin.env`:
```bash
sudo mkdir -p /etc/nixos/secrets
sudo bash -c 'echo "SERVER_SECRET=$(openssl rand -hex 32)" > /etc/nixos/secrets/pangolin.env'
sudo chmod 600 /etc/nixos/secrets/pangolin.env
```
