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
in {
  options.programs.aurora-shell = {
    enable = lib.mkEnableOption "Aurora Shell 2.1 (MangoWC + Quickshell)";

    enableZsh = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Zsh system-wide for Aurora Zsh Studio.";
    };

    sddm.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Qt6 SDDM display manager with the matching aurora-island theme.";
    };

    powerd.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the aurora-powerd hardware power profile systemd daemon.";
    };

    link.openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open local firewall ports (48721/tcp, 48722/tcp, 48723/udp, 5353/udp) for Aurora Link Quick Share and Wi-Fi Audio.";
    };

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [];
      description = "Additional packages installed alongside Aurora Shell.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages =
      [
        auroraPkgs.aurora-deps
      ]
      ++ lib.optional cfg.sddm.enable auroraPkgs.aurora-sddm-theme
      ++ cfg.extraPackages;

    fonts.packages = [auroraPkgs.aurora-fonts];

    services.displayManager.sessionPackages = [auroraPkgs.aurora-mango-session];

    programs.zsh.enable = lib.mkIf cfg.enableZsh true;

    security.polkit.enable = true;
    services.gnome.gnome-keyring.enable = lib.mkDefault true;
    services.avahi.enable = lib.mkDefault true;

    networking.firewall = lib.mkIf cfg.link.openFirewall {
      allowedTCPPorts = [48721 48722];
      allowedUDPPorts = [48723 5353];
    };

    services.pipewire = {
      enable = lib.mkDefault true;
      alsa.enable = lib.mkDefault true;
      pulse.enable = lib.mkDefault true;
      wireplumber.enable = lib.mkDefault true;
    };

    xdg.portal = {
      enable = lib.mkDefault true;
      wlr.enable = lib.mkDefault true;
      extraPortals = [pkgs.xdg-desktop-portal-gtk];
    };

    services.displayManager.sddm = lib.mkIf cfg.sddm.enable {
      enable = true;
      wayland.enable = lib.mkDefault true;
      theme = "aurora-island";
      extraPackages = lib.filter (p: p != null) [
        (pkgs.qt6.qtdeclarative or null)
        (pkgs.qt6.qtsvg or null)
        (pkgs.qt6.qt5compat or null)
        (pkgs.qt6.qtmultimedia or null)
      ];
    };

    systemd.services.aurora-powerd = lib.mkIf cfg.powerd.enable {
      description = "Aurora Shell Power Profile Daemon";
      after = ["multi-user.target"];
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${auroraPkgs.aurora-powerd}/bin/aurora-powerd daemon";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };
  };
}
