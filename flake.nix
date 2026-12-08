{
  # Flake im Repository: liefert das fertig gebaute Programm aus dem neuesten
  # Release (Linux-Tarball mit eigener, geprüfter flake.nix und flake.lock).
  # Die Adresse enthält keine Version, die steht nur in app/pubspec.yaml.
  #
  #   nix run github:MrKleeblatt/mync
  #   nix profile install github:MrKleeblatt/mync
  #
  # In einer NixOS- oder Home-Manager-Konfiguration als Paket:
  #   inputs.mync.url = "github:MrKleeblatt/mync";
  #   home.packages = [ mync.packages.${pkgs.stdenv.hostPlatform.system}.default ];
  #   # oder nixpkgs.overlays = [ mync.overlays.default ]; und pkgs.mync
  # Unter NixOS als Modul (installiert mync und öffnet die Sync-Ports):
  #   imports = [ mync.nixosModules.default ];
  #   programs.mync.enable = true;
  # Eigenes nixpkgs statt des im Release festgelegten:
  #   inputs.mync.inputs.release.inputs.nixpkgs.follows = "nixpkgs";
  description = "mync – Musikplayer mit Handy-Sync";

  inputs.release.url = "https://github.com/MrKleeblatt/mync/releases/latest/download/mync-linux-x86_64.tar.gz";

  outputs = { self, release }:
    let
      system = "x86_64-linux";
    in {
      packages.${system} = release.packages.${system};
      apps.${system} = release.apps.${system};
      checks.${system} = release.checks.${system};

      overlays.default = final: prev: {
        mync = release.packages.${final.stdenv.hostPlatform.system}.default;
      };

      # NixOS: Paket plus Firewall. Ohne offene Ports erreicht das Handy den
      # Rechner nicht – der Abgleich klappt dann nur, wenn der Rechner ihn
      # startet, und das Handy findet ihn nicht.
      nixosModules.default = { config, lib, pkgs, ... }:
        let cfg = config.programs.mync;
        in {
          options.programs.mync = {
            enable = lib.mkEnableOption "mync, Musikplayer mit Handy-Sync";
            package = lib.mkOption {
              type = lib.types.package;
              default = release.packages.${pkgs.stdenv.hostPlatform.system}.default;
              defaultText = lib.literalMD "mync aus dem neuesten Release";
              description = "Das mync-Paket.";
            };
            openFirewall = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = ''
                Ports für den Sync mit dem Handy öffnen: TCP 47788 (Abgleich),
                UDP 47789 (Gerätesuche) und UDP 5353 (mDNS).
              '';
            };
          };
          config = lib.mkIf cfg.enable {
            environment.systemPackages = [ cfg.package ];
            networking.firewall = lib.mkIf cfg.openFirewall {
              allowedTCPPorts = [ 47788 ];
              allowedUDPPorts = [ 47789 5353 ];
            };
          };
        };
    };
}
