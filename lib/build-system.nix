{
  lib,
  microkit-sdk,
  pkgs,
  resolveBoard,
  runCommand,
  writeShellApplication,
  writeText,
}:

{
  name,
  board,
  config ? "debug",
  # Path to a .system file, or the XML text itself (as produced by
  # mkSystemDescription).
  system,
  # program_image file name -> derivation providing it, or a list of
  # buildProtectionDomain results, which are keyed by their programImage.
  pds ? { },
  sdk ? microkit-sdk,
  extraFlags ? [ ],
}:

let
  nameOk = lib.throwIf (
    !lib.isString name || builtins.match "^[A-Za-z0-9][A-Za-z0-9._+-]*$" name == null
  ) "nix-sel4: system name '${toString name}' must match ^[A-Za-z0-9][A-Za-z0-9._+-]*$" true;

  boardInfo = resolveBoard sdk board config;

  systemOk =
    !lib.isString system
    ||
      lib.throwIf (!lib.hasInfix "<" system)
        "nix-sel4: system string for '${name}' contains no '<' (pass a Nix path such as ./${name}.system rather than a quoted file path)"
        true;

  systemFile = if lib.isString system then writeText "${name}.system" system else system;

  xml = builtins.unsafeDiscardStringContext (
    if lib.isString system then system else builtins.readFile system
  );

  declaredImages = (import ./xml.nix { inherit lib; }).imagePaths xml;

  imageOf =
    drv:
    lib.throwIf (!lib.isAttrs drv || !lib.isString (drv.programImage or null))
      "nix-sel4: each element of the pds list for '${name}' must be a derivation with a programImage string (use an attribute set to name other files)"
      drv.programImage;

  pdsByImage =
    if lib.isList pds then
      lib.mapAttrs (
        image: drvs:
        lib.throwIf (lib.length drvs != 1)
          "nix-sel4: the pds list for '${name}' has more than one PD with programImage '${image}'"
          (lib.head drvs)
      ) (builtins.groupBy imageOf pds)
    else
      lib.throwIf (!lib.isAttrs pds) "nix-sel4: pds for '${name}' must be a list or an attribute set" pds;

  providedImages = lib.attrNames pdsByImage;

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
              true
          )
      );

  checkPdDrv =
    image: drv:
    if !lib.isAttrs drv then
      true
    else
      lib.throwIf (drv ? board && drv.board != board)
        "nix-sel4: PD '${image}' was built for board '${toString drv.board}', expected '${board}'"
        (
          lib.throwIf (drv ? config && drv.config != config)
            "nix-sel4: PD '${image}' was built for config '${toString drv.config}', expected '${config}'"
            (
              lib.throwIf (
                drv ? programImage && drv.programImage != image
              ) "nix-sel4: pds key '${image}' does not match PD programImage '${toString drv.programImage}'" true
            )
        );

  pdsMetaOk = lib.all lib.id (lib.mapAttrsToList checkPdDrv pdsByImage);

  searchPath = runCommand "${name}-search-path" { } ''
    mkdir -p "$out"
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (image: drv: ''
        if [ -d ${lib.escapeShellArg (toString drv)} ]; then
          if [ ! -f ${lib.escapeShellArg "${drv}/${image}"} ]; then
            printf 'nix-sel4: pds entry for %s (%s) does not contain %s\n' \
              ${lib.escapeShellArg image} ${lib.escapeShellArg (toString drv)} ${lib.escapeShellArg image} >&2
            exit 1
          fi
          ln -s -- ${lib.escapeShellArg "${drv}/${image}"} "$out"/${lib.escapeShellArg image}
        else
          if [ ! -f ${lib.escapeShellArg (toString drv)} ]; then
            printf 'nix-sel4: pds entry for %s (%s) is not an existing file\n' \
              ${lib.escapeShellArg image} ${lib.escapeShellArg (toString drv)} >&2
            exit 1
          fi
          ln -s -- ${lib.escapeShellArg (toString drv)} "$out"/${lib.escapeShellArg image}
        fi
      '') pdsByImage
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
          platforms = lib.platforms.linux ++ lib.platforms.darwin;
        };
      }
      ''
        mkdir -p "$out" "$report"

        ${sdk}/bin/microkit ${lib.escapeShellArg "${systemFile}"} \
          --board ${lib.escapeShellArg board} \
          --config ${lib.escapeShellArg config} \
          --search-path ${lib.escapeShellArg "${searchPath}"} \
          -o "$out/loader.img" \
          -r "$report/report.txt" \
          ${lib.escapeShellArgs extraFlags}
      '';

  qemuRunner =
    let
      qemuArgs =
        boardInfo.qemu.mkArgs "${built}/loader.img"
        ++ lib.optionals (lib.hasPrefix "smp-" config) [
          "-smp"
          "4"
        ];
    in
    writeShellApplication {
      name = "${name}-qemu";
      runtimeInputs = [ pkgs.${boardInfo.qemu.package} ];
      meta.description = "Boot seL4 Microkit system '${name}' (${board}) under QEMU";
      text = ''
        exec ${boardInfo.qemu.binary} ${lib.escapeShellArgs qemuArgs} "$@"
      '';
    };
in
lib.seq nameOk (
  lib.seq boardInfo (
    lib.seq systemOk (
      lib.seq imagesOk (
        lib.seq pdsMetaOk (
          {
            image = built;
            report = built.report;
            inherit
              boardInfo
              sdk
              searchPath
              ;
          }
          // lib.optionalAttrs (boardInfo ? qemu) { qemu = qemuRunner; }
        )
      )
    )
  )
)
