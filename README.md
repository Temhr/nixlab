# nixlab

Modular NixOS configuration for laptops, desktops, and homelab servers. It uses the **Dendritic Pattern** with **flake-parts**: each file registers its own outputs, including metadata and library functions. Reusable components live in two sibling repositories: **[snowbank](https://github.com/Temhr/snowbank)** provides service modules and shared helpers, while **[snowstack](https://github.com/Temhr/snowstack)** provides service stacks, including observability. nixlab pins both by tag and defines the *fleet*: hosts, hardware, users, secrets wiring, and the *policy* governing shared-service configuration.

New here? Start with [Architecture at a Glance](#architecture-at-a-glance) for a quick overview, [The Three Repositories](#the-three-repositories) for repository responsibilities, and [Core Concepts](#core-concepts) for the concepts used throughout this README. Monitoring lives in snowstack and uses services from snowbank. [Observability](#observability-snowstack--snowbank) explains how nixlab integrates the stack; [Deployment & Automation](#deployment--automation) explains how changes reach hosts.

Adapted from [Misterio77's nix-starter-configs](https://github.com/Misterio77/nix-starter-configs), with ideas from [EmergentMind](https://www.youtube.com/@EmergentMind), [Vimjoyer](https://www.youtube.com/@vimjoyer), and the NixOS community. Rewritten almost entirely with Claude.

---

**Table of Contents**
- [Nix Ecosystem Terminology](#nix-ecosystem-terminology)
- [Architecture at a Glance](#architecture-at-a-glance)
- [The Three Repositories](#the-three-repositories)
- [Core Concepts](#core-concepts)
  - [Self-Registering Modules](#self-registering-modules)
  - [The Dendritic Pattern](#the-dendritic-pattern)
  - [Three-Axis Metadata: Hardware, Hosts & Users](#three-axis-metadata-hardware-hosts--users)
  - [Builder Functions](#builder-functions)
  - [Policy](#policy)
- [Architecture & Import Flow](#architecture--import-flow)
  - [Entry Point & Orchestration Files](#entry-point--orchestration-files)
  - [Self-Registration in Practice](#self-registration-in-practice)
  - [Module Naming & Profile Composition](#module-naming--profile-composition)
  - [Build Flows](#build-flows)
  - [Coupling Principles](#coupling-principles)
  - [Secrets Management](#secrets-management)
- [Repository Reference](#repository-reference)
  - [Repository Layout](#repository-layout)
  - [Top-Level Folder Reference](#top-level-folder-reference)
- [Observability (snowstack + snowbank)](#observability-snowstack--snowbank)
- [Deployment & Automation](#deployment--automation)
- [Usage](#usage)
  - [First Install](#first-install-on-a-new-machine)
  - [Daily Commands](#daily-commands)
  - [Adding a New Host](#adding-a-new-host)
  - [Adding a New Home User](#adding-a-new-home-user)
  - [Adding or Changing a Service](#adding-or-changing-a-service)
  - [Adding Secrets for a Service](#adding-secrets-for-a-service)
  - [Working Across the Three Repositories](#working-across-the-three-repositories)
- [Acknowledgments](#acknowledgments)

---
## Nix Ecosystem Terminology

<details>
<summary>Common terms and definitions <i>(click to expand)</i></summary>
<p></p>

- **Nix Language** — declarative, pure, functional, lazily-evaluated language for describing builds/configs
  - **Nix Expressions** — code that defines builds/config; evaluates to Values, composes as functions
  - **Nix Values** — immutable, lazily-evaluated results of Expressions; type errors surface at evaluation time
  - **Derivations** — low-level build instructions (inputs, deps, env, steps) generated from Expressions
- **Nix Package Manager** — evaluates Expressions → Derivations → Packages, and manages the Nix Store (dependency tracking, GC, atomic upgrades/rollbacks)
  - **Nixpkgs** — community repo of Expressions for packages, libraries, dev tools, NixOS modules
  - **Nix Store** — immutable, content-addressed filesystem (`/nix/store`) holding build outputs
- **NixOS** — a Linux distro whose entire config (packages, services, users, kernel) is declared in Nix and built via the package manager
- **Flakes** — standardized schema for Nix Expressions. A flake is a tree with a root `flake.nix` declaring:
  - **inputs** — external deps (other flakes, nixpkgs channels)
  - **outputs** — what it produces (configs, packages, modules, dev shells)
  - **flake.lock** — pinned exact revisions of all inputs
- **Modules** — self-contained files declaring options/config; the NixOS/home-manager module system merges them into one final config
- **Overlays** — `final: prev: {...}` functions that extend/override a nixpkgs instance
- **Priority / `mkDefault` / `mkForce`** — options carry an implicit priority, lower wins: plain `= value;` = 100, `lib.mkDefault` = 1000 (easily overridden), `lib.mkForce` = 50 (hard to override). nixlab uses this deliberately to build precedence chains (see [Coupling Principles](#coupling-principles)) instead of relying on file-load order.
  - **Input `follows`** — `inputs.x.inputs.nixpkgs.follows = "nixpkgs"` makes a dependency reuse *your* copy of an input instead of locking its own; it is how three repositories end up with exactly one nixpkgs and one snowbank revision
  - **`--override-input name path:/dir`** — builds against a local checkout instead of the pinned tag, without touching `flake.lock`; the development loop across repositories

</details>

---
## Architecture at a Glance

Three independent metadata axes describe what exists: hardware, hosts, and users. Three builder functions turn that metadata into configuration. Each metadata, builder, or module file registers its own output; no central list is needed.

```
                              flake.nix
              ┌───────────────────┼───────────────────┐
              ▼                   ▼                   ▼
        hardwareMeta           hostsMeta          usersMeta          ← data/
      (physical facts)     (network identity)      (who)
              ▼                   ▼                   ▼
      mkHardwareProfile         mkHost          mkHomeUsersForHost   ← builders/
              └───────────────────┼───────────────────┘
                                  ▼
                        Profile Composition
              (hardware/, hosts/, home/ profile-*.nix)
                                  ▼
        flake.nixosConfigurations.<host>  +  home-manager.users.<user>
```

[Core Concepts](#core-concepts) explains the ideas behind this diagram. [Architecture & Import Flow](#architecture--import-flow) traces the same architecture file by file.

---
## The Three Repositories

The three repositories form a **one-way dependency chain**:

```
   nixlab  ───pins───►  snowstack  ───pins───►  snowbank  ───pins───►  nixpkgs
  (the fleet)            (stacks)            (services + helpers)
```

| Repository | Holds | May know about | Must never contain |
|---|---|---|---|
| **nixlab** (this repo) | hosts, hardware, users, secrets wiring (`sops/`), **policy** (`policy/`), adapters (`stacks/`), overlays, desktop and app modules | everything below it | — |
| **[snowstack](https://github.com/Temhr/snowstack)** | *stacks*: compositions of snowbank services behind one option surface (`stacks/observability/`) | snowbank | the word `nixlab`, host metadata, secrets-manager modules |
| **[snowbank](https://github.com/Temhr/snowbank)** | every reusable service module (`services/<name>/`, registered as `servc--<name>`, options under `snow.services.<name>`), the shared helper library (`snow.svc`), the test harness | nixpkgs (one documented exception: Hermes's upstream flake) | `nixlab`/`snowstack` names, `specialArgs` reads, `config.nixlab.*`, secrets managers, one service importing another |

```
 snowbank                              snowstack                           nixlab (this repo)
 ────────────────────────────          ───────────────────────────         ────────────────────────────────────────────
 services/<name>/  servc--<name> ─────► stacks/observability                external/services.nix  (shim: re-exports servc--*)
 core/  (snow.svc helpers)               stack--observability  ◄────────    stacks/observability-nixlab.nix  (adapter)
 flake/ci/harness.nix                    wires snowbank services            policy/  (your values for every service)
                                                                            sops/  hosts/  home/  hardware/  flake/data/
```

How nixlab connects these pieces:

| Piece | File(s) | What it does |
|---|---|---|
| **Shim** | `external/services.nix` | Re-exports every `servc--*` module of the pinned snowbank as `self.nixosModules.servc--*`, so a host file imports a service the same way whether it lives here or in snowbank |
| **Policy** | `policy/*.nix` (`systm--policy--*`) | Fleet-wide values for shared services: default ports, the main user, host addresses, fleet timers, and package choices. Each module sets options **only when the corresponding service module is present on the host** (checked through `options`), so profiles can import policy modules broadly |
| **Adapter** | `stacks/observability-nixlab.nix` | Translates nixlab facts (host metadata, the service registry, encrypted files) into the observability stack's option surface |
| **Secrets** | `sops/` | sops-nix wiring stays here: no shared repository references a secrets manager |

**Where does a new thing go?**

| It is… | It goes in |
|---|---|
| a new self-hosted service that anyone could run | **snowbank** `services/<name>/` |
| several services that must be wired together behind one switch | **snowstack** `stacks/<id>/` |
| a value, port, path, user, or package choice *for this fleet* | **nixlab** `policy/` (or the host file for one host) |
| anything that reads host metadata, secrets, or `config.nixlab.*` | **nixlab** |
| a host, user, or machine | **nixlab** `flake/data/` + `hosts/`/`home/`/`hardware/` |

**Pins.** `flake.nix` pins `snowbank` and `snowstack` by tag; `snowstack`'s own snowbank input `follows` nixlab's, and `hermes-agent` follows `snowbank/hermes-agent`, so `flake.lock` holds exactly one revision of each. A tag survives `nix flake update`; see [Working Across the Three Repositories](#working-across-the-three-repositories).

---
## Core Concepts

This section defines four recurring concepts. Other sections link here rather than repeat their explanations.

### Self-Registering Modules

Each contributing file registers an output under its own name. Relative-path imports are reserved for files inside underscored `_directories`, and are used only by the owning module's entry point or its sibling files. All other consumers reference registered names such as `self.nixosModules.*` and `self.lib.*`.

| Mechanism | How it works |
|---|---|
| **Discovery** | [import-tree](https://github.com/vic/import-tree) walks each top-level directory (`flake/`, `hosts/`, `home/`, ...) and evaluates every `.nix` file **except paths containing an `_`-prefixed segment**. Adding a file requires no edit anywhere else — see [Entry Point & Orchestration Files](#entry-point--orchestration-files). |
| **Registration** | Each file assigns into `flake.nixosModules.<name>`, `flake.homeModules.<name>`, or `flake.lib.<name>` — all declared as mergeable options (`lazyAttrsOf raw`, in `flake/schema/options.nix`), so [flake-parts](https://github.com/hercules-ci/flake-parts) deep-merges every contribution into one attrset. |
| **Consumption** | Other files reference results only by registered name (`self.nixosModules.foo`, `self.lib.bar`) — never by path. Since `self` resolves lazily, this works regardless of tree position or evaluation order — see [Self-Registration in Practice](#self-registration-in-practice). |
| **The contract** | Nothing is wired by path, so a file can move anywhere without breaking its dependents, as long as its registered name stays the same. |

The same pattern applies to configuration modules (`nixosModules` and `homeModules`) and metadata or library functions (`flake.lib`).


### The Dendritic Pattern

Machines are assembled from capabilities, not configured individually: **Features → Profiles → Hosts**, from general to specific. The guiding question is: *which features does this machine need?* The same model applies to NixOS and home-manager.

1. **Feature Modules** — standalone services (snowbank `services/`, exposed through the shim), secrets wiring (`sops/`), and modules grouped by shared behaviour (`hosts/common/{core,desktop,apps,automation,hardware}` and `home/common/{core,apps,shell}`)
2. **Policy, stacks, and adapters** — `policy/` holds this fleet's shared-service values. `stacks/` contains (a) *adapters*, which translate nixlab data (host metadata, service registry, and encrypted-file paths) into a **snowstack** interface such as observability, and (b) *local stacks*, which bundle services specific to this fleet (`agent-infra.nix`, unfinished)
3. **Profiles** — role-based bundles of feature modules, policy, and stacks (`profile-base`, `profile-desktop`, `profile-nas`). They are mirrored across `hosts/common/` and `home/common/`; see [Module Naming & Profile Composition](#module-naming--profile-composition)
4. **Host / User manifest** — `flake/data/hosts-meta.nix` and `users-meta.nix` select profiles through metadata. A thin per-host file handles genuinely unique selections; see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)
5. **Final outputs** — the [Builder Functions](#builder-functions) generate `nixosConfigurations.<hostname>` and `home-manager.users.<username>`, wiring overlays, secrets, and cross-host metadata automatically

### Three-Axis Metadata: Hardware, Hosts & Users

Physical hardware, host identity, and user identity are independent axes; none is embedded in another. Users can be assigned to any host (for example, `temhr` on `nixace`, `temhr` and `guest` on `nixvat`, or `guest` and `rhmet` on `nixsun`). A hardware profile such as `workstation-nvidia` can also serve multiple machines. Neither requires per-combination boilerplate.

| Axis | Question | Lives in | Built via | Independent of |
|---|---|---|---|---|
| `hardwareMeta` | What is this physical box? | `flake/data/hardware-meta.nix` | `mkMachineMeta` (`flake/schema/hardware.nix`) | hostname, users |
| `hostsMeta` | Which network identity, which users? | `flake/data/hosts-meta.nix` | `mkHostMeta` (`flake/schema/hosts.nix`) | physical hardware |
| `usersMeta` | Who, independent of machine? | `flake/data/users-meta.nix` | plain attrset (validated by option decls) | hostname, hardware |

**`hardwareMeta`** — keyed by **machine name**, not hostname (see [Module Naming & Profile Composition](#module-naming--profile-composition) for why those differ):
```nix
# flake/data/hardware-meta.nix — mkMachineMeta lives in flake/schema/hardware.nix
flake.lib.hardwareMeta = {
  zb17g1-k3 = mkMachineMeta {
    cpuVendor = "intel";
    initrdAvailableKernelModules = ["xhci_pci" "ehci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" "rtsx_pci_sdmmc"];
    kernelModules = ["kvm-intel"];
  };
  # one entry per physical machine, in nixlab's own schema — never a raw nixos-generate-config dump
};
```
`mkHardwareProfile "<machine>"` reads this metadata using the explicitly supplied machine name:
```nix
# hardware/zb17g1-k3.nix
{ self, ... }: {
  flake.nixosModules.hardw--zb17g1-k3 = { ... }: {
    imports = [
      (self.lib.mkHardwareProfile "zb17g1-k3")   # explicit string — no config lookup
      self.nixosModules.hardw--profl--workstation-nvidia
    ];
  };
}
```

**`usersMeta`** — who, independent of where:
```nix
# flake/data/users-meta.nix
flake.lib.usersMeta = {
  temhr = {
    gitName = "Temhr";
    gitEmail = "9110264+Temhr@users.noreply.github.com";
    defaultProfile = "desktop";
    hostOverrides = {
      nixnas1 = { profile = "minimal"; };
      nixnas2 = { profile = "minimal"; };
      nixace  = { extraModules = [ self.homeModules.temhr-nixace-extra ]; };
    };
    # NixOS account facts, independent of home-manager:
    isNormalUser = true;
    sshAuthorizedKeys = [ "ssh-ed25519 AAAA..." ];
    extraGroups = [ "wheel" "networkmanager" "video" "render" ];
  };
};
```

**`hostsMeta`** — where, independent of who:
```nix
# flake/data/hosts-meta.nix — mkHostMeta lives in flake/schema/hosts.nix
nixace = mkHostMeta {
  address = "10.0.0.200";
  homeUsers   = [ "temhr" ];          # gets a home-manager profile
  systemUsers = [ "temhr" "guest" ];  # gets a NixOS account
  primaryUser = "temhr";              # drives nixlab.mainUser
};
```

Generators turn metadata into configuration without requiring per-combination files:
```nix
mkHomeUsersForHost   = hostName: lib.genAttrs hostsMeta.${hostName}.homeUsers   (mkHomeUser hostName ...);
mkSystemUsersForHost = hostName: lib.genAttrs hostsMeta.${hostName}.systemUsers (mkSystemUser ...);
```
`nixlab.mainUser` is also derived from `hostsMeta.<host>.primaryUser` via `lib.mkDefault`; it is not repeated in each host file.

**Escape hatches** allow per-combination files when a configuration is genuinely unique; they are not the default:
- `home/users/<username>-<hostname>.nix`, wired via `hostOverrides.<host>.extraModules`, when one user@host combo needs unique content (e.g. GPU tooling for `temhr` on `nixace`) — mirroring how sparse `hosts/nixzen.nix` and substantial `hosts/nixace.nix` coexist
- `hardwareMeta`'s per-entry `extraConfig` field, for a machine with a genuinely exotic boot requirement


### Builder Functions

Builder functions turn validated metadata into `nixosConfigurations` and `home-manager.users`. They are defined together in `flake/builders/fleet.nix` through `mkFleet`, which receives all inputs explicitly: `hostsMeta`, `usersMeta`, `hardwareMeta`, `nixpkgsConfig`, `overlays`, flake `inputs` and `self`, and the common module lists. The function therefore never reads `self.lib`. At the bottom of the file, registration passes in nixlab's data and publishes the results under their existing names. The table below summarizes the builders; later sections refer to them by name.

| Function | Consumes | Does | Full detail |
|---|---|---|---|
| `mkHardwareProfile "<machine>"` | `hardwareMeta` | Machine name → filesystem layout + boot/initrd/kernel-module config | [Entry Point & Orchestration Files](#entry-point--orchestration-files) |
| `mkHost { name; modules; }` | `hostsMeta`, `overlays`, `nixpkgsConfig` | Assembles the final `nixosConfiguration`: nixpkgs, sops-nix, overlays, `hostMeta`; resolves architecture/channel | [Build Flows](#build-flows) |
| `mkHomeUsersForHost` / `mkHomeUser` | `hostsMeta`, `usersMeta` | One home-manager profile per user assigned to a host, resolving per-host overrides | [Build Flows](#build-flows) |
| `mkSystemUsersForHost` / `mkSystemUser` (+ `mkSystemGroupsForHost`, `mkSystemPolicyForHost`) | `hostsMeta`, `usersMeta` | One NixOS system account per user assigned to a host, its group, and the passwordless-account policy | [Build Flows](#build-flows) |
| `mkNsops { service; module; file; secret; target; restartUnits; … }` | — | Builds the repeated `nsops--<service>` secrets module (one secret → one service option) | [Secrets Management](#secrets-management) |

A user can have a NixOS login account (`systemUsers`), a home-manager profile (`homeUsers`), or both. These are independent settings.

### Policy

`policy/` holds *this fleet's values* for shared services. Snowbank service modules declare options with neutral defaults and remain independent of nixlab; policy modules here supply the fleet-specific values. They register as `flake.nixosModules.systm--policy--<topic>` and are imported from `hosts/common/profile-base.nix`. Role-specific policy modules are imported by `profile-desktop` or `profile-nas`.

| Module | File | Sets |
|---|---|---|
| `systm--policy--ports` | `policy/ports.nix` | default ports for every service (`lib.mkDefault`) |
| `systm--policy--users` | `policy/users.nix` | adds `nixlab.mainUser` to every service's `extraUsers` (`lib.mkBefore`, which preserves the old order) |
| `systm--policy--hostdata` | `policy/hostdata.nix` | host addresses for glance, homepage and bookstack (from `allHosts`/`hostMeta`) |
| `systm--policy--fleet` | `policy/fleet.nix` | the fleet-gitops timers: repo, user, checkout, ssh key, `operation = "boot"`, reboot (`lib.mkOverride 900`) |
| `systm--policy--base` | `policy/base.nix` | fleet-wide homepage and observability defaults (moved unchanged from `profile-base`) |
| `systm--policy--desktop` / `--nas` | `policy/roles.nix` | role-specific observability values (expected mounts, access interfaces) |
| `systm--policy--ai` | `policy/ai.nix` | package choices for ollama (CUDA build) and comfyui, from your overlays |
| `self.lib.serviceRegistry` | `policy/registry.nix`, `policy/_service-registry.nix` | a private copy of the homepage service registry that the observability adapter reads |

**The guard.** Each policy module wraps assignments in `lib.optionalAttrs (lib.hasAttrByPath ["snow" "services" "<name>"] options)`. It uses `optionalAttrs`, not `lib.mkIf`: `mkIf` retains the attribute names, which would make assignments to unavailable options fail. `optionalAttrs` removes those assignments before module evaluation.

**Priorities.** Plain host assignments (priority 100) take precedence. Policy uses `lib.mkDefault` (1000) or `lib.mkOverride 900` for scalar values only. Lists that must merge, such as `extraUsers` and `access.expose`, use plain assignments or `mkBefore`; wrapping a list in a priority helper replaces it rather than merging it.

---
## Architecture & Import Flow

**File organization at a glance:**

| Folder | Contains | Rule of thumb |
|---|---|---|
| `flake/data/` | Pure attrsets, nothing else | No functions, no `mkOption` — safe to read/diff without evaluating logic |
| `flake/schema/` | Option declarations + per-axis constructors (`mkMachineMeta`, `mkHostMeta`) | Validates/default-fills `data/` attrsets — a typo'd field gets a real error, not a silent failure |
| `flake/builders/` | `fleet.nix` (`mkFleet`: hosts, hardware, users) and `nsops.nix` (`mkNsops`) | Turns validated metadata into real configs — see [Builder Functions](#builder-functions) |
| `flake/ci/` | Dev-facing tooling (`checks.nix`, `apps.nix`, `packages.nix`, `observability-integration.nix`) | Plumbing for the repo, not part of what it *means* |
| `flake/pkgs.nix` | Source of truth for overlays and `nixpkgsConfig` | See [Entry Point & Orchestration Files](#entry-point--orchestration-files) |
| `external/`, `policy/` | The snowbank shim; this fleet's values for shared services | See [The Three Repositories](#the-three-repositories) and [Policy](#policy) |

To place a new file, ask whether it contains data, a type or constructor, a generator, a shared-service value, or development tooling.

### Entry Point & Orchestration Files

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

`flake.nix` only delegates. [flake-parts](https://github.com/hercules-ci/flake-parts) organizes outputs as composable modules, while [import-tree](https://github.com/vic/import-tree) discovers `.nix` files in each top-level directory (see [Self-Registering Modules](#self-registering-modules)). It **skips paths containing an `_`-prefixed segment**, keeping helper files private to their owning module.

```nix
outputs = inputs @ { flake-parts, ... }:
  flake-parts.lib.mkFlake { inherit inputs; } {
    systems = [ "x86_64-linux" ];     # other architectures are commented out in flake.nix
    imports = [
      (inputs.import-tree ./flake)    # → orchestration (data, schema, builders, pkgs, ci)
      (inputs.import-tree ./external) # → the snowbank shim (servc--* re-exported)
      (inputs.import-tree ./policy)   # → systm--policy--* nixosModules, flake.lib.serviceRegistry
      (inputs.import-tree ./hardware) # → hardw--* nixosModules
      (inputs.import-tree ./home)     # → home--* homeModules
      (inputs.import-tree ./hosts)    # → hosts--* nixosModules + nixosConfigurations
      (inputs.import-tree ./modules)  # → the few nixlab-only modules left (cachix)
      (inputs.import-tree ./stacks)   # → stack--* nixosModules (adapters, local stacks)
      (inputs.import-tree ./overlays) # → flake.overlays.*
      (inputs.import-tree ./shells)   # → perSystem.devShells.*
      (inputs.import-tree ./sops)     # → nsops--* nixosModules
    ];
  };
```

Key inputs include tag-pinned `snowbank` and `snowstack`, `hermes-agent` (following `snowbank/hermes-agent`), `sops-nix`, `home-manager`, and several nixpkgs channels (`nixpkgs`, `nixpkgs-unstable`, plus pinned variants used by overlays).

[Top-Level Folder Reference → `flake/`](#flake--orchestration-metadata-constructors-generators-dev-tooling) documents each file's responsibility, output, and constraints.

</details>

### Self-Registration in Practice

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

Both forms of self-registration (see [Self-Registering Modules](#self-registering-modules)) follow the same pattern. Whether a file contributes a NixOS module or shared `flake.lib` data, it assigns directly to a mergeable option. No other file needs to know it exists.

**Registering `nixosModules` / `nixosConfigurations`:**
```nix
# snowbank: services/glance/default.nix  (a service; nixlab imports it by name)
{ self, ... }: let snow = self.lib.snow; in {
  flake.nixosModules.servc--glance = { config, lib, pkgs, ... }: let cfg = config.snow.services.glance; in {
    options.snow.services.glance = { enable = lib.mkEnableOption "glance"; ... };
    config = lib.mkIf cfg.enable { ... };
  };
}
```
```nix
# hosts/nixace.nix — one file, two outputs
{ self, ... }: {
  flake.nixosConfigurations.nixace = self.lib.mkHost {
    name = "nixace";
    modules = [
      self.nixosModules.hardw--zb17g4-p5
      self.nixosModules.hosts--nixace
      self.nixosModules.hosts--profl--base
      self.nixosModules.hosts--profl--desktop
      self.nixosModules.servc--bookstack     # from snowbank, through the shim
      self.nixosModules.nsops--bookstack     # secrets wiring, nixlab's own
    ];
  };

  flake.nixosModules.hosts--nixace = { ... }: {
    gShells.DE = "plasma6";
    blender.enable = true;
    snow.services.bookstack.enable = true;
    # feature selections and genuinely unique service config only —
    # mainUser, home-manager users, and system accounts are all derived
    # from hosts-meta.nix / users-meta.nix, not hand-set here.
  };
}
```

**Registering `flake.lib`** (metadata + generators) is the identical pattern into a different option — a `lazyAttrsOf raw` that flake-parts deep-merges. Metadata (`hostsMeta`, `usersMeta`, `hardwareMeta`), constructors (`mkHostMeta`, `mkMachineMeta`), generators (`mkHost`, `mkHomeUser`, `mkNsops`, ...) and the service registry each live in their own file:
```nix
# flake/data/hosts-meta.nix — pure data, built via a schema constructor
{self, ...}: let
  inherit (self.lib) mkHostMeta;
in {
  flake.lib.hostsMeta = {
    nixace = mkHostMeta { address = "10.0.0.200"; homeUsers = ["temhr"]; systemUsers = ["temhr" "guest"]; primaryUser = "temhr"; ... };
    # ...
  };
}
```
```nix
# flake/builders/fleet.nix (bottom) — passes the data into the pure function, publishes the results
{
  flake.lib = mkFleet {
    inherit (self.lib) hostsMeta usersMeta hardwareMeta nixpkgsConfig overlays;
    inherit inputs self;
    commonModules = [ inputs.sops-nix.nixosModules.sops self.nixosModules.hosts--core--home-manager-config ... ];
    homeBaseModule = self.homeModules.home--profl--base;
    homeDesktopModule = self.homeModules.home--profl--desktop;
  };
}
```

Because `self` resolves lazily, builders can reference `self.lib.hostsMeta` before its defining file contributes the attribute. The same behavior lets modules reference `self.nixosModules.*` regardless of load order.

**The other repositories use the same pattern.** snowbank registers `nixosModules.servc--*` and `lib.snow.*`; snowstack registers `nixosModules.stack--*` and the CI hook `lib.observabilityHostChecks`. nixlab consumes these outputs by name, never by path. Its shim re-exports snowbank modules, its adapter imports `inputs.snowstack.nixosModules.*`, and `flake/ci/observability-integration.nix` runs snowstack's host checks against real machines.

</details>

### Module Naming & Profile Composition

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

NixOS modules register under `flake.nixosModules`; home-manager modules register under `flake.homeModules`. Double dashes encode a two-level hierarchy in the flat namespace. Cross-file references use `self.nixosModules.<prefix>--<name>`, never file paths. Snowbank services retain the `servc--` prefix when re-exported through the shim.

> **Machine name vs. hostname:** `hardw--<machine>` modules are keyed by a memorable *hardware* nickname (`zb17g1-k3`, `m720q-nas1`), deliberately **not** the same identifier space as `hostsMeta`'s hostnames (`nixace`, `nixnas1`).

| Prefix | Layer |
|--------|-------|
| `hardw--<machine>` | One file per physical machine, via `self.lib.mkHardwareProfile "<machine>"` + machine-specific mount/driver imports |
| `hardw--profl--` | Hardware profile compositions — see table below |
| `hardw--core--` | Universal hardware modules (drivers) |
| `hardw--mounts--` | Filesystem/NFS/ZFS mount modules |
| `hosts--<hostname>` | Host identity + feature selections |
| `hosts--profl--` | NixOS profile compositions — see table below |
| `hosts--core--` | Universal NixOS modules (all hosts) |
| `hosts--deskt--` | Desktop-only NixOS modules |
| `hosts--apps--` | Toggleable NixOS application modules |
| `hosts--autom--` | Scheduled tasks and automation that are fleet-specific (`-nix-gc`, `-backup-home`, `-ping-watchdog`, phone-media backup); the three GitOps timers are a snowbank service now |
| `hosts--hardw--` | Shared hardware concerns |
| `hosts--debug--` | Opt-in diagnostics (never in any profile) |
| `home--profl--` | Home-manager profile compositions — see table below |
| `home--core--` | Universal home-manager modules (every user) |
| `home--apps--` | Toggleable home-manager application modules |
| `home--shell--` | Shell/dotfile modules |
| `nsops--<service>` | sops-nix secret wiring for a service (nixlab's own; built with `mkNsops` where the shape is common). The two observability ones are `nsops--observability-alertmanager` / `-grafana` |
| `servc--<name>` | **From snowbank**, re-exported by `external/services.nix`. Atomic services, no knowledge of siblings or of nixlab (e.g. `servc--glance`, `servc--ollama`, `servc--fleet-gitops`, `servc--prometheus`) |
| `stack--<name>` | Adapters and local stacks in `stacks/` (`stack--observability-nixlab`, `stack--agent-infra`). snowstack's own `stack--observability` is imported by the adapter, never by a host |
| `systm--` | Cross-cutting nixlab modules: `systm--policy--*` (see [Policy](#policy)) and small helpers (`systm--cachix`) |

```
# nix flake show (abbreviated)
├───nixosConfigurations
│   ├───nixace, nixnas1, nixnas2, nixsun, nixtop, nixvat, nixzen
├───nixosModules
│   ├───hardw--zb17g4-p5, hardw--profl--workstation-nvidia, hosts--nixace, servc--glance (from snowbank),
│   │   nsops--glance, systm--policy--ports, stack--observability-nixlab, ...
├───homeModules
│   ├───home--profl--base, home--profl--desktop, home--core--config-git, home--apps--browsers, ...
```

**Profile compositions** — each `nixosConfiguration` and generated home-manager user follows the same three-tier structure. `hardware/common/`, `hosts/common/`, and `home/common/profile-*.nix` mirror one another.

| Side | Profile | Composed of | Applies to |
|---|---|---|---|
| Hardware | *(function)* `mkHardwareProfile "<machine>"` | Universal fs layout, per-machine boot/initrd/kernel facts from `hardwareMeta`, CPU microcode | Called directly by each machine file |
| Hardware | `hardw--profl--workstation-nvidia` | nvidia driver + local `/data` mount + mirror-peer NFS mounts | The 5 nvidia-equipped workstation/laptop machines |
| NixOS | `hosts--profl--base` | Boot loader, networking, nix settings, ssh, sops, the **policy modules**, the fleet-gitops service, the homepage service, the observability adapter (`stack--observability-nixlab`), home-manager wiring, fleet automation timers | Every host |
| NixOS | `hosts--profl--desktop` | Dev/gaming/media/productivity/virtualization toggles, desktop-only concerns, `systm--policy--desktop` | Desktop/laptop hosts |
| NixOS | `hosts--profl--nas` | NAS-specific automation (phone media backup), `systm--policy--nas` | NAS hosts |
| Home-manager | `home--profl--base` | git, ssh, fastfetch, XDG folders, ephemeral-app launchers, bash shell integration | Every user |
| Home-manager | `home--profl--desktop` | Browsers, terminal emulators, virt-manager dconf tweak | Users whose resolved profile is `"desktop"` |

> `hosts--profl--base` imports the observability adapter **and** enables the stack on every host (`services.observability.enable = true`, set in `policy/base.nix`). See [Observability](#observability-snowstack--snowbank).

</details>

### Build Flows

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

**Host build flow** — from `hosts/<hostname>.nix` to `nixosConfigurations.<hostname>`:
```
hosts/<hostname>.nix
  → modules = [ self.nixosModules.hardw--<machine>, hosts--<hostname>, hosts--profl--*, ... ]
       hardw--<machine> itself imports (self.lib.mkHardwareProfile "<machine>")
         → asserts hardwareMeta.<machine> exists
         → sets fileSystems/swapDevices, boot.initrd/kernelModules from hardwareMeta
  → self.lib.mkHost { name; modules; }
    → asserts hostsMeta.<hostname> exists
    → resolves nixpkgsInput (stable/unstable) + system architecture
    → injects specialArgs: allHosts, hostMeta, self, inputs, flakePath, nixpkgsSource, self'
    → composes: mkCommonModules ++ modules ++ [ hostName, hostId, pkgs pin, registry pin ]
    → hostLib.nixosSystem { ... }
      → flake.nixosConfigurations.<hostname>
```

**Home-manager build flow** — the same process, applied per user:
```
hosts--core--home-manager-config (imported by hosts--profl--base)
  → home-manager.users = self.lib.mkHomeUsersForHost config.networking.hostName
    → for each username in hostsMeta.<hostname>.homeUsers:
      → self.lib.mkHomeUser { username; hostName; }
        → resolves usersMeta.<username>.hostOverrides.<hostName> or {} → profile, extraModules
        → imports: home--profl--base ++ (optional) home--profl--desktop ++ extraModules
        → sets home.username/homeDirectory/stateVersion, programs.git identity
```

NixOS accounts follow the same pattern through `mkSystemUsersForHost` and `hostsMeta.<hostname>.systemUsers`, consumed by `hosts/common/core/-users.nix`. A login account and a home-manager profile are independent assignments.

</details>


### Coupling Principles

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

- **Port precedence** — uses NixOS's own priority mechanism (see [Nix Ecosystem Terminology](#nix-ecosystem-terminology)) rather than convention alone, highest to lowest:
  1. **Host file** — plain assignment (`snow.services.foo.port = 9999;`) always wins
  2. **`policy/ports.nix`** (`systm--policy--ports`) — `lib.mkDefault <value>`, the fleet-wide default
  3. **Service module's own `default`** — lowest priority, a neutral default shipped by snowbank

  The observability services' ports are the option defaults inside their snowbank modules (host plain assignment still wins). Stacks and adapters never set port numbers; they read the services' resolved values.
- **Override contract for stacks** — a stack sets tunables with `lib.mkDefault` (a host can override via the stack's aggregator option *or* directly on the underlying service), and sets *wiring* (datasources, scrape targets, receivers) as plain, additive assignments. Policy and profiles set fleet values; hosts override with plain assignments (priority 100). `lib.mkForce` is only for the rare case where two plain values collide.
- **Policy only for values, never for logic** — a policy module assigns options; it declares none and defines no units. It checks `options` before touching a service so it can be imported everywhere.
- **Service hardening** — every `serviceConfig` in snowbank routes through `snow.svc.mkServiceHardening` rather than hand-rolled sandboxing. Exceptions override only the specific field that differs, never bypass the helper:
  ```nix
  serviceConfig = snow.svc.mkServiceHardening {
    writablePaths    = [ cfg.dataDir ];
    allowNetwork     = true;   # default; set false for network-isolated services
    allowUnixSockets = true;   # default; set false to also forbid AF_UNIX
    allowDevices     = false;  # set true for GPU/hardware access — also relaxes
                               # ProtectKernelModules/Tunables/RestrictNamespaces
    allowJIT         = false;  # set true for JIT runtimes (Next.js, Node.js, CUDA, Alloy) —
                               # relaxes MemoryDenyWriteExecute/SystemCallFilter
    extraHardening   = false;  # set true for the extra sandbox set (empty capability set,
                               # ProtectProc=invisible, ProtectClock, UMask=0077, ...)
  } // { Type = "simple"; ExecStart = "..."; ... };
  ```
- **Durable data directories** — a service whose `dataDir` may sit on a separate mount gets a `<name>-permissions` oneshot from `snow.svc.mkDataDirPermissionsService` (waits for the mount, then re-applies ownership) so a late mount cannot leave it unwritable.
- **Self-healing state** — services with a write-ahead log opt into `snow.svc.mkWalSelfHeal` (quarantine a corrupt WAL after a crash loop, with cooldown and retention) rather than hand-written recovery.
- **Other repositories are pinned inputs, reached through one door** — nixlab never imports another repository's files by path. A tag in `flake.nix` pins each version; the shim re-exports snowbank's services; one adapter per stack imports snowstack's modules. snowbank and snowstack contain no nixlab names (a CI check fails if they appear).
- **Single source of truth for generated aggregates** — a derived fact needed by multiple files (e.g. "which services are enabled, and what group") lives in one registry file (`policy/_service-registry.nix` here; the homepage service carries its own copy), imported by each consumer rather than recomputed.

</details>

### Secrets Management

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

[sops-nix](https://github.com/Mic92/sops-nix) manages age-encrypted files under `sops/`, usually one per service. Files use `.yaml`, or `.env` with `format = "dotenv"` when a consumer expects `KEY=VALUE` lines (as Alertmanager does). **Shared repositories never depend on a secrets manager**: snowbank services accept file *paths* (`secretsEnvFile`, `environmentFile`, `credentialsFile`, and similar options), which nixlab's `nsops--` modules supply. Each `nsops--<service>` module:
- imports the service module (`self.nixosModules.servc--<service>`) — structural dependency (the secret is meaningless without the service)
- declares `options.snow.services.<service>.secretsFile`, defaulting to the co-located encrypted file
- when the service is enabled, declares `sops.secrets.<KEY> = { sopsFile = …; owner = …; restartUnits = […]; };` — a service may have several keys (Grafana has an admin password and a `secret_key`)
- wires each decrypted path into the service's own option (`snow.services.<service>.secretsEnvFile = config.sops.secrets.<KEY>.path;`) — never reaches into `systemd.services.*` directly, never touches an unrelated option

Most files need only one call to `self.lib.mkNsops` (`flake/builders/nsops.nix`). Pass the service name, encrypted file, secret name, target option, and units to restart. Owner and group default to the service's `user` and `group` options. Modules with a different structure — multiple secrets or ownership derived from another module, for example — remain hand-written and are documented in the helper's header comment.

`sops.age.keyFile` is set once, globally, in `hosts--core--sops` — never in an optional feature module, since every secret on every host depends on it.

A stack or adapter may *consume* secrets from an imported `nsops--` module, but it must not declare them. Observability follows this pattern: nixlab stores `nsops--observability-alertmanager` and `nsops--observability-grafana` in `sops/` and imports them through the adapter. snowstack uses test stand-ins only.

</details>

---

## Repository Reference

### Repository Layout

```
nixlab/
├── flake.nix                          # pure delegation to flake-parts + import-tree; pins snowbank and snowstack by tag
├── flake.lock
├── .sops.yaml                         # sops-nix age recipient rules
│
├── flake/                             # Orchestration-level flake-parts configurations
│   ├── data/                          # pure attrsets only — no functions
│   ├── schema/                        # smart constructors (mk<axis>Meta, ...), validates attrsets
│   ├── builders/
│   │   ├── fleet.nix                  # mkFleet → mkHost, mkHardwareProfile, user builders (pure function of explicit data)
│   │   └── nsops.nix                  # mkNsops: the repeated secrets-module shape
│   ├── ci/                            # dev-facing tooling
│   │   ├── checks.nix, apps.nix, packages.nix
│   │   └── observability-integration.nix   # runs snowstack's observability host checks on real hosts
│   └── pkgs.nix                       # where overlays / .nixpkgsConfig are defined for pkgs
│
├── external/
│   └── services.nix                   # shim: re-exports snowbank's servc--* as self.nixosModules.servc--*
│
├── policy/                            # systm--policy--*: this fleet's values for shared services
│   ├── ports.nix, users.nix, hostdata.nix, fleet.nix, base.nix, roles.nix, ai.nix
│   └── registry.nix, _service-registry.nix   # self.lib.serviceRegistry for the observability adapter
│
├── hardware/                          # Machine-level hardware configurations
│   ├── common/
│   |   ├── drivers/                   # driver-branch enum
│   |   ├── mounts/                    # local-data, nfs-mirror, zfs-raidz1-pool, ...
│   |   └── profile-*.nix, ...
│   └── <model>.nix                    # Per-device hardware configuration + module registration
│
├── hosts/                             # System-level NixOS configurations
│   ├── common/
│   |   ├── apps/                      # Toggleable software modules
│   |   ├── automation/                # Fleet-specific scheduled tasks (see "Deployment & Automation")
│   |   ├── core/                      # Universal modules (incl. users: users-main, users-hm, users-sys)
│   |   ├── debug/                     # diagnose.nix — opt-in only
│   |   ├── desktop/                   # Desktop-only modules
│   |   ├── hardware/                  # Physical hardware modules
│   |   └── profile-*.nix, ...
│   └── <hostname>.nix                 # nixosConfiguration + hosts--<hostname> modules
│
├── home/                              # User-level Home Manager config (home--* modules)
│   ├── common/
│   │   ├── apps/                      # Toggleable software modules
│   │   ├── core/                      # Universal modules
│   │   ├── shell/
│   │   |   └── bash.nix
│   │   └── profile-*.nix, ...
│   ├── files/bash/
│   └── users/                         # user@host extraModules
│
├── modules/                           # the few nixlab-only modules left (no services live here any more)
│   └── nixos/system/cachix.nix        # binary caches
│
├── stacks/                            # stack--* — adapters and local stacks
│   ├── observability-nixlab.nix       # adapter: nixlab facts → snowstack's observability options
│   └── agent-infra.nix                # local, unfinished (see the file's own header)
│
├── sops/                              # Centralized secrets management
│   ├── <service>.nix                  # nsops--<service> (mostly one mkNsops call)
│   ├── observability-alertmanager.nix, observability-grafana.nix
│   └── <service>.yaml | .env          # Encrypted secrets per module
│
├── lib/                               # templates and reference material — never imported
│   └── _host-template.nix
│
├── docs/
│   ├── wiki/                          # how-to notes
│   └── migration/                     # records of the two big extractions (observability; the three-repo split)
│
├── overlays/                          # flake.overlays.* (incl. the P5000 ollama/comfyui/pytorch builds)
│   └── default.nix, ...
│
├── shells/                            # perSystem.devShells.*
│   └── default-shell.nix, ...
│
├── cachix/                            # per-cache substituter config
├── pkgs/                              # perSystem.packages
└── bin/                               # standalone utility scripts, not flake outputs
```

### Top-Level Folder Reference

Each top-level folder answers one question: *what does a file here become?* Check the requirements below before adding a file; they preserve the [self-registering](#self-registering-modules) pattern.

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

### `flake/` — orchestration: metadata, constructors, generators, dev tooling

Every other folder depends on `flake/`; `flake/` depends on nothing else — it's the foundation, organized by *kind of thing* rather than *feature*.

| File | Responsibility | Output | Must |
|---|---|---|---|
| `data/hardware-meta.nix` | Per-machine hardware facts in nixlab's own schema (not raw `nixos-generate-config`) | `flake.lib.hardwareMeta` | Pure attrsets built through `mkMachineMeta`; no functions |
| `data/hosts-meta.nix` | Per-host metadata: IPs, interfaces, architecture, nixpkgs input, `homeUsers`, `systemUsers`, `primaryUser` — built via `mkHostMeta` | `flake.lib.hostsMeta` | Same as above |
| `data/users-meta.nix` | Per-user identity: git name/email, default profile, per-host overrides, SSH keys, NixOS account facts | `flake.lib.usersMeta` | Same as above |
| `schema/options.nix` | Declares `flake.lib` / `flake.homeModules` as mergeable `lazyAttrsOf` options — makes self-registration possible repo-wide | *(option declarations only)* | Export exactly one construct per file |
| `schema/hardware.nix`, `schema/hosts.nix` | `mkMachineMeta`, `mkHostMeta` (incl. `interfaces` derivation and `gateway`/`nameservers`) | `flake.lib.mkMachineMeta`, `.mkHostMeta` | A typo'd field must error, never silently `null` |
| `builders/fleet.nix` | `mkFleet`: `mkHost` (+ common modules), `mkHardwareProfile`, `mkHomeUser`, `mkHomeUsersForHost`, `mkSystemUser`, `mkSystemUsersForHost`, `mkSystemGroupsForHost`, `mkSystemPolicyForHost` | `flake.lib.mk*` | Take every input as an argument; the registration at the bottom is the only place that reads `self.lib` |
| `builders/nsops.nix` | `mkNsops` — the repeated secrets-module shape | `flake.lib.mkNsops` | Never reference a secret *value*; names and paths only |
| `pkgs.nix` | Source of truth for `overlays` and `nixpkgsConfig` (`allowUnfree`, `nvidia.acceptLicense`), consumed by `perSystem` pkgs *and* every per-host pkgs set | `flake.lib.overlays`, `.nixpkgsConfig` | One definition, many consumers |
| `ci/checks.nix` | Pre-commit hooks (alejandra, deadnix, merge-conflict guards) + formatter | `perSystem.checks`, `flake.formatter` | Never referenced by host/user/machine config — repo plumbing only |
| `ci/apps.nix` | `build-all` app — validates every `nixosConfiguration` | `perSystem.apps.build-all` | Same as above |
| `ci/packages.nix` | Imports `pkgs/` into perSystem | `perSystem.packages` | Same as above |
| `ci/observability-integration.nix` | Runs snowstack's observability host checks (`promtool`/`amtool` on the rendered configs, rule tests, runbook coverage…) against nixlab's **real** hosts, one per nixpkgs channel (`nixnas1`, `nixsun`) | `perSystem.checks` | Call `inputs.snowstack.lib.observabilityHostChecks`; never copy its logic |

### `hardware/` — physical machine facts

Boot/initrd/kernel-module facts and fs layout belong to a physical box, independent of hostname or users (see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)).

- **One file per machine** (`hardware/<machine>.nix`) — must call `(self.lib.mkHardwareProfile "<machine>")` with the file's own machine name, plus whichever `hardw--profl--*`/`hardw--mounts--*` modules it needs. Never looks up identity via `config.networking.hostName`.
- **`common/drivers/`, `common/mounts/`** — atomic, reusable across machines. Mount modules take pool name/peer list/device paths as options — never hardcode a machine's nickname.
- **`common/profile-*.nix`** — composes drivers/mounts into a named hardware role (e.g. `workstation-nvidia`), imported by multiple machine files.

### `hosts/` — NixOS system identity & composition

Defines the host identity, profile selection, and genuinely host-specific configuration that turn a physical or logical machine into a bootable `nixosConfiguration`.

- **`hosts/<hostname>.nix`** — must call `self.lib.mkHost { name; modules; }`. The `hosts--<hostname>` module holds only feature toggles and truly host-unique config — never `nixlab.mainUser` or home-manager user lists (both derived from `hostsMeta`).
- **`common/core/`** — universal, non-toggleable, imported by every host via `hosts--profl--base`. Optional content belongs in `apps/` with a real `enable` option instead.
- **`common/apps/`, `common/desktop/`, `common/automation/`, `common/hardware/`** — toggleable/role-scoped modules with `lib.mkEnableOption`-style options, composed into profiles rather than imported directly.
- **`common/debug/`** — opt-in diagnostics only; never in any `profile-*.nix`.
- **`lib/_host-template.nix`** (top-level `lib/`) — reference only, never imported (`lib/` is not in the import-tree list).

### `home/` — home-manager user identity & composition

Mirrors `hosts/` at the user level: per-user and session-scoped rather than per-host and system-scoped.

- **`common/core/`** — universal, imported by every user via `home--profl--base`. Same "unconditional or it doesn't belong" rule.
- **`common/apps/`** — toggleable per-user preferences (browsers, terminals). A feature needing a system daemon (e.g. `virtualisation.libvirtd`) belongs in `hosts/`; only the per-user layer goes here.
- **`common/shell/`** — dotfile/shell-integration modules; reads directory contents (`builtins.readDir`) rather than hand-listing files where the set can grow (see `bash.nix`'s alias loading).
- **`users/`** — the per-combo escape hatch (see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)), wired via `hostOverrides.<host>.extraModules`.


### `modules/` — nixlab-only modules

Reusable service modules now live in **snowbank** (`services/<name>/`). This directory contains only fleet-specific modules, currently `nixos/system/cachix.nix` for binary caches. See snowbank's README for the service-module rules.

### `external/` — the snowbank shim

`external/services.nix` filters the pinned snowbank's `nixosModules` for `servc--*` entries and re-registers them under nixlab's `self.nixosModules`. If a module name is defined in both repositories, evaluation fails with a duplicate-definition error. This guards against leaving a module in both places during a move.

### `policy/` — this fleet's values for shared services

See [Policy](#policy). Files here **set options but never declare them or define units**. They check for each service option with `lib.hasAttrByPath ["snow" "services" "<name>"] options`, using `lib.optionalAttrs` rather than `mkIf`. Base policy is imported by `profile-base`; role-specific policy comes from `profile-desktop` or `profile-nas`. Scalar values use `lib.mkDefault` or `lib.mkOverride 900`; lists that must merge use plain assignments.

### `stacks/` — adapters and local stacks

Reusable service stacks live in **snowstack**. nixlab retains only the following:

**An adapter** (`stack--<name>-nixlab`, today `observability-nixlab.nix`):
1. It is the **only** nixlab file that imports stack modules (`inputs.snowstack.nixosModules.*`).
2. It only *translates*: host metadata, the service registry, `nixlab.mainUser`, and encrypted-file paths into the stack's public options. It contains no service logic or duplicated wiring.
3. Former option defaults use `lib.mkDefault`. Lists that must merge, such as `extraUsers`, use plain assignments; a `mkDefault` list is discarded when a host supplies its own value.
4. Fleet policy — enablement, retention, and exposure — stays in `policy/`, not in the adapter.

**A local stack** (`agent-infra.nix`, unfinished) follows the same rules: it imports at least two services, configures their options, and contains no independent service logic. It remains here because it depends on nixlab-specific components. Revisit whether it belongs in snowstack or should become part of the Hermes service when it is rebuilt.

### `sops/` — secrets

Secret material must never enter the Nix store. sops-nix decrypts it during activation. The mapping from an encrypted file to a service option belongs in its own module, separate from both the service implementation and the secret content.

- **One `.nix` + one encrypted file (`.yaml`, or `.env` for dotenv format) per service**, named identically to the service (see [Secrets Management](#secrets-management)): usually a single `self.lib.mkNsops { … }` call.
- Global settings (`sops.age.keyFile`) belong in `hosts/common/core/`, never in an optional `sops/*.nix` module.

### `docs/`

- **`docs/wiki/`** — how-to notes.
- **`docs/migration/`** — records of how the repository was split: the extraction of observability, and the step-by-step runbook that created snowbank and snowstack.

### `overlays/`, `shells/`, `cachix/`, `pkgs/`, `lib/`, `bin/`

These folders contain self-contained, single-purpose outputs. They have no cross-folder dependencies or shared naming convention.

- **`overlays/`** — one file per overlay (`final: prev: {...}`), registered in `flake.overlays.*` via `default.nix`. The `_ollama-p5000.nix`, `_comfyui-p5000.nix` and `_pytorch-p5000.nix` overlays provide the CUDA/P5000 builds that `policy/ai.nix` hands to the ollama and comfyui services.
- **`shells/`** — one file per `devShell`, registered in `perSystem.devShells.*`
- **`cachix/`** — one file per binary cache substituter
- **`pkgs/`** — custom package derivations, registered in `perSystem.packages` via `default.nix`
- **`lib/`** — templates and reference material (`_host-template.nix`); not in the import-tree list, so nothing here is ever evaluated.
- **`bin/`** — scripts run directly by a human, never referenced by any Nix module (today: `repast-bs.sh`, `home-directory-organizer-script.sh`, `sum-cat.sh`). If a script needs to be *part of* config (installed, scheduled, or referenced by a service), it belongs in a module instead.

</details>

---

## Observability (snowstack + snowbank)

<details open>
<summary><i>(click to collapse)</i></summary>
<p></p>

Monitoring is **maintained outside this repository**. It includes Prometheus, Alertmanager, ntfy, Loki, Alloy, Grafana, exporters, a maintenance log, and roughly 60 alerts with runbooks. The underlying services are provided by snowbank (`snow.services.prometheus`, `.loki`, `.grafana`, `.alertmanager`, `.ntfy`, `.alloy`, `.host-exporters`, `.maintenance-log`, and `.state-backup`). **[Temhr/snowstack](https://github.com/Temhr/snowstack)** combines them in `stacks/observability/`, which defines datasources, scrape jobs, alert routing, maintenance alerts, dashboards, and runbooks. nixlab pins both repositories by tag and contributes an adapter, secrets wiring, and fleet policy.

```
 snowbank (services)               snowstack (stack)                          nixlab
 ───────────────────               ───────────────────────────────            ──────────────────────────────────────────────
 servc--prometheus, -loki, …  ◄──  stack--observability (aggregator)  ◄───    stacks/observability-nixlab.nix  (adapter: facts → options)
                                   lib.observabilityHostChecks        ◄───    flake/ci/observability-integration.nix  (CI on real hosts)
                                                                              policy/base.nix, policy/roles.nix  (fleet policy)
                                   (test stand-ins for secrets only)  ◄───    sops/observability-alertmanager.nix, -grafana.nix
```

**The adapter** (`stacks/observability-nixlab.nix`, registered as `stack--observability-nixlab` and imported by `hosts--profl--base`) translates only these nixlab-specific values:

| nixlab fact | Becomes |
|---|---|
| `hostMeta.address`, `hostMeta.gateway` | `services.observability.publicHost`, `probes.gateway` (`mkDefault`) |
| the service registry (`self.lib.serviceRegistry`, from `policy/registry.nix`) | `probes.tcpTargets` — a TCP probe for every registered service enabled on the host |
| `sops/alertmanager.env`, `sops/grafana.yaml` | `secretsFile` of nixlab's own `nsops--observability-alertmanager` / `-grafana` modules |
| `nixlab.mainUser` | `extraUsers` on the loki, grafana, alloy, ntfy and prometheus services (read access to their data) |
| behaviour nixlab relied on before the extraction | `integrations.nvidia.enable` (Xid log alert), `…maintenance.alerts.features.zfsMembers` (ZFS member/scrub alerts), `snow.services.grafana.timersRegex` (the timers shown on the maintenance dashboard) |

**Fleet policy lives in `policy/`**, not the adapter:
```nix
# policy/base.nix — imported by profile-base, every host
services.observability = {
  enable = true;
  openFirewall = false;
  dataDir = "/data";
  access.expose = [ "grafana" "ntfy" "prometheus" ];   # which services may leave loopback…
  notifications.ntfyAuth.enable = false;
  notifications.topics.storage.matchers = [ ''category=~"storage|backup"'' ];
  loki = { maintenance.enable = true; retention = "168h"; };   # the maintenance log keeps 2 years regardless
  prometheus = {
    maintenance.enable = true;                          # full alert set + exporters
    maintenance.exporters.smartctl.enable = true;
    scrapeInterval = "60s"; retention = "7d"; retentionSize = "4GB";
  };
};
```
```nix
# policy/roles.nix
# systm--policy--desktop (nixace, nixsun, nixtop, nixvat, nixzen)
snow.services.prometheus.maintenance.expectedMounts = [ "/data" ];
services.observability.access.interfaces = [ hostMeta.ethIface hostMeta.wifiIface ];   # …and on which interfaces

# systm--policy--nas (nixnas1, nixnas2)
snow.services.prometheus.maintenance.expectedMounts = [ "/mirror" ];
services.observability.access.interfaces = [ hostMeta.ethIface ];                       # wired only
```
Services bind to loopback by default. A service is exposed only when it appears in `access.expose` **and** an interface is listed in `access.interfaces`; the firewall then opens on that interface. Because policy uses plain assignments, a host overriding the same option must use `lib.mkForce` or configure the underlying service option directly.

**Per-host overrides**
```nix
services.observability.prometheus.retentionSize = lib.mkForce "20GB";
snow.services.grafana.extraDashboards = [ "zfs-monitoring" ];   # ZFS host only
```

**Operating it** (run on the host)
```bash
nix run github:Temhr/snowstack/<pinned-tag>#mon-check                  # units, endpoints, scrape targets, rules, Alertmanager link, Loki
nix run github:Temhr/snowstack/<pinned-tag>#mon-check -- --fire-test  # end-to-end: alert → Alertmanager → ntfy
                                                                       # (needs MON_NTFY_AUTH=reader:<pw> only when ntfy auth is on)
nix run github:Temhr/snowstack/<pinned-tag>#mon-snapshot -- /tmp/before   # diff before vs after a change
sudo maintenance-log --section II.4 --task "Applied updates" --status completed
nix flake check                                                        # includes the observability integration checks
```
`<pinned-tag>` refers to the tag specified by `inputs.snowstack.url` in `flake.nix`.

**Upgrading it**
1. Check snowstack's `stacks/observability/CHANGELOG.md` for the new tag and any breaking changes. Also read snowbank's `CHANGELOG.md` if its services changed.
2. Update the tag in `flake.nix` (snowbank first if both changed), then run `nix flake lock`. Verify that the lock contains one snowbank revision: `jq '[.nodes|to_entries[]|select(.key|startswith("snowbank"))]|length' flake.lock` should print `1`.
3. Run `nix flake check` and `nix run .#build-all`.
4. Deploy to **one** host first. See [Deployment & Automation](#deployment--automation) for how to pause the timers. Run `mon-check`, allow time to verify stability, and then merge.

**Adding components.** Add host-specific scrape targets through `snow.services.prometheus.extraScrapeConfigs` and receivers through `snow.services.alertmanager.receivers`. Generic alerts, dashboards, and runbooks belong in snowstack; follow `stacks/observability/docs/development/extending.md`. Fleet-specific configuration stays in nixlab's policy or host files.

**History.** The stack began in this repository, moved to a dedicated `observability` repository, and now lives in snowstack, with its services in snowbank. `docs/migration/` documents each move.

</details>

---

## Deployment & Automation

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

Hosts synchronize with GitHub on scheduled timers. The **`fleet-gitops` service from snowbank** (`snow.services.fleet-gitops`) provides the automation; `policy/fleet.nix` supplies this fleet's values. `hosts--profl--base` imports both, so **every host runs all three timers**:

| Timer / unit | Schedule | What it does |
|---|---|---|
| `nixos-upgrade` | 02:00 + up to 30 min | `system.autoUpgrade` from **`github:Temhr/nixlab`** (i.e. `main`), `operation = "boot"`, **`allowReboot = true`**, `--no-write-lock-file` |
| `flake-update` | 23:40 + up to 1 h | in `~/nixlab`: `git pull --rebase`, **`nix flake update` (all inputs)**, commit `flake.lock` if it changed, `git push` |
| `fleet-gitops-pull` | 1 min after boot, then hourly | `git pull --rebase` in `~/nixlab` |

Automation specific to this fleet remains in `hosts/common/automation/`, including `-nix-gc`, `-backup-home`, `-ping-watchdog`, and phone-media backup.

This has several operational consequences:
- **Merging to `main` deploys to every host that night and triggers a reboot.** Plan changes accordingly; staged rollout requires a separate process.
- **Pinned tags remain stable across `nix flake update`** because the same tag is resolved again. A lockfile change made with `--override-input` is not persistent; update the input URL in `flake.nix` instead. Never commit a lockfile that points snowbank or snowstack to a local `path:`.
- **Do not leave a feature branch checked out in a host's `~/nixlab`.** The timers will rebase it, update its inputs, and attempt to push.
- **To test a branch on one host (the canary)**, add the following to that branch only. It disables all three timers without `mkForce`:
  ```nix
  # hosts/<canary>.nix, on the branch only — never merge
  snow.services.fleet-gitops.pause = true;
  ```
  On the canary, stop the timers, fetch and switch to the branch, then rebuild with `sudo nixos-rebuild switch --flake .#$(hostname)`. Run `mon-check`. Afterwards, return to `main` and rebuild to re-enable the timers. The branch must pin **tagged** snowbank and snowstack versions because the host builds from GitHub, not your workstation.
- **Build comparisons across midnight may include an intervening `flake-update`** and its nixpkgs changes. For a valid parity check, evaluate both revisions using the same commit's lockfile.

</details>

---

## Usage

- ### <ins>First Install (on a new machine)</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

```bash
# Boot a NixOS installer, partition/format disks, mount to /mnt
nixos-generate-config --root /mnt
git clone https://github.com/Temhr/nixlab.git /mnt/home/temhr/nixlab
cd /mnt/home/temhr/nixlab

# Add hardware config — see "Adding a New Host" below
# Provision /var/lib/sops-nix/key.txt (age key) before first switch, or
# secrets will fail to decrypt on boot.

nixos-install --root /mnt --flake .#<hostname>
reboot
```

</details>

- ### <ins>Daily Commands</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

```bash
lswitch   # sudo nixos-rebuild switch --flake $NIXLAB
ltest     # sudo nixos-rebuild test   --flake $NIXLAB
lboot     # sudo nixos-rebuild boot   --flake $NIXLAB && sudo reboot
lfup      # nix flake update         --flake $NIXLAB
nixhelp   # print the full alias reference

nix flake check          # eval + pre-commit checks + observability integration checks (snowstack's host checks on nixnas1 / nixsun)
nix run .#build-all      # build every nixosConfiguration without switching
nix fmt                  # run alejandra across the whole tree

# parity check: did my change alter what a host builds? (identical derivation = no behavioural change)
nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath

nix run github:Temhr/snowstack/<pinned-tag>#mon-check   # monitoring health on the current host (see Observability)
```

</details>

- ### <ins>Adding a New Host</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

A **host** defines network identity, users, and services (`hostsMeta`); a **machine** defines physical hardware (`hardwareMeta`). They are independent (see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)). A new physical box needs both records, while an existing machine can be reinstalled under a different hostname without repeating its hardware facts.

#### 1. Capture the machine's hardware facts once, add to `flake/data/hardware-meta.nix`

Boot the installer on the machine and run this non-destructive command:
```bash
nixos-generate-config --show-hardware-config
```
Record only machine-specific facts. Fleet-wide defaults and settings standardized by partition labels do not belong in this metadata:
```nix
# flake/data/hardware-meta.nix — mkMachineMeta is declared in flake/schema/hardware.nix
<machine> = mkMachineMeta {
  cpuVendor = "intel";                              # or "amd"
  initrdAvailableKernelModules = [ "xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" ];
  kernelModules = [ "kvm-intel" ];                   # or [ "kvm-amd" ]
  # initrdKernelModules / extraModulePackages — only if the generator output listed any
  # extraConfig = { ... };                          # escape hatch for a genuinely exotic fact
};
```

#### 2. Create the machine module `hardware/<machine>.nix`

Do not paste a generated `hardware-configuration.nix` into the repository. `mkHardwareProfile` reads the metadata above using the explicit machine name:
```nix
{ self, ... }: {
  flake.nixosModules.hardw--<machine> = { ... }: {
    imports = [
      (self.lib.mkHardwareProfile "<machine>")        # universal fs layout + this machine's boot facts
      self.nixosModules.hardw--profl--workstation-nvidia  # if it has an nvidia GPU
      # self.nixosModules.hardw--mounts--local-data       # if it needs /data
      # self.nixosModules.hardw--mounts--mirror-peer      # if it mirrors NAS peers
    ];
    # driver-nvidia.driver-branch = "l580";  # only if it needs to differ from the
                                              # workstation-nvidia profile's mkDefault "l470"
  };
}
```

#### 3. Add host metadata to `flake/data/hosts-meta.nix`

```nix
<hostname> = mkHostMeta {
  address = "10.0.0.XXX";
  ethIface = "enp0s31f6";            # Find with: ip link
  wifiIface = "wlp3s0";              # Find with: ip link (omit or "" if no wifi)
  hostId = "XXXXXXXX";               # Generate with: head -c 8 /etc/machine-id
  nixpkgsInput = "nixpkgs-stable";   # or "nixpkgs-unstable"
  homeUsers = [ "temhr" ];           # usernames that get a home-manager profile here
  systemUsers = [ "temhr" "guest" ]; # usernames that get a NixOS account here
  primaryUser = "temhr";            # drives nixlab.mainUser automatically
};
```

#### 4. Create host configuration `hosts/<hostname>.nix`

```nix
{ self, ... }: {
  flake.nixosConfigurations.<hostname> = self.lib.mkHost {
    name = "<hostname>";
    modules = [
      self.nixosModules.hardw--<machine>        # note: machine name, not hostname
      self.nixosModules.hosts--<hostname>
      self.nixosModules.hosts--profl--base      # required for all hosts (includes the observability adapter; monitoring is on by default)
      self.nixosModules.hosts--profl--desktop   # desktop/laptop machines
      # self.nixosModules.hosts--profl--nas     # NAS/server machines
      self.nixosModules.servc--glance
      self.nixosModules.nsops--glance
    ];
  };

  flake.nixosModules.hosts--<hostname> = { config, pkgs, ... }: {
    gShells.DE = "plasma6";   # only needed if using profile-desktop
    blender.enable = true;
    steam.enable = true;
    libreoffice.enable = true;
    # nixlab.mainUser is derived from hostsMeta.<hostname>.primaryUser —
    # do not hand-set it here unless this one host genuinely needs to differ.

    snow.services.glance = {
      enable = true;
      listenAddress = "0.0.0.0";
      openFirewall = true;
      dataDir = "/data/glance";
    };

    # monitoring is already enabled by hosts--profl--base; tune it with services.observability.* (see "Observability")

    system.stateVersion = "24.11";
  };
}
```

#### 5. Deploy

```bash
cd ~/nixlab
git add -A            # new/untracked files are invisible to the flake until staged
nix flake check
nix eval .#nixosConfigurations.<hostname>.config.boot.initrd.availableKernelModules --json
# ^ confirm this matches the machine's own captured facts from Step 1, not another
#   machine's — this is the correctness check that matters most on first deploy
sudo nixos-rebuild switch --flake .#<hostname>
```

</details>


- ### <ins>Adding a New Home User</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

Home-manager users are **generated**, not defined separately for each host (see [Builder Functions](#builder-functions)). Adding a user or assigning an existing user to another host requires only a metadata change.

#### 1. Add the user's identity to `flake/data/users-meta.nix`

```nix
rhmet = {
  gitName = "Rhmet";
  gitEmail = "rhmet@example.com";
  defaultProfile = "desktop";
  hostOverrides = {};   # empty unless this user needs a different profile on a specific host

  isNormalUser = true;
  sshAuthorizedKeys = [ "ssh-ed25519 AAAA... rhmet" ];
  extraGroups = [ "networkmanager" ];
};
```

#### 2. Add the username to the target host(s) in `flake/data/hosts-meta.nix`

```nix
nixsun = mkHostMeta {
  ...
  homeUsers = [ "guest" "rhmet" ];
  systemUsers = [ "guest" "rhmet" ];
};
```

On the next rebuild, `mkHomeUsersForHost` and `mkSystemUsersForHost` generate the home-manager profile and NixOS account.

#### 3. (Only if genuinely needed) Add a per-combo extra module

If a user-host combination needs configuration beyond the shared profile (for example, GPU tools on one machine), create a module and reference it through `hostOverrides`:

```nix
# home/users/temhr-nixace.nix
{ ... }: {
  flake.homeModules.temhr-nixace-extra = { pkgs, ... }: {
    home.packages = with pkgs; [ nvtopPackages.nvidia cudatoolkit ];
    home.sessionVariables = { CUDA_VISIBLE_DEVICES = "0"; };
  };
}
```
```nix
# flake/data/users-meta.nix
temhr.hostOverrides.nixace = { extraModules = [ self.homeModules.temhr-nixace-extra ]; };
```

#### 4. Deploy

```bash
git add -A
nix flake check
nix eval .#nixosConfigurations.<hostname>.config.home-manager.users.<username>.home.packages
sudo nixos-rebuild switch --flake .#<hostname>
```

</details>


- ### <ins>Adding or Changing a Service</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

A service has **two parts in two repositories**: its generic *module* in snowbank and this fleet's *values and wiring* in nixlab. Start with [Where does a new thing go?](#the-three-repositories). For the full rules governing service modules, see snowbank's README; the steps here provide a quick path.

#### 1. Create the module in snowbank — `services/<service>/default.nix`

```nix
{ self, ... }: let snow = self.lib.snow; in {
  flake.nixosModules.servc--<service> = { config, lib, pkgs, ... }:
  let
    cfg = config.snow.services.<service>;
    inherit (snow.svc) mkServiceHardening mkFirewallPorts;
  in {
    options.snow.services.<service> = {
      enable = lib.mkEnableOption "<service>";
      port = lib.mkOption { type = lib.types.port; default = 8080; };       # neutral default; the fleet's value comes from policy/ports.nix
      listenAddress = lib.mkOption { type = lib.types.str; default = "127.0.0.1"; };
      dataDir = lib.mkOption { type = lib.types.str; default = "/var/lib/<service>"; };
      openFirewall = lib.mkOption { type = lib.types.bool; default = false; };
      extraUsers = lib.mkOption { type = lib.types.listOf lib.types.str; default = []; };   # policy adds the main user
      secretsEnvFile = lib.mkOption { type = lib.types.nullOr lib.types.path; default = null; };   # a path, never a secret
    };

    config = lib.mkIf cfg.enable {
      systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0770 <service> <service> -" ];
      systemd.services.<service> = {
        description = "<Service> daemon";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        serviceConfig = mkServiceHardening { writablePaths = [ cfg.dataDir ]; } // {
          ExecStart = "${pkgs.<service>}/bin/<service> --port ${toString cfg.port}";
          User = "<service>"; Group = "<service>";
          EnvironmentFile = lib.mkIf (cfg.secretsEnvFile != null) cfg.secretsEnvFile;
        };
      };
      users.users = lib.mkMerge ([ { <service> = { isSystemUser = true; group = "<service>"; }; } ]
        ++ map (u: { ${u}.extraGroups = [ "<service>" ]; }) cfg.extraUsers);
      users.groups.<service> = {};
      networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall (mkFirewallPorts {
        inherit (cfg) listenAddress; domain = null; servicePort = cfg.port;
      });
    };
  };
}
```
In snowbank, add `<service> = ["servc--<service>"];` to `groups` in `flake/ci/harness.nix`. Run `nix build .#checks.x86_64-linux.harness-<service>`, then commit, tag, and push the release. The module must not reference nixlab, read `specialArgs`, or import another service.

#### 2. Give it this fleet's values — `policy/`

```nix
# policy/ports.nix — add inside the mkMerge list
(lib.optionalAttrs (has "<service>") { snow.services.<service>.port = d 8080; })
# policy/users.nix needs no change: it adds the main user to every service that has `extraUsers`
```

#### 3. Use it in a host

```nix
# hosts/<hostname>.nix — modules = [...]:
self.nixosModules.servc--<service>       # arrives through the shim
self.nixosModules.nsops--<service>       # if it has secrets (see below)

# hosts/<hostname>.nix — config:
snow.services.<service> = {
  enable = true;
  openFirewall = true;
  dataDir = "/data/<service>";
  # port left unset — resolves via policy/ports.nix's mkDefault, or override here
  # with a plain assignment if this one host genuinely needs a different port.
};
```

#### 4. (Optional) Make it observable

Expose `/metrics` and configure a host scrape job through `snow.services.prometheus.extraScrapeConfigs`. If the service appears in the registry (`policy/_service-registry.nix` and the homepage's copy), its port is added to TCP probing automatically.

#### 5. Pin, validate and deploy

```bash
# develop against local checkouts (no tag needed yet):
export NIXFLAGS="--override-input snowbank path:$HOME/flakes/snowbank"
git add -A && nix flake check $NIXFLAGS
# release: tag snowbank, then change the tag in nixlab's flake.nix and `nix flake lock` (see "Working Across the Three Repositories")
sudo nixos-rebuild switch --flake .#<hostname>
```

**Changing an existing service.** Make the change in snowbank. A pure refactor must leave every host's `drvPath` unchanged. Renaming an option or module is a breaking change. Update snowbank and all corresponding references in nixlab — `snow.services.<name>` assignments in hosts, `policy/`, `sops/`, and `stacks/`, plus module names in `nsops--` and host import lists — **in the same nixlab commit**. Aliases are not used because declaring an option at the old path conflicts with the new declaration.

</details>

- ### <ins>Adding Secrets for a Service</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

#### 1. Create `sops/<service>.nix`

The common shape is one `mkNsops` call:
```nix
{ self, ... }: {
  flake.nixosModules.nsops--<service> = self.lib.mkNsops {
    service = "<service>";                   # option name under snow.services
    module = "servc--<service>";             # service module to import
    file = ./<service>.yaml;                 # co-located encrypted file (a path literal)
    secret = "<SERVICE>_ENV";                # sops secret name
    target = "secretsEnvFile";               # service option that receives the decrypted path
    restartUnits = [ "<service>.service" ];
    # format = "dotenv";                     # when the file is KEY=VALUE lines (see sops/observability-alertmanager.nix)
    # ownerOption = "webuiUser"; groupOption = "webuiGroup";   # when owner/group are not `user`/`group`
    # owner = "root";                        # or a literal
  };
}
```
If `mkNsops` does not support the required structure (for example, multiple secrets or an owner derived from another module), write the module explicitly. Import the service module, declare `options.snow.services.<service>.secretsFile`, then use `lib.mkIf cfg.enable` to declare each `sops.secrets.<KEY>` and pass its `.path` to the relevant service option.

#### 2. Create and encrypt the secrets file

```bash
sops sops/<service>.yaml
# write KEY=value lines, save — sops encrypts on write
```

#### 3. Import in the host

```nix
# hosts/<hostname>.nix — modules = [...]:
self.nixosModules.nsops--<service>
```

#### 4. Validate and deploy

```bash
git add -A
nix flake check
sudo nixos-rebuild switch --flake .#<hostname>
```

</details>

- ### <ins>Working Across the Three Repositories</ins>

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

Keep the three checkouts side by side, for example `~/flakes/{nixlab,snowbank,snowstack}`.

**Develop** — build nixlab against your local, uncommitted snowbank/snowstack:
```bash
export NIXFLAGS="--override-input snowbank path:$HOME/flakes/snowbank --override-input snowstack path:$HOME/flakes/snowstack"
nix flake check $NIXFLAGS
nix build .#nixosConfigurations.<host>.config.system.build.toplevel $NIXFLAGS
```
`NIXFLAGS` is available only in the terminal where it was exported. If a newly added module produces an error such as `attribute 'servc--x' missing`, the variable is likely unset. Do **not** pass `--override-input` to `nix flake lock`; doing so would record a local path.

**Release order** — publish dependencies before their consumers:
1. **snowbank**: `git tag vX.Y.Z && git push origin main vX.Y.Z` (module changes, harness green).
2. **snowstack** (if the stack changed or must follow snowbank): update its snowbank pin, `nix flake lock`, add a `## X.Y.Z` section to `stacks/observability/CHANGELOG.md` (no leading `v`), `nix flake check`, tag `vA.B.C`, push.
3. **nixlab**: in `flake.nix` set `…/snowbank/vX.Y.Z` and `…/snowstack/vA.B.C`, `nix flake lock`, confirm one snowbank revision in the lock, run the parity checks, canary, merge.

Never move or reuse a tag. Publish a new patch version to replace a bad release.

**Parity check** — refactors should not change a host's build output:
```bash
nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath    # before, on main
nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath    # after; identical = no change
```
For intentional changes, compare unit files, firewall ports, `systemd.timers`, `sops.secrets`, and users with `nix eval --json`. Review and explain every difference.

**Rollback** — run `git revert -m 1 <merge commit>` on `main` to restore the previous pins. The `pre-three-repo` tags remain as a last resort in nixlab and the archived observability repository.

</details>

---

## Acknowledgments

- [Misterio77](https://github.com/Misterio77/nix-starter-configs) — Base configuration structure
- [EmergentMind](https://www.youtube.com/@EmergentMind) — Educational video series
- [Vimjoyer](https://www.youtube.com/@vimjoyer) — Educational video series
- The NixOS community for extensive documentation and support
- Little, by little, by a lot: rewritten almost entirely with Claude


