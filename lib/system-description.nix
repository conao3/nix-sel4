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
  #   stackSize ? null, cpu ? null, smc ? null, fpu ? null, domain ? null,
  #   maps ? [
  #     { mr, vaddr, perms ? "rw", cached ? null, setvarVaddr ? null, setvarSize ? null }
  #   ],
  #   irqs ? [ { irq, id ? null, trigger ? null, setvarId ? null } ],
  # }
  protectionDomains,
  # [ { ends = [ "a" "b" ]; } ] or [ { ends = [ { pd = "a"; } { pd = "b"; pp = true; } ]; } ]
  channels ? [ ],
}:

let
  inherit (import ./xml.nix { inherit lib; }) escapeAttribute;

  maxId = 61;
  maxPds = 63;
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

  checkChannelContainer =
    ch:
    lib.throwIf (
      !lib.isAttrs ch || !(ch ? ends) || !lib.isList ch.ends
    ) "nix-sel4: each channel must define an 'ends' list" (checkAllowedAttrs "a channel" [ "ends" ] ch);

  normalizedChannels = map (ch: map (e: if lib.isString e then { pd = e; } else e) ch.ends) channels;

  # --- validation -----------------------------------------------------------

  checkAllowedAttrs =
    label: allowed: set:
    let
      unknown = lib.subtractLists allowed (lib.attrNames set);
    in
    lib.throwIf (unknown != [ ])
      "nix-sel4: ${label} has unknown attributes: ${lib.concatStringsSep ", " unknown} (supported: ${lib.concatStringsSep ", " allowed})"
      true;

  memoryRegionAttrs = [
    "size"
    "pageSize"
    "physAddr"
  ];

  pdAttrs = [
    "programImage"
    "priority"
    "budget"
    "period"
    "passive"
    "stackSize"
    "cpu"
    "smc"
    "fpu"
    "domain"
    "maps"
    "irqs"
  ];

  mapAttrNames = [
    "mr"
    "vaddr"
    "perms"
    "cached"
    "setvarVaddr"
    "setvarSize"
  ];

  irqAttrs = [
    "irq"
    "id"
    "trigger"
    "setvarId"
  ];

  channelEndAttrs = [
    "pd"
    "id"
    "pp"
    "notify"
    "setvarId"
  ];

  validCIdentifier = s: lib.isString s && builtins.match "^[A-Za-z_][A-Za-z0-9_]*$" s != null;

  validPerms =
    p:
    lib.isString p
    && p != ""
    && p != "w"
    && (
      let
        chars = lib.stringToCharacters p;
      in
      lib.all (c: c == "r" || c == "w" || c == "x") chars
      && lib.length (lib.unique chars) == lib.length chars
    );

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
    lib.throwIf (!lib.isAttrs mr) "nix-sel4: memory region '${name}' must be an attribute set" (
      checkAllowedAttrs "memory region '${name}'" memoryRegionAttrs mr
      && (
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
          )
      )
    );

  checkMap =
    pdName: m:
    lib.throwIf (!lib.isAttrs m) "nix-sel4: each map in PD '${pdName}' must be an attribute set" (
      checkAllowedAttrs "a map in PD '${pdName}'" mapAttrNames m
      && (
        let
          mr = m.mr or null;
          perms = m.perms or null;
          cached = m.cached or null;
          setvarVaddr = m.setvarVaddr or null;
          setvarSize = m.setvarSize or null;
          label = "map '${toString mr}' in PD '${pdName}'";
        in
        lib.throwIf (!lib.isString mr) "nix-sel4: a map in PD '${pdName}' has no string mr" (
          lib.throwIf (!lib.elem mr mrNames)
            "nix-sel4: a map in PD '${pdName}' refers to the undefined memory region '${mr}'"
            (
              lib.throwIf (perms != null && !validPerms perms)
                "nix-sel4: perms of ${label} must combine 'r', 'w', 'x' without duplicates and cannot be write-only ('w')"
                (
                  lib.throwIf (cached != null && !lib.isBool cached) "nix-sel4: cached of ${label} must be a boolean"
                    (
                      lib.throwIf (setvarVaddr != null && !validCIdentifier setvarVaddr)
                        "nix-sel4: setvarVaddr of ${label} must be a valid C identifier"
                        (
                          lib.throwIf (setvarSize != null && !validCIdentifier setvarSize)
                            "nix-sel4: setvarSize of ${label} must be a valid C identifier"
                            (
                              let
                                region = memoryRegions.${mr};
                              in
                              checkSpan "vaddr of ${label}" (m.vaddr or null) region.size (pageSize region)
                            )
                        )
                    )
                )
            )
        )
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
    lib.throwIf (!lib.isAttrs irq) "nix-sel4: each IRQ in PD '${pd}' must be an attribute set" (
      checkAllowedAttrs "an IRQ in PD '${pd}'" irqAttrs irq
      && (
        let
          trigger = irq.trigger or null;
          setvarId = irq.setvarId or null;
        in
        lib.throwIf (!(irq ? irq) || !lib.isInt irq.irq || irq.irq < 0)
          "nix-sel4: IRQ in PD '${pd}' must have a non-negative integer irq number"
          (
            lib.throwIf
              (trigger != null && (!lib.isString trigger || (trigger != "level" && trigger != "edge")))
              "nix-sel4: IRQ trigger in PD '${pd}' must be 'level' or 'edge'"
              (
                lib.throwIf (
                  setvarId != null && !validCIdentifier setvarId
                ) "nix-sel4: IRQ setvarId in PD '${pd}' must be a valid C identifier" true
              )
          )
      )
    );

  checkPd =
    name: pd:
    lib.throwIf (!lib.isAttrs pd) "nix-sel4: PD '${name}' must be an attribute set" (
      checkAllowedAttrs "PD '${name}'" pdAttrs pd
      && (
        let
          priority = pd.priority or null;
          budget = pd.budget or null;
          period = pd.period or null;
          passive = pd.passive or null;
          stackSize = pd.stackSize or null;
          cpu = pd.cpu or null;
          smc = pd.smc or null;
          fpu = pd.fpu or null;
          domain = pd.domain or null;
          image = pd.programImage or null;
          maps = pd.maps or [ ];
          irqs = pd.irqs or [ ];
        in
        lib.throwIf (!lib.isString image || image == "")
          "nix-sel4: PD '${name}' must have a non-empty programImage"
          (
            lib.throwIf (priority != null && (!lib.isInt priority || priority < 0 || priority > 254))
              "nix-sel4: priority of PD '${name}' must be an integer from 0 to 254"
              (
                lib.throwIf (budget != null && (!lib.isInt budget || budget <= 0))
                  "nix-sel4: budget of PD '${name}' must be a positive integer"
                  (
                    lib.throwIf (period != null && (!lib.isInt period || period <= 0))
                      "nix-sel4: period of PD '${name}' must be a positive integer"
                      (
                        lib.throwIf (budget != null && period != null && budget > period)
                          "nix-sel4: budget (${toString budget}) of PD '${name}' must not exceed period (${toString period})"
                          (
                            lib.throwIf (passive != null && !lib.isBool passive)
                              "nix-sel4: passive of PD '${name}' must be a boolean"
                              (
                                lib.throwIf
                                  (stackSize != null && (!lib.isInt stackSize || stackSize < 4096 || lib.mod stackSize 4096 != 0))
                                  "nix-sel4: stackSize of PD '${name}' must be an integer multiple of 4096 bytes (at least 4096)"
                                  (
                                    lib.throwIf (cpu != null && (!lib.isInt cpu || cpu < 0))
                                      "nix-sel4: cpu of PD '${name}' must be a non-negative integer"
                                      (
                                        lib.throwIf (smc != null && !lib.isBool smc) "nix-sel4: smc of PD '${name}' must be a boolean" (
                                          lib.throwIf (fpu != null && !lib.isBool fpu) "nix-sel4: fpu of PD '${name}' must be a boolean" (
                                            lib.throwIf (domain != null && (!lib.isInt domain || domain < 0))
                                              "nix-sel4: domain of PD '${name}' must be a non-negative integer"
                                              (
                                                lib.throwIf (!lib.isList maps) "nix-sel4: maps of PD '${name}' must be a list" (
                                                  lib.throwIf (!lib.isList irqs) "nix-sel4: irqs of PD '${name}' must be a list" (
                                                    lib.all (checkMap name) maps
                                                    && lib.all (checkIrq name) irqs
                                                    && checkOverlap "maps in PD '${name}'" (
                                                      map (m: {
                                                        name = m.mr;
                                                        start = m.vaddr;
                                                        end = m.vaddr + memoryRegions.${m.mr}.size;
                                                      }) maps
                                                    )
                                                  )
                                                )
                                              )
                                          )
                                        )
                                      )
                                  )
                              )
                          )
                      )
                  )
              )
          )
      )
    );

  checkChannelEnd =
    end:
    lib.throwIf (!lib.isAttrs end || !(end ? pd) || !lib.isString end.pd)
      "nix-sel4: each channel end must name a PD"
      (
        lib.throwIf (!lib.elem end.pd pdNames) "nix-sel4: a channel end refers to undefined PD '${end.pd}'"
          (
            checkAllowedAttrs "a channel end for PD '${end.pd}'" channelEndAttrs end
            && (lib.throwIf ((end.pp or null) != null && !lib.isBool end.pp)
              "nix-sel4: channel end pp for PD '${end.pd}' must be a boolean"
              (
                lib.throwIf ((end.notify or null) != null && !lib.isBool end.notify)
                  "nix-sel4: channel end notify for PD '${end.pd}' must be a boolean"
                  (
                    lib.throwIf (
                      (end.setvarId or null) != null && !validCIdentifier end.setvarId
                    ) "nix-sel4: channel end setvarId for PD '${end.pd}' must be a valid C identifier" true
                  )
              )
            )
          )
      );

  priorityOf =
    name:
    let
      priority = protectionDomains.${name}.priority or null;
    in
    if priority == null then 0 else priority;

  # `caller` sets pp = true: it calls a protected procedure of `callee`.
  checkCallPriority =
    caller: callee:
    lib.throwIf ((caller.pp or null) == true && priorityOf caller.pd >= priorityOf callee.pd)
      "nix-sel4: PD '${caller.pd}' (priority ${toString (priorityOf caller.pd)}) can only call protected procedures of a PD with a strictly higher priority, but '${callee.pd}' has priority ${toString (priorityOf callee.pd)}"
      true;

  checkChannel =
    ends:
    lib.throwIf (lib.length ends != 2) "nix-sel4: give each channel exactly 2 ends" (
      lib.all checkChannelEnd ends
      && (
        let
          endA = lib.elemAt ends 0;
          endB = lib.elemAt ends 1;
        in
        lib.throwIf (endA.pd == endB.pd) "nix-sel4: channel cannot connect PD '${endA.pd}' to itself" (
          lib.throwIf ((endA.pp or null) == true && (endB.pp or null) == true)
            "nix-sel4: channel between '${endA.pd}' and '${endB.pd}' cannot set pp = true on both ends"
            (checkCallPriority endA endB && checkCallPriority endB endA)
        )
      )
    );

  irqEntries = lib.concatMap (
    pd: map (irq: irq // { inherit pd; }) (protectionDomains.${pd}.irqs or [ ])
  ) pdNames;

  checkUniqueIrqs =
    entries:
    let
      step =
        seen: entry:
        let
          key = toString entry.irq;
        in
        lib.throwIf (seen ? ${key})
          "nix-sel4: hardware IRQ ${key} is claimed by both PD '${seen.${key}}' and PD '${entry.pd}'"
          (seen // { ${key} = entry.pd; });
    in
    builtins.deepSeq (lib.foldl' step { } entries) true;

  validated =
    lib.throwIf (!lib.isAttrs memoryRegions) "nix-sel4: memoryRegions must be an attribute set"
      (
        lib.throwIf (!lib.isAttrs protectionDomains) "nix-sel4: protectionDomains must be an attribute set"
          (
            lib.throwIf (!lib.isList channels) "nix-sel4: channels must be a list" (
              lib.throwIf (pdNames == [ ] || lib.length pdNames > maxPds)
                "nix-sel4: a system must have 1 to ${toString maxPds} protection domains, got ${toString (lib.length pdNames)}"
                true
              && lib.all lib.id (lib.mapAttrsToList checkMemoryRegion memoryRegions)
              && checkOverlap "fixed physical memory regions" (
                lib.mapAttrsToList (name: mr: {
                  inherit name;
                  start = mr.physAddr;
                  end = mr.physAddr + mr.size;
                }) (lib.filterAttrs (_: mr: (mr.physAddr or null) != null) memoryRegions)
              )
              && lib.all lib.id (lib.mapAttrsToList checkPd protectionDomains)
              && checkUniqueIrqs irqEntries
              && lib.all checkChannelContainer channels
              && lib.all checkChannel normalizedChannels
            )
          )
      );

  # --- identifier allocation ------------------------------------------------

  advanceFree = used: i: if used ? ${toString i} then advanceFree used (i + 1) else i;

  taggedIrqEntries = map (irq: irq // { kind = "irq"; }) irqEntries;

  numChannels = lib.length normalizedChannels;

  taggedChannelEntries = lib.concatLists (
    builtins.genList (
      chIdx:
      let
        ends = lib.elemAt normalizedChannels chIdx;
      in
      map (
        end:
        end
        // {
          kind = "channel";
          inherit chIdx;
        }
      ) ends
    ) numChannels
  );

  entriesByPd = builtins.groupBy (entry: entry.pd) (taggedIrqEntries ++ taggedChannelEntries);

  allocateForPd =
    pd: entries:
    let
      reserveOne =
        used: entry:
        let
          id = entry.id or null;
          key = toString id;
        in
        if id == null then
          used
        else
          lib.throwIf (!lib.isInt id || id < 0 || id > maxId)
            "nix-sel4: IRQ/channel id of PD '${pd}' must be an integer from 0 to ${toString maxId}"
            (
              lib.throwIf (used ? ${key}) "nix-sel4: duplicate IRQ/channel id ${key} in PD '${pd}'" (
                used // { ${key} = true; }
              )
            );

      reservedUsed = lib.foldl' reserveOne { } entries;

      assignOne =
        acc: entry:
        let
          explicit = entry.id or null;
          id = if explicit != null then explicit else advanceFree acc.used acc.next;
          key = toString id;
        in
        lib.throwIf (id > maxId) "nix-sel4: PD '${pd}' has no free IRQ/channel ids (0 to ${toString maxId})"
          {
            used = if explicit != null then acc.used else acc.used // { ${key} = true; };
            next = if explicit != null then acc.next else id + 1;
            out = acc.out ++ [ (entry // { inherit id; }) ];
          };
    in
    builtins.deepSeq reservedUsed
      (lib.foldl' assignOne {
        used = reservedUsed;
        next = 0;
        out = [ ];
      } entries).out;

  allocatedEntries = lib.concatLists (lib.mapAttrsToList allocateForPd entriesByPd);

  allocatedParts = builtins.partition (entry: entry.kind == "irq") allocatedEntries;

  irqsByPd = builtins.groupBy (irq: irq.pd) allocatedParts.right;

  channelsByIdx = builtins.groupBy (end: toString end.chIdx) allocatedParts.wrong;

  allocatedChannels = builtins.genList (chIdx: channelsByIdx.${toString chIdx}) numChannels;

  # --- rendering ------------------------------------------------------------

  renderMemoryRegion =
    name: mr:
    "    <memory_region${attr "name" name}${hexAttr "size" mr.size}${
          hexAttr "page_size" (mr.pageSize or null)
        }${hexAttr "phys_addr" (mr.physAddr or null)} />";

  renderMap =
    m:
    let
      perms = if (m.perms or null) == null then "rw" else m.perms;
    in
    "        <map${attr "mr" m.mr}${hexAttr "vaddr" m.vaddr}${attr "perms" perms}${
              attr "cached" (m.cached or null)
            }${attr "setvar_vaddr" (m.setvarVaddr or null)}${attr "setvar_size" (m.setvarSize or null)} />";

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
            }${attr "cpu" (pd.cpu or null)}${attr "smc" (pd.smc or null)}${attr "fpu" (pd.fpu or null)}${
              attr "domain" (pd.domain or null)
            }>"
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
    ++ map renderChannel allocatedChannels
    ++ [
      "</system>"
      ""
    ]
  );
in
lib.seq validated (builtins.deepSeq allocatedEntries document)
