{
  description = "Nix tooling for building seL4 Microkit systems";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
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

      # The template's own outputs, built against this checkout.
      templateFor =
        system:
        ((import ./templates/default/flake.nix).outputs {
          inherit nixpkgs;
          nix-sel4 = self;
        }).packages.${system};

      # Boots a system under QEMU, asserts that the expected lines appear on
      # the console, and rejects fatal monitor or kernel diagnostics.
      bootCheck =
        pkgs: name: example: expected:
        assert expected != [ ];
        pkgs.runCommand "${name}-boots" { } ''
          expected=(${nixpkgs.lib.escapeShellArgs expected})
          last_expected="''${expected[''${#expected[@]}-1]}"
          fatal_re='MON\|ERROR|Kernel panic|halting|Unhandled fault'
          : > console.log
          timeout --kill-after=2s 120 ${nixpkgs.lib.getExe example.qemu} < /dev/null > console.log 2>&1 &
          boot_pid=$!
          stop_boot() {
            kill "$boot_pid" 2>/dev/null || true
            wait "$boot_pid" 2>/dev/null || true
          }
          trap stop_boot EXIT

          check_lines() {
            local log=$1 line
            [[ "$log" == *"$last_expected"* ]] || return 1
            for line in "''${expected[@]}"; do
              [[ "$log" == *"$line"* ]] || return 1
            done
          }

          # The guests keep running after printing the expected lines.
          ready=0
          while kill -0 "$boot_pid" 2>/dev/null; do
            log=$(<console.log)
            if [[ "$log" =~ $fatal_re ]]; then
              break
            fi
            if check_lines "$log"; then
              ready=1
              break
            fi
            sleep 0.2
          done

          if [[ "$ready" -eq 0 ]] && check_lines "$(<console.log)"; then
            ready=1
          fi

          # Allow post-init faults to flush before stopping QEMU.
          if [[ "$ready" -eq 1 ]] && kill -0 "$boot_pid" 2>/dev/null; then
            sleep 0.2
          fi

          if grep -qE "$fatal_re" console.log; then
            echo "fatal diagnostic on the QEMU console:" >&2
            grep -E "$fatal_re" console.log >&2
            cat console.log >&2
            exit 1
          fi

          if [[ "$ready" -eq 0 ]]; then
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
          cp console.log "$out"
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

      apps = forAllSystems (
        system:
        let
          examples = examplesFor (pkgsFor system);
          mkApp = drv: {
            type = "app";
            program = nixpkgs.lib.getExe drv;
            meta.description = drv.meta.description;
          };
        in
        rec {
          default = hello-qemu;
          hello-qemu = mkApp examples.hello.qemu;
          pingpong-qemu = mkApp examples.pingpong.qemu;
        }
      );

      templates.default = {
        path = ./templates/default;
        description = "An seL4 Microkit system with one protection domain and a QEMU runner";
      };

      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          examples = examplesFor pkgs;
          pingpongExpected = [
            "server: waiting for a notification"
            "client: writing into the shared region"
            ''server: received "ping from the client"''
          ];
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

          hello-release =
            (import ./examples/hello {
              inherit pkgs;
              config = "release";
            }).image;

          hello-boots-smp = bootCheck pkgs "hello" (import ./examples/hello {
            inherit pkgs;
            config = "smp-debug";
          }) [ "hello, world from nix-sel4" ];

          template-boots = bootCheck pkgs "template" { qemu = (templateFor system).default; } [
            "hello, world"
          ];

          pingpong-boots = bootCheck pkgs "pingpong" examples.pingpong pingpongExpected;

          pingpong-boots-qemu_virt_riscv64 = bootCheck pkgs "pingpong" (import ./examples/pingpong {
            inherit pkgs;
            board = "qemu_virt_riscv64";
          }) pingpongExpected;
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
