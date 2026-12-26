{
  lib,
  microkit-sdk,
  pkgsCross,
  resolveBoard,
}:

{
  # Name of the protection domain. The resulting ELF is installed as
  # `$out/<name>.elf`, which is the file name `program_image` must refer to.
  name,
  board,
  config ? "debug",
  src,
  sdk ? microkit-sdk,
  # Source files relative to `src`. Defaults to every .c / .s / .S under `src`.
  sources ? null,
  # Optimization flag passed to the compiler.
  optimize ? "-O3",
  # Turn compiler warnings into errors.
  werror ? true,
  extraCFlags ? [ ],
  extraLDFlags ? [ ],
  extraLibs ? [ ],
  nativeBuildInputs ? [ ],
  meta ? { },
}:

let
  nameOk =
    lib.throwIf (!lib.isString name || builtins.match "^[A-Za-z0-9][A-Za-z0-9._+-]*$" name == null)
      "nix-sel4: protection domain name '${toString name}' must match ^[A-Za-z0-9][A-Za-z0-9._+-]*$"
      true;

  boardInfo = resolveBoard sdk board config;

  validSourcePath =
    path:
    lib.isString path
    && path != ""
    && !lib.hasPrefix "/" path
    && !lib.hasSuffix "/" path
    && lib.all (seg: seg != "" && seg != "." && seg != "..") (lib.splitString "/" path);

  sourcesOk =
    sources == null
    || (lib.throwIf (!lib.isList sources || sources == [ ])
      "nix-sel4: sources for PD '${name}' must be a non-empty list of relative file paths"
      (
        let
          bad = lib.filter (path: !validSourcePath path) sources;
        in
        lib.throwIf (bad != [ ])
          "nix-sel4: sources for PD '${name}' must be normalized relative paths without '.' or '..' segments: ${
            lib.concatMapStringsSep ", " toString bad
          }"
          true
      )
    );

  toolchains = {
    aarch64 = pkgsCross.aarch64-embedded;
    riscv64 = pkgsCross.riscv64-embedded;
  };

  crossPkgs = toolchains.${boardInfo.arch};

  archCFlags =
    {
      aarch64 = [ "-mstrict-align" ];
      riscv64 = [
        "-march=rv64imafdc_zicsr_zifencei"
        "-mabi=lp64d"
      ];
    }
    .${boardInfo.arch};

  boardDir = "${sdk}/board/${board}/${config}";

  programImage = "${name}.elf";

  ld = "${crossPkgs.stdenv.cc.targetPrefix}ld";

  cflags = [
    "-nostdlib"
    "-ffreestanding"
    "-g"
    optimize
    "-Wall"
    "-Wno-unused-function"
  ]
  ++ lib.optional werror "-Werror"
  ++ [
    "-I${boardDir}/include"
    "-I."
  ]
  ++ archCFlags
  ++ extraCFlags;

  ldflags = [ "-L${boardDir}/lib" ] ++ extraLDFlags;

  libs = [
    "-lmicrokit"
    "-Tmicrokit.ld"
  ]
  ++ extraLibs;
in
lib.seq nameOk (
  lib.seq boardInfo (
    lib.seq sourcesOk (
      crossPkgs.stdenv.mkDerivation {
        pname = name;
        version = sdk.version or "0";
        inherit src nativeBuildInputs;

        strictDeps = true;
        hardeningDisable = [ "all" ];
        dontStrip = true;

        buildPhase = ''
          runHook preBuild

          ${lib.optionalString (sources != null) ''
            srcFiles=(${lib.escapeShellArgs sources})
          ''}
          ${lib.optionalString (sources == null) ''
            mapfile -d "" -t srcFiles < <(find . -type f \( -name '*.c' -o -name '*.s' -o -name '*.S' \) -printf '%P\0' | sort -z)
          ''}

          if [ ''${#srcFiles[@]} -eq 0 ]; then
            printf 'nix-sel4: %s has no source files to compile\n' ${lib.escapeShellArg name} >&2
            exit 1
          fi

          objs=()
          for s in "''${srcFiles[@]}"; do
            if [ ! -f "./$s" ]; then
              printf 'nix-sel4: source file %s was not found in %s\n' "$s" ${lib.escapeShellArg name} >&2
              exit 1
            fi
            obj=".objs/$s.o"
            mkdir -p -- "$(dirname -- "$obj")"
            echo "CC $s -> $obj"
            $CC -c ${lib.escapeShellArgs cflags} "./$s" -o "$obj"
            objs+=("$obj")
          done

          printf 'LD %s\n' ${lib.escapeShellArg programImage}
          ${ld} ${lib.escapeShellArgs ldflags} "''${objs[@]}" ${lib.escapeShellArgs libs} -o ${lib.escapeShellArg programImage}

          runHook postBuild
        '';

        installPhase = ''
          runHook preInstall

          install -Dm644 -- ${lib.escapeShellArg programImage} "$out"/${lib.escapeShellArg programImage}

          runHook postInstall
        '';

        passthru = {
          inherit programImage board config;
          inherit (boardInfo) arch;
        };

        meta = {
          description = "seL4 Microkit protection domain '${name}' for ${board}";
        }
        // meta;
      }
    )
  )
)
