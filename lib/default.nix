{
  callPackage,
  lib,
}:

let
  boards = import ./boards.nix;

  supportedArchs = [
    "aarch64"
    "riscv64"
  ];

  # A custom SDK derivation can describe the boards it adds in
  # `passthru.boards`, using the schema of boards.nix.
  resolveBoard =
    sdk: board: config:
    lib.throwIf (!lib.isString board) "nix-sel4: board must be a string" (
      let
        knownBoards = boards // (sdk.boards or { });
        boardInfo =
          knownBoards.${board}
            or (throw "nix-sel4: unknown board '${board}' (available: ${lib.concatStringsSep ", " (lib.attrNames knownBoards)})");
      in
      lib.throwIf (!lib.elem boardInfo.arch supportedArchs)
        "nix-sel4: board '${board}' has unsupported arch '${boardInfo.arch}' (supported: ${lib.concatStringsSep ", " supportedArchs})"
        (
          lib.throwIf (!lib.isString config || !lib.elem config boardInfo.configs)
            "nix-sel4: board '${board}' has no config '${toString config}' (available: ${lib.concatStringsSep ", " boardInfo.configs})"
            boardInfo
        )
    );
in
{
  inherit boards;

  buildProtectionDomain = callPackage ./build-protection-domain.nix { inherit resolveBoard; };
  buildSystem = callPackage ./build-system.nix { inherit resolveBoard; };
  mkSystemDescription = import ./system-description.nix { inherit lib; };

  # Boards that can be booted with the `qemu` runner returned by buildSystem.
  qemuBoards = lib.filterAttrs (_: b: b ? qemu) boards;
}
