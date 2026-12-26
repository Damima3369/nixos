{
  description = "Основная конфигурация NixOS";

  inputs = {
    secret.url = "git+ssh://git@github.com/Damima3369/nixos-secret.git?ref=refs/heads/main";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    apple-emoji.url = "github:oxcl/nix-flake-apple-emoji";
    pineconemc = {
      url = "github:Damima3369/PineconeMC";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    torrserver = {
      url = "github:Damima3369/TorrServer";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    murglar = {
      url = "github:Damima3369/Murglar";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    animurglar = {
      url = "github:Damima3369/AniMurglar";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    wechat = {
      url = "github:Damima3369/WeChat";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-unstable,
      home-manager,
      secret,
      plasma-manager,
      apple-emoji,
      pineconemc,
      nix-index-database,
      torrserver,
      murglar,
      animurglar,
      wechat,
      ...
    }:

    let
      system = "x86_64-linux";

    in
    {
      nixosConfigurations = {
        acemagic-s1 = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit secret apple-emoji;
            pkgs-unstable = import nixpkgs-unstable {
              inherit system;
              config.allowUnfree = true;
            };
          };
          modules = [
            ./hosts/acemagic-s1/configuration.nix

            {
              nixpkgs.overlays = [
                pineconemc.overlays.default
                murglar.overlays.default
                animurglar.overlays.default
                wechat.overlays.default
              ];
            }

            torrserver.nixosModules.default

            nix-index-database.nixosModules.nix-index
            {
              programs.nix-index-database.comma.enable = true;
            }

            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.damima = ./desktops/users/damima/home.nix;
              home-manager.sharedModules = [
                plasma-manager.homeModules.plasma-manager
              ];
            }
          ];
        };
      };
    };
}
