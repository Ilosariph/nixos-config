{ ... }: {
  # Daily (container-update-notify.timer): one Discord message per new release, info only, nothing
  # is pulled. Pinned version tags: a newer tag of the same shape (ee-1.24.0 -> ee-1.29.1, via
  # ../../../image-updates.sh). Floating tags (latest): a registry digest differing from the pulled image.
  #
  # On switch/test (deploy-rs, nh, pull-switch), list oci-containers whose registry image is newer
  # than the local one, or that still run an older image than the local one. Info only: containers
  # use pull = "missing", so updating stays a manual `pull` + restart.
  flake.nixosModules.container-updates = { config, lib, pkgs, ... }:
    let
      notifyCfg = config.dotfiles.services.containerUpdates.notify;
      oci = config.virtualisation.oci-containers;
      cli =
        if oci.backend == "podman"
        then "${config.virtualisation.podman.package}/bin/podman"
        else "${config.virtualisation.docker.package}/bin/docker";
      # Digest-pinned and nix-built (imageFile) images can't drift.
      checked = lib.filterAttrs (_: c: c.imageFile == null && !(lib.hasInfix "@sha256:" c.image)) oci.containers;

      checkOne = name: c: ''
        (
          img=${lib.escapeShellArg c.image}
          unit=${lib.escapeShellArg "${oci.backend}-${name}"}
          local_digests=$(${cli} image inspect --format '{{json .RepoDigests}}' "$img" 2>/dev/null) || exit 0
          [ "$local_digests" = "null" ] && exit 0
          # Hash the raw manifest bytes as-is ($(...) would strip a trailing newline).
          if remote=$(set -o pipefail; ${pkgs.coreutils}/bin/timeout 15 ${pkgs.skopeo}/bin/skopeo inspect --raw "docker://$img" 2>/dev/null \
                | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1); then
            remote="sha256:$remote"
            case "$local_digests" in
              *"$remote"*) ;;
              *) printf '  %s: newer image in registry (%s)\n    sudo %s pull %s && sudo systemctl restart %s\n' \
                   ${name} "$img" ${oci.backend} "$img" "$unit" ;;
            esac
          else
            echo "  ${name}: couldn't check registry ($img)"
          fi
          running=$(${cli} inspect --format '{{.Image}}' ${lib.escapeShellArg name} 2>/dev/null) || exit 0
          latest=$(${cli} image inspect --format '{{.Id}}' "$img" 2>/dev/null) || exit 0
          [ "''${running#sha256:}" = "''${latest#sha256:}" ] \
            || printf '  %s: runs an older image than the pulled %s\n    sudo systemctl restart %s\n' ${name} "$img" "$unit"
        ) > "$_cuTmp/${name}" &
      '';

      # A tag with a digit is a pinned version; anything else (latest, none) floats.
      isPinned = c: builtins.match "[^:]*:[^0-9]*[0-9].*" (lib.last (lib.splitString "/" c.image)) != null;
      pinned = lib.filterAttrs (_: isPinned) checked;
      floating = lib.filterAttrs (_: c: !isPinned c) checked;

      floatingOne = name: c: ''
        (
          img=${lib.escapeShellArg c.image}
          local_digests=$(${cli} image inspect --format '{{json .RepoDigests}}' "$img" 2>/dev/null) || exit 0
          [ "$local_digests" = "null" ] && exit 0
          remote=$(set -o pipefail; timeout 15 skopeo inspect --raw "docker://$img" 2>/dev/null | sha256sum | cut -d' ' -f1) || exit 0
          case "$local_digests" in
            *"sha256:$remote"*) ;;
            *) echo "  ${name}: new image for $img (sha256:''${remote:0:12})" ;;
          esac
        ) > "$tmp/f-${name}" &
      '';

      pinnedArgs = lib.concatStringsSep " "
        (lib.mapAttrsToList (n: c: "--named ${lib.escapeShellArg n} ${lib.escapeShellArg c.image}") pinned);

      notifyScript = pkgs.writeShellScript "container-update-notify" ''
        set -uo pipefail
        export PATH=${lib.makeBinPath (with pkgs; [ bash coreutils gawk gnused gnugrep skopeo jq curl ])}:$PATH
        state=/var/lib/container-update-notify/seen
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        ${lib.concatStrings (lib.mapAttrsToList floatingOne floating)}
        ${lib.optionalString (pinned != { }) ''
          bash ${../../../image-updates.sh} ${pinnedArgs} | grep -F -- ' -> ' > "$tmp/pinned" &
        ''}
        wait
        cat "$tmp"/* 2>/dev/null | sort > "$tmp/all.txt"
        touch "$state"
        # Announce only lines not announced before; a later release of the same image is a new line.
        new=$(grep -vxFf "$state" "$tmp/all.txt" || true)
        # Forget lines that are gone (bumped or pulled), so they're announced again if they return.
        cp "$tmp/all.txt" "$state"
        [ -n "$new" ] || exit 0
        echo "$new"
        host=$(cat /proc/sys/kernel/hostname)
        desc=$(printf '```\n%s\n```\nlatest: `ssh -t %s sudo container-update <name>` (or `--all`) pulls + restarts.\nPinned tag: bump it in the nix config, then deploy.' "$new" "$host" | head -c 3900)
        jq -n --arg t "📦 Container updates on $host" --arg d "$desc" \
          '{embeds: [{title: $t, description: $d, color: 3447003, timestamp: (now | todate)}]}' \
          | curl -fsS -m 10 --retry 3 -H 'Content-Type: application/json' -d @- "$(cat "$CREDENTIALS_DIRECTORY/webhook")" >/dev/null
      '';

      # `sudo container-update <name>... | --all`: pull a floating-tag image and restart its unit if
      # the pulled image differs from the running one. Pinned tags only print how to bump them: the
      # tag is in the unit, so a new one needs a deploy. No args: list the containers.
      updateTool = pkgs.writeShellScriptBin "container-update" ''
        set -uo pipefail
        declare -A image=( ${lib.concatStrings (lib.mapAttrsToList (n: c: "[${lib.escapeShellArg n}]=${lib.escapeShellArg c.image} ") checked)})
        declare -A floats=( ${lib.concatStrings (lib.mapAttrsToList (n: _: "[${lib.escapeShellArg n}]=1 ") floating)})
        list() {
          for n in $(printf '%s\n' "''${!image[@]}" | sort); do
            if [ -n "''${floats[$n]:-}" ]; then kind=latest; else kind=pinned; fi
            printf '  %-20s %-7s %s\n' "$n" "$kind" "''${image[$n]}"
          done
        }
        if [ $# -eq 0 ]; then
          echo "Usage: sudo container-update <name>... | --all   (--all: every latest-tag container)"
          list
          exit 0
        fi
        [ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo container-update $*" >&2; exit 1; }
        if [ "$1" = --all ]; then
          set -- $(printf '%s\n' "''${!floats[@]}" | sort)
        fi
        rc=0
        for n in "$@"; do
          img=''${image[$n]:-}
          if [ -z "$img" ]; then
            echo "$n: no such container. Known:" >&2; list >&2; rc=1; continue
          fi
          if [ -z "''${floats[$n]:-}" ]; then
            echo "$n: pinned to $img. Bump the tag in the nix config and deploy."
            continue
          fi
          echo "$n: pulling $img"
          ${cli} pull -q "$img" >/dev/null || { echo "$n: pull failed" >&2; rc=1; continue; }
          running=$(${cli} inspect --format '{{.Image}}' "$n" 2>/dev/null || true)
          pulled=$(${cli} image inspect --format '{{.Id}}' "$img")
          if [ "''${running#sha256:}" = "''${pulled#sha256:}" ]; then
            echo "$n: already up to date"
          else
            echo "$n: restarting ${oci.backend}-$n"
            systemctl restart "${oci.backend}-$n.service" || rc=1
            systemctl is-active --quiet "${oci.backend}-$n.service" && echo "$n: running" || { echo "$n: not active, see journalctl -u ${oci.backend}-$n" >&2; rc=1; }
          fi
        done
        # Pulling removes the floating lines from the next Discord check by itself.
        exit $rc
      '';
    in
    {
      options.dotfiles.services.containerUpdates.notify = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Daily Discord message about new releases of this host's oci-containers images.";
        };
        webhookSecret = lib.mkOption {
          type = lib.types.str;
          default = "container-updates-discord-webhook";
          description = "sops secret in the shared secrets file holding the Discord webhook URL.";
        };
        calendar = lib.mkOption {
          type = lib.types.str;
          default = "daily";
          description = "systemd OnCalendar of the check.";
        };
      };

      config = lib.mkIf (checked != { }) (lib.mkMerge [
        (lib.mkIf notifyCfg.enable {
          sops.secrets.${notifyCfg.webhookSecret}.sopsFile = config.dotfiles.sops.sharedSecretsFile;
          systemd.services.container-update-notify = {
            description = "Discord message about new container image releases";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = notifyScript;
              StateDirectory = "container-update-notify";
              LoadCredential = "webhook:${config.sops.secrets.${notifyCfg.webhookSecret}.path}";
            };
          };
          systemd.timers.container-update-notify = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = notifyCfg.calendar;
              RandomizedDelaySec = "1h";
              Persistent = true;
            };
          };
        })
        {
          environment.systemPackages = [ updateTool ];
          system.activationScripts.containerUpdates = {
            # Not at boot (no network yet, and nobody reads it there), not on dry-activate / boot.
            text = ''
              case "''${NIXOS_ACTION:-}" in
                switch|test)
                  _cuTmp=$(${pkgs.coreutils}/bin/mktemp -d)
                  ${lib.concatStrings (lib.mapAttrsToList checkOne checked)}
                  wait
                  _cuOut=$(${pkgs.coreutils}/bin/cat "$_cuTmp"/*)
                  rm -rf "$_cuTmp"
                  if [ -n "$_cuOut" ]; then
                    echo "container updates available:"
                    echo "$_cuOut"
                  fi
                  ;;
              esac
            '';
          };
        }
      ]);
    };
}
