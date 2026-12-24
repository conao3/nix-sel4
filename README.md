<p align="center">
  <img src="docs/assets/banner.png" alt="sel4: build seL4 Microkit systems from Nix" width="880">
</p>

<p align="center"><strong>Build seL4 Microkit systems from Nix: SDK, protection domains and a QEMU runner</strong></p>

<p align="center">
  <a href="https://github.com/conao3/nix-sel4/actions/workflows/ci.yml"><img src="https://github.com/conao3/nix-sel4/actions/workflows/ci.yml/badge.svg?branch=master" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/conao3/nix-sel4" alt="License: Apache-2.0"></a>
  <a href="flake.nix"><img src="https://img.shields.io/badge/Nix-flake-5277C3?logo=nixos&logoColor=white" alt="Nix flake"></a>
  <a href="pkgs/microkit-sdk.nix"><img src="https://img.shields.io/badge/Microkit_SDK-2.4.0-blue" alt="Microkit SDK 2.4.0"></a>
  <a href="https://github.com/conao3/nix-sel4/stargazers"><img src="https://img.shields.io/github/stars/conao3/nix-sel4?style=flat" alt="GitHub stars"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> |
  <a href="#before-and-after">Before and after</a> |
  <a href="#what-it-provides">What it provides</a> |
  <a href="#supported-boards">Supported boards</a> |
  <a href="#examples">Examples</a> |
  <a href="#usage">Usage</a> |
  <a href="https://github.com/conao3/nix-sel4-example">Template repository</a>
</p>

# sel4

Booting a first [seL4 Microkit](https://docs.sel4.systems/projects/microkit/) system by hand means collecting an SDK tarball, a bare-metal cross toolchain, a Makefile, a system description in XML and the right QEMU command line before any code runs.

sel4 is a Nix flake that turns all of that into one command. It packages the Microkit SDK, cross-compiles protection domains, renders the system description, runs the `microkit` tool and hands back a QEMU runner.

## Quick start

```sh
nix run github:conao3/nix-sel4
```

```
LDR|INFO: loader for seL4 starting
...
Booting all finished, dropped to user space
MON|INFO: Microkit Monitor started!
hello, world from nix-sel4
```

Quit QEMU with `Ctrl-A` then `x`.

To start your own system from the same setup:

```sh
nix flake init -t github:conao3/nix-sel4
git add .   # inside a Git repository, Nix only sees tracked files
nix run
```

## Before and after

| Step | By hand | With sel4 |
|---|---|---|
| SDK | Download the tarball and point `MICROKIT_SDK` at it | `microkit-sdk`, pinned by hash |
| Toolchain | Install `aarch64-none-elf` or `riscv64-none-elf` GCC | Picked from the board |
| Protection domains | Write a Makefile that stitches together the per-board `libmicrokit.a` and linker script | `buildProtectionDomain` |
| System description | Write the XML and allocate channel identifiers yourself | `mkSystemDescription`, checked during evaluation |
| Boot | Find the QEMU invocation for the board | `nix run` |

## What it provides

The overlay adds two attributes to your package set:

| attr | content |
|---|---|
| `microkit-sdk` | The official SDK (currently 2.4.0), installed verbatim. `bin/microkit` needs no library from the Nix store, so the package patches nothing |
| `microkitTools` | `buildProtectionDomain`, `buildSystem`, `mkSystemDescription`, plus the `boards` and `qemuBoards` tables |

### `microkitTools.buildProtectionDomain`

Cross-compiles one protection domain against the SDK for a given board and configuration.

```nix
microkitTools.buildProtectionDomain {
  name = "hello";                  # produces $out/hello.elf
  board = "qemu_virt_aarch64";
  config = "debug";                # debug | release | benchmark | smp-*
  src = ./hello;                   # every .c / .s / .S below it is compiled
}
```

Optional arguments: `sources` (explicit file list relative to `src`), `optimize` (`"-O3"`), `werror` (`true`), `extraCFlags`, `extraLDFlags`, `extraLibs`, `nativeBuildInputs`, `sdk`, `meta`.

The board's architecture picks the toolchain: `pkgsCross.aarch64-embedded` for AArch64 boards and `pkgsCross.riscv64-embedded` for RISC-V ones. The compiler and linker flags match the ones the SDK's own examples use (`-O3`, `-g`, `-Werror`). Pass `optimize = "-Og";` to change the optimization flag and `werror = false;` to allow warnings.

The result carries `passthru.programImage` (`"hello.elf"`). The system description's `program_image` must refer to this name.

### `microkitTools.buildSystem`

Runs the `microkit` tool over a system description and a set of protection domain images.

```nix
microkitTools.buildSystem {
  name = "hello";
  board = "qemu_virt_aarch64";
  config = "debug";
  system = ./hello.system;         # a path, or the XML text itself
  pds = [ helloPd ];               # results of buildProtectionDomain
}
```

`pds` takes either a list, where each element is keyed by its `programImage`, or an attribute set from `program_image` name to derivation. Use the attribute set for images that `buildProtectionDomain` did not build: `pds."hello.elf" = myElf;`, where `myElf` is either the ELF file itself or a directory that contains `hello.elf`.

Optional arguments: `sdk`, and `extraFlags` (extra arguments for the `microkit` tool).

It returns an attribute set:

| attr | content |
|---|---|
| `image` | Derivation holding `loader.img` |
| `report` | Derivation holding the resource allocation `report.txt` |
| `qemu` | App derivation that boots `image` under QEMU. Present only for boards that QEMU can boot, so test for it with `sys ? qemu` |
| `sdk` | The SDK used for this build |
| `searchPath` | The `--search-path` tree handed to the `microkit` tool |
| `boardInfo` | The board's entry from `boards` |

For `smp-*` configurations, the `qemu` runner passes `-smp 4`. Any extra arguments given to the runner are forwarded to QEMU (for example, `nix run github:conao3/nix-sel4 -- -s -S` to wait for a GDB connection).

During evaluation, `buildSystem` matches the quoted `program_image` paths in the XML against the images in `pds`, and checks `board`, `config` and `programImage` when a protection domain derivation exposes them. Each path is a file name, not a directory path. A missing image or an unused `pds` entry fails before compilation. Passing a derivation for `system` instead of an XML string or a Nix path triggers import-from-derivation when reading `program_image` paths.

### `microkitTools.mkSystemDescription`

Renders the system description XML from an attribute set. You write addresses and sizes as plain Nix integers.

```nix
microkitTools.mkSystemDescription {
  memoryRegions.shared = { size = 4096; };

  protectionDomains = {
    server = {
      priority = 200;
      programImage = "server.elf";
      maps = [ { mr = "shared"; vaddr = 33554432; perms = "rw"; setvarVaddr = "shared_vaddr"; } ];
    };
    client = {
      priority = 100;
      programImage = "client.elf";
      maps = [ { mr = "shared"; vaddr = 33554432; perms = "rw"; setvarVaddr = "shared_vaddr"; } ];
    };
  };

  channels = [
    {
      ends = [
        { pd = "server"; setvarId = "client_channel"; }
        { pd = "client"; setvarId = "server_channel"; }
      ];
    }
  ];
}
```

Supported attributes:

| Scope | Required | Optional (defaults) |
|---|---|---|
| `memoryRegions.<name>` | `size` | `pageSize` (`4096` alignment), `physAddr` |
| `protectionDomains.<name>` | `programImage` | `priority` (`0` to `254`), `budget`, `period`, `passive`, `stackSize`, `cpu`, `smc` (ARM only), `fpu`, `domain`, `maps` (`[ ]`), `irqs` (`[ ]`) |
| `maps[*]` | `mr`, `vaddr` | `perms` (`"rw"`), `cached`, `setvarVaddr`, `setvarSize` |
| `irqs[*]` | `irq` | `id`, `trigger` (`"level"` or `"edge"`), `setvarId` |
| `channels[*].ends` | 2 ends (`"pdName"` or `{ pd, ... }`) | `id`, `pp`, `notify`, `setvarId` |

The generator escapes XML attribute values and validates the description during Nix evaluation:

- An attribute missing from the table above is an error, so a typo such as `setvar_vaddr` cannot pass unnoticed.
- A system has 1 to 63 protection domains.
- IRQs and channel ends share the ID range 0 to 61 in each protection domain. Set `id` on either to keep a stable value. Explicit IDs are reserved first, then omitted IDs receive the lowest available number (IRQs before channels). Duplicate IDs, exhausted ID ranges and duplicate hardware `irq` numbers across the system are errors.
- Region sizes must be positive multiples of their page size (4096 bytes by default), and `stackSize` must be a multiple of 4096 bytes. Fixed physical addresses and mapped virtual addresses must be aligned; fixed physical regions and maps within the same protection domain cannot overlap.
- Maps and channel ends must refer to declared regions and protection domains. Each channel must connect two distinct protection domains and cannot set `pp = true` on both ends. The end with `pp = true` is the caller, and its priority must be strictly lower than the priority of the other end (an omitted `priority` counts as 0). Priorities must be integers from 0 to 254, `budget` and `period` must be positive integers with `budget <= period`, `perms` cannot be write-only (`"w"`), and `setvarVaddr`, `setvarSize` and `setvarId` must be valid C identifiers.

The Microkit SDK still verifies board-specific constraints, such as which page sizes the selected board supports.

For anything the generator does not cover, write the XML by hand: `buildSystem` accepts a `.system` file directly.

## Supported boards

[`lib/boards.nix`](lib/boards.nix) lists all 29 boards the SDK ships, with each board's architecture and the configurations it offers. Three of them boot under the `qemu` runner: `qemu_virt_aarch64`, `qemu_virt_aarch64_el1` and `qemu_virt_riscv64`. For the rest, build `image` and flash it the way the board's manual describes.

`buildProtectionDomain` and `buildSystem` cover the AArch64 and RISC-V boards. `lib/boards.nix` lists the two x86-64 boards because the SDK ships them, but they are out of scope and both functions reject them.

### Boards from a custom SDK

An SDK derivation can add boards through `passthru.boards`, with the same schema as `lib/boards.nix`. Pass it as `sdk` to both `buildProtectionDomain` and `buildSystem`:

```nix
mySdk = myMicrokitSdk.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    boards.my_board = {
      arch = "aarch64";            # aarch64 | riscv64
      configs = [ "debug" "release" ];
    };
  };
});
```

An entry with the name of a built-in board replaces it. Add a `qemu` attribute to get the `qemu` runner.

## Development shell

```sh
nix develop github:conao3/nix-sel4
```

The shell exports `MICROKIT_SDK` and puts `microkit`, `aarch64-none-elf-*`, `riscv64-none-elf-*`, `make` and QEMU on `PATH`. The examples shipped inside the SDK build there unmodified:

```sh
cp -r "$MICROKIT_SDK/example/hello" . && chmod -R u+w hello && cd hello
mkdir -p build
make BUILD_DIR=build MICROKIT_BOARD=qemu_virt_aarch64 MICROKIT_CONFIG=debug MICROKIT_SDK="$MICROKIT_SDK"
```

## Examples

- [`examples/hello`](examples/hello): one protection domain that prints on the debug console.
- [`examples/pingpong`](examples/pingpong): two protection domains sharing a memory region and a channel. The channel identifier and the address of the shared mapping reach the C code through `setvar_id` and `setvar_vaddr`, and the region size through `setvar_size`, so the C code hardcodes none of them.

`nix flake check` boots both under QEMU and asserts the expected console output. It boots `hello` on all three QEMU boards (plus `smp-debug` on AArch64) and `pingpong` on AArch64 and RISC-V.

```sh
nix run github:conao3/nix-sel4#hello-qemu
nix run github:conao3/nix-sel4#pingpong-qemu
nix build github:conao3/nix-sel4#hello-report && cat result-report/report.txt
```

To start your own system, run `nix flake init -t github:conao3/nix-sel4` or clone [nix-sel4-example](https://github.com/conao3/nix-sel4-example), a standalone repository built on this flake.

## Usage

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-sel4.url = "github:conao3/nix-sel4";
    nix-sel4.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    { nixpkgs, nix-sel4, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        overlays = [ nix-sel4.overlays.default ];
      };

      board = "qemu_virt_aarch64";
      config = "debug";

      hello = pkgs.microkitTools.buildProtectionDomain {
        name = "hello";
        inherit board config;
        src = ./hello;
      };

      sys = pkgs.microkitTools.buildSystem {
        name = "hello";
        inherit board config;
        system = pkgs.microkitTools.mkSystemDescription {
          protectionDomains.hello.programImage = hello.programImage;
        };
        pds = [ hello ];
      };
    in
    {
      packages.${system} = {
        inherit (sys) image report;
        default = sys.qemu;
      };
    };
}
```

## Requirements

`x86_64-linux`, `aarch64-linux` or `aarch64-darwin`. CI boots the examples on `x86_64-linux` and builds the SDK package on the other two. The `microkit-sdk` package also covers `x86_64-darwin`, for use through the overlay with a nixpkgs release that still supports that platform. QEMU emulates the target architecture, so you need neither KVM nor seL4 hardware to run the examples.

## Related work

[seL4-nix-utils](https://github.com/DLR-FT/seL4-nix-utils) covers the seL4 ecosystem broadly from Nix: the kernel, sel4test across simulated and physical targets, CAmkES, U-Boot for specific boards, and a Microkit SDK built from source together with a `microkit` development shell. If you want the SDK compiled rather than downloaded, or you work outside Microkit, start there.

sel4 is narrower and starts where that shell ends. It stays inside Microkit and provides the layer that turns a system description plus a few C files into a bootable image: `buildProtectionDomain`, `buildSystem`, `mkSystemDescription` with its evaluation-time checks, a board table carrying QEMU invocations, and a `nix run` that boots. The SDK here is the official pre-built release tarball, which keeps the closure small at the cost of trusting the published binaries. `buildSystem` and `buildProtectionDomain` both take an `sdk` argument, so you can substitute another SDK derivation.

Other Nix work in this space: [seL4-verification-reproducibility](https://github.com/coliasgroup/seL4-verification-reproducibility) (Nix expressions for reproducing the verification results), [sel4-nix-shells](https://github.com/sledgehammervampire/sel4-nix-shells) and [chrysopolis](https://github.com/byzantine-systems/chrysopolis) (a BEAM runtime on seL4, Nix and LionsOS).

## Related

- [seL4/microkit](https://github.com/seL4/microkit): the framework and the SDK this builds on
- [seL4/rust-sel4](https://github.com/seL4/rust-sel4): Rust bindings, including a `sel4-microkit` crate
- [LionsOS](https://lionsos.org/): a modular OS built out of Microkit components
- [nix-msb](https://github.com/conao3/nix-msb): the same idea for microsandbox microVMs

## License

Apache-2.0. The Microkit SDK it downloads is BSD-2-Clause; the seL4 kernel inside it is GPLv2.
