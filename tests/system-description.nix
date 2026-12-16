{ pkgs }:

let
  inherit (pkgs) lib;
  inherit (pkgs.microkitTools) buildSystem mkSystemDescription;

  image = "prog & \"quote\" 'tick' $literal.elf";
  simple = {
    protectionDomains = {
      a.programImage = "a.elf";
      b.programImage = "b.elf";
    };
  };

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
        maps = [
          {
            mr = "shared & <region>";
            vaddr = 0;
            cached = false;
          }
          {
            mr = "adjacent";
            vaddr = 4096;
          }
        ];
        irqs = [
          {
            irq = 10;
            setvarId = "auto_irq";
          }
          {
            irq = 11;
            id = 61;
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
          }
          {
            pd = "b";
            id = 1;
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
      <protection_domain name="demo">
        <program_image
          path = 'prog &amp; &quot;quote&quot; &apos;tick&apos; $literal.elf'
        />
      </protection_domain>
    </system>
  '';

  file = pkgs.writeText "test-elf" "fixture";
  pds = {
    ${image} = file;
  };

  succeeds = expression: (builtins.tryEval (builtins.deepSeq expression true)).success;

  invalidSystems = {
    missingImage.protectionDomains.a = { };
    emptyImage.protectionDomains.a.programImage = "";
    invalidPriority = simple // {
      protectionDomains.a = {
        programImage = "a.elf";
        priority = 255;
      };
    };
    negativePriority = simple // {
      protectionDomains.a = {
        programImage = "a.elf";
        priority = -1;
      };
    };
    zeroSize = simple // {
      memoryRegions.a.size = 0;
    };
    nonIntegerSize = simple // {
      memoryRegions.a.size = "4096";
    };
    invalidPageSize = simple // {
      memoryRegions.a = {
        size = 12288;
        pageSize = 12288;
      };
    };
    nonMultipleSize = simple // {
      memoryRegions.a.size = 4097;
    };
    misalignedPhysical = simple // {
      memoryRegions.a = {
        size = 4096;
        physAddr = 1;
      };
    };
    physicalOverlap = simple // {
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
    virtualOverlap = simple // {
      memoryRegions = {
        a.size = 8192;
        b.size = 4096;
      };
      protectionDomains.a = {
        programImage = "a.elf";
        maps = [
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
    };
    largePageMisalignment = simple // {
      memoryRegions.a = {
        size = 2097152;
        pageSize = 2097152;
      };
      protectionDomains.a = {
        programImage = "a.elf";
        maps = [
          {
            mr = "a";
            vaddr = 4096;
          }
        ];
      };
    };
    undefinedMemory = simple // {
      protectionDomains.a = {
        programImage = "a.elf";
        maps = [
          {
            mr = "missing";
            vaddr = 4096;
          }
        ];
      };
    };
    addressOverflow = simple // {
      memoryRegions.a = {
        size = 4096;
        physAddr = 9223372036854771712;
      };
    };
    oneEnd = simple // {
      channels = [ { ends = [ "a" ]; } ];
    };
    namelessEnd = simple // {
      channels = [
        {
          ends = [
            { }
            "a"
          ];
        }
      ];
    };
    undefinedPd = simple // {
      channels = [
        {
          ends = [
            "a"
            "missing"
          ];
        }
      ];
    };
    invalidIrqNumber = simple // {
      protectionDomains.a = {
        programImage = "a.elf";
        irqs = [ { irq = -1; } ];
      };
    };
    invalidIrqId = simple // {
      protectionDomains.a = {
        programImage = "a.elf";
        irqs = [
          {
            irq = 1;
            id = 62;
          }
        ];
      };
    };
    invalidChannelId = simple // {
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
    duplicateId = simple // {
      protectionDomains = simple.protectionDomains // {
        a = {
          programImage = "a.elf";
          irqs = [
            {
              irq = 1;
              id = 3;
            }
          ];
        };
      };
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
    exhaustedIds = simple // {
      protectionDomains.a = {
        programImage = "a.elf";
        irqs = builtins.genList (irq: { inherit irq; }) 63;
      };
    };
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
  };

  rendering = {
    escapedNames =
      lib.hasInfix ''name="a &amp; b"'' generated
      && lib.hasInfix ''mr="shared &amp; &lt;region&gt;"'' generated;
    escapedPath = lib.hasInfix ''path="prog &amp; &quot;quote&quot; &apos;tick&apos; $literal.elf"'' generated;
    explicitNonBooleanZero = lib.hasInfix ''priority="0"'' generated;
    falseAttribute = lib.hasInfix ''cached="false"'' generated;
    irqA = lib.hasInfix ''irq="10" id="1" setvar_id="auto_irq"'' generated;
    irqUpperBound = lib.hasInfix ''irq="11" id="61"'' generated;
    channelA = lib.hasInfix ''pd="a &amp; b" id="2"'' generated;
    channelB = lib.hasInfix ''pd="b" id="0"'' generated;
  };

  failures =
    lib.attrNames (lib.filterAttrs (_: args: succeeds (mkSystemDescription args)) invalidSystems)
    ++ lib.attrNames (lib.filterAttrs (_: passed: !passed) (rendering // badBuilds));

  generatedSearchPath = (mkBuild generated pds).searchPath;
  manualSearchPath = (mkBuild manual pds).searchPath;
in
assert lib.assertMsg (
  failures == [ ]
) "Failed system-description tests: ${lib.concatStringsSep ", " failures}";
pkgs.runCommand "nix-sel4-system-description-check" { } ''
  for path in "${generatedSearchPath}" "${manualSearchPath}"; do
    test "$(readlink "$path"/${lib.escapeShellArg image})" = "${file}"
  done
  touch "$out"
''
