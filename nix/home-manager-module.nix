{
  self,
  inputs,
}: {
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.programs.aurora-shell;
  system = pkgs.stdenv.hostPlatform.system;
  auroraPkgs = self.packages.${system};
  rootPath = self.outPath;

  immutableSubdirs = [
    "mango"
    "quickshell"
    "matugen"
    "foot"
    "fastfetch"
    "xdg-desktop-portal"
    "zsh"
  ];

  # Keep user-mutable state files writable outside the Nix store when manageConfigs = true
  userOwnedFiles = [
    "mango/theme.conf"
    "mango/mode.conf"
    "mango/local.conf"
    "quickshell/colors.json"
    "quickshell/theme-state.json"
    "quickshell/shell-mode.json"
    "quickshell/shell-prefs.json"
    "quickshell/mode-prefs.json"
    "quickshell/hidden-apps.json"
    "foot/colors.ini"
    "foot/foot.ini"
    "zsh/local.zsh"
    "zsh/prefs.zsh"
    "zsh/theme.zsh"
    "fastfetch/config.jsonc"
  ];
in {
  options.programs.aurora-shell = {
    enable = lib.mkEnableOption "Aurora Shell 2.1 Home Manager environment";

    installPackages = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install the complete Aurora Shell dependency bundle into home.packages.";
    };

    manageConfigs = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Declaratively link non-mutable config files into ~/.config (leave false to let Aurora Settings and ./install.sh manage them mutably).";
    };

    installFonts = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose bundled IBM Plex, JetBrains Mono, and Symbols Nerd Font to Home Manager fontconfig.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages =
      lib.optional cfg.installPackages auroraPkgs.aurora-deps
      ++ lib.optional cfg.installFonts auroraPkgs.aurora-fonts;

    fonts.fontconfig.enable = lib.mkIf cfg.installFonts true;

    home.sessionVariables = {
      ZDOTDIR = "${config.xdg.configHome}/zsh";
    };

    xdg.configFile = lib.mkIf cfg.manageConfigs (
      let
        collectFiles = dir: let
          entries = builtins.readDir (rootPath + "/config/" + dir);
          processEntry = name: type: let
            rel = "${dir}/${name}";
          in
            if type == "directory"
            then collectFiles rel
            else if builtins.elem rel userOwnedFiles
            then {}
            else {
              "${rel}" = {
                source = rootPath + "/config/" + rel;
                force = true;
              };
            };
        in
          lib.foldl' (acc: name: acc // processEntry name entries.${name}) {} (builtins.attrNames entries);
      in
        (lib.foldl' (acc: d: acc // collectFiles d) {} immutableSubdirs)
        // {
          "quickshell/bin/aurora-fm" = {
            source = "${auroraPkgs.aurora-fm}/bin/aurora-fm";
            force = true;
          };
          "quickshell/bin/mango-fm" = {
            source = "${auroraPkgs.aurora-fm}/bin/aurora-fm";
            force = true;
          };
          "quickshell/bin/aurora-backend" = {
            source = "${auroraPkgs.aurora-backend}/bin/aurora-backend";
            force = true;
          };
          "quickshell/bin/aurora-powerd" = {
            source = "${auroraPkgs.aurora-powerd}/bin/aurora-powerd";
            force = true;
          };
          "quickshell/bin/aurora-editor" = {
            source = "${auroraPkgs.aurora-editor}/bin/aurora-editor";
            force = true;
          };
          "quickshell/bin/aurora-player" = {
            source = "${auroraPkgs.aurora-player}/bin/aurora-player";
            force = true;
          };
          "quickshell/bin/aurora-link" = {
            source = "${auroraPkgs.aurora-link}/bin/aurora-link";
            force = true;
          };
        }
    );
  };
}
