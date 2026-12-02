{
  description = "OpenBao OCI image built with Nix dockerTools";
  nixConfig = {
    extra-substituters = [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
      "https://rogernavelsaker.cachix.org"
      "https://nacosolutions.cachix.org"
    ];
    extra-trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "rogernavelsaker.cachix.org-1:n1DtzMNhA9Rz4Kg3xlXOi/KceULu8VrMbs9WXyMFQNQ="
      "nacosolutions.cachix.org-1:JzCiW2CLcuLXtwOVAg3SlSK/kpqWbfSFEVenyKVUlug="
    ];
  };

  inputs.multiverse.url = "github:fzakaria/nixpkgs-multiverse";

  outputs = { multiverse, ... }:
    let
      system = "x86_64-linux";
      # multiverse revision 2026-10-23-3ec636362e18 is an indexed one shipping openbao 2.7.1 (tip has 2.7.3, which fails the version assertion).
      pkgs = multiverse.multiverse.${system}.at "3ec636362e18";
      bao = pkgs.openbao;
      dumbInit = pkgs.dumb-init;
      version = "2.7.1";
      fakeNss = pkgs.dockerTools.fakeNss.override {
        extraPasswdLines = [ "openbao:x:10001:10001:OpenBao:/openbao:/noshell" ];
        extraGroupLines = [ "openbao:x:10001:" ];
      };
      entrypoint = pkgs.runCommand "openbao-entrypoint" { } ''
        mkdir -p "$out/bin"
        substitute ${./container/entrypoint.sh} "$out/bin/openbao-entrypoint" \
          --replace-fail @dash@ ${pkgs.dash}/bin/dash
        chmod 0555 "$out/bin/openbao-entrypoint"
      '';
      runtimeCheck = pkgs.runCommand "openbao-runtime-contract" {
        nativeBuildInputs = [ pkgs.gnugrep ];
      } ''
        ${bao}/bin/bao version 2>&1 | grep -F "v${version}"
        test -x ${entrypoint}/bin/openbao-entrypoint
        test -x ${dumbInit}/bin/dumb-init
        grep -F "ulimit -c 0" ${entrypoint}/bin/openbao-entrypoint
        grep -F "openbao:x:10001:10001:" ${fakeNss}/etc/passwd
        grep -F "openbao:x:10001:" ${fakeNss}/etc/group
        touch "$out"
      '';
      image = assert bao.version == version;
        pkgs.dockerTools.buildLayeredImage {
          name = "openbao";
          tag = version;
          contents = [
            bao
            entrypoint
            pkgs.dash
            dumbInit
            fakeNss
            pkgs.cacert
            pkgs.tzdata
          ];

          config = {
            User = "10001:10001";
            WorkingDir = "/openbao";
            Entrypoint = [ "${dumbInit}/bin/dumb-init" "--" "/entrypoint.sh" ];
            Cmd = [ "server" "-config=/openbao/config" ];
            Env = [
              "HOME=/tmp"
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
              "BAO_CONFIG_DIR=/openbao/config"
              "PATH=/usr/bin:${bao}/bin"
              "TZDIR=${pkgs.tzdata}/share/zoneinfo"
            ];
            ExposedPorts = { "8200/tcp" = { }; };
            Volumes = {
              "/openbao/config" = { };
              "/openbao/file" = { };
              "/openbao/logs" = { };
            };
            StopSignal = "SIGTERM";
            Labels = {
              "org.opencontainers.image.title" = "OpenBao";
              "org.opencontainers.image.version" = version;
              "org.opencontainers.image.licenses" = "MPL-2.0";
              "org.opencontainers.image.source" = "https://github.com/openbao/openbao";
              "org.opencontainers.image.description" = "Nix-built OpenBao server image";
            };
          };

          fakeRootCommands = ''
            mkdir -p ./usr/bin ./openbao/config ./openbao/file ./openbao/logs ./tmp
            ln -sfn ${bao}/bin/bao ./usr/bin/bao
            ln -sfn ${entrypoint}/bin/openbao-entrypoint ./entrypoint.sh
            chown -R 10001:10001 ./openbao
            chmod 0750 ./openbao ./openbao/config ./openbao/file ./openbao/logs
            chmod 1777 ./tmp
          '';
        };
    in {
      packages.${system} = {
        inherit bao image;
        default = image;
      };
      checks.${system} = {
        inherit image;
        runtime-contract = runtimeCheck;
      };
    };
}
