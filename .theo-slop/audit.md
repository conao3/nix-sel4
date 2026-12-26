# Stage 1 audit

All 18 tracked Nix, C, shell and system fixture files are in scope. The six findings below require independent review. The test findings identify regressions that escape detection. None establishes an unconditional pass.

## S1 XML discovery

`lib/xml.nix:125-132`

A CDATA payload ending in ] can expose a phantom image. The body pattern consumes closing brackets in groups that cannot leave the final delimiter intact for ]]]>. A valid system containing only this text has no image elements, yet the scan sees ghost.elf. Verify imagePaths returns [] for the fixture below.

## S2 Source discovery

`lib/build-protection-domain.nix:127`

Automatic discovery prints one path per line. A single file named with an embedded newline (a followed by LF followed by b.c) becomes two entries and fails the file check. Compare automatic discovery with an explicit single-element sources list. NUL separation would preserve the name.

## S3 Masked rejection

`tests/system-description.nix:764-770`

encodedSlash supplies ../test.elf as the provider key. That key alone fails invalidImages in lib/build-system.nix:68-77 even if the decoder leaves the entity intact. Check imagePaths directly for the decoded slash.

## S4 Masked rejection

`tests/system-description.nix:771-798`

nullCharRefDec, nullCharRefHex, outOfRangeCharRef and unknownXmlEntity supply empty pds. If decoding returns a literal filename, missing-image validation still throws. Force imagePaths independently and require rejection there.

## S5 Weak assertion

`tests/system-description.nix:178-180`

ampLiteralInImage checks only successful evaluation. Losing the literal ampersand through premature decoding still passes. Assert the rendered path contains literal&amp;#38;.elf and the decoded path equals the original.

## S6 Duplicated validation

`lib/build-protection-domain.nix:30 and lib/build-system.nix:26`

Both builders implement the same type and name pattern check. A shared predicate could keep accepted names consistent while preserving the two diagnostic labels.

## S1 reproduction

Python ElementTree reports zero children for this XML. The following POSIX ERE check isolates the CDATA alternative from the Nix scanner. Exit 0 means the phantom tag survives. Native Nix confirmation remains open.

```sh
printf '%s\n' '<system><![CDATA[<program_image path="ghost.elf"/>]]]></system>' | sed -E 's@<!\[CDATA\[([^]]|][^]]|]][^>])*]]>@ @g' | grep -F ghost.elf
```

## Other categories

No redundant wrappers, dead legacy paths or comments that merely restate code identified. The template is standalone. Empty notified callbacks implement the guest interface. The two 0.2 s waits in flake.nix bound polling frequency and allow late diagnostics to arrive. Neither qualifies as a slow fixed delay. No victim sleeps flagged.
