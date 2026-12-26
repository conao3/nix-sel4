# Stage 2 independent review

Auditor commit `bba6ee19ae39351496f12e62ca969ad7a72f788b`

Survived: 5 / Disproved: 1 / Vetoed: 0

The two discovery bugs and three test defects survived. The latter identify specific regressions that could pass the suite. They do not show that the current decoder or renderer produces incorrect results for those tests.

Nix was unavailable. The XML and Bash probes ran independently of Nix. The test verdicts follow from tracing evaluation and counterexamples in the pinned code. No native Nix evaluation, SDK build, QEMU run or timing claim is included.

## S1 (survived) CDATA exposes a phantom image

lib/xml.nix:125-139, lib/build-system.nix:45-85

I extracted both scanner expressions and expanded attrs from xml.nix. With C++ std::regex in extended mode, I scanned the audit fixture with a real.elf element added after the CDATA. ElementTree found only real.elf for zero through three trailing payload brackets. The scanner found only real.elf for zero and three, but ghost.elf and real.elf for one and two. The body can consume three consecutive brackets together, leaving too few for the delimiter. The manual fixture at tests/system-description.nix:110-131 covers zero trailing brackets. A caller supplying only the real image can therefore hit the missing-provider check. Verify the internal imagePaths result with a real sibling so a fix also preserves the next tag.

## S2 (survived) Automatic discovery splits a valid source name

lib/build-protection-domain.nix:37-57,123-145

README.md promises every .c, .s and .S file under src. In a temporary tree containing only a<LF>b.c, the builder's exact find, sort and mapfile line returned two entries, a and b.c. The first failed the file guard. A single quoted array element passed that guard. The explicit path validator excludes empty, dot and parent segments but permits LF. The source tests at tests/system-description.nix:865-868 cover invalid paths only. Preserve sorting and use NUL delimiters throughout automatic discovery. This probe stops before compilation.

## S3 (survived) encodedSlash can fail on the provider alone

tests/system-description.nix:149,764-770, lib/build-system.nix:65-85

Assume just &#x2f; stays literal. The provider key ../test.elf still puts a slash in the union of declared and provided names. invalidImages then throws and the negated succeeds check passes. The manual positive fixture exercises hex space, so it catches wholesale loss of hex decoding but cannot exclude this narrower regression. Keep the public rejection test and independently require imagePaths to return exactly [ "../test.elf" ] for this input.

## S4 (survived) Four invalid references can fail on missing providers

tests/system-description.nix:771-798, lib/xml.nix:54-115, lib/build-system.nix:72-85

The current decoder rejects &#0;, &#x0;, &#x100; and &unknown;. If any one were preserved literally, the resulting nonempty filename would have no matching key in the empty pds set. The missing check would throw before searchPath is returned. tryEval records the same failure either way. Dropping the entire tag would instead be detectable. Deep-force imagePaths directly for each case and require failure there. The 0x100 value exceeds this decoder's supported range, though XML permits it.

## S5 (survived) Literal entity text lacks a round-trip assertion

tests/system-description.nix:178-180,877-899, lib/system-description.nix:40,528

The validSystems loop forces generation but never checks the value for literal&#38;.elf. A renderer that treated this sequence as already escaped would still return a string. The separate escapedPath and generatedSearchPath checks use an ordinary ampersand followed by a space. They do not exercise this ambiguity. Require path="literal&amp;#38;.elf" in the generated XML and check that discovery recovers literal&#38;.elf alongside b.elf, which withSimple retains. This is a test defect only.

## S6 (disproved) Keep the local name checks

lib/build-protection-domain.nix:30-33, lib/build-system.nix:26-28

The type guard and pattern coincide, but both checks run at distinct public entry points with different diagnostics. The protection domain name determines an ELF filename while the system name labels build outputs. Invalid-name tests at tests/system-description.nix:818-826,863-864 exercise both. Neither check is dead. Sharing the predicate would add coupling without correcting behavior or demonstrating a speedup.

## Public API and callers

The overlay in flake.nix exposes lib/default.nix through microkitTools. Keep both builders, mkSystemDescription, boards and qemuBoards intact. The hello and pingpong examples and the standalone template use the builders and generated XML. Handwritten XML and explicit source lists remain supported. Tests can import lib/xml.nix directly without adding an export. All flake outputs and public signatures remain unchanged.

## Timing and CI

No finding targets a timeout or cancellation victim. Leave both 0.2 second waits in flake.nix:106,115 intact for polling and late fault detection. The runtime scan has zero paired measurements. The CI cancellation estimate assumes overlapping runs and provides no observed saving. Neither lead establishes a 1.5x win or deterministic test speedup. Both workflows already use the tags in actions.lock.

WORKFLOW_ACTIONS_LOCK_NEEDED: no
