{ pkgs }:

let
  inherit (pkgs) lib;
  inherit (pkgs.microkitTools) buildProtectionDomain buildSystem mkSystemDescription;
  inherit (import ../lib/xml.nix { inherit lib; }) imagePaths;

  image = "prog & \"quote\" 'tick' $literal.elf";
  secondImage = "partner $2.elf";

  simple = {
    memoryRegions.shared.size = 4096;
    protectionDomains = {
      a.programImage = "a.elf";
      b.programImage = "b.elf";
    };
  };

  # Preserve sibling PDs and regions so each negative case mutates only the
  # constraint under test.
  withSimple = overrides: lib.recursiveUpdate simple overrides;

  mkBuild =
    system: pds:
    buildSystem {
      name = "test";
      board = "qemu_virt_aarch64";
      inherit system pds;
    };

  generated = mkSystemDescription {
    memoryRegions."shared & <region>" = {
      size = 4096;
      physAddr = 4096;
    };
    memoryRegions.adjacent = {
      size = 4096;
      physAddr = 8192;
    };
    protectionDomains = {
      "a & b" = {
        programImage = image;
        priority = 254;
        budget = 250;
        period = 500;
        passive = true;
        stackSize = 8192;
        cpu = 1;
        smc = true;
        fpu = false;
        domain = 0;
        maps = [
          {
            mr = "shared & <region>";
            vaddr = 0;
            perms = "rx";
            cached = false;
            setvarVaddr = "shared_vaddr";
            setvarSize = "shared_size";
          }
          {
            mr = "adjacent";
            vaddr = 4096;
          }
        ];
        irqs = [
          {
            irq = 10;
            trigger = "edge";
            setvarId = "auto_irq";
          }
          {
            irq = 11;
            id = 61;
            trigger = "level";
          }
        ];
      };
      b = {
        programImage = image;
        priority = 0;
      };
    };
    channels = [
      {
        ends = [
          "a & b"
          "b"
        ];
      }
      {
        ends = [
          {
            pd = "a & b";
            id = 0;
            pp = false;
            notify = false;
            setvarId = "ch_to_b";
          }
          {
            pd = "b";
            id = 1;
            pp = true;
            notify = true;
            setvarId = "ch_from_a";
          }
        ];
      }
    ];
  };

  manual = ''
    <?xml version="1.0"?>
    <?example <program_image path="ignored-pi.elf" /> ?>
    <system>
      <!-- <program_image path="ignored-comment.elf" /> -->
      <![CDATA[<program_image path="ignored-cdata.elf" />]]>
      <program_<!-- split -->image path="ignored-split.elf" />
      <program_image_extra path="ignored-prefix.elf" />
      <protection_domain name="demo">
        <program_image
          path = 'prog &amp; &quot;quote&quot; &apos;tick&apos; &#36;literal.elf'
        />
      </protection_domain>
      <protection_domain name="partner">
        <program_image
          extra="kept"
          path="partner&#x20;&#0036;2.elf"
        />
      </protection_domain>
    </system>
  '';

  pathFixture = ./fixture.system;

  file = pkgs.writeText "test-elf" "fixture";
  dirPd = pkgs.runCommand "dir-pd" { } ''
    mkdir -p "$out"
    printf 'elf-fixture' > "$out/dir.elf"
  '';

  pds = {
    ${image} = file;
  };
  manualPds = {
    ${image} = file;
    ${secondImage} = file;
  };

  succeeds = expression: (builtins.tryEval (builtins.deepSeq expression true)).success;

  validSystems = {
    baseline = simple;
    maxPds = manyPds 63;
    callToHigherPriority = withCall {
      a = 9;
      b = 10;
    };
    callFromDefaultPriority = withCall { b = 1; };
    # Exactly 62 IDs (0 to 61) in PD 'a': 61 IRQs plus 1 channel end.
    maxIds62 = withSimple {
      protectionDomains.a.irqs = builtins.genList (i: { irq = i + 100; }) 61;
      channels = [
        {
          ends = [
            "a"
            "b"
          ];
        }
      ];
    };
    equalBudgetAndPeriod = withSimple {
      protectionDomains.a = {
        budget = 1000;
        period = 1000;
        stackSize = 4096;
      };
    };
    ampLiteralInImage = withSimple {
      protectionDomains.a.programImage = "literal&#38;.elf";
    };
  };

  manyPds = count: {
    protectionDomains = lib.listToAttrs (
      builtins.genList (i: lib.nameValuePair "pd${toString i}" { programImage = "pd.elf"; }) count
    );
  };

  # PD 'a' calls a protected procedure of PD 'b'.
  withCall =
    priorities:
    withSimple {
      protectionDomains = lib.mapAttrs (_: priority: { inherit priority; }) priorities;
      channels = [
        {
          ends = [
            {
              pd = "a";
              pp = true;
            }
            "b"
          ];
        }
      ];
    };

  invalidSystems = {
    noPds.protectionDomains = { };
    tooManyPds = manyPds 64;
    callToEqualPriority = withCall {
      a = 10;
      b = 10;
    };
    callToLowerPriority = withCall {
      a = 10;
      b = 9;
    };
    callToDefaultPriority = withCall { a = 0; };
    unknownMemoryRegionAttr = withSimple {
      memoryRegions.shared.phys_addr = 4096;
    };
    unknownPdAttr = withSimple {
      protectionDomains.a.stack_size = 8192;
    };
    unknownMapAttr = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          setvar_vaddr = "shared_vaddr";
        }
      ];
    };
    unknownIrqAttr = withSimple {
      protectionDomains.a.irqs = [
        {
          irq = 1;
          setvar_id = "irq_id";
        }
      ];
    };
    unknownChannelAttr = withSimple {
      channels = [
        {
          ends = [
            "a"
            "b"
          ];
          pp = true;
        }
      ];
    };
    unknownChannelEndAttr = withSimple {
      channels = [
        {
          ends = [
            {
              pd = "a";
              setvar_id = "ch";
            }
            "b"
          ];
        }
      ];
    };
    nonBoolSmc = withSimple {
      protectionDomains.a.smc = "true";
    };
    nonBoolFpu = withSimple {
      protectionDomains.a.fpu = 1;
    };
    invalidSetvarSize = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          setvarSize = "1bad";
        }
      ];
    };
    missingImage = {
      protectionDomains = {
        a = { };
        b.programImage = "b.elf";
      };
    };
    emptyImage = withSimple {
      protectionDomains.a.programImage = "";
    };
    invalidPriority = withSimple {
      protectionDomains.a.priority = 255;
    };
    negativePriority = withSimple {
      protectionDomains.a.priority = -1;
    };
    zeroBudget = withSimple {
      protectionDomains.a.budget = 0;
    };
    negativePeriod = withSimple {
      protectionDomains.a.period = -10;
    };
    budgetExceedsPeriod = withSimple {
      protectionDomains.a = {
        budget = 200;
        period = 100;
      };
    };
    nonBoolPassive = withSimple {
      protectionDomains.a.passive = "true";
    };
    negativeStackSize = withSimple {
      protectionDomains.a.stackSize = -4096;
    };
    smallStackSize = withSimple {
      protectionDomains.a.stackSize = 2048;
    };
    unalignedStackSize = withSimple {
      protectionDomains.a.stackSize = 6144;
    };
    negativeCpu = withSimple {
      protectionDomains.a.cpu = -1;
    };
    negativeDomain = withSimple {
      protectionDomains.a.domain = -1;
    };
    zeroSize = withSimple {
      memoryRegions.a.size = 0;
    };
    nonIntegerSize = withSimple {
      memoryRegions.a.size = "4096";
    };
    invalidPageSize = withSimple {
      memoryRegions.a = {
        size = 12288;
        pageSize = 12288;
      };
    };
    nonMultipleSize = withSimple {
      memoryRegions.a.size = 4097;
    };
    misalignedPhysical = withSimple {
      memoryRegions.a = {
        size = 4096;
        physAddr = 1;
      };
    };
    physicalOverlap = withSimple {
      memoryRegions = {
        a = {
          size = 8192;
          physAddr = 0;
        };
        b = {
          size = 4096;
          physAddr = 4096;
        };
      };
    };
    virtualOverlap = withSimple {
      memoryRegions = {
        a.size = 8192;
        b.size = 4096;
      };
      protectionDomains.a.maps = [
        {
          mr = "a";
          vaddr = 0;
        }
        {
          mr = "b";
          vaddr = 4096;
        }
      ];
    };
    largePageMisalignment = withSimple {
      memoryRegions.a = {
        size = 2097152;
        pageSize = 2097152;
      };
      protectionDomains.a.maps = [
        {
          mr = "a";
          vaddr = 4096;
        }
      ];
    };
    negativeVaddr = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = -4096;
        }
      ];
    };
    vaddrOverflow = withSimple {
      memoryRegions.big.size = 8192;
      protectionDomains.a.maps = [
        {
          mr = "big";
          vaddr = 9223372036854771712;
        }
      ];
    };
    undefinedMemory = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "missing";
          vaddr = 4096;
        }
      ];
    };
    writeOnlyPerms = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          perms = "w";
        }
      ];
    };
    duplicateCharPerms = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          perms = "rr";
        }
      ];
    };
    invalidCharPerms = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          perms = "rwz";
        }
      ];
    };
    emptyPerms = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          perms = "";
        }
      ];
    };
    nonBoolCached = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          cached = "false";
        }
      ];
    };
    invalidSetvarVaddr = withSimple {
      protectionDomains.a.maps = [
        {
          mr = "shared";
          vaddr = 4096;
          setvarVaddr = "1bad";
        }
      ];
    };
    addressOverflow = withSimple {
      memoryRegions.a = {
        size = 4096;
        physAddr = 9223372036854771712;
      };
    };
    emptyChannelObject = withSimple {
      channels = [ { } ];
    };
    nonListChannelEnds = withSimple {
      channels = [ { ends = "a"; } ];
    };
    oneEnd = withSimple {
      channels = [ { ends = [ "a" ]; } ];
    };
    threeEnds = withSimple {
      channels = [
        {
          ends = [
            "a"
            "b"
            "a"
          ];
        }
      ];
    };
    selfChannel = withSimple {
      channels = [
        {
          ends = [
            "a"
            "a"
          ];
        }
      ];
    };
    bidirectionalPp = withSimple {
      channels = [
        {
          ends = [
            {
              pd = "a";
              pp = true;
            }
            {
              pd = "b";
              pp = true;
            }
          ];
        }
      ];
    };
    nonBoolPp = withSimple {
      channels = [
        {
          ends = [
            {
              pd = "a";
              pp = "true";
            }
            "b"
          ];
        }
      ];
    };
    nonBoolNotify = withSimple {
      channels = [
        {
          ends = [
            {
              pd = "a";
              notify = 1;
            }
            "b"
          ];
        }
      ];
    };
    invalidChannelSetvarId = withSimple {
      channels = [
        {
          ends = [
            {
              pd = "a";
              setvarId = "bad-name";
            }
            "b"
          ];
        }
      ];
    };
    namelessEnd = withSimple {
      channels = [
        {
          ends = [
            { }
            "a"
          ];
        }
      ];
    };
    undefinedPd = withSimple {
      channels = [
        {
          ends = [
            "a"
            "missing"
          ];
        }
      ];
    };
    invalidIrqNumber = withSimple {
      protectionDomains.a.irqs = [ { irq = -1; } ];
    };
    invalidIrqTrigger = withSimple {
      protectionDomains.a.irqs = [
        {
          irq = 10;
          trigger = "rising";
        }
      ];
    };
    invalidIrqSetvarId = withSimple {
      protectionDomains.a.irqs = [
        {
          irq = 10;
          setvarId = "0bad";
        }
      ];
    };
    duplicateHardwareIrqSamePd = withSimple {
      protectionDomains.a.irqs = [
        { irq = 40; }
        { irq = 40; }
      ];
    };
    duplicateHardwareIrqAcrossPds = withSimple {
      protectionDomains.a.irqs = [ { irq = 40; } ];
      protectionDomains.b.irqs = [ { irq = 40; } ];
    };
    invalidIrqId = withSimple {
      protectionDomains.a.irqs = [
        {
          irq = 1;
          id = 62;
        }
      ];
    };
    invalidChannelId = withSimple {
      channels = [
        {
          ends = [
            {
              pd = "a";
              id = -1;
            }
            "b"
          ];
        }
      ];
    };
    duplicateId = withSimple {
      protectionDomains.a.irqs = [
        {
          irq = 1;
          id = 3;
        }
      ];
      channels = [
        {
          ends = [
            {
              pd = "a";
              id = 3;
            }
            "b"
          ];
        }
      ];
    };
    exhaustedIds = withSimple {
      protectionDomains.a.irqs = builtins.genList (irq: { inherit irq; }) 63;
    };
  };

  samplePd =
    args:
    buildProtectionDomain (
      {
        name = "sample";
        board = "qemu_virt_aarch64";
        src = ../examples/hello/src;
      }
      // args
    );

  singleXml = ''<system><protection_domain name="a"><program_image path="sample.elf" /></protection_domain></system>'';

  customSdk = builtins.derivation {
    name = "custom-sdk";
    system = pkgs.stdenv.hostPlatform.system;
    builder = "/bin/sh";
  };

  boardSdk = pkgs.runCommand "board-sdk" {
    passthru.boards = {
      my_board = {
        arch = "aarch64";
        configs = [ "debug" ];
      };
      my_x86_board = {
        arch = "x86_64";
        configs = [ "debug" ];
      };
    };
  } "mkdir $out";

  sampleSystem =
    args:
    buildSystem (
      {
        name = "test";
        board = "qemu_virt_aarch64";
        system = singleXml;
        pds."sample.elf" = file;
      }
      // args
    );

  cflagsOf = args: (samplePd args).buildPhase;

  builds = {
    qemuBoardHasRunner = sampleSystem { } ? qemu;
    otherBoardOmitsRunner = !(sampleSystem { board = "zcu102"; } ? qemu);
    otherBoardTraversal = succeeds (
      lib.mapAttrs (_: value: value.drvPath or null) (sampleSystem {
        board = "zcu102";
      })
    );
    systemUnsupportedArchX86 = !(succeeds (sampleSystem { board = "x86_64_generic"; }).image.drvPath);
    pdsList =
      (sampleSystem { pds = [ (samplePd { }) ]; }).image.drvPath
      == (sampleSystem { pds."sample.elf" = samplePd { }; }).image.drvPath;
    pdsListDuplicate =
      !(succeeds
        (sampleSystem {
          pds = [
            (samplePd { })
            (samplePd { })
          ];
        }).image.drvPath
      );
    pdsListWithoutImage = !(succeeds (sampleSystem { pds = [ file ]; }).image.drvPath);
    pdsNeitherListNorSet = !(succeeds (sampleSystem { pds = "sample.elf"; }).image.drvPath);
    sdkBoard =
      succeeds
        (sampleSystem {
          board = "my_board";
          sdk = boardSdk;
          pds = [
            (samplePd {
              board = "my_board";
              sdk = boardSdk;
            })
          ];
        }).image.drvPath;
    sdkBoardNeedsSdk = !(succeeds (sampleSystem { board = "my_board"; }).image.drvPath);
    sdkBoardUnsupportedArch =
      !(succeeds
        (sampleSystem {
          board = "my_x86_board";
          sdk = boardSdk;
        }).image.drvPath
      );
    defaultFlags = lib.hasInfix "-O3" (cflagsOf { }) && lib.hasInfix "-Werror" (cflagsOf { });
    optimizeFlag =
      lib.hasInfix "-Og" (cflagsOf {
        optimize = "-Og";
      })
      && !lib.hasInfix "-O3" (cflagsOf {
        optimize = "-Og";
      });
    werrorOff =
      !lib.hasInfix "-Werror" (cflagsOf {
        werror = false;
      });
  };

  badBuilds = {
    missingImage = !(succeeds (mkBuild generated { }).searchPath.drvPath);
    unusedImage = !(succeeds (mkBuild generated (pds // { "unused.elf" = file; })).searchPath.drvPath);
    directory =
      !(succeeds
        (mkBuild
          ''<system><protection_domain name="a"><program_image path="../test.elf" /></protection_domain></system>''
          { "../test.elf" = file; }
        ).searchPath.drvPath
      );
    encodedSlash =
      !(succeeds
        (mkBuild
          ''<system><protection_domain name="a"><program_image path="..&#x2f;test.elf" /></protection_domain></system>''
          { "../test.elf" = file; }
        ).searchPath.drvPath
      );
    nullCharRefDec =
      !(succeeds
        (mkBuild
          ''<system><protection_domain name="a"><program_image path="bad&#0;.elf" /></protection_domain></system>''
          { }
        ).searchPath.drvPath
      );
    nullCharRefHex =
      !(succeeds
        (mkBuild
          ''<system><protection_domain name="a"><program_image path="bad&#x0;.elf" /></protection_domain></system>''
          { }
        ).searchPath.drvPath
      );
    outOfRangeCharRef =
      !(succeeds
        (mkBuild
          ''<system><protection_domain name="a"><program_image path="bad&#x100;.elf" /></protection_domain></system>''
          { }
        ).searchPath.drvPath
      );
    unknownXmlEntity =
      !(succeeds
        (mkBuild
          ''<system><protection_domain name="a"><program_image path="bad&unknown;.elf" /></protection_domain></system>''
          { }
        ).searchPath.drvPath
      );
    systemUnknownBoard =
      !(succeeds
        (buildSystem {
          name = "test";
          board = "unknown_board";
          system = singleXml;
          pds."sample.elf" = file;
        }).image.drvPath
      );
    systemInvalidConfig =
      !(succeeds
        (buildSystem {
          name = "test";
          board = "ariane";
          config = "smp-debug";
          system = singleXml;
          pds."sample.elf" = file;
        }).image.drvPath
      );
    systemInvalidName =
      !(succeeds
        (buildSystem {
          name = "../bad";
          board = "qemu_virt_aarch64";
          system = singleXml;
          pds."sample.elf" = file;
        }).image.drvPath
      );
    systemQuotedPathString =
      !(succeeds
        (buildSystem {
          name = "test";
          board = "qemu_virt_aarch64";
          system = "./hello.system";
          pds."sample.elf" = file;
        }).image.drvPath
      );
    mismatchedPdBoard =
      !(succeeds
        (mkBuild singleXml {
          "sample.elf" = samplePd { board = "qemu_virt_riscv64"; };
        }).image.drvPath
      );
    mismatchedPdConfig =
      !(succeeds
        (mkBuild singleXml {
          "sample.elf" = samplePd { config = "release"; };
        }).image.drvPath
      );
    mismatchedPdProgramImage =
      !(succeeds
        (mkBuild singleXml {
          "sample.elf" = samplePd { name = "other"; };
        }).image.drvPath
      );
    pdUnknownBoard = !(succeeds (samplePd { board = "unknown_board"; }).drvPath);
    pdInvalidConfig =
      !(succeeds
        (samplePd {
          board = "ariane";
          config = "smp-debug";
        }).drvPath
      );
    pdUnsupportedArchX86 = !(succeeds (samplePd { board = "x86_64_generic"; }).drvPath);
    pdInvalidNameSlash = !(succeeds (samplePd { name = "bad/name"; }).drvPath);
    pdInvalidNameDash = !(succeeds (samplePd { name = "-bad"; }).drvPath);
    pdEmptySources = !(succeeds (samplePd { sources = [ ]; }).drvPath);
    pdParentTraversalSources = !(succeeds (samplePd { sources = [ "../hello.c" ]; }).drvPath);
    pdDotSegmentSources = !(succeeds (samplePd { sources = [ "./hello.c" ]; }).drvPath);
    pdAbsoluteSources = !(succeeds (samplePd { sources = [ "/etc/passwd" ]; }).drvPath);
    pdCustomSdkDefaultVersion = (samplePd { sdk = customSdk; }).version == "0";
    stringContextXml =
      succeeds
        (mkBuild ("<!-- ${pkgs.microkit-sdk} -->" + singleXml) {
          "sample.elf" = samplePd { };
        }).image.drvPath;
  };

  rendering = {
    escapedNames =
      lib.hasInfix ''name="a &amp; b"'' generated
      && lib.hasInfix ''mr="shared &amp; &lt;region&gt;"'' generated;
    escapedPath = lib.hasInfix ''path="prog &amp; &quot;quote&quot; &apos;tick&apos; $literal.elf"'' generated;
    explicitNonBooleanZero = lib.hasInfix ''priority="0"'' generated;
    schedulingAndDomain = lib.hasInfix ''budget="250" period="500" passive="true" stack_size="0x2000" cpu="1" smc="true" fpu="false" domain="0"'' generated;
    falseAttribute = lib.hasInfix ''perms="rx" cached="false" setvar_vaddr="shared_vaddr" setvar_size="shared_size"'' generated;
    irqA = lib.hasInfix ''irq="10" id="1" trigger="edge" setvar_id="auto_irq"'' generated;
    irqUpperBound = lib.hasInfix ''irq="11" id="61" trigger="level"'' generated;
    channelA = lib.hasInfix ''pd="a &amp; b" id="2"'' generated;
    channelB = lib.hasInfix ''pd="b" id="0"'' generated;
    channelExplicitAttrs = lib.hasInfix ''pd="a &amp; b" id="0" pp="false" notify="false" setvar_id="ch_to_b"'' generated;
    channelCaller = lib.hasInfix ''pd="b" id="1" pp="true" notify="true" setvar_id="ch_from_a"'' generated;
  };

  # Check the discovered names directly: through buildSystem, a wrong name also
  # fails as a missing or invalid pds entry.
  discovery =
    let
      withPath = path: ''<system><program_image path="${path}" /></system>'';
      ghost = ''<program_image path="ghost.elf" />'';
      real = ''<program_image path="real.elf" />'';
      onlyReal = cdata: imagePaths "<system><![CDATA[${cdata}]]>${real}</system>" == [ "real.elf" ];
      literalEntity = mkSystemDescription validSystems.ampLiteralInImage;
    in
    {
      cdataTrailingBrackets = lib.all (
        count: onlyReal (ghost + lib.concatStrings (lib.replicate count "]"))
      ) (lib.range 0 4);
      cdataInnerBrackets = lib.all (text: onlyReal (text + ghost)) [
        "]"
        "]>"
        "]]"
        "]]]x"
      ];
      cdataSiblings =
        imagePaths "<system><![CDATA[${ghost}]]]>${real}<![CDATA[${ghost}]]]]></system>" == [ "real.elf" ];
      encodedSlashDecoded = imagePaths (withPath "..&#x2f;test.elf") == [ "../test.elf" ];
      nullCharRefDecRejected = !(succeeds (imagePaths (withPath "bad&#0;.elf")));
      nullCharRefHexRejected = !(succeeds (imagePaths (withPath "bad&#x0;.elf")));
      outOfRangeCharRefRejected = !(succeeds (imagePaths (withPath "bad&#x100;.elf")));
      unknownXmlEntityRejected = !(succeeds (imagePaths (withPath "bad&unknown;.elf")));
      literalEntityEscaped = lib.hasInfix ''path="literal&amp;#38;.elf"'' literalEntity;
      literalEntityRoundTrip =
        imagePaths literalEntity == [
          "literal&#38;.elf"
          "b.elf"
        ];
    };

  failures =
    lib.attrNames (lib.filterAttrs (_: args: !(succeeds (mkSystemDescription args))) validSystems)
    ++ lib.attrNames (lib.filterAttrs (_: args: succeeds (mkSystemDescription args)) invalidSystems)
    ++ lib.attrNames (
      lib.filterAttrs (_: passed: !passed) (rendering // discovery // builds // badBuilds)
    );

  generatedSearchPath = (mkBuild generated pds).searchPath;
  manualSearchPath = (mkBuild manual manualPds).searchPath;
  # The Microkit tool accepts the attributes the generator renders.
  toolAttrs =
    let
      hello = samplePd { };
    in
    (buildSystem {
      name = "tool-attrs";
      board = "qemu_virt_aarch64";
      system = mkSystemDescription {
        protectionDomains.sample = {
          inherit (hello) programImage;
          smc = true;
          fpu = false;
        };
      };
      pds = [ hello ];
    }).image;
  # Automatic discovery accepts any file name, including one with a newline.
  newlineSourcePd = samplePd {
    src = pkgs.runCommand "newline-source" { } ''
      mkdir -p "$out"
      cp ${../examples/hello/src/hello.c} "$out"/$'a\nb.c'
    '';
  };
  pathSearchPath = (mkBuild pathFixture { "dir.elf" = dirPd; }).searchPath;
in
assert builtins.isPath pathFixture;
assert lib.assertMsg (
  failures == [ ]
) "Failed system-description tests: ${lib.concatStringsSep ", " failures}";
pkgs.runCommand "nix-sel4-system-description-check" { } ''
  for path in "${generatedSearchPath}" "${manualSearchPath}"; do
    test "$(readlink "$path"/${lib.escapeShellArg image})" = "${file}"
  done
  test "$(readlink "${manualSearchPath}"/${lib.escapeShellArg secondImage})" = "${file}"
  test "$(readlink "${pathSearchPath}/dir.elf")" = "${dirPd}/dir.elf"
  test -f "${toolAttrs}/loader.img"
  test -f "${newlineSourcePd}/sample.elf"
  touch "$out"
''
