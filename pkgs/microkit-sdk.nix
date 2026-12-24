{
  fetchurl,
  lib,
  stdenvNoCC,
}:

let
  version = "2.4.0";

  sources = {
    "x86_64-linux" = {
      url = "https://github.com/seL4/microkit/releases/download/${version}/microkit-sdk-${version}-linux-x86-64.tar.gz";
      hash = "sha256-ELwwVxOWWgHlK2x1Z86klSsMxN3kvvoubnK43OJxX2s=";
    };
    "aarch64-linux" = {
      url = "https://github.com/seL4/microkit/releases/download/${version}/microkit-sdk-${version}-linux-aarch64.tar.gz";
      hash = "sha256-HsEAYjWZWn0QCisIsrYMrCZLhoUghln6eCk0LdN+mmc=";
    };
    "aarch64-darwin" = {
      url = "https://github.com/seL4/microkit/releases/download/${version}/microkit-sdk-${version}-macos-aarch64.tar.gz";
      hash = "sha256-N7cQJXrB9uKlEdist6200JU+O4rC9MWrOwIfgbHswJQ=";
    };
    "x86_64-darwin" = {
      url = "https://github.com/seL4/microkit/releases/download/${version}/microkit-sdk-${version}-macos-x86-64.tar.gz";
      hash = "sha256-lSdDOdyW1dcR8f2TOUXzbNjfr+hXmCA39mnRjxhPsPY=";
    };
  };

  source =
    sources.${stdenvNoCC.hostPlatform.system}
      or (throw "microkit-sdk: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "microkit-sdk";
  inherit version;

  src = fetchurl {
    inherit (source) url hash;
  };

  __structuredAttrs = true;
  strictDeps = true;

  # bin/microkit has no library to relocate (static-pie on Linux, system
  # libraries only on macOS) and the board ELF files carry the
  # symbols the microkit tool reads, so the whole tree is installed verbatim.
  dontPatchELF = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out
    cp -r . $out/
    chmod +x $out/bin/microkit

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    $out/bin/microkit --help > /dev/null

    runHook postInstallCheck
  '';

  meta = {
    description = "SDK for the seL4 Microkit operating system framework";
    homepage = "https://docs.sel4.systems/projects/microkit/";
    changelog = "https://github.com/seL4/microkit/releases/tag/${finalAttrs.version}";
    # The tool and libmicrokit are BSD-2-Clause; the seL4 kernel is GPL-2.0-only.
    license = with lib.licenses; [
      bsd2
      gpl2Only
    ];
    mainProgram = "microkit";
    platforms = lib.attrNames sources;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
})
