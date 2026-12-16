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
  decode =
    value:
    lib.replaceStrings entities characters (
      # XML normalizes literal whitespace before expanding character references.
      lib.replaceStrings [ "\r\n" "\n" "\r" "\t" ] [ " " " " " " " " ] value
    );
in
{
  escapeAttribute = lib.replaceStrings characters entities;

  # Only discover image references; the Microkit tool validates the full XML.
  # Strip comments, CDATA and processing instructions before scanning the quoted attributes.
  imagePaths =
    xml:
    let
      withoutText = lib.concatStrings (
        lib.filter lib.isString (
          builtins.split ''<!--([^-]|-[^-])*-->|<!\[CDATA\[([^]]|][^]]|]][^>])*]]>|<\?([^?]|\?[^>])*\?>'' xml
        )
      );
      attrs = ''([[:space:]]+[^[:space:]<>=]+[[:space:]]*=[[:space:]]*("[^"]*"|'[^']*'))*'';
      matches = lib.filter lib.isList (
        builtins.split ''<program_image${attrs}[[:space:]]+path[[:space:]]*=[[:space:]]*("([^"]*)"|'([^']*)')${attrs}[[:space:]]*/?>'' withoutText
      );
    in
    lib.unique (
      map (m: decode (if lib.elemAt m 3 != null then lib.elemAt m 3 else lib.elemAt m 4)) matches
    );
}
