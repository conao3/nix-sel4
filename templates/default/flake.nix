{
  description = "An seL4 Microkit system built with nix-sel4";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-sel4.url = "github:conao3/nix-sel4";
    nix-sel4.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    { nixpkgs, nix-sel4, ... }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      systemFor =
        pkgs:
        let
          board = "qemu_virt_aarch64";
          config = "debug";

          hello = pkgs.microkitTools.buildProtectionDomain {
            name = "hello";
            inherit board config;
            src = ./hello;
          };
        in
        pkgs.microkitTools.buildSystem {
          name = "hello";
          inherit board config;
          system = pkgs.microkitTools.mkSystemDescription {
            protectionDomains.hello.programImage = hello.programImage;
          };
          pds = [ hello ];
        };
    in
    {
      packages = forAllSystems (
        system:
        let
          sys = systemFor (
            import nixpkgs {
              inherit system;
              overlays = [ nix-sel4.overlays.default ];
            }
          );
        in
        {
          inherit (sys) image report;
          default = sys.qemu;
        }
      );
    };
}
