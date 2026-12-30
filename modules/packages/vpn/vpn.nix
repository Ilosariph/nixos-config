{ ... }: {
  flake.nixosModules.vpn = { config, pkgs, lib, ... }:
    lib.mkIf config.dotfiles.vpn.enable {
      system.activationScripts.importWireguardVPNS = {
        deps = [ "etc" ];
        text = ''
          NMCLI=${pkgs.networkmanager}/bin/nmcli

          STATE=/var/lib/nixos-vpn-import
          mkdir -p "$STATE"

          import_vpn() {
            NAME="$1"
            FILE="/etc/wireguard/$1.conf"

            if [ -f "$FILE" ]; then
              # Re-import only when the file changed or the connection is gone:
              # the delete below drops an active tunnel on every switch otherwise.
              SUM=$(${pkgs.coreutils}/bin/sha256sum "$FILE" | ${pkgs.coreutils}/bin/cut -d' ' -f1)
              if [ "$(cat "$STATE/$NAME" 2>/dev/null)" = "$SUM" ] \
                && $NMCLI -t -f NAME connection show | ${pkgs.gnugrep}/bin/grep -qxF "$NAME"; then
                return 0
              fi
              echo "Importing $NAME from $FILE"
              $NMCLI connection delete "$NAME" >/dev/null 2>&1 || true
              if ! $NMCLI connection import type wireguard file "$FILE"; then
                # No hash: retried on the next activation.
                echo "Import of $NAME failed"
                return 0
              fi
              $NMCLI connection modify "$NAME" connection.autoconnect no
              $NMCLI connection down "$NAME" >/dev/null 2>&1 || true
              echo "$SUM" > "$STATE/$NAME"
              echo "Autoconnect disabled for $NAME"
            else
              echo "Skipping $NAME (no config found at $FILE)"
            fi
          }

          ${lib.concatMapStrings (name: "import_vpn ${name}\n") config.dotfiles.vpn.accounts}
        '';
      };
    };
}
