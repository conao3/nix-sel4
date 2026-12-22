{
  description = "Nix tooling for building seL4 Microkit systems";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ self.overlays.default ];
        };

      examplesFor = pkgs: {
        hello = import ./examples/hello { inherit pkgs; };
        pingpong = import ./examples/pingpong { inherit pkgs; };
      };

      boardsSyncCheck =
        pkgs:
        let
          expected = nixpkgs.lib.concatStringsSep "\n" (
            nixpkgs.lib.sort nixpkgs.lib.lessThan (
              nixpkgs.lib.concatLists (
                nixpkgs.lib.mapAttrsToList (
                  board: info: map (cfg: "${board} ${cfg} ${info.arch}") info.configs
                ) pkgs.microkitTools.boards
              )
            )
          );
        in
        pkgs.runCommand "microkit-boards-sync"
          {
            expected = "${expected}\n";
            passAsFile = [ "expected" ];
          }
          ''
            for dir in ${pkgs.microkit-sdk}/board/*/*; do
              [ -d "$dir" ] || continue
              board=$(basename "$(dirname "$dir")")
              cfg=$(basename "$dir")
              arch=$(awk '$1 == "#define" && $2 == "CONFIG_SEL4_ARCH" { print $3 }' "$dir/include/kernel/gen_config.h")
              printf '%s %s %s\n' "$board" "$cfg" "$arch"
            done | LC_ALL=C sort > actual

            if ! diff -u "$expectedPath" actual; then
              echo "nix-sel4: lib/boards.nix is out of sync with microkit-sdk ${pkgs.microkit-sdk.version}" >&2
              exit 1
            fi
            touch "$out"
          '';

      # Boots a system under QEMU and asserts that the expected lines appear on
      # the console.
      bootCheck =
        pkgs: name: example: expected:
        pkgs.runCommand "${name}-boots" { } ''
          expected=(${nixpkgs.lib.escapeShellArgs expected})
          : > console.log
          timeout --kill-after=2s 120 ${nixpkgs.lib.getExe example.qemu} < /dev/null > console.log 2>&1 &
          boot_pid=$!
          stop_boot() {
            kill "$boot_pid" 2>/dev/null || true
            wait "$boot_pid" 2>/dev/null || true
          }
          trap stop_boot EXIT

          console_ready() {
            for line in "''${expected[@]}"; do
              grep -qF -- "$line" console.log || return 1
            done
          }

          # The guests keep running after printing the expected lines.
          while kill -0 "$boot_pid" 2>/dev/null && ! console_ready; do
            sleep 0.2
          done

          if ! console_ready; then
            for line in "''${expected[@]}"; do
              if ! grep -qF -- "$line" console.log; then
                printf 'missing from the QEMU console: %s\n' "$line" >&2
              fi
            done
            cat console.log >&2
            exit 1
          fi

          stop_boot
          trap - EXIT
          cp console.log $out
        '';
    in
    {
      overlays.default = final: _prev: {
        microkit-sdk = final.callPackage ./pkgs/microkit-sdk.nix { };
        microkitTools = final.callPackage ./lib { };
      };

      legacyPackages = forAllSystems pkgsFor;

      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          examples = examplesFor pkgs;
        in
        {
          inherit (pkgs) microkit-sdk;

          hello-image = examples.hello.image;
          hello-report = examples.hello.report;
          hello-qemu = examples.hello.qemu;

          pingpong-image = examples.pingpong.image;
          pingpong-report = examples.pingpong.report;
          pingpong-qemu = examples.pingpong.qemu;

          default = examples.hello.qemu;
        }
      );

      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          examples = examplesFor pkgs;
        in
        {
          inherit (pkgs) microkit-sdk;

          boards-sync = boardsSyncCheck pkgs;
          shellcheck-update =
            pkgs.runCommand "shellcheck-update"
              {
                nativeBuildInputs = [ pkgs.shellcheck ];
              }
              ''
                shellcheck ${./pkgs/update.sh}
                touch "$out"
              '';
          system-description = import ./tests/system-description.nix { inherit pkgs; };

          pingpong-boots = bootCheck pkgs "pingpong" examples.pingpong [
            "server: waiting for a notification"
            "client: writing into the shared region"
            ''server: received "ping from the client"''
          ];
        }
        // nixpkgs.lib.listToAttrs (
          map (board: {
            name = "hello-boots-${board}";
            value = bootCheck pkgs "hello" (import ./examples/hello { inherit pkgs board; }) [
              "hello, world from nix-sel4"
            ];
          }) (nixpkgs.lib.attrNames pkgs.microkitTools.qemuBoards)
        )
      );

      # Everything an upstream Microkit tutorial expects: the `microkit` tool,
      # MICROKIT_SDK, the bare-metal cross toolchains and QEMU.
      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = pkgs.mkShell {
            packages = [
              pkgs.microkit-sdk
              pkgs.qemu
              pkgs.gnumake
              pkgs.pkgsCross.aarch64-embedded.stdenv.cc
              pkgs.pkgsCross.riscv64-embedded.stdenv.cc
            ];

            env.MICROKIT_SDK = "${pkgs.microkit-sdk}";
          };
        }
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);
    };
}
