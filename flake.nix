{
  description = "Aurora Shell 2.1 (MangoWC + Quickshell) — Flake, NixOS Module & Home Manager Module";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    mangowm = {
      url = "github:mangowm/mango";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    quickshell = {
      url = "git+https://git.outfoxxed.me/outfoxxed/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    awww = {
      url = "git+https://codeberg.org/LGFae/awww.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    ...
  } @ inputs: let
    supportedSystems = ["x86_64-linux" "aarch64-linux"];
    forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
  in {
    packages = forAllSystems (
      system: let
        pkgs = nixpkgs.legacyPackages.${system};
        auroraPkgs = import ./nix/packages.nix {
          inherit pkgs system inputs;
          rootPath = ./.;
        };
      in
        auroraPkgs
        // {
          default = auroraPkgs.aurora-deps;
        }
    );

    nixosModules = rec {
      aurora-shell = import ./nix/nixos-module.nix {inherit self inputs;};
      default = aurora-shell;
    };

    homeManagerModules = rec {
      aurora-shell = import ./nix/home-manager-module.nix {inherit self inputs;};
      default = aurora-shell;
    };

    devShells = forAllSystems (system: let
      pkgs = nixpkgs.legacyPackages.${system};
    in {
      default = pkgs.mkShell {
        packages = with pkgs; [
          cargo
          rustc
          python3
          bash
          qt6.qtdeclarative
        ];
      };
    });
  };
}
