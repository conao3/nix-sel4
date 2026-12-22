{
  callPackage,
  lib,
}:

let
  boards = import ./boards.nix;

  resolveBoard =
    board: config:
    lib.throwIf (!lib.isString board) "nix-sel4: board must be a string" (
      let
        boardInfo =
          boards.${board}
            or (throw "nix-sel4: unknown board '${board}' (available: ${lib.concatStringsSep ", " (lib.attrNames boards)})");
      in
      lib.throwIf (!lib.isString config || !lib.elem config boardInfo.configs)
        "nix-sel4: board '${board}' has no config '${toString config}' (available: ${lib.concatStringsSep ", " boardInfo.configs})"
        boardInfo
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
