{ lib }:

let
  characters = [
    "&"
    "<"
    ">"
    "\""
    "'"
    "\t"
    "\n"
    "\r"
  ];
  entities = [
    "&amp;"
    "&lt;"
    "&gt;"
    "&quot;"
    "&apos;"
    "&#9;"
    "&#10;"
    "&#13;"
  ];

  namedEntities = {
    "amp;" = "&";
    "lt;" = "<";
    "gt;" = ">";
    "quot;" = "\"";
    "apos;" = "'";
  };

  printableAscii = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~";

  hexDigits = {
    "0" = 0;
    "1" = 1;
    "2" = 2;
    "3" = 3;
    "4" = 4;
    "5" = 5;
    "6" = 6;
    "7" = 7;
    "8" = 8;
    "9" = 9;
    "a" = 10;
    "b" = 11;
    "c" = 12;
    "d" = 13;
    "e" = 14;
    "f" = 15;
  };

  parseHex =
    digits:
    lib.foldl' (acc: ch: acc * 16 + hexDigits.${ch}) 0 (lib.stringToCharacters (lib.toLower digits));

  codePointToChar =
    rawRef: code:
    if code == 9 then
      "\t"
    else if code == 10 then
      "\n"
    else if code == 13 then
      "\r"
    else if code >= 32 && code <= 126 then
      builtins.substring (code - 32) 1 printableAscii
    else
      throw "nix-sel4: unsupported XML character reference '&${rawRef}' in program_image path";

  decodeRef =
    ref:
    if namedEntities ? ${ref} then
      namedEntities.${ref}
    else
      let
        decMatch = builtins.match "#([0-9]+);" ref;
        hexMatch = builtins.match "#[xX]([0-9a-fA-F]+);" ref;
      in
      if decMatch != null then
        let
          trimmed = lib.elemAt (builtins.match "0*([0-9]+)" (lib.elemAt decMatch 0)) 0;
        in
        if builtins.stringLength trimmed > 7 then
          throw "nix-sel4: unsupported XML character reference '&${ref}' in program_image path"
        else
          codePointToChar ref (lib.toIntBase10 trimmed)
      else if hexMatch != null then
        let
          trimmed = lib.elemAt (builtins.match "0*([0-9a-fA-F]+)" (lib.elemAt hexMatch 0)) 0;
        in
        if builtins.stringLength trimmed > 6 then
          throw "nix-sel4: unsupported XML character reference '&${ref}' in program_image path"
        else
          codePointToChar ref (parseHex trimmed)
      else
        throw "nix-sel4: unsupported XML entity '&${ref}' in program_image path";

  decode =
    value:
    let
      # XML normalizes literal whitespace before expanding character references.
      normalized = lib.replaceStrings [ "\r\n" "\n" "\r" "\t" ] [ " " " " " " " " ] value;
      parts = builtins.split "&([A-Za-z0-9#]+;)" normalized;
    in
    assert builtins.stringLength printableAscii == 95;
    lib.concatMapStrings (
      part:
      if lib.isList part then
        decodeRef (lib.elemAt part 0)
      else if lib.hasInfix "&" part then
        throw "nix-sel4: invalid or unsupported XML entity in program_image path '${value}'"
      else
        part
    ) parts;
in
{
  escapeAttribute = lib.replaceStrings characters entities;

  # Only discover image references; the Microkit tool validates the full XML.
  # Strip comments, CDATA and processing instructions before scanning the quoted attributes.
  imagePaths =
    xml:
    let
      withoutText = lib.concatStringsSep " " (
        lib.filter lib.isString (
          builtins.split ''<!--([^-]|-[^-])*-->|<!\[CDATA\[([^]]|][^]]|]]+[^]>])*]]+>|<\?([^?]|\?[^>])*\?>'' xml
        )
      );
      attrs = ''([[:space:]]+[^[:space:]<>=/]+[[:space:]]*=[[:space:]]*("[^"]*"|'[^']*'))*'';
      matches = lib.filter lib.isList (
        builtins.split ''<program_image${attrs}[[:space:]]+path[[:space:]]*=[[:space:]]*("([^"]*)"|'([^']*)')${attrs}[[:space:]]*/?>'' withoutText
      );
    in
    lib.unique (
      map (m: decode (if lib.elemAt m 3 != null then lib.elemAt m 3 else lib.elemAt m 4)) matches
    );
}
