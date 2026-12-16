{
  boards,
  lib,
  microkit-sdk,
  qemu,
  runCommand,
  writeShellApplication,
}:

{
  name,
  board,
  config ? "debug",
  # Path to a .system file, or the XML text itself (as produced by
  # mkSystemDescription).
  system,
  # program_image file name -> derivation providing it.
  pds ? { },
  sdk ? microkit-sdk,
  extraFlags ? [ ],
}:

let
  boardInfo =
    boards.${board}
      or (throw "nix-sel4: unknown board '${board}'. Choose one of the ${toString (lib.length (lib.attrNames boards))} boards in boards.nix");

  configOk =
    lib.throwIf (!lib.elem config boardInfo.configs)
      "nix-sel4: board '${board}' has no config '${config}' (available: ${lib.concatStringsSep ", " boardInfo.configs})";

  systemFile = if lib.isString system then builtins.toFile "${name}.system" system else system;

  xml = if lib.isString system then system else builtins.readFile system;

  declaredImages = (import ./xml.nix { inherit lib; }).imagePaths xml;

  providedImages = lib.attrNames pds;

  # pds supplies individual files, not directory trees. Enforce that before
  # creating symlinks and keep each file name as one shell argument.
  invalidImages = lib.filter (
    image: image == "" || image == "." || image == ".." || lib.hasInfix "/" image
  ) (lib.unique (declaredImages ++ providedImages));

  missing = lib.subtractLists providedImages declaredImages;
  unused = lib.subtractLists declaredImages providedImages;

  imagesOk =
    lib.throwIf (invalidImages != [ ])
      "nix-sel4: program_image paths and pds keys must be file names, without directories: ${lib.concatStringsSep ", " invalidImages}"
      (
        lib.throwIf (missing != [ ])
          "nix-sel4: pds has no derivation for the program_image ${lib.concatStringsSep ", " missing} in the system description"
          (
            lib.throwIf (unused != [ ])
              "nix-sel4: no program_image in the system description refers to ${lib.concatStringsSep ", " unused} in pds"
          )
      );

  searchPath = runCommand "${name}-search-path" { } ''
    mkdir -p $out
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (image: drv: ''
        if [ -d ${lib.escapeShellArg (toString drv)} ]; then
          ln -s -- ${lib.escapeShellArg "${drv}/${image}"} "$out"/${lib.escapeShellArg image}
        else
          ln -s -- ${lib.escapeShellArg (toString drv)} "$out"/${lib.escapeShellArg image}
        fi
      '') pds
    )}
  '';

  built =
    runCommand "${name}-system"
      {
        outputs = [
          "out"
          "report"
        ];

        passthru = {
          inherit
            board
            config
            searchPath
            sdk
            ;
          inherit (boardInfo) arch;
        };

        meta = {
          description = "seL4 Microkit system image '${name}' for ${board}";
          platforms = lib.platforms.linux;
        };
      }
      ''
        mkdir -p $out $report

        ${sdk}/bin/microkit ${lib.escapeShellArg "${systemFile}"} \
          --board ${board} \
          --config ${config} \
          --search-path ${searchPath} \
          -o $out/loader.img \
          -r $report/report.txt \
          ${lib.escapeShellArgs extraFlags}
      '';

  qemuRunner =
    if boardInfo ? qemu then
      writeShellApplication {
        name = "${name}-qemu";
        runtimeInputs = [ qemu ];
        text = ''
          exec ${boardInfo.qemu.binary} ${lib.escapeShellArgs (boardInfo.qemu.mkArgs "${built}/loader.img")} "$@"
        '';
      }
    else
      throw "nix-sel4: QEMU cannot boot board '${board}'. Write .image to the real board";
in
lib.seq configOk (
  lib.seq imagesOk {
    image = built;
    report = built.report;
    qemu = qemuRunner;
    inherit
      boardInfo
      sdk
      searchPath
      ;
  }
)
