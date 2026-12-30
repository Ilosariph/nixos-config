{ lib, config, ... }:
{
  options.dotfiles = {
    desktop = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable desktop environment (audio, printing, flatpak, GUI programs, window manager).";
      };
      fileManager = lib.mkOption {
        type = lib.types.enum [ "luciole" "dolphin" "yazi" ];
        default = "yazi";
        description = "Default file manager (inode/directory handler, Mod+E, udiskie).";
      };
      greeter = lib.mkOption {
        type = lib.types.enum [ "noctalia" "tuigreet" ];
        default = "noctalia";
        description = "greetd login greeter: noctalia-greeter (graphical) or tuigreet.";
      };
      fileManagerCommand = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        internal = true;
        readOnly = true;
        default = {
          luciole = [ "luciole" ];
          dolphin = [ "dolphin" ];
          yazi = [ "kitty" "-e" "yazi" ];
        }.${config.dotfiles.desktop.fileManager};
        description = "Command (argv) launching the selected file manager.";
      };
      fileManagerDesktopFile = lib.mkOption {
        type = lib.types.str;
        internal = true;
        readOnly = true;
        default = {
          luciole = "dev.noctalia.luciole.desktop";
          dolphin = "org.kde.dolphin.desktop";
          yazi = "yazi.desktop";
        }.${config.dotfiles.desktop.fileManager};
        description = "Desktop entry of the selected file manager.";
      };
    };

    user = {
      name = lib.mkOption {
        type = lib.types.str;
        default = "simon";
        description = "Primary user account name.";
      };
      wheel = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Add primary user to the wheel group (sudo access).";
      };
    };

    windowManager = {
      type = lib.mkOption {
        type = lib.types.enum [ "niri" "umbriel" ];
        default = "niri";
        description = "Window manager (Wayland compositor) to use on desktop systems.";
      };
      mainMonitor = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "The primary monitor name (used for screen locking widgets, default workspace assignment, etc.).";
      };
      statusbar = lib.mkOption {
        type = lib.types.enum [ "waybar" "noctalia" ];
        default = "waybar";
        description = "Statusbar/shell to use (waybar with mako, or noctalia-shell with built-in notifications).";
      };
      keyboardLayout = lib.mkOption {
        type = lib.types.enum [ "qwerty" "colemak" ];
        default = "qwerty";
        description = "Keyboard layout for window manager keybindings.";
      };
      settings = {
        monitors = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "A list of monitor configurations for the window manager.";
        };
        workspaces = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "A list of workspace configurations for the window manager.";
        };
        left = lib.mkOption {
          type = lib.types.str;
          default = if config.dotfiles.windowManager.keyboardLayout == "qwerty" then "H" else "N";
          description = "Keybinding for left.";
        };
        right = lib.mkOption {
          type = lib.types.str;
          default = if config.dotfiles.windowManager.keyboardLayout == "qwerty" then "L" else "I";
          description = "Keybinding for right.";
        };
        up = lib.mkOption {
          type = lib.types.str;
          default = if config.dotfiles.windowManager.keyboardLayout == "qwerty" then "K" else "U";
          description = "Keybinding for up.";
        };
        down = lib.mkOption {
          type = lib.types.str;
          default = if config.dotfiles.windowManager.keyboardLayout == "qwerty" then "J" else "comma";
          description = "Keybinding for down.";
        };
        execOnce = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Extra commands to run once on window manager startup (appended to the shared exec-once list).";
        };
        sideMonitorApps = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "App-id regexes that open on the rightmost monitor, next to OpenDeck (niri).";
        };
      };
    };

    services = {
      pangolinNewt = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable Pangolin Newt tunnel client (fosrl-newt).";
        };
        endpoint = lib.mkOption {
          type = lib.types.str;
          default = "";
          description = "Pangolin server endpoint URL (e.g. 'https://pangolin.example.com').";
        };
        idSecret = lib.mkOption {
          type = lib.types.str;
          default = "newt-id";
          description = "Name of the sops secret containing the Newt ID.";
        };
        secretSecret = lib.mkOption {
          type = lib.types.str;
          default = "newt-secret";
          description = "Name of the sops secret containing the Newt secret.";
        };
      };
      ssh = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable OpenSSH daemon.";
        };
        authorizedKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "SSH public keys allowed to log in as the main user (e.g. config.dotfiles.private.ssh.authorizedKeys).";
        };
        port = lib.mkOption {
          type = lib.types.port;
          default = config.dotfiles.private.ssh.port or 22;
          defaultText = lib.literalExpression "config.dotfiles.private.ssh.port or 22";
          description = "sshd port. Also used by deploy-rs and the ssh client config for the servers.";
        };
        keepPort22 = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Also listen on 22 while moving to a new `port`. Set true and deploy
            first, check `port` works, then drop it (otherwise the switch that
            drops 22 can lock out deploy-rs, see deploy.sh).
          '';
        };
      };
      fail2ban = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable fail2ban intrusion prevention.";
        };
      };
      backup = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable the generic backup service.";
        };
        jobs = lib.mkOption {
          type = lib.types.listOf (lib.types.submodule {
            options = {
              name = lib.mkOption {
                type = lib.types.str;
                description = "Unique job identifier, used for systemd unit names (backup-<name>).";
              };
              source = lib.mkOption {
                type = lib.types.str;
                description = "Source path to back up.";
              };
              destination = lib.mkOption {
                type = lib.types.str;
                description = "Destination path for the backup.";
              };
              calendar = lib.mkOption {
                type = lib.types.str;
                default = "*-*-* 03:00:00";
                description = "systemd OnCalendar expression controlling when the job runs (e.g. '*-*-* 03:00:00', 'weekly').";
              };
              mode = lib.mkOption {
                type = lib.types.enum [ "sync" "snapshot" ];
                default = "sync";
                description = "sync: rsync --delete to destination. snapshot: creates a dated subfolder per run.";
              };
              keep = lib.mkOption {
                type = lib.types.nullOr lib.types.int;
                default = null;
                description = "snapshot mode only: number of most recent snapshots to retain. null = keep all.";
              };
              excludes = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [];
                description = "rsync --exclude patterns, relative to source (e.g. 'projects/').";
              };
              user = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "User the job runs as. null = dotfiles.user.name. Use 'root' for sources with files the user cannot read.";
              };
              sqlite = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "Copy SQLite DBs (*.db, *.sqlite, *.sqlite3) in source via sqlite3 .backup instead of rsync, so live DBs are consistent.";
              };
              preCommand = lib.mkOption {
                type = lib.types.nullOr lib.types.lines;
                default = null;
                description = "Shell commands run before the backup as the job's user (e.g. a database dump); a failure aborts the job. PATH only has coreutils and friends, use absolute paths for the rest.";
              };
            };
          });
          default = [];
          description = "List of backup jobs to run.";
        };
        extraExcludes = lib.mkOption {
          type = lib.types.attrsOf (lib.types.listOf lib.types.str);
          default = { };
          example = { docker-configs = [ "/app/db/" ]; };
          description = "Job name -> excludes added to that job's own (lets another module extend a job).";
        };
      };
      hermes = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Nous Research Hermes agent (Discord input + local llama.cpp backend).";
        };
        githubProxy.enable = lib.mkEnableOption "fetch-only GitHub proxy for Hermes (token held by the proxy, push refused)";
        calendar.enable = lib.mkEnableOption "Google Calendar proxy for Hermes (credentials held by the proxy, attachments hidden)";
        approvals.enable = lib.mkEnableOption "Discord approval prompts for Hermes proxy writes to items it does not own";
        siteDeploy = {
          enable = lib.mkEnableOption "proxy letting Hermes replace allowlisted websites' content with a zip (webhooks held by the proxy)";
          approve = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Every deploy needs a Discord approval (needs hermes.approvals). Off: only checks + rate limit.";
          };
          maxBytes = lib.mkOption {
            type = lib.types.int;
            default = 25 * 1024 * 1024;
            description = "Largest zip the proxy accepts.";
          };
          rateLimits = lib.mkOption {
            type = lib.types.str;
            default = "write:3:600,write:12:86400";
            description = "Deploy attempts (kind:max:seconds) before all deploys pause; see hermes-approvals/rate_guard.py.";
          };
          sites = lib.mkOption {
            type = lib.types.attrsOf (lib.types.submodule {
              options = {
                url = lib.mkOption {
                  type = lib.types.str;
                  description = "Public URL of the site (told to Hermes).";
                };
                description = lib.mkOption {
                  type = lib.types.str;
                  default = "";
                  description = "One line for Hermes about the site.";
                };
              };
            });
            default = { };
            description = "Sites Hermes may deploy to (set privately). Each needs sops secret hermes-site-<name>-webhook-url.";
          };
        };
        mail = {
          enable = lib.mkEnableOption "IMAP/SMTP proxy for Hermes: read-only mailbox access, sending to allowlisted recipients (password held by the proxy)";
          address = lib.mkOption {
            type = lib.types.str;
            description = "The mailbox's address; From of every sent mail.";
          };
          user = lib.mkOption {
            type = lib.types.str;
            default = config.dotfiles.services.hermes.mail.address;
            defaultText = lib.literalExpression "address";
            description = "IMAP/SMTP login.";
          };
          imap = {
            host = lib.mkOption { type = lib.types.str; description = "IMAP server (implicit TLS)."; };
            port = lib.mkOption { type = lib.types.port; default = 993; description = "IMAP port (993 = TLS, 143 = STARTTLS)."; };
          };
          smtp = {
            host = lib.mkOption { type = lib.types.str; description = "SMTP submission server."; };
            port = lib.mkOption { type = lib.types.port; default = 465; description = "SMTP port (465 = TLS, 587 = STARTTLS)."; };
          };
          folders = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "IMAP folders Hermes may read; empty = all.";
          };
          sentFolder = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = "Sent";
            description = "Folder a copy of each sent mail is appended to (null: none, e.g. when the server keeps copies itself).";
          };
          sendTo = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Recipients Hermes may mail without asking (exact addresses, or `@domain`).";
          };
          approveOthers = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Mail to any other recipient asks for a Discord approval (needs hermes.approvals). Off: refused.";
          };
          rateLimits = lib.mkOption {
            type = lib.types.str;
            default = "write:5:600,write:30:86400";
            description = "Send attempts (kind:max:seconds) before all sending pauses; see hermes-approvals/rate_guard.py.";
          };
        };
        userns.enable = lib.mkEnableOption "user namespace for the Hermes container (container root != host root)";
        hostPorts = lib.mkOption {
          type = lib.types.listOf lib.types.port;
          default = [ ];
          description = "Host 127.0.0.1 TCP ports reachable from the Hermes container (as 127.0.0.1:<port>). Everything else local/LAN is blocked.";
        };
        pastaExtraArgs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
          description = "Extra pasta args (port forwards into the Hermes netns), set by other Hermes modules.";
        };
        web = {
          enable = lib.mkEnableOption "LAN access to web servers Hermes starts in its container (nginx, basic auth except noAuthFrom)";
          from = lib.mkOption {
            type = lib.types.port;
            default = 8400;
            description = "First port of the range; LAN port N reaches the container's port N.";
          };
          to = lib.mkOption {
            type = lib.types.port;
            default = 8419;
            description = "Last port of the range.";
          };
          noAuthFrom = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "IPv4 addresses/CIDRs let through without basic auth; everyone else must log in.";
          };
          htpasswdSecret = lib.mkOption {
            type = lib.types.str;
            default = "comfyui-htpasswd";
            description = "sops secret (htpasswd line) for basic auth; default shares ComfyUI's login.";
          };
        };
      };
      nixEval = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Localhost endpoint letting Hermes eval/build the nixos-config it edits (POST /build).";
        };
        repoDir = lib.mkOption {
          type = lib.types.str;
          default = "/mnt/hermes-projects/nixos-config";
          description = "Hermes' working copy of nixos-config (host path).";
        };
        hosts = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ "evo" "mainpc" "macbook" "nucserver" ];
          description = "nixosConfigurations Hermes may eval/build.";
        };
        port = lib.mkOption {
          type = lib.types.port;
          default = 9120;
          description = "Port on 127.0.0.1 (not opened in the firewall).";
        };
        timeout = lib.mkOption {
          type = lib.types.int;
          default = 3600;
          description = "Max seconds per eval/build.";
        };
      };
      heartbeat = {
        enable = lib.mkEnableOption "heartbeats between servers with Discord alerts and Wake-on-LAN";
        port = lib.mkOption {
          type = lib.types.port;
          default = 47913;
          description = "UDP port (opened in the firewall; packets are HMAC-signed).";
        };
        interval = lib.mkOption {
          type = lib.types.int;
          default = 30;
          description = "Seconds between heartbeats (keep below NAT UDP timeouts).";
        };
        timeout = lib.mkOption {
          type = lib.types.int;
          default = 150;
          description = "Seconds without a heartbeat before a peer counts as down.";
        };
        rebootWindow = lib.mkOption {
          type = lib.types.int;
          default = 900;
          description = "Seconds peers stay quiet after this host announced a reboot.";
        };
        priority = lib.mkOption {
          type = lib.types.int;
          default = 50;
          description = "Of all live hosts watching a down host, the lowest priority posts to Discord.";
        };
        reply = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Hub mode: answer heartbeats, so peers behind NAT can watch this host.";
        };
        wolAttempts = lib.mkOption {
          type = lib.types.int;
          default = 3;
          description = "Wake-on-LAN tries per outage.";
        };
        wolInterval = lib.mkOption {
          type = lib.types.int;
          default = 300;
          description = "Seconds between Wake-on-LAN tries.";
        };
        keySecret = lib.mkOption {
          type = lib.types.str;
          default = "heartbeat-key";
          description = "sops secret (shared.yaml) with the HMAC key, same on all hosts.";
        };
        webhookSecret = lib.mkOption {
          type = lib.types.str;
          default = "heartbeat-discord-webhook";
          description = "sops secret (shared.yaml) with the Discord webhook URL.";
        };
        peers = lib.mkOption {
          default = { };
          description = "Other hosts, by hostname.";
          type = lib.types.attrsOf (lib.types.submodule ({ name, ... }: {
            options = {
              address = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = config.dotfiles.private.hosts.${name} or null;
                defaultText = lib.literalExpression "config.dotfiles.private.hosts.<name> or null";
                description = "IPv4 address to send heartbeats to.";
              };
              send = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Send heartbeats to it. false for hosts that can't be reached (a hub learns them from their heartbeats).";
              };
              watch = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Alert when it goes down.";
              };
              wol = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "Wake it (MAC from dotfiles.private.macs) when down and not pingable. Same LAN only.";
              };
            };
          }));
        };
      };
      pullSwitch = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "On-host pull/build/switch of a flake branch, triggered via `ssh <host> pull-switch [branch]`.";
        };
        repo = lib.mkOption {
          type = lib.types.str;
          default = "git+https://github.com/Ilosariph/nixos-config";
          description = "Default flake repo (git+https/git+ssh URL, no ?ref). Overridable per run with -r (allowedRepos only).";
        };
        allowedRepos = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ config.dotfiles.services.pullSwitch.repo ];
          defaultText = lib.literalExpression "[ config.dotfiles.services.pullSwitch.repo ]";
          description = "Repos -r may pick. pull-switch runs as root without a password, so any other repo would be root for the main user.";
        };
        branch = lib.mkOption {
          type = lib.types.str;
          default = "main";
          description = "Default branch. Overridable per run (positional arg).";
        };
        host = lib.mkOption {
          type = lib.types.str;
          default = config.networking.hostName;
          defaultText = lib.literalExpression "config.networking.hostName";
          description = "nixosConfigurations.<host> to build. Overridable per run with -H.";
        };
        deployKeySecret = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "nix-secrets-deploy-key";
          description = "sops secret with a read-only deploy key for git+ssh inputs (nix-secrets). null = root's own ssh config.";
        };
        extraDeployKeys = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          example = { nix-private = "nix-private-deploy-key"; };
          description = "GitHub repo name -> sops secret with its read-only deploy key, for other git+ssh inputs (also used by nix-eval). deployKeySecret stays the fallback.";
        };
      };
    };

    vpn = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable VPN.";
      };
      accounts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "List of VPN accounts to import (e.g. ['home', 'proton']).";
      };
    };
    bluetooth = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable bluetooth.";
      };
    };
    wallpapers = {
      directory = lib.mkOption {
        type = lib.types.path;
        default = ./modules/packages/wallpapers/wallpapers;
        description = ''
          Directory containing wallpaper image files. Imported into the nix store
          so all consumers (noctalia, etc.) read from the same store path.
        '';
      };
      greeter = lib.mkOption {
        type = lib.types.path;
        default = config.dotfiles.wallpapers.directory + "/nice-blue-background.png";
        description = "Wallpaper shown on the noctalia login greeter.";
      };
      videos = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = { };
        example = lib.literalExpression ''{ "DP-3" = ./ultrawide.mp4; }'';
        description = ''
          Animated video wallpapers per output (connector name → video file), played
          looped and muted by mpvpaper. Noctalia's own wallpaper is turned off on those outputs.
        '';
      };
      images = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = { };
        example = lib.literalExpression ''{ "DP-3" = ./ultrawide.png; }'';
        description = ''
          Fixed wallpaper image per output (connector name → image file). Noctalia shows it
          via a per-monitor directory holding only that image, so random picks keep it.
        '';
      };
    };
    security = {
      yubikey = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable YubiKey support (management tools, udev rules, pcscd).";
        };
        luks = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Enable YubiKey FIDO2 LUKS disk unlocking via systemd stage-1 initrd.
              Requires LUKS2 (not LUKS1). The partition must already be LUKS2-formatted
              with a password slot before enrolling keys.

              After enabling and rebuilding, enroll each YubiKey (swap physical key between runs):
                systemd-cryptenroll --fido2-device=auto /dev/<partition>   # key 1
                systemd-cryptenroll --fido2-device=auto /dev/<partition>   # key 2
                systemd-cryptenroll --fido2-device=auto /dev/<partition>   # key 3

              "More than one FIDO device found": pcscd exposes the key a second time
              (pcsc://); pick its /dev/hidrawN from `systemd-cryptenroll --fido2-device=list`
              and pass that instead of auto.

              List enrolled tokens and their slot numbers:
                systemd-cryptenroll /dev/<partition>

              Remove a specific key by its LUKS keyslot number:
                systemd-cryptenroll --wipe-slot=<N> /dev/<partition>

              The FIDO2 metadata is stored in the LUKS2 header; no extra NixOS device
              config is needed — just add the partition to boot.initrd.luks.devices
              in hardware-configuration.nix as normal.
            '';
          };
        };
        sudo = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Enable YubiKey (FIDO2/U2F) as an alternative to password for sudo.
              Login authentication is unaffected.

              After enabling, register the YubiKey:
                pamu2fcfg -u <username> | sudo tee -a /etc/u2f_keys
                (touch the YubiKey when prompted)

              To remove a key, edit /etc/u2f_keys and delete the line for the user.
              To register a second key, run pamu2fcfg -n then append its output.
            '';
          };
        };
        systemAuth = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Enable YubiKey (FIDO2/U2F) as an alternative to password for polkit
              system-authentication prompts (e.g. 1Password re-auth, any privilege dialog).
              Login and screen-unlock are unaffected.

              Requires dotfiles.security.yubikey.sudo.enable = true (key registration
              and the pam_u2f module are shared — same /etc/u2f_keys file).
            '';
          };
        };
      };
    };

    bootloader = {
      type = lib.mkOption {
        type = lib.types.enum [ "systemd" "grub" ];
        default = "systemd";
        description = "Bootloader to use.";
      };
      grubDevice = lib.mkOption {
        type = lib.types.str;
        default = "/dev/sda";
        description = "Device to install GRUB to.";
      };
    };
    programs = {
      _1password = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = config.dotfiles.desktop.enable;
          description = "Enable 1Password CLI and GUI integration.";
        };
      };
      bitwarden.enable = lib.mkOption {
        type = lib.types.bool;
        default = config.dotfiles.desktop.enable;
        description = "Enable Bitwarden desktop app (incl. its SSH agent).";
      };
      sshAgent = lib.mkOption {
        type = lib.types.enum [ "bitwarden" "1password" "none" ];
        default = "bitwarden";
        description = "SSH agent for ssh IdentityAgent, SSH_AUTH_SOCK and git signing. \"none\" on servers: uses whatever agent the session has (ssh -A when signing commits there).";
      };
      docker = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable Docker virtualisation.";
        };
        basePath = lib.mkOption {
          type = lib.types.str;
          default = "/home/simon/docker";
          description = "Base directory for Docker container data volumes.";
        };
      };
      virtualisation = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = config.dotfiles.desktop.enable;
          description = "Enable libvirt/QEMU virtualisation (virt-manager).";
        };
      };
      neovim = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable neovim with dotfiles configuration.";
        };
      };

      # Terminal & Shell
      fish = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable fish shell configuration.";
        };
      };
      bash = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable bash shell configuration.";
        };
      };
      tmux = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable tmux terminal multiplexer configuration.";
        };
      };

      # Utilities
      udiskie = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = config.dotfiles.desktop.enable;
          description = "Enable udiskie USB automounter.";
        };
      };
      plezy = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = config.dotfiles.desktop.enable;
          description = "Enable Plezy media client (Plex/Jellyfin/Emby).";
        };
      };

      # CAD / 3D printing
      cad = {
        kicad = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Enable KiCad EDA suite (schematic capture and PCB layout).";
          };
        };
        freecad = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Enable FreeCAD parametric 3D modeller (Wayland build).";
          };
        };
        openscad = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Enable OpenSCAD script-based 3D modeller.";
          };
        };
        prusa-slicer = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Enable PrusaSlicer 3D print slicer.";
          };
        };
        build123d = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Enable build123d-mcp (Python CAD MCP server for Claude Code, via uv); pair with shells/build123d.nix devshell.";
          };
        };
      };

      # Specialized
      vr = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable VR support (WiVRn / WayVR). Requires nixpkgs-xr.";
        };
      };
      thonny = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable Thonny Python IDE (includes dialout group for MicroPython board access).";
        };
      };
      orcaSlicer = {
        extraPrinterCerts = lib.mkOption {
          type = lib.types.listOf lib.types.path;
          default = [ ];
          description = "Extra CA certificates appended to OrcaSlicer's bundled printer.cer, so LAN printers with self-signed TLS (e.g. virtual printers) are trusted.";
        };
      };
      opendeck = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable OpenDeck (Stream Deck software) with its udev rules.";
        };
      };
      steam = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable Steam gaming platform.";
        };
      };
      arma = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable modded Arma 3: Nimble mod sync for each repo in private.nix `arma.repos` (periodic timer + one launcher entry per repo). Needs steam.";
        };
        driveC = lib.mkOption {
          type = lib.types.str;
          default = "/home/${config.dotfiles.user.name}/.local/share/Steam/steamapps/compatdata/107410/pfx/drive_c";
          description = "drive_c of Arma 3's Proton prefix (in the Steam library Arma is installed in). Mods go to <driveC>/nimble/<repo>.";
        };
        syncCalendar = lib.mkOption {
          type = lib.types.str;
          default = "Mon,Thu *-*-* 17:00:00";
          description = "systemd OnCalendar for the periodic mod sync (Persistent, so missed runs catch up).";
        };
        autoConnect = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Launcher entries join the repo's first server from repo.json right away (-connect/-port/-password, like Swifty).";
        };
        teamspeak = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Windows TeamSpeak 3 client in Arma's Proton prefix, so TFAR/ACRE plugins reach Arma. `arma-ts3` (install, plugins, standalone start for setup via protontricks) + launcher entry.";
          };
          autoStart = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Start TeamSpeak 3 once Arma runs, when Arma is started from a repo's launcher entry: arma-steam-wrap runs it with Arma's Steam runtime + Proton, so both share one wineserver (protontricks can't: own sandbox, private /tmp).";
          };
          sink = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "sink-comms";
            description = "PulseAudio/PipeWire sink TS3 uses as its default output (PULSE_SINK): Wine's named devices show as unavailable in TS3, its default one works.";
          };
          source = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "source-mic";
            description = "PulseAudio/PipeWire source TS3 uses as its default capture device (PULSE_SOURCE).";
          };
        };
      };
      blog = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable Hugo blog development environment (hugo + direnv shell in ~/blog).";
        };
      };
      motorizedFaders = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable the motorized fader controller host (user service binding faders to PipeWire sinks).";
        };
      };
      digikeyMcp = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable DigiKey MCP server for Claude Code (needs sops secret digikey-mcp-env).";
        };
      };
      agentDeck = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable AgentDeck daemon (user service, whisper.cpp voice, udev rules for ESP32 boards).";
        };
      };
      yeetmouse = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable YeetMouse kernel-level mouse acceleration (compositor-agnostic).";
        };
      };
      gnirehtet = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable gnirehtet reverse USB tethering (share this machine's internet with an Android phone over adb).";
        };
      };
      wol.enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Install `wol <host>`: Wake-on-LAN for the hosts in dotfiles.private.macs.";
      };
    };
    audio = {
      routing = lib.mkOption {
        type = lib.types.enum [ "pipewire-virtual" "pulsemeeter" "none" ];
        default = "none";
        description = ''
          Audio routing mode.
          pipewire-virtual: declarative PipeWire null sinks (see dotfiles.audio.sinks) looped
            back to the physical output. Sinks flagged effects = true pass through a native
            PipeWire filter-chain (LSP compressor -> limiter) first; the rest go straight to
            the output. WirePlumber rules auto-route apps to their sink.
          pulsemeeter: install pulsemeeter + qpwgraph for manual GUI routing.
          none: no routing tools installed.
        '';
      };
      sinks = lib.mkOption {
        default = [ ];
        description = ''
          Virtual sinks created in pipewire-virtual mode. Each becomes a PipeWire null sink
          "sink-<name>" that loops back to dotfiles.audio.outputSink. When effects = true the
          loopback feeds the shared compressor+limiter bus before reaching the output.
        '';
        type = lib.types.listOf (lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Short id; the sink node is named sink-<name>.";
            };
            description = lib.mkOption {
              type = lib.types.str;
              description = "Human-readable description shown in mixers.";
            };
            effects = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Route this sink through the compressor+limiter effects bus before the output.";
            };
            default = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Make this the default sink (new streams land here unless a rule redirects them).";
            };
            apps = lib.mkOption {
              type = lib.types.listOf (lib.types.attrsOf lib.types.str);
              default = [ ];
              example = [ { "application.process.binary" = "spotify"; } ];
              description = ''
                WirePlumber match rules; any stream matching an entry is routed to this sink.
                Each attrset is one match, e.g. { "application.process.binary" = "spotify"; }.
              '';
            };
          };
        });
      };
      easyeffects = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable EasyEffects audio processor. Enabled automatically by the audio-routing module for pulsemeeter mode.";
        };
      };
      micEffects = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Enable the declarative microphone processing chain (gate, deesser, EQ,
            compressor) exposing a static virtual source "source-mic" that follows the
            default physical source. Replaces the EasyEffects mic-input preset in
            pipewire-virtual mode. Enabled automatically when routing is "pipewire-virtual".
          '';
        };
      };
      inputSource = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = ''
          PipeWire node name of the physical input source to prefer as the default
          (e.g. "alsa_input.usb-Focusrite_Scarlett_2i2_USB_..."). Run
          `pw-cli ls Node | grep alsa_input` to find the exact name. Leave empty to
          fall back to WirePlumber's default source selection. The mic effects chain
          always captures from whichever source is currently default, so the
          `audio-input` switcher just calls `wpctl set-default`.
        '';
      };
      outputSink = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = ''
          PipeWire node name of the physical output sink the virtual loopbacks route into
          (e.g. "alsa_output.usb-Focusrite_Scarlett_2i2_USB_..."). Run
          `pw-cli ls Node | grep alsa_output` to find the exact name.
          Leave empty to fall back to WirePlumber's default output selection.
        '';
      };
      volumeLimit = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        # set to 1.5 for 150% — raises the ceiling exposed through the PulseAudio compat layer
        description = "Maximum volume scalar exposed through the PulseAudio compat layer. 1.0 = 100%, 1.5 = 150%.";
      };
      quantum = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        example = 256;
        description = ''
          PipeWire graph quantum (frames at 48 kHz). Sets both the default and the max quantum:
          pulse clients like Firefox request large latencies (3600 frames) that would otherwise
          raise the graph to max-quantum (2048 ≈ 43 ms). Clients can still request smaller.
          null keeps PipeWire's defaults (1024, max 2048).
        '';
      };
    };

    locale = {
      timeZone = lib.mkOption {
        type = lib.types.str;
        default = "Europe/Zurich";
        description = "System time zone.";
      };
      defaultLocale = lib.mkOption {
        type = lib.types.str;
        default = "en_US.UTF-8";
        description = "Default system locale.";
      };
      extraLocale = lib.mkOption {
        type = lib.types.str;
        default = "de_CH.UTF-8";
        description = "Locale used for LC_ADDRESS, LC_MEASUREMENT, LC_TIME, etc.";
      };
      keyMap = lib.mkOption {
        type = lib.types.str;
        default = "sg";
        description = "Console key map.";
      };
      xkbLayout = lib.mkOption {
        type = lib.types.str;
        default = "ch-nodead-cflex";
        description = "X keyboard layout.";
      };
      xkbVariant = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "X keyboard variant.";
      };
    };
    direnv = {
      shellsDir = lib.mkOption {
        type = lib.types.path;
        default = ./shells;
        description = "Directory of reusable shell.nix files for dotfiles.direnv.shells entries (e.g. config.dotfiles.direnv.shellsDir + \"/touchbar.nix\").";
      };
      shells = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            dir = lib.mkOption {
              type = lib.types.str;
              description = "Directory relative to home to set up the direnv shell in (e.g. 'blog').";
            };
            packages = lib.mkOption {
              type = lib.types.listOf lib.types.package;
              default = [];
              description = "Packages to make available in the shell (used when shellFile is null).";
            };
            shellFile = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
              description = "Path to a shell.nix to use directly instead of generating one from packages.";
            };
          };
        });
        default = [];
        description = "List of directories to set up nix-direnv shells in.";
      };
    };

    sharesDefaultServer = lib.mkOption {
      type = lib.types.str;
      default = config.dotfiles.private.lan.nas;
      defaultText = lib.literalExpression "config.dotfiles.private.lan.nas";
      description = "Default SMB server IP used when a share does not specify its own server.";
    };

    sharesMountTimeout = lib.mkOption {
      type = lib.types.str;
      default = "5s";
      description = "x-systemd.mount-timeout of the SMB shares: how long a mount may take before it fails (raise it on links that stall, like a flaky VPN).";
    };

    shares = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule ({ config, ... }: {
        options = {
          mountPoint = lib.mkOption {
            type = lib.types.str;
            description = "Local mount point (e.g. '/mnt/projects').";
          };
          server = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "SMB server IP. Defaults to dotfiles.sharesDefaultServer when null.";
          };
          share = lib.mkOption {
            type = lib.types.str;
            description = "Share name on the server (e.g. 'p' or 'simon_data').";
          };
          credentials = lib.mkOption {
            type = lib.types.str;
            description = "Path to the credentials file (e.g. '/etc/nixos/smb-p').";
          };
          uid = lib.mkOption {
            type = lib.types.int;
            default = 1000;
            description = "UID for the mount owner.";
          };
          gid = lib.mkOption {
            type = lib.types.int;
            default = 100;
            description = "GID for the mount owner.";
          };
          extraOptions = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Extra mount options (e.g. 'mfsymlinks' so rsync can store symlinks).";
          };
        };
      }));
      default = [];
      description = "List of CIFS/SMB shares to mount.";
    };

    private = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.anything;
      default = {};
      description = "Private, non-secret values imported at eval time from private.nix in the nix-secrets input (LAN IPs, domains, public keys, IDs). Ends up in the nix store; never put real secrets here.";
    };

    sops = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable sops-nix secret decryption.";
      };
      ageKeyFile = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/sops-nix/key.txt";
        description = "Host's post-quantum age identity (ML-KEM-768 + X25519, `age-keygen -pq`), generated at activation if missing; its recipient is written next to it as key.pub. Never point this at a file holding YubiKey identity stubs.";
      };
      host = lib.mkOption {
        type = lib.types.str;
        description = "Name of this host's secrets file in nix-secrets (hosts/<host>.yaml). Only this host's key (plus yours) is a recipient of it.";
      };
      defaultSecretsFile = lib.mkOption {
        type = lib.types.path;
        description = "Default sops secrets file. Defaults to hosts/<dotfiles.sops.host>.yaml from the private nix-secrets flake input.";
      };
      sharedSecretsFile = lib.mkOption {
        type = lib.types.path;
        description = "sops file for secrets every host needs (set sopsFile to this). Defaults to shared.yaml from the nix-secrets flake input.";
      };
      groupSecretsDir = lib.mkOption {
        type = lib.types.path;
        description = "Dir of sops files shared by a subset of hosts (groups/<name>.yaml, recipients per file in .sops.yaml). Defaults to groups/ in the nix-secrets flake input.";
      };
      smbSecretsFile = lib.mkOption {
        type = lib.types.path;
        description = "sops file with the SMB share credentials of evo + nucserver (smb-<share>). Defaults to <groupSecretsDir>/smb.yaml. The projects share (smb-p, evo + mainpc + macbook) lives in <groupSecretsDir>/smb-p.yaml.";
      };
    };

    kernel = lib.mkOption {
      type = lib.types.enum [ "default" "stable" "gaming" "none" ];
      default = "default";
      description = ''
        Kernel variant to use.
        default: linuxPackages_latest (upstream latest)
        stable: linuxPackages_6_18 (6.18 LTS, for servers)
        gaming: linuxPackages_xanmod_latest (XanMod gaming kernel)
        none: do not set boot.kernelPackages (for machines with special kernels, e.g. macbook)
      '';
    };

    asahiFairydust.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Apple Silicon only: build the Asahi kernel from the `fairydust` branch
        (experimental DisplayPort over USB-C) instead of the released
        linux-asahi. Not in the nixos-apple-silicon cache, so it compiles locally.
      '';
    };

    aurora = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Apple Silicon only, DRAFT: use the Aurora stack from Omarchy M
          (aurora-silicon/nixos-aurora): the Aurora kernel, the aura stage 2
          (m1n1 fork) and Aurora's runtime vendor-firmware handoff from the
          ESP. Edge/testing quality. Mutually exclusive with asahiFairydust.
        '';
      };
      touchId.enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Touch ID through the Secure Enclave (apple_sep driver, /dev/sep-bio,
          patched libfprint + fprintd, calibration built by
          aurora-touchid-setup). Requires aurora.enable. Shares SEP state with
          macOS: back up macOS first. Enclave state lives in /var/lib and must
          survive reinstalls.
        '';
      };
    };

    deploy = {
      target = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Include this machine as a deploy-rs target in the flake output.";
        };
        user = lib.mkOption {
          type = lib.types.str;
          default = "deploy";
          description = ''
            Dedicated system user deploy-rs logs in as. Only this user gets the
            passwordless sudo rules activation needs; the main user keeps
            password sudo.
          '';
        };
        sshUser = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "SSH user for connecting. Defaults to target.user when null.";
        };
        authorizedKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = config.dotfiles.services.ssh.authorizedKeys;
          defaultText = lib.literalExpression "config.dotfiles.services.ssh.authorizedKeys";
          description = "SSH public keys allowed to log in as the deploy user.";
        };
        from = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "192.168.1.10" ];
          description = "If set, the deploy user's keys only work from these addresses (authorized_keys from=).";
        };
        hostname = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Hostname or IP for deploy-rs. When null, derived from dotfiles.network.staticIP or dotfiles.network.hostname.";
        };
        remoteBuild = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Build the system on the remote machine instead of pushing from the deploying machine.";
        };
        trustedPublicKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Nix store public keys of the deploying machine(s) (e.g. 'mainpc:base64='), added to nix.settings.trusted-public-keys.";
        };
      };
      deployer = {
        installTool = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Install the deploy-rs binary on this machine (set on the deploying machine, e.g. mainpc).";
        };
        signingKeySecret = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Name of the sops secret containing the nix store private signing key. Set on the deploying machine to sign store paths before pushing.";
        };
      };
    };

    network = {
      wakeOnLan = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Wake-on-LAN on the network interface.";
      };
      hostname = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Hostname for the machine. Defaults to 'nixos-{pc}' if null.";
      };
      interface = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Network interface name for static IP (e.g. 'enp3s0'). Required when staticIP is set.";
      };
      staticIP = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Static IPv4 address in CIDR notation (e.g. '192.168.1.10/24'). Requires interface to be set.";
      };
      gateway = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Default gateway IP. Required when staticIP is set.";
      };
      nameservers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          config.dotfiles.private.lan.nas
          config.dotfiles.private.lan.nasV6
          "1.1.1.1"
          "2606:4700:4700::1111"
          "1.0.0.1"
          "2606:4700:4700::1001"
        ];
        defaultText = lib.literalExpression "[ private.lan.nas private.lan.nasV6 <cloudflare v4/v6> ]";
        description = "DNS nameservers.";
      };
      resolved = lib.mkEnableOption ''
        systemd-resolved as local caching stub resolver for `nameservers`. For roaming
        machines: it skips an unreachable server (the LAN NAS off the home network) and
        sticks to the next one, instead of glibc waiting out the timeout on every lookup'';
      lanHosts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "nucserver" "evo" ];
        description = "Hosts from dotfiles.private.hosts to add to /etc/hosts, so e.g. http://nucserver:8080 resolves to its LAN IP.";
      };
      ntpServer = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = config.dotfiles.private.hosts.ntpi or null;
        defaultText = lib.literalExpression "private.hosts.ntpi";
        description = "Preferred NTP server (GPS stratum-1 Pi on the LAN), tried before the NixOS pool servers; timesyncd falls back to the pool when it's unreachable. null = pool only.";
      };
    };
  };
}
