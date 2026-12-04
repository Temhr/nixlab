# nixlab

Modular NixOS configuration for laptops, desktops, and homelab servers — built on the **Dendritic Pattern** with **flake-parts**, where every file self-registers its own output (including its own metadata and library functions). The reusable parts live in two sibling repositories — **[snowbank](https://github.com/Temhr/snowbank)** (service modules and shared helpers) and **[snowstack](https://github.com/Temhr/snowstack)** (stacks, today the observability stack) — which nixlab pins by tag. nixlab itself holds the *fleet*: hosts, hardware, users, secrets wiring, and the *policy* that says how the shared services are configured here.

New here? [Architecture at a Glance](#architecture-at-a-glance) is the one-minute version; [The Three Repositories](#the-three-repositories) says what lives where; [Core Concepts](#core-concepts) is the canonical explanation everything else links back to. Looking for monitoring? It is the observability stack in snowstack, built from services in snowbank; [Observability](#observability-snowstack--snowbank) explains how nixlab consumes it, and [Deployment & Automation](#deployment--automation) explains how changes reach the machines.

Adapted from [Misterio77's nix-starter-configs](https://github.com/Misterio77/nix-starter-configs), with inspiration from [EmergentMind](https://www.youtube.com/@EmergentMind), [Vimjoyer](https://www.youtube.com/@vimjoyer), and the NixOS community. Rewritten almost entirely with Claude.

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

Three independent metadata axes describe *what exists* (hardware, hosts, users). Three builder functions turn that metadata into *real configuration*. Every file that participates — metadata, builder, or module — registers its own output; there's no central list.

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

[Core Concepts](#core-concepts) explains the ideas this diagram assumes; [Architecture & Import Flow](#architecture--import-flow) walks the same picture file-by-file.

---
## The Three Repositories

Three repositories depend on each other in **one direction only**:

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

How the pieces meet inside nixlab:

| Piece | File(s) | What it does |
|---|---|---|
| **Shim** | `external/services.nix` | Re-exports every `servc--*` module of the pinned snowbank as `self.nixosModules.servc--*`, so a host file imports a service the same way whether it lives here or in snowbank |
| **Policy** | `policy/*.nix` (`systm--policy--*`) | Your values for shared services: default ports, the main user, host addresses, fleet timers, package choices. Each module sets an option **only if that service module is present on the host** (it checks `options`), so profiles can import them everywhere |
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

The four recurring ideas in this repo, explained once here — every other section links back instead of re-explaining.

### Self-Registering Modules

Every contributing file registers its own output, keyed by its own name. Only files nested inside underscored `_directories` are imported by relative path, and only by their owning module's entry file or by each other; everything else consumes a registered name (`self.nixosModules.*`, `self.lib.*`).

| Mechanism | How it works |
|---|---|
| **Discovery** | [import-tree](https://github.com/vic/import-tree) walks each top-level directory (`flake/`, `hosts/`, `home/`, ...) and evaluates every `.nix` file **except paths containing an `_`-prefixed segment**. Adding a file requires no edit anywhere else — see [Entry Point & Orchestration Files](#entry-point--orchestration-files). |
| **Registration** | Each file assigns into `flake.nixosModules.<name>`, `flake.homeModules.<name>`, or `flake.lib.<name>` — all declared as mergeable options (`lazyAttrsOf raw`, in `flake/schema/options.nix`), so [flake-parts](https://github.com/hercules-ci/flake-parts) deep-merges every contribution into one attrset. |
| **Consumption** | Other files reference results only by registered name (`self.nixosModules.foo`, `self.lib.bar`) — never by path. Since `self` resolves lazily, this works regardless of tree position or evaluation order — see [Self-Registration in Practice](#self-registration-in-practice). |
| **The contract** | Nothing is wired by path, so a file can move anywhere without breaking its dependents, as long as its registered name stays the same. |

This is one pattern, not two — it applies identically to config modules (`nixosModules`/`homeModules`) and to metadata/library functions (`flake.lib`).


### The Dendritic Pattern

Machines are assembled from capabilities rather than configured individually: **Features → Profiles → Hosts**, general to specific — *"which features does this machine require?"* Applies identically on the NixOS and home-manager sides.

1. **Feature Modules** — standalone services (snowbank `services/`, reached through the shim), secrets wiring (`sops/`), or modules grouped by shared behaviour (`hosts/common/{core,desktop,apps,automation,hardware}`, `home/common/{core,apps,shell}`)
2. **Policy, stacks & adapters** — `policy/` holds this fleet's values for the shared services; `stacks/` holds (a) *adapters*: thin modules that translate nixlab's facts (host metadata, the service registry, encrypted files) into the option surface of a **stack from snowstack** such as observability, and (b) *local stacks*: bundles of services that only make sense in this fleet (`agent-infra.nix`, unfinished)
3. **Profiles** — (`profile-base`, `profile-desktop`, `profile-nas`) role-appropriate bundles of Feature Modules, Policy and Stacks, mirrored across `hosts/common/` and `home/common/` — see [Module Naming & Profile Composition](#module-naming--profile-composition)
4. **Host / User manifest** — metadata in `flake/data/hosts-meta.nix` / `users-meta.nix` selecting profiles, plus a thin per-host file for genuinely unique selections — see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)
5. **Final outputs** — `nixosConfigurations.<hostname>` and `home-manager.users.<username>`, generated by the [Builder Functions](#builder-functions), with overlays/secrets/cross-host metadata wired in automatically

### Three-Axis Metadata: Hardware, Hosts & Users

Physical hardware, host identity, and user identity are three deliberately independent axes — none hardcoded into another. This lets any users mix and match across any hosts (e.g. `temhr` on `nixace`; `temhr`+`guest` on `nixvat`; `guest`+`rhmet` on `nixsun`), and lets one hardware profile (e.g. `workstation-nvidia`) back multiple machines, with no per-combo boilerplate.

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
`mkHardwareProfile "<machine>"` reads this metadata directly, keyed by the machine name passed in explicitly:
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

Generators turn metadata into config with zero per-combo files required by default:
```nix
mkHomeUsersForHost   = hostName: lib.genAttrs hostsMeta.${hostName}.homeUsers   (mkHomeUser hostName ...);
mkSystemUsersForHost = hostName: lib.genAttrs hostsMeta.${hostName}.systemUsers (mkSystemUser ...);
```
`nixlab.mainUser` is itself derived (`lib.mkDefault hostsMeta.<host>.primaryUser`), not hand-copied per host.

**Escape hatches** (real per-combo files) exist for genuine uniqueness, not as the default:
- `home/users/<username>-<hostname>.nix`, wired via `hostOverrides.<host>.extraModules`, when one user@host combo needs unique content (e.g. GPU tooling for `temhr` on `nixace`) — mirroring how sparse `hosts/nixzen.nix` and substantial `hosts/nixace.nix` coexist
- `hardwareMeta`'s per-entry `extraConfig` field, for a machine with a genuinely exotic boot requirement


### Builder Functions

Functions turn validated metadata into real `nixosConfigurations` / `home-manager.users`. They are defined in **one** file, `flake/builders/fleet.nix`, as `mkFleet`: a single function whose inputs (`hostsMeta`, `usersMeta`, `hardwareMeta`, `nixpkgsConfig`, `overlays`, flake `inputs`/`self`, and the common module lists) are all explicit, so nothing inside it reads `self.lib`. The registration at the bottom of the file passes nixlab's own data in and publishes the results under the same names as before. Described once here; the rest of this README just calls them by name.

| Function | Consumes | Does | Full detail |
|---|---|---|---|
| `mkHardwareProfile "<machine>"` | `hardwareMeta` | Machine name → filesystem layout + boot/initrd/kernel-module config | [Entry Point & Orchestration Files](#entry-point--orchestration-files) |
| `mkHost { name; modules; }` | `hostsMeta`, `overlays`, `nixpkgsConfig` | Assembles the final `nixosConfiguration`: nixpkgs, sops-nix, overlays, `hostMeta`; resolves architecture/channel | [Build Flows](#build-flows) |
| `mkHomeUsersForHost` / `mkHomeUser` | `hostsMeta`, `usersMeta` | One home-manager profile per user assigned to a host, resolving per-host overrides | [Build Flows](#build-flows) |
| `mkSystemUsersForHost` / `mkSystemUser` (+ `mkSystemGroupsForHost`, `mkSystemPolicyForHost`) | `hostsMeta`, `usersMeta` | One NixOS system account per user assigned to a host, its group, and the passwordless-account policy | [Build Flows](#build-flows) |
| `mkNsops { service; module; file; secret; target; restartUnits; … }` | — | Builds the repeated `nsops--<service>` secrets module (one secret → one service option) | [Secrets Management](#secrets-management) |

A username existing as a login account (`systemUsers`) and as a home-manager profile (`homeUsers`) are two independently-controlled facts, not one hardcoded assumption.

### Policy

`policy/` is where *this fleet's values* for shared services live. A service module in snowbank declares options with neutral defaults and knows nothing about nixlab; a policy module here sets the values. Policy modules are registered as `flake.nixosModules.systm--policy--<topic>` and imported once, from `hosts/common/profile-base.nix` (role-specific ones from `profile-desktop` / `profile-nas`).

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

**The guard.** Each policy module wraps assignments in `lib.optionalAttrs (lib.hasAttrByPath ["snow" "services" "<name>"] options)`. Not `lib.mkIf`: `mkIf` still keeps the attribute names, so assigning to an option that does not exist on that host would be an error; `optionalAttrs` drops them before the module system looks.

**Priorities.** Host files use plain assignments (priority 100) and always win. Policy uses `lib.mkDefault` (1000) or `lib.mkOverride 900` and only for scalars; lists that must merge (`extraUsers`, `access.expose`) are plain or `mkBefore`, because a priority-wrapped list *replaces* instead of merging.

---
## Architecture & Import Flow

**File organization conventions, at a glance:**

| Folder | Contains | Rule of thumb |
|---|---|---|
| `flake/data/` | Pure attrsets, nothing else | No functions, no `mkOption` — safe to read/diff without evaluating logic |
| `flake/schema/` | Option declarations + per-axis constructors (`mkMachineMeta`, `mkHostMeta`) | Validates/default-fills `data/` attrsets — a typo'd field gets a real error, not a silent failure |
| `flake/builders/` | `fleet.nix` (`mkFleet`: hosts, hardware, users) and `nsops.nix` (`mkNsops`) | Turns validated metadata into real configs — see [Builder Functions](#builder-functions) |
| `flake/ci/` | Dev-facing tooling (`checks.nix`, `apps.nix`, `packages.nix`, `observability-integration.nix`) | Plumbing for the repo, not part of what it *means* |
| `flake/pkgs.nix` | Source of truth for overlays and `nixpkgsConfig` | See [Entry Point & Orchestration Files](#entry-point--orchestration-files) |
| `external/`, `policy/` | The snowbank shim; this fleet's values for shared services | See [The Three Repositories](#the-three-repositories) and [Policy](#policy) |

Rule of thumb: "is it data, a type/constructor, a generator, a value for a shared service, or tooling?" answers where a new file goes.

### Entry Point & Orchestration Files

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

`flake.nix` is a pure delegation layer. [flake-parts](https://github.com/hercules-ci/flake-parts) structures outputs as composable modules; [import-tree](https://github.com/vic/import-tree) auto-discovers every `.nix` file per top-level directory (see [Self-Registering Modules](#self-registering-modules)). **Paths with an `_`-prefixed segment are skipped**, which is how helper files stay private to their owning module.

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

Inputs of note: `snowbank` and `snowstack` (pinned by tag), `hermes-agent` (`follows = "snowbank/hermes-agent"`), `sops-nix`, `home-manager`, several nixpkgs channels (`nixpkgs`, `nixpkgs-unstable`, and pinned variants used by overlays).

Every file under `flake/` — responsibility, output, and constraints — is covered file-by-file in [Top-Level Folder Reference → `flake/`](#flake--orchestration-metadata-constructors-generators-dev-tooling).

</details>

### Self-Registration in Practice

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

Both halves of self-registration (see [Self-Registering Modules](#self-registering-modules)) look identical whether the output is a NixOS module or shared `flake.lib` data — each file assigns directly into a mergeable option, and nothing else needs to know it exists.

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

Because `self` resolves lazily, builders can reference `self.lib.hostsMeta` before that attribute "arrives" from its own file — the same laziness that lets any module reference `self.nixosModules.*` regardless of load order.

**Other repositories register the same way.** snowbank registers `nixosModules.servc--*` and `lib.snow.*`; snowstack registers `nixosModules.stack--*` and a CI hook (`lib.observabilityHostChecks`). nixlab consumes them by name from the inputs, never by path: the shim re-exports snowbank's modules, the adapter imports `inputs.snowstack.nixosModules.*`, and `flake/ci/observability-integration.nix` calls `inputs.snowstack.lib.observabilityHostChecks` on real hosts.

</details>

### Module Naming & Profile Composition

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

All NixOS modules register under `flake.nixosModules`; all home-manager modules under `flake.homeModules`. The double-dash convention encodes a two-level hierarchy in a flat namespace — cross-file references always use `self.nixosModules.<prefix>--<name>`, never a path. Service modules from snowbank arrive through the shim and keep the `servc--` prefix.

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

**Profile compositions** — every `nixosConfiguration` and generated home-manager user composes from the same three-tier shape; `hardware/common/`, `hosts/common/`, `home/common/profile-*.nix` mirror each other structurally.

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

**Host build flow** — `hosts/<hostname>.nix` → `nixosConfigurations.<hostname>`:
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

**Home-manager build flow** — mirrors the host flow one layer down, per user:
```
hosts--core--home-manager-config (imported by hosts--profl--base)
  → home-manager.users = self.lib.mkHomeUsersForHost config.networking.hostName
    → for each username in hostsMeta.<hostname>.homeUsers:
      → self.lib.mkHomeUser { username; hostName; }
        → resolves usersMeta.<username>.hostOverrides.<hostName> or {} → profile, extraModules
        → imports: home--profl--base ++ (optional) home--profl--desktop ++ extraModules
        → sets home.username/homeDirectory/stateVersion, programs.git identity
```

NixOS system accounts follow the identical shape via `mkSystemUsersForHost` / `hostsMeta.<hostname>.systemUsers`, consumed by `hosts/common/core/-users.nix` — a username on a host as a login account and as a home-manager profile are two independently-controlled facts.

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

[sops-nix](https://github.com/Mic92/sops-nix), age-encrypted, one encrypted file per service under `sops/` (`.yaml`, or `.env` with `format = "dotenv"` when the consumer wants `KEY=VALUE` — Alertmanager). **No shared repository references a secrets manager**: snowbank services take file *paths* (`secretsEnvFile`, `environmentFile`, `credentialsFile`, …) and nixlab's `nsops--` modules provide them. Each `nsops--<service>`:
- imports the service module (`self.nixosModules.servc--<service>`) — structural dependency (the secret is meaningless without the service)
- declares `options.snow.services.<service>.secretsFile`, defaulting to the co-located encrypted file
- when the service is enabled, declares `sops.secrets.<KEY> = { sopsFile = …; owner = …; restartUnits = […]; };` — a service may have several keys (Grafana has an admin password and a `secret_key`)
- wires each decrypted path into the service's own option (`snow.services.<service>.secretsEnvFile = config.sops.secrets.<KEY>.path;`) — never reaches into `systemd.services.*` directly, never touches an unrelated option

Most files are one call of `self.lib.mkNsops` (`flake/builders/nsops.nix`): you pass the service name, the encrypted file, the secret name, the option to wire, and the units to restart; owner and group default to the service's own `user`/`group` options. Files with a different shape (several secrets, owner computed from another module) stay written out by hand and are listed in the helper's header comment.

`sops.age.keyFile` is set once, globally, in `hosts--core--sops` — never in an optional feature module, since every secret on every host depends on it.

A stack or adapter may *consume* a secret declared by an `nsops--` module it imports, but never declares secrets itself. The observability stack takes secrets the same way: `nsops--observability-alertmanager` and `-grafana` live in nixlab's `sops/` and are imported by the adapter; snowstack only has test stand-ins.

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

Every top-level folder answers one question: *what kind of thing does a file in here become?* Check the file requirements below before adding anything new — that's what keeps the [self-registering](#self-registering-modules) pattern honest.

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

Where a physical/logical machine becomes a bootable `nixosConfiguration` — host identity, profile selection, genuinely unique per-host config.

- **`hosts/<hostname>.nix`** — must call `self.lib.mkHost { name; modules; }`. The `hosts--<hostname>` module holds only feature toggles and truly host-unique config — never `nixlab.mainUser` or home-manager user lists (both derived from `hostsMeta`).
- **`common/core/`** — universal, non-toggleable, imported by every host via `hosts--profl--base`. Optional content belongs in `apps/` with a real `enable` option instead.
- **`common/apps/`, `common/desktop/`, `common/automation/`, `common/hardware/`** — toggleable/role-scoped modules with `lib.mkEnableOption`-style options, composed into profiles rather than imported directly.
- **`common/debug/`** — opt-in diagnostics only; never in any `profile-*.nix`.
- **`lib/_host-template.nix`** (top-level `lib/`) — reference only, never imported (`lib/` is not in the import-tree list).

### `home/` — home-manager user identity & composition

Mirrors `hosts/` one layer down — per-user, session-scoped instead of per-host, system-scoped.

- **`common/core/`** — universal, imported by every user via `home--profl--base`. Same "unconditional or it doesn't belong" rule.
- **`common/apps/`** — toggleable per-user preferences (browsers, terminals). A feature needing a system daemon (e.g. `virtualisation.libvirtd`) belongs in `hosts/`; only the per-user layer goes here.
- **`common/shell/`** — dotfile/shell-integration modules; reads directory contents (`builtins.readDir`) rather than hand-listing files where the set can grow (see `bash.nix`'s alias loading).
- **`users/`** — the per-combo escape hatch (see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)), wired via `hostOverrides.<host>.extraModules`.


### `modules/` — nixlab-only modules

Services no longer live here: every reusable service module is in **snowbank** (`services/<name>/`). What is left is genuinely this-fleet-only (`nixos/system/cachix.nix`, the binary caches). The service-module rules moved with the services — see snowbank's README for what belongs there.

### `external/` — the snowbank shim

One file, `external/services.nix`, filters the pinned snowbank's `nixosModules` to the `servc--*` names and re-registers them under nixlab's `self.nixosModules`. A name defined both here and in snowbank is a loud "defined multiple times" error — the intended safety net while moving code between the repositories.

### `policy/` — this fleet's values for shared services

See [Policy](#policy). A file here **sets options, never declares them**, never defines units, and guards every service it touches with `lib.hasAttrByPath ["snow" "services" "<name>"] options` (through `lib.optionalAttrs`, not `mkIf`). Imported from `profile-base` (role-specific ones from `profile-desktop`/`profile-nas`). Values are `lib.mkDefault` or `lib.mkOverride 900`; lists that must merge are assigned plainly.

### `stacks/` — adapters and local stacks

Stacks themselves (compositions of reusable services) live in **snowstack**. What stays here:

**An adapter** (`stack--<name>-nixlab`, today `observability-nixlab.nix`):
1. It is the **only** file in nixlab that imports the stack's modules (`inputs.snowstack.nixosModules.*`)
2. It only *translates*: host metadata, the service registry, `nixlab.mainUser` and the encrypted file paths become the stack's public options. No service logic, no duplicated wiring
3. Values that used to be an option default use `lib.mkDefault`; list options that must merge (`extraUsers`) are assigned plainly, because a `mkDefault` list is silently dropped as soon as a host sets its own
4. Fleet policy (what to enable, retention, exposure) stays in `policy/`, not the adapter

**A local stack** (`agent-infra.nix`, unfinished) follows the stack rules (imports two or more services, sets another service's options, no logic of its own) but depends on nixlab-only pieces, so it stays here; when it is rebuilt, decide whether it is a snowstack stack or a feature of the Hermes service.

### `sops/` — secrets

Secret material must never enter the Nix store; sops-nix decrypts at activation. The wiring from encrypted file to service option needs its own home, separate from both the service module and the secret content.

- **One `.nix` + one encrypted file (`.yaml`, or `.env` for dotenv format) per service**, named identically to the service (see [Secrets Management](#secrets-management)): usually a single `self.lib.mkNsops { … }` call.
- Global settings (`sops.age.keyFile`) belong in `hosts/common/core/`, never in an optional `sops/*.nix` module.

### `docs/`

- **`docs/wiki/`** — how-to notes.
- **`docs/migration/`** — records of how the repository was split: the extraction of observability, and the step-by-step runbook that created snowbank and snowstack.

### `overlays/`, `shells/`, `cachix/`, `pkgs/`, `lib/`, `bin/`

Self-contained, single-purpose flake outputs with no cross-folder dependencies and no shared naming convention.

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

Monitoring — Prometheus, Alertmanager, ntfy, Loki, Alloy, Grafana, exporters, a maintenance log, ~60 alerts with runbooks — is **not part of this repository**. The *services* are ordinary snowbank services (`snow.services.prometheus`, `.loki`, `.grafana`, `.alertmanager`, `.ntfy`, `.alloy`, `.host-exporters`, `.maintenance-log`, `.state-backup`); the *stack* that wires them together — datasources, scrape jobs, alert routing, the maintenance alerts, dashboards, runbooks — is `stacks/observability/` in **[Temhr/snowstack](https://github.com/Temhr/snowstack)**. nixlab pins both by tag and adds three things of its own: an adapter, secrets wiring, and policy.

```
 snowbank (services)               snowstack (stack)                          nixlab
 ───────────────────               ───────────────────────────────            ──────────────────────────────────────────────
 servc--prometheus, -loki, …  ◄──  stack--observability (aggregator)  ◄───    stacks/observability-nixlab.nix  (adapter: facts → options)
                                   lib.observabilityHostChecks        ◄───    flake/ci/observability-integration.nix  (CI on real hosts)
                                                                              policy/base.nix, policy/roles.nix  (fleet policy)
                                   (test stand-ins for secrets only)  ◄───    sops/observability-alertmanager.nix, -grafana.nix
```

**The adapter** (`stacks/observability-nixlab.nix`, module `stack--observability-nixlab`, imported by `hosts--profl--base`) only translates:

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
Services bind loopback unless they are in `access.expose` **and** an interface is named in `access.interfaces`; the firewall is then opened per interface. Policy values are plain assignments, so a host that sets the same option needs `lib.mkForce` — or sets the underlying service's option directly.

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
`<pinned-tag>` is the tag in `flake.nix`'s `inputs.snowstack.url`.

**Upgrading it**
1. Read `stacks/observability/CHANGELOG.md` in snowstack for the new tag (breaking changes are listed there), and snowbank's `CHANGELOG.md` if the services changed.
2. Change the tag in `flake.nix` (snowbank first if both moved), then `nix flake lock`. Check there is one snowbank revision: `jq '[.nodes|to_entries[]|select(.key|startswith("snowbank"))]|length' flake.lock` prints `1`.
3. `nix flake check`, then `nix run .#build-all`.
4. Deploy to **one** host first (see [Deployment & Automation](#deployment--automation) for how to keep the timers from interfering), run `mon-check`, soak, then merge.

**Adding things.** A host-specific scrape target: `snow.services.prometheus.extraScrapeConfigs`. A receiver: `snow.services.alertmanager.receivers`. A new alert, dashboard or runbook that is generic belongs in snowstack (`stacks/observability/docs/development/extending.md` is the guide); anything specific to this fleet stays here, in policy or a host file.

**Where it came from.** The stack first lived in this repo, then in its own `observability` repository, and now in snowstack with its services in snowbank; `docs/migration/` records each move.

</details>

---

## Deployment & Automation

<details>
<summary><i>(click to expand)</i></summary>
<p></p>

Hosts converge from GitHub on timers. The module is the **`fleet-gitops` service from snowbank** (`snow.services.fleet-gitops`); this fleet's values come from `policy/fleet.nix`, and `hosts--profl--base` imports both, so **every host runs all three**:

| Timer / unit | Schedule | What it does |
|---|---|---|
| `nixos-upgrade` | 02:00 + up to 30 min | `system.autoUpgrade` from **`github:Temhr/nixlab`** (i.e. `main`), `operation = "boot"`, **`allowReboot = true`**, `--no-write-lock-file` |
| `flake-update` | 23:40 + up to 1 h | in `~/nixlab`: `git pull --rebase`, **`nix flake update` (all inputs)**, commit `flake.lock` if it changed, `git push` |
| `fleet-gitops-pull` | 1 min after boot, then hourly | `git pull --rebase` in `~/nixlab` |

Fleet-specific automation that is *not* part of the service stays in `hosts/common/automation/` (`-nix-gc`, `-backup-home`, `-ping-watchdog`, phone-media backup).

What follows from that:
- **Merging to `main` rolls out to every host the same night, with a reboot.** Plan for it; there is no staged rollout unless you create one.
- **A pinned tag survives `nix flake update`** (it re-resolves the same tag). A lock edited with `--override-input` does **not**: change the `url` in `flake.nix` instead. Never commit a lock that contains a `path:` snowbank or snowstack.
- **Never leave a feature branch checked out in a host's `~/nixlab`.** The timers will rebase it, update every input on it, and try to push.
- **To try a branch on one host (the canary)**, put this on the branch only — it turns all three timers off without `mkForce`:
  ```nix
  # hosts/<canary>.nix, on the branch only — never merge
  snow.services.fleet-gitops.pause = true;
  ```
  then, on that host: `sudo systemctl stop fleet-gitops-pull.timer flake-update.timer nixos-upgrade.timer`, `git fetch && git switch <branch>`, `sudo nixos-rebuild switch --flake .#$(hostname)`, run `mon-check`, and afterwards switch back to `main` and rebuild (that turns the timers back on). The branch must pin **tagged** snowbank/snowstack versions, because the host builds from GitHub, not from your workstation.
- **Comparing two builds across midnight** also compares whatever `flake-update` pushed in between (nixpkgs moves). For parity checks, evaluate both sides from the same commit's lock.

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

A "host" (network identity, users, services — `hostsMeta`) and a "machine" (physical hardware — `hardwareMeta`) are independent concerns (see [Three-Axis Metadata](#three-axis-metadata-hardware-hosts--users)); a new physical box needs both, and an existing machine can be reinstalled under a new hostname without redoing its hardware facts.

#### 1. Capture the machine's hardware facts once, add to `flake/data/hardware-meta.nix`

Boot the installer on the physical machine and run (non-destructive):
```bash
nixos-generate-config --show-hardware-config
```
Transcribe only genuinely machine-specific facts — everything else is either a fleet-wide default or already standardized by partition labels:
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

No raw `hardware-configuration.nix` is pasted anywhere — `mkHardwareProfile` reads the metadata above, keyed by the explicit string passed in:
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

Home-manager users are **generated**, not hand-written per host (see [Builder Functions](#builder-functions)). Adding a user, or an existing user to a new host, is a metadata change only.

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

`mkHomeUsersForHost` and `mkSystemUsersForHost` generate both the home-manager profile and the NixOS account automatically on the next rebuild.

#### 3. (Only if genuinely needed) Add a per-combo extra module

If one user@host combination needs unique content beyond the shared profile (e.g. GPU tooling for one machine), create a real file and wire it through `hostOverrides`:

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

A service is **two things in two places**: the *module* (generic, in snowbank) and the *values and wiring* (this fleet, in nixlab). Start with [Where does a new thing go?](#the-three-repositories). The module rules (what may and may not appear in a service) are in snowbank's README; this is the short path.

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
Then, in snowbank: add `<service> = ["servc--<service>"];` to `groups` in `flake/ci/harness.nix`, run `nix build .#checks.x86_64-linux.harness-<service>`, commit, tag a new version, push. The module must not mention `nixlab`, read `specialArgs`, or import another service.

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

Expose `/metrics` and add a scrape job on the host with `snow.services.prometheus.extraScrapeConfigs`. A TCP probe for the service port is added automatically if the service is in the registry (`policy/_service-registry.nix` and the homepage's own copy).

#### 5. Pin, validate and deploy

```bash
# develop against local checkouts (no tag needed yet):
export NIXFLAGS="--override-input snowbank path:$HOME/flakes/snowbank"
git add -A && nix flake check $NIXFLAGS
# release: tag snowbank, then change the tag in nixlab's flake.nix and `nix flake lock` (see "Working Across the Three Repositories")
sudo nixos-rebuild switch --flake .#<hostname>
```

**Changing an existing service.** Edit it in snowbank; a pure refactor must leave every host's `drvPath` unchanged. Renaming an option or module is a breaking change: update snowbank, every `snow.services.<name>` use in nixlab (hosts, `policy/`, `sops/`, `stacks/`), and the module name in `nsops--`/host import lists **in the same nixlab commit** — a module that declares an option under an old path conflicts with any alias, so aliases are not used.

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
For a shape `mkNsops` does not cover (several secrets, an owner computed from another module) write the module out: import the service module, declare `options.snow.services.<service>.secretsFile`, and under `lib.mkIf cfg.enable` declare each `sops.secrets.<KEY>` and wire its `.path` into the service's option.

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

Checkouts live side by side (for example `~/flakes/{nixlab,snowbank,snowstack}`).

**Develop** — build nixlab against your local, uncommitted snowbank/snowstack:
```bash
export NIXFLAGS="--override-input snowbank path:$HOME/flakes/snowbank --override-input snowstack path:$HOME/flakes/snowstack"
nix flake check $NIXFLAGS
nix build .#nixosConfigurations.<host>.config.system.build.toplevel $NIXFLAGS
```
`NIXFLAGS` exists only in the terminal where you exported it; an error like `attribute 'servc--x' missing` for a module you just wrote almost always means it is unset. Do **not** pass `--override-input` to `nix flake lock` — that would record a local path.

**Release order** — dependencies first:
1. **snowbank**: `git tag vX.Y.Z && git push origin main vX.Y.Z` (module changes, harness green).
2. **snowstack** (if the stack changed or must follow snowbank): update its snowbank pin, `nix flake lock`, add a `## X.Y.Z` section to `stacks/observability/CHANGELOG.md` (no leading `v`), `nix flake check`, tag `vA.B.C`, push.
3. **nixlab**: in `flake.nix` set `…/snowbank/vX.Y.Z` and `…/snowstack/vA.B.C`, `nix flake lock`, confirm one snowbank revision in the lock, run the parity checks, canary, merge.

Never move or re-use a tag; a bad release gets a new patch version.

**Parity check** — a refactor must not change what a host builds:
```bash
nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath    # before, on main
nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath    # after; identical = no change
```
For changes that are *meant* to alter things, compare unit files, firewall ports, `systemd.timers`, `sops.secrets` and users (`nix eval --json` on those attributes) and explain every difference.

**Rollback** — `git revert -m 1 <merge commit>` on `main` restores the previous pins; the last-resort tags `pre-three-repo` exist in nixlab and the archived observability repository.

</details>

---

## Acknowledgments

- [Misterio77](https://github.com/Misterio77/nix-starter-configs) — Base configuration structure
- [EmergentMind](https://www.youtube.com/@EmergentMind) — Educational video series
- [Vimjoyer](https://www.youtube.com/@vimjoyer) — Educational video series
- The NixOS community for extensive documentation and support
- Little, by little, by a lot: rewritten almost entirely with Claude


