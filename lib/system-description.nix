{ lib }:

# Renders a Microkit system description (XML) from a Nix attribute set.
#
# Addresses and sizes are Nix integers; they are rendered as hexadecimal.
# Channel and IRQ identifiers share a namespace per protection domain.
{
  # name -> { size, pageSize ? null, physAddr ? null }
  memoryRegions ? { },
  # name -> {
  #   programImage,
  #   priority ? null, budget ? null, period ? null, passive ? null,
  #   stackSize ? null, cpu ? null, domain ? null,
  #   maps ? [ { mr, vaddr, perms ? "rw", cached ? null, setvarVaddr ? null } ],
  #   irqs ? [ { irq, id ? null, trigger ? null, setvarId ? null } ],
  # }
  protectionDomains,
  # [ { ends = [ "a" "b" ]; } ] or [ { ends = [ { pd = "a"; } { pd = "b"; pp = true; } ]; } ]
  channels ? [ ],
}:

let
  inherit (import ./xml.nix { inherit lib; }) escapeAttribute;

  maxId = 61;
  maxAddress = 9223372036854775807;
  hex = n: "0x${lib.toHexString n}";

  attr =
    n: v:
    if v == null then
      ""
    else
      let
        value = if lib.isBool v then (if v then "true" else "false") else toString v;
      in
      " ${n}=\"${escapeAttribute value}\"";

  hexAttr = n: v: attr n (if v == null then null else hex v);

  pdNames = lib.attrNames protectionDomains;
  mrNames = lib.attrNames memoryRegions;
  normalizedChannels = map (
    ch: map (e: if lib.isString e then { pd = e; } else e) (ch.ends or [ ])
  ) channels;

  # --- validation -----------------------------------------------------------

  pageSize = mr: if (mr.pageSize or null) == null then 4096 else mr.pageSize;

  checkSpan =
    label: start: size: alignment:
    lib.throwIf (!lib.isInt start || start < 0) "nix-sel4: ${label} must be a non-negative integer" (
      lib.throwIf (lib.mod start alignment != 0)
        "nix-sel4: ${label} must be aligned to ${toString alignment} bytes"
        (
          lib.throwIf (
            start > maxAddress - size
          ) "nix-sel4: ${label} plus the region size overflows a Nix integer" true
        )
    );

  checkMemoryRegion =
    name: mr:
    let
      size = mr.size or null;
      alignment = pageSize mr;
      address = mr.physAddr or null;
    in
    lib.throwIf (!lib.isInt size || size <= 0)
      "nix-sel4: memory region '${name}' must have a positive integer size"
      (
        lib.throwIf
          (!lib.isInt alignment || alignment < 4096 || builtins.bitAnd alignment (alignment - 1) != 0)
          "nix-sel4: pageSize of memory region '${name}' must be a power of two of at least 4096 bytes"
          (
            lib.throwIf (lib.mod size alignment != 0)
              "nix-sel4: size of memory region '${name}' must be a multiple of its page size (${toString alignment} bytes)"
              (address == null || checkSpan "physAddr of memory region '${name}'" address size alignment)
          )
      );

  checkMap =
    pdName: m:
    let
      mr = m.mr or null;
      label = "map '${toString mr}' in PD '${pdName}'";
    in
    lib.throwIf (!lib.isString mr) "nix-sel4: a map in PD '${pdName}' has no string mr" (
      lib.throwIf (!lib.elem mr mrNames)
        "nix-sel4: a map in PD '${pdName}' refers to the undefined memory region '${mr}'"
        (
          let
            region = memoryRegions.${mr};
          in
          checkSpan "vaddr of ${label}" (m.vaddr or null) region.size (pageSize region)
        )
    );

  # Compare sorted half-open ranges. Adjacent regions do not overlap.
  checkOverlap =
    label: spans:
    let
      sorted = lib.sort (a: b: a.start < b.start) spans;
      pairs = lib.zipListsWith (a: b: { inherit a b; }) sorted (lib.drop 1 sorted);
      bad = lib.findFirst (p: p.a.end > p.b.start) null pairs;
      show = span: "'${span.name}' [${hex span.start}, ${hex span.end})";
    in
    lib.throwIf (bad != null) "nix-sel4: ${label}: ${show bad.a} overlaps ${show bad.b}" true;

  checkIrq =
    pd: irq:
    lib.throwIf (
      !(irq ? irq) || !lib.isInt irq.irq || irq.irq < 0
    ) "nix-sel4: IRQ in PD '${pd}' must have a non-negative integer irq number" true;

  checkPd =
    name: pd:
    let
      priority = pd.priority or null;
      image = pd.programImage or null;
      maps = pd.maps or [ ];
    in
    lib.throwIf (!lib.isString image || image == "")
      "nix-sel4: PD '${name}' must have a non-empty programImage"
      (
        lib.throwIf (priority != null && (!lib.isInt priority || priority < 0 || priority > 254))
          "nix-sel4: priority of PD '${name}' must be an integer from 0 to 254"
          (
            lib.all (checkMap name) maps
            && lib.all (checkIrq name) (pd.irqs or [ ])
            && checkOverlap "maps in PD '${name}'" (
              map (m: {
                name = m.mr;
                start = m.vaddr;
                end = m.vaddr + memoryRegions.${m.mr}.size;
              }) maps
            )
          )
      );

  checkChannel =
    ends:
    lib.throwIf (lib.length ends != 2) "nix-sel4: give each channel exactly 2 ends" (
      lib.all (
        end:
        lib.throwIf (!(end ? pd) || !lib.isString end.pd) "nix-sel4: each channel end must name a PD" (
          lib.throwIf (
            !lib.elem end.pd pdNames
          ) "nix-sel4: a channel end refers to undefined PD '${end.pd}'" true
        )
      ) ends
    );

  validated =
    lib.all lib.id (lib.mapAttrsToList checkMemoryRegion memoryRegions)
    && checkOverlap "fixed physical memory regions" (
      lib.mapAttrsToList (name: mr: {
        inherit name;
        start = mr.physAddr;
        end = mr.physAddr + mr.size;
      }) (lib.filterAttrs (_: mr: (mr.physAddr or null) != null) memoryRegions)
    )
    && lib.all lib.id (lib.mapAttrsToList checkPd protectionDomains)
    && lib.all checkChannel normalizedChannels;

  # --- identifier allocation ------------------------------------------------

  firstFree =
    used:
    let
      go = i: if lib.elem i used then go (i + 1) else i;
    in
    go 0;

  usedIds = state: pd: state.${pd} or [ ];
  useId =
    state: pd: id:
    state // { ${pd} = usedIds state pd ++ [ id ]; };

  reserve =
    state: entry:
    let
      inherit (entry) pd;
      id = entry.id or null;
    in
    if id == null then
      state
    else
      lib.throwIf (!lib.isInt id || id < 0 || id > maxId)
        "nix-sel4: IRQ/channel id of PD '${pd}' must be an integer from 0 to ${toString maxId}"
        (
          lib.throwIf (lib.elem id (
            usedIds state pd
          )) "nix-sel4: duplicate IRQ/channel id ${toString id} in PD '${pd}'" (useId state pd id)
        );

  irqEntries = lib.concatMap (
    pd: map (irq: irq // { inherit pd; }) (protectionDomains.${pd}.irqs or [ ])
  ) pdNames;
  reserved = lib.foldl' reserve { } (irqEntries ++ lib.concatLists normalizedChannels);

  assign =
    state: entry:
    let
      inherit (entry) pd;
      explicit = entry.id or null;
      id = if explicit != null then explicit else firstFree (usedIds state pd);
    in
    lib.throwIf (id > maxId) "nix-sel4: PD '${pd}' has no free IRQ/channel ids (0 to ${toString maxId})"
      {
        value = entry // {
          inherit id;
        };
        state = if explicit != null then state else useId state pd id;
      };

  assignAll =
    state: entries:
    lib.foldl'
      (
        acc: entry:
        let
          assigned = assign acc.state entry;
        in
        {
          inherit (assigned) state;
          out = acc.out ++ [ assigned.value ];
        }
      )
      {
        inherit state;
        out = [ ];
      }
      entries;

  irqPass = assignAll reserved irqEntries;
  channelPass =
    lib.foldl'
      (
        acc: ends:
        let
          assigned = assignAll acc.state ends;
        in
        {
          inherit (assigned) state;
          out = acc.out ++ [ assigned.out ];
        }
      )
      {
        inherit (irqPass) state;
        out = [ ];
      }
      normalizedChannels;

  irqsByPd = builtins.groupBy (irq: irq.pd) irqPass.out;

  # --- rendering ------------------------------------------------------------

  renderMemoryRegion =
    name: mr:
    "    <memory_region${attr "name" name}${hexAttr "size" mr.size}${
          hexAttr "page_size" (mr.pageSize or null)
        }${hexAttr "phys_addr" (mr.physAddr or null)} />";

  renderMap =
    m:
    "        <map${attr "mr" m.mr}${hexAttr "vaddr" m.vaddr}${attr "perms" (m.perms or "rw")}${
              attr "cached" (m.cached or null)
            }${attr "setvar_vaddr" (m.setvarVaddr or null)} />";

  renderIrq =
    i:
    "        <irq${attr "irq" i.irq}${attr "id" i.id}${attr "trigger" (i.trigger or null)}${
              attr "setvar_id" (i.setvarId or null)
            } />";

  renderPd =
    name: pd:
    lib.concatStringsSep "\n" (
      [
        "    <protection_domain${attr "name" name}${attr "priority" (pd.priority or null)}${
              attr "budget" (pd.budget or null)
            }${attr "period" (pd.period or null)}${attr "passive" (pd.passive or null)}${
              hexAttr "stack_size" (pd.stackSize or null)
            }${attr "cpu" (pd.cpu or null)}${attr "domain" (pd.domain or null)}>"
        "        <program_image${attr "path" pd.programImage} />"
      ]
      ++ map renderMap (pd.maps or [ ])
      ++ map renderIrq (irqsByPd.${name} or [ ])
      ++ [ "    </protection_domain>" ]
    );

  renderEnd =
    e:
    "        <end${attr "pd" e.pd}${attr "id" e.id}${attr "pp" (e.pp or null)}${
              attr "notify" (e.notify or null)
            }${attr "setvar_id" (e.setvarId or null)} />";

  renderChannel =
    ends: lib.concatStringsSep "\n" ([ "    <channel>" ] ++ map renderEnd ends ++ [ "    </channel>" ]);

  document = lib.concatStringsSep "\n" (
    [
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      "<!-- Generated by nix-sel4. Edit the Nix expression, not this file. -->"
      "<system>"
    ]
    ++ lib.mapAttrsToList renderMemoryRegion memoryRegions
    ++ lib.mapAttrsToList renderPd protectionDomains
    ++ map renderChannel channelPass.out
    ++ [
      "</system>"
      ""
    ]
  );
in
lib.seq validated (builtins.deepSeq reserved document)
