{
  description = "The user environment of the laptop this repo describes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # There is a branch of the same name, and the short form would follow that.
    nix-flatpak.url = "github:gmodena/nix-flatpak?ref=refs/tags/v0.8.0";
    # It makes no releases.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      home-manager,
      nix-flatpak,
      sops-nix,
      ...
    }:
    let
      system = "x86_64-linux";
      home = home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = package: nixpkgs.lib.getName package == "claude-code";
        };
        modules = [
          nix-flatpak.homeManagerModules.nix-flatpak
          sops-nix.homeManagerModules.sops
          ./home
        ];
      };
    in
    {
      homeConfigurations.aaron = home;
      # The image's os-home unit runs this one, so the lock decides which Home Manager applies the config.
      packages.${system}.home-manager = home-manager.packages.${system}.home-manager;
      checks.${system}.home = home.activationPackage;
    };
}
