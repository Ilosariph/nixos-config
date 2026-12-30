# Login brute-force scenarios on traefik's access log for single sites, set by
# other modules (nix-private): captcha after `capacity` failed logins (POST
# answered 401 on `path`), then the generic vps/http-auth-bf-ban bans.
{ lib, ... }:
{
  options.dotfiles.vps.crowdsec.loginScenarios = lib.mkOption {
    type = lib.types.listOf (lib.types.submodule {
      options = {
        name = lib.mkOption { type = lib.types.str; description = "Scenario name, e.g. vps/foo-bf."; };
        capacity = lib.mkOption { type = lib.types.int; default = 5; description = "Failed logins before the captcha."; };
        description = lib.mkOption { type = lib.types.str; };
        label = lib.mkOption { type = lib.types.str; };
        service = lib.mkOption { type = lib.types.str; };
        path = lib.mkOption { type = lib.types.str; description = "Login request path prefix."; };
        domain = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "Only this host name (target_fqdn)."; };
      };
    });
    default = [ ];
    description = "Per-site login brute-force scenarios (captcha remediation).";
  };
}
