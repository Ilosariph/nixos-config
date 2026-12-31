# Modded Arma 3: Nimble (Swifty-compatible) syncs each repo from private.nix
# `arma.repos` into the Proton prefix, a user timer re-syncs them, and every
# repo gets a launcher entry that starts Arma with that repo's mods (and the
# Windows TeamSpeak 3 client in the same prefix, for TFAR/ACRE).
{ ... }: {
  flake.nixosModules.arma = { config, lib, pkgs, ... }:
    let
      cfg = config.dotfiles.programs.arma;
      nimble = pkgs.callPackage ./_package.nix { };
      repos = config.dotfiles.private.arma.repos or { };
      ids = lib.attrNames repos;

      ts3 = cfg.teamspeak;

      # `arma-ts3 [start|install [exe]|plugin <file>]`: Windows TS3 client in Arma's Proton
      # prefix, so TFAR/ACRE plugins talk to Arma (named pipes need the same wineserver).
      # Not fetched by nix: the download sits behind a Cloudflare challenge.
      # protontricks runs in its own sandbox (private /tmp → own wineserver), so `start`
      # is for setup only; with Arma, arma-steam-wrap starts TS3 inside Steam's sandbox.
      armaTs3 = pkgs.writeShellApplication {
        name = "arma-ts3";
        runtimeInputs = [ config.programs.steam.protontricks.package pkgs.coreutils pkgs.procps pkgs.util-linux pkgs.xdg-utils pkgs.libnotify ];
        text = ''
          drive_c=${lib.escapeShellArg cfg.driveC}
          dir="$drive_c/Program Files/TeamSpeak 3 Client"
          exe="$dir/ts3client_win64.exe"
          log=${ts3Log}
          mkdir -p "$(dirname "$log")"

          note() { echo "$1" >&2; notify-send -a "TeamSpeak 3" "TeamSpeak 3 (Arma)" "$1"; }
          running() { ${ts3Up}; }
          # Wine doesn't map unix paths in arguments
          winpath() { local p; p=$(realpath "$1"); echo "Z:''${p//\//\\}"; }

          install() {
            local inst=''${1:-} f
            if [ -z "$inst" ]; then
              for f in "$HOME"/Downloads/TeamSpeak3-Client-win64-*.exe; do
                [ -f "$f" ] || continue
                if [ -z "$inst" ] || [ "$f" -nt "$inst" ]; then inst=$f; fi
              done
            fi
            if [ -z "$inst" ] || [ ! -f "$inst" ]; then
              note "Not installed yet: download the TeamSpeak 3 Windows 64-bit client to ~/Downloads, then start this again (or arma-ts3 install <exe>)."
              setsid -f xdg-open https://www.teamspeak.com/en/downloads/ >/dev/null 2>&1 || true
              return 1
            fi
            if [ ! -d "$drive_c" ]; then
              note "Arma's Proton prefix ($drive_c) is missing: start Arma once with Proton first."
              return 1
            fi
            notify-send -a "TeamSpeak 3" "TeamSpeak 3 (Arma)" "Installing into Arma's prefix…"
            protontricks-launch --appid 107410 "$inst" /S
            [ -f "$exe" ] || { note "Install failed: $exe missing"; return 1; }
          }

          start() {
            running && return 0
            [ -f "$exe" ] || install || return 1
            echo "$(date '+%F %T') starting TeamSpeak 3" >> "$log"
            setsid -f protontricks-launch --appid 107410 "$exe" </dev/null >> "$log" 2>&1
          }

          case "''${1:-start}" in
            start) start ;;
            install) shift; install "''${1:-}" ;;
            plugin)
              [ $# -eq 2 ] && [ -f "$2" ] || { echo "usage: arma-ts3 plugin <file.ts3_plugin>" >&2; exit 2; }
              [ -f "$dir/package_inst.exe" ] || install || exit 1
              protontricks-launch --appid 107410 "$dir/package_inst.exe" "$(winpath "$2")"
              ;;
            *) echo "usage: arma-ts3 [start|install [exe]|plugin <file.ts3_plugin>]" >&2; exit 2 ;;
          esac
        '';
      };

      # One-shot Arma args from `arma-mods launch`, read by arma-steam-wrap (Steam's FHS
      # binds /run, not /tmp)
      pendingArgs = "\"\${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/arma-mods/launch-args\"";
      # Wine processes show Windows paths (`S:\…\Arma3_x64.exe`, `C:\…\ts3client_win64.exe`):
      # matching the backslash skips wrappers whose args hold the unix path; -i for the case
      ts3Pattern = "'\\\\ts3client_win64\\.exe'";
      armaPattern = "'\\\\arma3_x64\\.exe'";
      ts3Up = "pgrep -if ${ts3Pattern} >/dev/null";
      armaUp = "pgrep -if ${armaPattern} >/dev/null";
      armaPid = "pgrep -oif ${armaPattern} || true";
      ts3Log = "\"\${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/arma-mods/ts3.log\"";

      # Prefix for Arma's Steam launch options (`PROTON_ENABLE_WAYLAND=1 arma-steam-wrap %command%`):
      # appends the pending args (≤ 5 min old, used once) to Arma's command line and, for
      # these launches, starts TS3 once Arma runs, with the same Steam runtime + Proton
      # (`_v2-entry-point --verb=run -- …/proton run ts3client_win64.exe`).
      # Runs inside Steam's sandbox, so TS3 shares Arma's /tmp and with it its wineserver.
      armaSteamWrap = pkgs.writeShellApplication {
        name = "arma-steam-wrap";
        runtimeInputs = [ pkgs.coreutils pkgs.procps pkgs.libnotify ];
        text = ''
          pending=${pendingArgs}
          log=${ts3Log}

          # Internal: `arma-steam-wrap --ts3 <launch pid> <cmd…>` runs <cmd> (TS3) once an Arma
          # instance has been up 30 s. Arma restarts itself once after loading addons and TS3 died
          # with the first instance, so a new instance gets TS3 again if it's gone (TS3 closed by
          # hand during one instance stays closed). Closes TS3 once Arma is gone for 30 s or the
          # launch ends: Steam counts the session as running while any process it started lives,
          # and Proton's waitforexitandrun waits for the prefix's wineserver (kept up by TS3).
          # Steam's 32-bit overlay in LD_PRELOAD makes every 64-bit tool here log an ld.so error.
          if [ "''${1:-}" = --ts3 ]; then
            main=$2
            shift 2
            unset LD_PRELOAD
            ts() { echo "$(date '+%F %T') $*"; }
            alive() { kill -0 "$main" 2>/dev/null; }
            job=""
            stop_job() {
              [ -n "$job" ] || return 0
              kill "$job" 2>/dev/null || true
              sleep 2
              kill -9 "$job" 2>/dev/null || true
              job=""
            }
            # ARMA_TS3_PROTON_LOG=1 (in Arma's launch options): Proton's log of TS3 as
            # steam-107410.log next to ts3.log. Off by default: it grows on tmpfs all session.
            if [ -n "''${ARMA_TS3_PROTON_LOG:-}" ]; then
              export PROTON_LOG=1 PROTON_LOG_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/arma-mods"
            fi
            # TS3's "default" playback/capture device follows these (Wine's named devices show red)
            ${lib.optionalString (ts3.sink != null) "export PULSE_SINK=${lib.escapeShellArg ts3.sink}"}
            ${lib.optionalString (ts3.source != null) "export PULSE_SOURCE=${lib.escapeShellArg ts3.source}"}
            pid="" since=0 ts3_for="" gone=0 started=0 x11_retry=0
            for ((n = 0; ; n++)); do
              alive || break
              cur=$(${armaPid})
              if [ -z "$cur" ]; then
                gone=$((gone + 1))
                [ -n "$ts3_for" ] && [ "$gone" -ge 30 ] && break
                [ -z "$ts3_for" ] && [ "$n" -ge 600 ] && { ts "Arma wasn't up within 10 min"; exit 0; }
                sleep 1
                continue
              fi
              gone=0
              if [ "$cur" != "$pid" ]; then pid=$cur; since=$n; fi
              if [ "$ts3_for" != "$pid" ] && [ $((n - since)) -ge 30 ]; then
                if ! ${ts3Up}; then
                  stop_job  # Proton's wrapper may outlive a crashed TS3
                  ts "Arma ($pid) up, starting TeamSpeak 3: $*"
                  "$@" &
                  job=$!
                  started=$n
                fi
                ts3_for=$pid
              fi
              # TS3 gone within 20 s of its start under Wine's Wayland driver: try once on X11
              # (Arma on Wayland has no X windows, so no BadWindow clash)
              if [ -n "$job" ] && [ "$x11_retry" = 0 ] && [ -n "''${PROTON_ENABLE_WAYLAND:-}" ] \
                && [ $((n - started)) -le 20 ] && ! kill -0 "$job" 2>/dev/null && ! ${ts3Up}; then
                rc=0; wait "$job" || rc=$?
                ts "TeamSpeak 3 exited ($rc) right after its start under Wayland, retrying with X11"
                x11_retry=1
                env -u PROTON_ENABLE_WAYLAND "$@" &
                job=$!
                started=$n
              fi
              sleep 1
            done
            ts "Arma exited, closing TeamSpeak 3"
            pkill -if ${ts3Pattern} || true
            for _ in $(seq 15); do
              ${ts3Up} || break
              sleep 1
            done
            pkill -9 -if ${ts3Pattern} || true
            stop_job
            exit 0
          fi

          start_ts3() {
            local exe=${lib.escapeShellArg "${cfg.driveC}/Program Files/TeamSpeak 3 Client/ts3client_win64.exe"}
            local args=("$@") cmd=() i first=-1 last=-1
            [ -f "$exe" ] || return 0
            for i in "''${!args[@]}"; do
              case "''${args[$i]}" in
                */_v2-entry-point) [ "$first" -ge 0 ] || first=$i ;;
                */proton) last=$i ;;
              esac
            done
            if [ "$last" -lt 0 ]; then
              echo "$(date '+%F %T') no proton in the launch command, not starting TeamSpeak 3: $*"
              return 0
            fi
            [ "$first" -ge 0 ] || first=$last
            for ((i = first; i <= last; i++)); do
              if [ "''${args[$i]}" = --verb=waitforexitandrun ]; then cmd+=(--verb=run); else cmd+=("''${args[$i]}"); fi
            done
            cmd+=(run "$exe")
            # Wine shares X window ids between the processes of a prefix: TS3 on the desktop's
            # display beside Arma on gamescope's own one dies with BadWindow (first keypress)
            for i in "''${args[@]}"; do
              case "$i" in
                gamescope | */gamescope)
                  notify-send -u critical -a "TeamSpeak 3" "TeamSpeak 3 (Arma)" "Arma runs in gamescope: TeamSpeak 3 will crash (different X display). Use launch options: PROTON_ENABLE_WAYLAND=1 arma-steam-wrap %command% (with GE-Proton)"
                  break ;;
              esac
            done
            # Started outside Steam (arma-ts3 start): own wineserver, ACRE/TFAR can't reach it
            if ${ts3Up}; then
              notify-send -a "TeamSpeak 3" "TeamSpeak 3 (Arma)" "Restarting TeamSpeak 3 inside Arma's Wine, so ACRE/TFAR can reach it"
              pkill -if ${ts3Pattern} || true
            fi
            setsid -f "$0" --ts3 "$$" "''${cmd[@]}"
          }

          if [ -f "$pending" ] && [ $(( $(date +%s) - $(stat -c %Y "$pending") )) -le 300 ]; then
            mapfile -t extra < "$pending"
            rm -f "$pending"
            ${lib.optionalString (ts3.enable && ts3.autoStart) ''
              mkdir -p "$(dirname "$log")"
              start_ts3 "$@" </dev/null >> "$log" 2>&1 || true
            ''}
            exec "$@" "''${extra[@]}"
          fi
          rm -f "$pending"
          exec "$@"
        '';
      };

      # Nimble quirk: mods dropped from a repo stay on disk (not loaded: launch only passes the
      # repo.json's required mods); Steam asks for confirmation when steam://run gets custom args.
      armaMods = pkgs.writeShellApplication {
        name = "arma-mods";
        runtimeInputs = [ nimble pkgs.coreutils pkgs.gnugrep pkgs.util-linux pkgs.procps pkgs.xdg-utils pkgs.libnotify pkgs.curl pkgs.jq pkgs.getent pkgs.gawk ];
        text = ''
          drive_c=${lib.escapeShellArg cfg.driveC}
          # Exactly one trailing slash; Nimble appends `repo.json` / `<mod>/mod.srf` (patched in _package.nix)
          declare -A urls=(${lib.concatMapStringsSep " " (id:
            "[${lib.escapeShellArg id}]=${lib.escapeShellArg
              (lib.removeSuffix "/" (lib.removeSuffix "repo.json" (lib.removeSuffix "/" repos.${id}.url)) + "/")}") ids})

          usage() { echo "usage: arma-mods sync|launch <repo> | list" >&2; exit 2; }
          [ $# -ge 1 ] || usage
          cmd=$1
          if [ "$cmd" = list ]; then
            for id in "''${!urls[@]}"; do echo "$id ''${urls[$id]}"; done
            exit 0
          fi
          if [ $# -ne 2 ] || { [ "$cmd" != sync ] && [ "$cmd" != launch ]; }; then usage; fi
          id=$2
          [ -n "''${urls[$id]:-}" ] || { echo "unknown repo: $id" >&2; exit 2; }
          dir="$drive_c/nimble/$id"
          pending=${pendingArgs}

          # In the launcher's kitty window: keep it open after a failure or a manual sync
          on_exit() {
            local rc=$?
            [ -n "''${ARMA_MODS_WINDOW:-}" ] || return 0
            [ "$rc" -ne 0 ] || [ "$cmd" = sync ] || return 0
            echo
            if [ "$rc" -eq 0 ]; then echo "Done."; else echo "Failed (exit $rc)."; fi
            read -rp "Press Enter to close " _ || true
          }
          trap on_exit EXIT

          # The prefix is made by Proton on Arma's first start; don't create it ourselves.
          if [ ! -d "$drive_c" ]; then
            # Arma 3 has a native Linux build, which never creates the Proton prefix
            msg="Arma's Proton prefix ($drive_c) is missing: set Arma 3 to Proton in Steam (Properties → Compatibility) and start it once."
            echo "$msg" >&2
            [ "$cmd" = launch ] && notify-send -a "Arma 3" "Arma 3" "$msg"
            exit 1
          fi

          # Per-repo lock on fd 9, so timer, "Sync mods now" and launch never sync the same dir at once.
          mkdir -p "$dir"
          exec 9>"$dir/.lock"
          if [ "$cmd" = launch ] && ! flock -n 9; then
            notify-send -a "Arma 3" "Arma 3 ($id)" "Waiting for running mod sync…"
          fi
          flock 9

          # nimble sync exits 0 even when downloads fail, so check its output too.
          # .synced-ok: some sync completed once; .sync-failed: the latest one didn't.
          do_sync() {
            local log rc=0
            log=$(mktemp)
            # Only stdout through tee: the progress bars on stderr need the terminal
            nimble sync --repo-url "''${urls[$id]}" --path "$dir" | tee "$log" || rc=1
            grep -q "error occured while downloading" "$log" && rc=1
            rm -f "$log"
            if [ "$rc" -eq 0 ]; then
              touch "$dir/.synced-ok"; rm -f "$dir/.sync-failed"
              # From repo.json, which nimble doesn't use for these: extra launch args (e.g. CDLC
              # -mod=ef), the current required mods (nimble-cache.json keeps dropped ones) and
              # the first game server (address, port, password lines) for -connect
              local repo
              if repo=$(curl -fsS "''${urls[$id]}repo.json"); then
                jq -r '.clientParameters // ""' <<< "$repo" > "$dir/.client-params" || true
                jq -r '.requiredMods[]? | select(.enabled != false) | .modName' <<< "$repo" > "$dir/.required-mods" || true
                (umask 077; jq -r '.servers[0] // empty | select(.address // "" | length > 0)
                  | .address, (.port // "2302"), (.password // "")' <<< "$repo" > "$dir/.server") || true
              fi
            else
              touch "$dir/.sync-failed"
            fi
            return "$rc"
          }

          case "$cmd" in
            sync)
              # A fresh pending file: a launch is on its way through Steam (Arma not up yet)
              if ${armaUp} || { [ -f "$pending" ] && [ $(( $(date +%s) - $(stat -c %Y "$pending") )) -le 300 ]; }; then
                # exit 0: no retry needed, launch syncs before every start anyway
                echo "Arma 3 is running or starting, skipping sync of $id"
                exit 0
              fi
              do_sync
              ;;
            launch)
              if ${armaUp}; then
                notify-send -a "Arma 3" "Arma 3" "Arma 3 is already running"
                exit 0
              fi
              # Always sync (Nimble only fetches changed files); fall back to the
              # mods present if an earlier sync succeeded, else abort.
              if [ -e "$dir/.synced-ok" ]; then
                notify-send -a "Arma 3" "Arma 3 ($id)" "Syncing mods…"
              else
                notify-send -a "Arma 3" "Arma 3 ($id)" "First sync, this can take a while…"
              fi
              if ! do_sync; then
                if [ ! -e "$dir/.synced-ok" ]; then
                  notify-send -u critical -a "Arma 3" "Arma 3 ($id)" "Mod sync failed"
                  exit 1
                fi
                notify-send -a "Arma 3" "Arma 3 ($id)" "Last mod sync failed, launching with the mods already present"
              fi
              exec 9>&-  # don't hand the lock to Steam/Arma
              # steam://run with custom args makes Steam ask for confirmation (its dialog
              # broke on the long mod list), so the args go through a one-shot file that
              # arma-steam-wrap (in Arma's Steam launch options) appends to Arma's command
              # Required mods of the repo that are on disk; nimble-cache.json as fallback
              if [ -s "$dir/.required-mods" ]; then
                mods=""
                while IFS= read -r m; do
                  if [ -n "$m" ] && [ -d "$dir/$m" ]; then mods+="''${mods:+;}c:/nimble/$id/$m"; fi
                done < "$dir/.required-mods"
              else
                # shellcheck disable=SC2016
                mods=$(jq -r --arg base "c:/nimble/$id/" '[.mods[].name | $base + .] | join(";")' "$dir/nimble-cache.json")
              fi
              client=()
              read -ra client < "$dir/.client-params" || true
              mkdir -p "$(dirname "$pending")"
              connect=()
              ${lib.optionalString cfg.autoConnect ''
              # Join the repo's server right away, like Swifty (DNS resolved here, outside Steam's sandbox)
              if [ -s "$dir/.server" ]; then
                { read -r addr; read -r port; read -r pass; } < "$dir/.server" || true
                ip=$(getent ahostsv4 "$addr" | awk 'NR == 1 { print $1 }') || true
                connect=("-connect=''${ip:-$addr}" "-port=$port")
                if [ -n "''${pass:-}" ]; then connect+=("-password=$pass"); fi
              fi
              ''}
              (umask 077; printf '%s\n' -noLauncher "-mod=$mods" "''${client[@]}" "''${connect[@]}" > "$pending")
              # xdg-open may stay in the foreground until Steam exits
              setsid -f xdg-open steam://rungameid/107410 </dev/null >/dev/null 2>&1
              # Args still unused after 5 min (the wrapper's limit): the wrapper isn't in the launch options
              # shellcheck disable=SC2016
              setsid -f ${pkgs.bash}/bin/bash -c 'sleep 305; [ -f "$1" ] || exit 0; notify-send -u critical -a "Arma 3" "Arma 3" "Mods not passed: set Arma 3 launch options in Steam to: PROTON_ENABLE_WAYLAND=1 arma-steam-wrap %command% (with GE-Proton)"' _ "$pending" </dev/null >/dev/null 2>&1
              ;;
            *) usage ;;
          esac
        '';
      };

      unit = id: "arma-sync-${id}";
      # Sync progress (nimble's progress bars) in a kitty window
      inKitty = cmd: id: "${lib.getExe pkgs.kitty} --class arma-mods ${pkgs.coreutils}/bin/env ARMA_MODS_WINDOW=1 ${lib.getExe armaMods} ${cmd} ${id}";
    in
    lib.mkIf cfg.enable {
      programs.steam.protontricks.enable = lib.mkIf ts3.enable true;
      # GE-Proton has Wine's Wayland driver (PROTON_ENABLE_WAYLAND), which keeps the pointer in Arma on
      # several monitors (X11 via xwayland-satellite doesn't); TS3 crashed under the older GE-Proton10-34
      programs.steam.extraCompatPackages = [ pkgs.proton-ge-bin ];

      assertions = [{
        assertion = config.dotfiles.programs.steam.enable;
        message = "dotfiles.programs.arma needs dotfiles.programs.steam.enable (Arma runs through Steam/Proton).";
      }] ++ map (id: {
        assertion = builtins.match "[A-Za-z0-9_-]+" id != null && repos.${id} ? url;
        message = "private.nix arma.repos.${id}: id must match [A-Za-z0-9_-]+ and set `url`.";
      }) ids;

      home-manager.users.${config.dotfiles.user.name} = { ... }: {
        home.packages = [ nimble armaMods armaSteamWrap ] ++ lib.optional ts3.enable armaTs3;

        # Tab completion: subcommands, then repo ids (descriptions: launcher names)
        xdg.configFile."fish/completions/arma-mods.fish".text = ''
          complete -c arma-mods -f
          complete -c arma-mods -n __fish_use_subcommand -a sync -d "Sync a repo's mods"
          complete -c arma-mods -n __fish_use_subcommand -a launch -d "Sync, then start Arma with the repo's mods"
          complete -c arma-mods -n __fish_use_subcommand -a list -d "List repos"
        '' + lib.concatMapStrings (id: ''
          complete -c arma-mods -n "__fish_seen_subcommand_from sync launch; and test (count (commandline -opc)) -eq 2" -a ${lib.escapeShellArg id} -d ${lib.escapeShellArg (repos.${id}.name or id)}
        '') ids;
        xdg.dataFile."bash-completion/completions/arma-mods".text = ''
          _arma_mods() {
            local cur=''${COMP_WORDS[COMP_CWORD]}
            case $COMP_CWORD in
              1) mapfile -t COMPREPLY < <(compgen -W "sync launch list" -- "$cur") ;;
              2) [[ ''${COMP_WORDS[1]} == @(sync|launch) ]] && mapfile -t COMPREPLY < <(compgen -W ${lib.escapeShellArg (toString ids)} -- "$cur") ;;
            esac
          }
          complete -F _arma_mods arma-mods
        '';
        xdg.configFile."fish/completions/arma-ts3.fish" = lib.mkIf ts3.enable { text = ''
          complete -c arma-ts3 -f
          complete -c arma-ts3 -n __fish_use_subcommand -a start -d "Start TeamSpeak 3 alone, for setup (installs it first if needed)"
          complete -c arma-ts3 -n __fish_use_subcommand -a install -d "Install from ~/Downloads or the given installer"
          complete -c arma-ts3 -n __fish_use_subcommand -a plugin -d "Install a .ts3_plugin (TFAR)"
          complete -c arma-ts3 -n "__fish_seen_subcommand_from install" -F -a "(__fish_complete_suffix .exe)"
          complete -c arma-ts3 -n "__fish_seen_subcommand_from plugin" -F -a "(__fish_complete_suffix .ts3_plugin)"
        ''; };
        xdg.dataFile."bash-completion/completions/arma-ts3" = lib.mkIf ts3.enable { text = ''
          _arma_ts3() {
            local cur=''${COMP_WORDS[COMP_CWORD]}
            case $COMP_CWORD in
              1) mapfile -t COMPREPLY < <(compgen -W "start install plugin" -- "$cur") ;;
              2) [[ ''${COMP_WORDS[1]} == @(install|plugin) ]] && mapfile -t COMPREPLY < <(compgen -f -- "$cur") ;;
            esac
          }
          complete -o filenames -F _arma_ts3 arma-ts3
        ''; };

        systemd.user.services = lib.listToAttrs (map (id: {
          name = unit id;
          value = {
            Unit = {
              Description = "Nimble mod sync (${id})";
              # Stop retrying a permanent failure (interval > burst × RestartSec)
              StartLimitIntervalSec = "2h";
              StartLimitBurst = 4;
            };
            Service = {
              Type = "oneshot";
              ExecStart = "${lib.getExe armaMods} sync ${id}";
              Nice = 10;
              IOSchedulingClass = "idle";
              # Persistent catch-up at login often runs before the network is up
              Restart = "on-failure";
              RestartSec = "5min";
            };
          };
        }) ids);

        systemd.user.timers = lib.listToAttrs (map (id: {
          name = unit id;
          value = {
            Unit.Description = "Periodic Nimble mod sync (${id})";
            Timer = {
              OnCalendar = cfg.syncCalendar;
              Persistent = true;
              RandomizedDelaySec = "30m";
            };
            Install.WantedBy = [ "timers.target" ];
          };
        }) ids);

        xdg.desktopEntries = lib.listToAttrs (map (id: {
          name = "arma3-${id}";
          value = {
            name = repos.${id}.name or "Arma 3 (${id})";
            exec = inKitty "launch" id;
            icon = "steam";
            terminal = false;
            type = "Application";
            categories = [ "Game" ];
            actions.sync = {
              name = "Sync mods now";
              exec = inKitty "sync" id;
            };
          };
        }) ids) // lib.optionalAttrs ts3.enable {
          arma3-teamspeak = {
            name = "TeamSpeak 3 (Arma)";
            exec = "${lib.getExe armaTs3} start";
            icon = "teamspeak";
            terminal = false;
            type = "Application";
            categories = [ "Network" "Chat" ];
          };
        };
      };
    };
}
