{ ... }: {
  flake.nixosModules.fish = { config, lib, ... }:
    lib.mkIf config.dotfiles.programs.fish.enable {
      home-manager.users.${config.dotfiles.user.name} = { ... }: {
        programs.starship = {
          enable = true;
          enableFishIntegration = true;
          settings = {
            add_newline = false;
            character = {
              success_symbol = "[➜](bold green)";
              error_symbol = "[➜](bold red)";
            };
            git_branch = {
              symbol = " ";
              style = "bold purple";
            };
            package.disabled = true;
            directory = {
              truncation_length = 3;
              style = "bold cyan";
            };
          };
        };
        programs.fish = {
          enable = true;
          # Ctrl+Backspace arrives as ^H (ctrl-h) inside tmux: kitty ignores tmux's extended-keys request
          interactiveShellInit = ''
            bind ctrl-h backward-kill-word
          '';
        };
        programs.fzf = {
          enable = true;
          enableFishIntegration = true;
        };
      };
    };
}
