{ ... }: {
  # build123d (Python CAD on OpenCascade) + build123d-mcp for Claude Code
  # (https://github.com/pzfreo/build123d-mcp). Neither is in nixpkgs and OCP
  # is a heavy build → PyPI wheels via uv on nixpkgs' python312, with the
  # native libs the wheels dlopen on LD_LIBRARY_PATH (no system-wide nix-ld).
  # Same lib list as shells/build123d.nix (devshell for model repos).
  #
  # MCP registered through home-manager's programs.claude-code.mcpServers
  # (package = null: claude-code stays in base.nix) → mcp__plugin_hm_build123d__*.
  # Version pinned; bump mcpVersion to update. First start downloads ~100
  # wheels into ~/.cache/uv. Its own sandbox (worker subprocess, import
  # allowlist) stays on.
  flake.nixosModules.build123d = { config, lib, pkgs, ... }:
    let
      mcpVersion = "0.3.92";
      python = pkgs.python312;
      libs = with pkgs; [
        stdenv.cc.cc.lib zlib expat glib dbus
        libGL libglvnd libxkbcommon fontconfig freetype
        libx11 libxext libxrender libxi libxcursor libxfixes libxcb libxt libsm libice
      ];

      build123d-mcp = pkgs.writeShellApplication {
        name = "build123d-mcp";
        runtimeInputs = [ pkgs.uv ];
        text = ''
          export LD_LIBRARY_PATH=${lib.makeLibraryPath libs}
          export UV_PYTHON_DOWNLOADS=never
          exec uv tool run --python ${python}/bin/python3.12 build123d-mcp==${mcpVersion} "$@"
        '';
      };
    in
    lib.mkIf config.dotfiles.programs.cad.build123d.enable {
      home-manager.users.${config.dotfiles.user.name} = { ... }: {
        home.packages = [ build123d-mcp ];
        programs.claude-code = {
          enable = true;
          package = null;
          mcpServers.build123d = {
            type = "stdio";
            command = lib.getExe build123d-mcp;
          };
        };
      };
    };
}
