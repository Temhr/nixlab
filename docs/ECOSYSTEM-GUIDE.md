# The nixlab / snowstack / snowbank Ecosystem: Maintenance, Extension and Module-Building Guide
 
**Purpose.** This document is self-contained. It is written so that a person *or an LLM* with **no access to the code** can check, maintain, extend and build modules for three related Nix flake repositories without further information. Where a fact cannot be known from here (an option's exact default, a file's current contents), the guide says how to obtain it with one command.
 
**How to use it with an LLM.** Paste this whole file as context, then state the task ("add a service X", "add an alert Y", "why does this check fail?"). Ask the LLM to (1) name the repository and files it will change, (2) list the commands it will run to verify, (3) show complete file contents or exact edits, never fragments with "…". Section 12 has a prompt preamble you can reuse.
 
---
 
## 0. Contents
 
1. The ecosystem in one page
2. Facts and inventory
3. Conventions every change must follow
4. Repository: **snowbank** (services)
5. Repository: **snowstack** (stacks; the observability stack)
6. Repository: **nixlab** (the fleet)
7. Cross-repository mechanics: pins, overrides, releases, rollout
8. The verification toolkit (how to prove a change is safe)
9. Recipes (step by step)
10. Templates (complete code)
11. Troubleshooting catalogue
12. Prompt preamble, checklists, known debts
 
---
 
## 1. The ecosystem in one page
 
```
   nixlab  ───pins by tag───►  snowstack  ───pins by tag───►  snowbank  ───►  nixpkgs
  (the fleet: 7 hosts)           (stacks)                  (services + helpers)
```
 
| Repository | One-line role | Owns | Must never contain |
|---|---|---|---|
| **snowbank** | Reusable service modules and shared helpers | `services/<name>/` (module `servc--<name>`, options `snow.services.<name>`), `core/` (`snow.svc` helpers), a test harness | the word `nixlab`, `specialArgs`/`config.nixlab.*` reads, host metadata, secrets managers (paths only), one service importing/configuring another, consumer overlays assumptions |
| **snowstack** | Stacks: services wired together behind one switch | `stacks/<id>/` (module `stack--<id>`, aggregator option `services.<id>.*`), domain content (alert rules, runbooks, checklists), the stack's tests | the word `nixlab`, host metadata, secrets-manager modules (only test stand-ins), service logic, port numbers |
| **nixlab** | One fleet of NixOS machines | hosts, hardware, users, home-manager, secrets wiring (`sops/`), **policy** (`policy/`), adapters (`stacks/`), overlays | — (it may know everything below it) |
 
**Direction of dependency is one-way.** A lower repository never refers to a higher one. Checks enforce this by grepping for fleet names.
 
**The division of labour.** A *service* knows how to run one program with neutral defaults. A *stack* knows how several services fit together and ships the content that makes the combination meaningful. The *fleet* knows which machines exist, who uses them, where secrets are, and which values to use (ports, paths, users, packages).
 
**Core idioms** (used everywhere):
- **Self-registering files** (flake-parts + import-tree): every file assigns its own output (`flake.nixosModules.<name> = …`, `flake.lib.<name> = …`); no central list. Paths containing an `_`-prefixed segment are *not* evaluated (private helpers, tests).
- **Flakes see only git-tracked files**: `git add` new files before any `nix` command.
- **Secrets are file paths** in service options; the fleet wires them (sops-nix) in `sops/`.
- **Policy modules set values, never declare options**, and guard every service they touch with an `options` check.
- **Parity as proof**: a refactor must leave every host's `toplevel.drvPath` unchanged.
 
---
 
## 2. Facts and inventory
 
- **GitHub owner:** `Temhr`. Repos: `Temhr/nixlab`, `Temhr/snowstack`, `Temhr/snowbank` (archived predecessor of snowstack: `Temhr/observability`). Local checkouts conventionally under `~/flakes/{nixlab,snowbank,snowstack}`.
- **Nix:** flakes, `nixos-26.05` (stable), `nixos-unstable`, `x86_64-linux` only. Formatter: `alejandra` (`nix fmt`). Pre-commit hooks: alejandra, deadnix, merge-conflict and large-file guards.
- **Hosts (7):** `nixace`, `nixnas1`, `nixnas2`, `nixsun`, `nixtop`, `nixvat`, `nixzen`. Roles: NAS hosts (`nixnas1`, `nixnas2`) vs desktop/laptop hosts. Main user: `temhr`. Metadata lives in `nixlab/flake/data/{hosts,users,hardware}-meta.nix`.
- **Service catalogue (snowbank `snow.services.<name>`):** bookstack, comfyui (+ extensions/models companions), glance, hermes, home-assistant, homepage, matrix, node-red, ollama, syncthing, waydroid, wifi-hotspot, wiki-js, zola, fleet-gitops, prometheus, alertmanager, loki, alloy, grafana, ntfy, host-exporters, maintenance-log, state-backup. Authoritative options: read `services/<name>/default.nix`, or `nix eval .#nixosModules.servc--<name>`.
- **Observability defaults:** Prometheus 9090, Alertmanager 9093, Grafana 3101, Loki 3100 (gRPC 9096), ntfy 2586, Alloy 12345, node exporter 9100, smartctl 9633, blackbox 9115.
- **Fleet default ports** (policy, `lib.mkDefault`): node-red 1880, homepage 3000, wiki-js 3001, zola 3003, glance 3004, ollama webui 3007 / api 11434, bookstack 6875, home-assistant 8123, comfyui 8188, syncthing GUI 8384, hermes dashboard 9119.
- **Versions:** each repo is tagged `vMAJOR.MINOR.PATCH`; pre-1.0 (a minor may break). snowstack also carries imported history tags `observability-v0.x.y` (not releases). Look up the latest with `git tag --sort=-v:refname | head`.
- **Rollout:** hosts run three timers from the `fleet-gitops` service. `nixos-upgrade` (02:00 + ≤30 min, `operation = "boot"`, reboots), `flake-update` (23:40 + ≤1 h: `git pull --rebase`, `nix flake update` of **all** inputs, commit and push `flake.lock`), `fleet-gitops-pull` (1 min after boot, then hourly). **A merge to `nixlab` `main` reaches every host the same night, with a reboot.**
 
---
 
## 3. Conventions every change must follow
 
### 3.1 Naming
 
| Item | Convention |
|---|---|
| NixOS module names (`flake.nixosModules.<name>`) | `<prefix>--<name>`; prefixes: `hardw--` (machine hardware), `hosts--` (NixOS host layer: `hosts--<hostname>`, `hosts--profl--*`, `hosts--core--*`, `hosts--deskt--*`, `hosts--apps--*`, `hosts--autom--*`), `home--` (home-manager modules in `flake.homeModules`), `nsops--<service>` (secrets wiring, nixlab), `servc--<name>` (**service**, snowbank), `stack--<id>` (stack or adapter), `systm--` (cross-cutting nixlab modules, notably `systm--policy--<topic>`) |
| Service option namespace | `snow.services.<name>` (hyphenated names: `home-assistant`, `node-red`, `wiki-js`, `wifi-hotspot`, `host-exporters`, `maintenance-log`, `state-backup`) |
| Stack option namespace | `services.<id>` (observability: `services.observability`) |
| Systemd units / users / state | defaults `/var/lib/<name>`, user and group named after the service; unit names are **public API**: never rename casually |
| Assertion/message prefix | `[snow.services.<name>]` |
| Versions | `vMAJOR.MINOR.PATCH`; CHANGELOG heading `## MAJOR.MINOR.PATCH` (no `v`) |
| Branches | `three-repo/<topic>` or `<topic>`; canary branch never merged |
 
### 3.2 Module-system rules that bite in this codebase
 
1. **`mkIf` vs `optionalAttrs`.** `lib.mkIf cond { a.b = 1; }` keeps the attribute names, so assigning to an option that does not exist is still an error even when `cond` is false. To assign to an option that exists only on some hosts, use `lib.optionalAttrs (lib.hasAttrByPath ["snow" "services" "<name>"] options) { … }` with `options` from the module arguments.
2. **Priorities.** Host files use plain assignment (100) and always win. Fleet policy uses `lib.mkDefault` (1000) or `lib.mkOverride 900` and only for scalars. **Lists that must merge** (`extraUsers`, `access.expose`) are assigned plainly (or `lib.mkBefore`): a priority-wrapped list *replaces* instead of merging. `lib.mkForce` only when two plain values collide.
3. **Never rename an option under an alias.** `lib.mkRenamedOptionModule` forwards one option, not a namespace, and a module that declares an option under an aliased path conflicts with the alias. Renames in this ecosystem are done everywhere in one coordinated change (see recipe R11).
4. **Option defaults vs `mkDefault`.** A module default has priority 1500; `mkDefault` is 1000, so a policy `mkDefault` beats a module default and loses to a host assignment.
5. **`keyed`.** A module wrapped in `snow.keyed "<key>" module` can be imported twice without a duplicate-declaration error; keep existing key strings unchanged.
6. **Unnamed `self`.** In flake-parts files `self` is the flake; in NixOS modules, `self` is only available if passed in `specialArgs` (nixlab passes `self`, `inputs`, `allHosts`, `hostMeta`, `flakePath`, `nixpkgsSource`, `self'`). **snowbank and snowstack modules must not read specialArgs.**
 
### 3.3 Style
 
- Run `nix fmt` (alejandra). Prefer `lib.mkEnableOption`, typed `mkOption`s with `description`, `lib.mkIf cfg.enable` for all config, assertions with prefixed messages.
- Every `serviceConfig` is built from `snow.svc.mkServiceHardening { … } // { … }`.
- New services expose `extraUsers`, a `dataDir` default `/var/lib/<name>`, loopback `listenAddress`, `openFirewall = false`, and **paths** (not secrets) for credentials.
- Commit messages: imperative, scoped (`services: add node-red`, `policy: …`). One kind of change per commit: either *relocate* code or *change behaviour*, never both.
 
---
 
## 4. Repository: snowbank
 
### 4.1 Layout
```
snowbank/
├── flake.nix                 # inputs: nixpkgs, flake-parts, import-tree, hermes-agent (url …/hermes-agent/v2026.8.3, pinned tag)
├── core/
│   ├── options.nix           # options.flake.lib = lazyAttrsOf (lazyAttrsOf raw)  (so many files can add flake.lib.snow.*)
│   ├── svc.nix               # flake.lib.snow.svc = { helpers… }
│   └── keyed.nix             # flake.lib.snow.keyed = key: module: { inherit key; imports = [ module ]; }
├── services/<name>/default.nix  (+ _internals/, assets)
├── flake/ci/harness.nix      # one check per `groups` entry
├── docs/service-module-template.md, docs/architecture/decisions/
└── CHANGELOG.md
```
`flake.nix` imports `core`, `services`, `flake` through `import-tree`.
 
### 4.2 Registered outputs
- `nixosModules.servc--<name>` for each service (comfyui additionally `servc--comfyui-extensions`, `servc--comfyui-models`).
- `lib.snow.svc.*`, `lib.snow.keyed`, and a few pure values used by CI: `lib.snow.alloyRendered`, `lokiRendered`, `grafanaDashboards`, `prometheusRendered`, `maintenanceLoggerScript`.
- `checks.x86_64-linux.harness-<group>`.
 
### 4.3 Helper library `snow.svc` (exact signatures)
```
mkServiceHardening { writablePaths ? []; allowNetwork ? true; allowUnixSockets ? true;
                     allowDevices ? false; allowJIT ? false; extraHardening ? false; }   -> serviceConfig attrs
mkNginxVirtualHost { domain; listenAddress; port; enableSSL; extraConfig ? ""; proxyWebsockets ? true; }
mkFirewallPorts    { domain; listenAddress; servicePort; extraPorts ? []; }               -> [ ports ]
mkSslAssertion     { enableSSL; domain; moduleName; }                                     -> { assertion; message; }
mkDataDirPermissionsService { pkgs; dataDir; user; group; requiredBy ? []; }              -> systemd.services.<n> body
mkWalSelfHeal      { pkgs; unit; walDir; user; group; errorPattern ?; keep ? 2; cooldownSeconds ? 3600; }
```
`allowDevices = true` relaxes kernel protections (GPU/hardware); `allowJIT = true` for JIT runtimes (Node, CUDA, Alloy); `extraHardening = true` adds the strict set (empty capability set, `ProtectProc=invisible`, `UMask=0077`…).
 
### 4.4 Service rules (the contract)
1. One namespace `options.snow.services.<name>.*`; companions of the same service may share it.
2. Never set another service's options; never import another service module. (Wiring is a stack's job.)
3. No `nixlab`, no `config.nixlab.*`, no `specialArgs` reads (`allHosts`, `hostMeta`): take typed options (e.g. glance/homepage `hosts` = attrsOf `{ address }`, homepage `selfAddress`).
4. No secrets manager: options like `secretsEnvFile`, `environmentFile`, `credentialsFile` are **paths**.
5. Neutral defaults: `/var/lib/<name>`, loopback, closed firewall, no pinned uid.
6. No assumption that consumer overlays/pins exist; use `pkgs.<stock>` or a `package` option (comfyui requires `package` when enabled; ollama's `package` overrides the automatic choice).
7. Everything under `lib.mkIf cfg.enable`; options described; assertions prefixed.
8. Escape hatches for stacks are options (`extraScrapeConfigs`, `receivers`, `ruleGroups`, `checklist`, …), never edits of `systemd.services.*` from outside.
9. Boundary check: `grep -rniE 'nixlab|specialArgs|allHosts|hostMeta|config\.nixlab' services/` prints nothing.
 
### 4.5 Notable services (facts for reasoning)
- **fleet-gitops**: options `enable`, `pause`, `repo` (flake ref), `channel` (nullOr), `user`, `checkout`, `remoteUrl`, `sshKeyFile`, `upgrade.{enable,operation,schedule,randomDelay,reboot,flags}`, `update.{enable,schedule,randomDelay,push}`, `pull.{enable,bootDelay,interval,unitName,description,timerDescription}`. Units: `nixos-upgrade` (via `system.autoUpgrade`), `flake-update`, `<pull.unitName>`. `pause = true` removes all three with a plain `mkIf`.
- **prometheus**: renders config and rules; alert rules arrive via `ruleGroups` (list of rule groups) from the consumer/stack; options `nodeExporterPort`, `maintenance.{enable,expectedMounts,textfileDir,alerts.features,exporters.*}`, `extraScrapeConfigs`, retention/scrape settings. It no longer imports or configures `host-exporters`.
- **state-backup**: `unitName` (default `state-backup`) and `description` exist so a consumer keeps an existing unit name (the observability stack sets `observability-backup`).
- **maintenance-log**: `checklist` = list of `{ code; name; hint; }` (default `[]`).
- **ollama**: `acceleration` = `cpu` or the CUDA label (a GPU-named value kept for compatibility); `package` overrides; Open WebUI uses stock `pkgs.open-webui`.
- **hermes**: wraps `inputs.hermes-agent.nixosModules.default` (snowbank's only extra input; consumers `follows` it).
 
### 4.6 Test harness
`flake/ci/harness.nix` has `groups = { <key> = [ "servc--<name>" … ]; };` and creates `checks.<system>.harness-<key>`: a bare `nixosSystem` (no overlays, no specialArgs, `allowUnfree`, tmpfs root) importing exactly those modules with the service **disabled**. It proves the module builds alone. Run one: `nix build .#checks.x86_64-linux.harness-<name> --no-link`.
 
---
 
## 5. Repository: snowstack
 
### 5.1 What a stack is (rules)
1. Imports ≥2 snowbank services (`inputs.snowbank.nixosModules.servc--<name>`) and sets their options to make them work together.
2. Registers `nixosModules.stack--<id>`; exposes `options.services.<id>` with an `enable` and a small surface; importing starts nothing.
3. Tunables `lib.mkDefault`; wiring (datasources, scrape jobs, receivers) plain and additive; no `mkForce`; **never writes port numbers** (reads the services' resolved values).
4. No service logic; **domain content allowed** (alert rules, dashboards, runbooks, checklists) fed to services through their options.
5. No `nixlab`; no secrets-manager modules (test stand-ins only); stacks don't import stacks.
6. Fleet facts arrive through a consumer-written adapter.
 
### 5.2 Layout
```
snowstack/
├── flake.nix                  # inputs: nixpkgs, nixpkgs-unstable, flake-parts, import-tree, pre-commit-hooks,
│                              #         sops-nix (tests only), snowbank (tag). import-tree lines per stack folder.
└── stacks/observability/
    ├── README.md  CHANGELOG.md
    ├── flake/                 # flake-parts modules: schema/options.nix (flake.lib option), lib-compat.nix,
    │   └── ci/                #   checks, apps, packages, _harness (3 test hosts), _golden, _tests
    ├── stacks/                # observability.nix (the stack), default.nix (nixosModules.default)
    ├── maintenance/           # alerts.nix, exporters.nix, checklist.nix (plain functions/data, not flake modules)
    ├── bin/                   # mon-check, mon-snapshot, mon-unitdiff scripts
    ├── docs/                  # architecture, public-api, runbooks/<Alert>.md, operations, development, reference/options.md
    └── examples/minimal/
```
 
### 5.3 The observability stack
- **Public surface** `services.observability`: `enable`, `access.{interfaces,expose}`, `publicHost`, `dataDir` (default `/data`), `openFirewall`, `probes.{gateway,icmpTargets,tcpTargets}`, `notifications.{ntfyAuth.enable,ntfyAuth.environmentFile?,topics.<name>.matchers,ntfyTopic}`, `prometheus.{scrapeInterval,retention,retentionSize,maintenance.*,enableNodeExporter,…}`, `loki.{retention,maintenance.enable}`, `integrations.{traefik,nvidia,…}`, pass-through settings for each service.
- **Wiring it does:** imports the snowbank services; sets datasources, scrape jobs, Alertmanager routes to ntfy topics, per-interface firewall rules for exposed services, uid pins (`loki 740`, `grafana 742`, `prometheus 743`, `ntfy 744`) as `mkDefault`, `snow.services.host-exporters` settings, and — from `maintenance/` — `snow.services.prometheus.ruleGroups`, maintenance exporters via `systemd.services`/`services.prometheus.exporters`, `snow.services.maintenance-log.checklist`, `snow.services.state-backup` with `unitName = "observability-backup"`.
- **Outputs:** `nixosModules.{default,stack--observability}`, `lib.observabilityHostChecks` (consumer CI hook), `lib.{prometheusRendered,lokiRendered,alloyRendered,grafanaDashboards,prometheusMaintenanceAlerts,maintenanceLoggerScript}` (re-exports for CI), `packages.fingerprint`, `apps.{mon-check,mon-snapshot,mon-unitdiff}`, `checks.*` (rendered configs via promtool/amtool/loki verify/alloy fmt, rule unit tests, runbook coverage for every alert, dashboard lint, shellcheck, port defaults, double-import, options-doc freshness, docs links, golden domain effects, no-consumer-names scan), `packages.vm-smoke` (needs KVM).
- **Alerts:** ~60 Prometheus alerts + 4 Loki-ruler alerts; each needs `docs/runbooks/<Alert>.md`, a rule test and, if it depends on an optional exporter, a `requires` gate.
 
### 5.4 Adding a stack (outline; full recipe R8)
New folder `stacks/<id>/`, module `flake.nixosModules.stack--<id>`, options `services.<id>`, wiring with `mkDefault`/plain, README + CHANGELOG, tests, add `import-tree` lines in `flake.nix`, prefix outputs with the id when a second stack exists.
 
---
 
## 6. Repository: nixlab
 
### 6.1 Layout
```
nixlab/
├── flake.nix                 # pins snowbank/<tag>, snowstack/<tag> (snowstack.inputs.snowbank.follows = "snowbank"),
│                             # hermes-agent.follows = "snowbank/hermes-agent"; import-tree over every folder below
├── flake/{data,schema,builders,ci}/ + pkgs.nix
│   ├── data/                 # hosts-meta.nix, users-meta.nix, hardware-meta.nix  (pure attrsets via mk*Meta)
│   ├── schema/               # options.nix (flake.lib / flake.homeModules mergeable), hardware.nix, hosts.nix
│   ├── builders/             # fleet.nix (mkFleet → mkHost, mkHardwareProfile, user builders), nsops.nix (mkNsops)
│   └── ci/                   # checks.nix, apps.nix (build-all), packages.nix, observability-integration.nix
├── external/services.nix     # shim: re-exports snowbank's servc--* as self.nixosModules.servc--*
├── policy/                   # systm--policy--* modules + registry.nix/_service-registry.nix
├── hardware/  hosts/  home/  # hardw--*, hosts--*, home--* modules; hosts/common/{core,desktop,apps,automation,hardware,profile-*.nix}
├── modules/nixos/system/cachix.nix   # nixlab-only modules left
├── stacks/                   # observability.nix (adapter), agent-infra.nix (local, unfinished)
├── sops/                     # nsops--* wiring + encrypted files (<service>.yaml|.env)
├── overlays/ shells/ cachix/ pkgs/ lib/ bin/ docs/
```
 
### 6.2 Data → builders → configurations
`flake/data/*-meta.nix` hold pure attrsets (`hostsMeta`, `usersMeta`, `hardwareMeta`) built through schema constructors that validate fields. `mkFleet` (in `flake/builders/fleet.nix`) takes all of that explicitly and publishes `mkHost`, `mkHardwareProfile`, `mkHomeUser(sForHost)`, `mkSystemUser(sForHost)`, `mkSystemGroupsForHost`, `mkSystemPolicyForHost`. A host file registers both its `nixosConfiguration` and a `hosts--<hostname>` module:
 
```nix
# hosts/<hostname>.nix
{ self, ... }: {
  flake.nixosConfigurations.<hostname> = self.lib.mkHost {
    name = "<hostname>";
    modules = [
      self.nixosModules.hardw--<machine>
      self.nixosModules.hosts--<hostname>
      self.nixosModules.hosts--profl--base
      self.nixosModules.hosts--profl--desktop          # or --nas
      self.nixosModules.servc--<service>               # from snowbank (shim)
      self.nixosModules.nsops--<service>               # secrets wiring, if any
    ];
  };
  flake.nixosModules.hosts--<hostname> = { ... }: {
    snow.services.<service> = { enable = true; openFirewall = true; dataDir = "/data/<service>"; };
  };
}
```
`mkHost` injects `specialArgs { inherit inputs self; flakePath; allHosts; hostMeta; nixpkgsSource; self' }` — available **only to nixlab modules**. Hostname, host id, home-manager users, system accounts and the main user are derived from metadata, never hand-set in host files.
 
### 6.3 Profiles
`hosts--profl--base` (every host): boot/network/nix/ssh/sops basics, **all policy modules**, `servc--fleet-gitops`, the homepage service, the observability adapter (and `services.observability.enable = true` via policy), home-manager wiring, fleet automation (`hosts--autom--*`: nix-gc, backup-home, ping-watchdog…). `hosts--profl--desktop` / `--nas` add role bundles and the role policy (`systm--policy--desktop` / `--nas`). `home--profl--base` / `--desktop` for users.
 
### 6.4 Policy modules (`policy/`)
| Module | Sets |
|---|---|
| `systm--policy--ports` | default ports for each service (`mkDefault`) |
| `systm--policy--users` | `extraUsers = mkBefore [ nixlab.mainUser ]` on every service that has it; syncthing `extraGroups` default |
| `systm--policy--hostdata` | `snow.services.{glance,homepage}.hosts` from `allHosts`; homepage `selfAddress`; bookstack `appURL` default (`hostMeta.address`) |
| `systm--policy--fleet` | `snow.services.fleet-gitops.*` (repo `github:Temhr/nixlab`, user, checkout `~/nixlab`, ssh key `/run/secrets/ssh_key_github`, `operation = "boot"`, reboot, push) at `mkOverride 900` |
| `systm--policy--base` | fleet-wide homepage and `services.observability` defaults |
| `systm--policy--desktop` / `--nas` | role values: `snow.services.prometheus.maintenance.expectedMounts`, `services.observability.access.interfaces` |
| `systm--policy--ai` | `snow.services.ollama.package` (CUDA build, when acceleration is the CUDA label) and `snow.services.comfyui.package`, from overlays |
 
Every assignment is guarded: `lib.optionalAttrs (lib.hasAttrByPath ["snow" "services" "<name>"] options) { … }`.
 
### 6.5 Adapter and secrets
- **Adapter** `stacks/observability.nix` (module `stack--observability`; imported by `hosts--profl--base`): the only nixlab file that imports `inputs.snowstack.nixosModules.*`. It translates `hostMeta.address/gateway` → `publicHost/probes.gateway` (`mkDefault`), the service registry → `probes.tcpTargets`, encrypted files → `secretsFile` of the two `nsops--observability-*` modules, `mainUser` → `extraUsers` of loki/grafana/alloy/ntfy/prometheus (plain lists).
- **Secrets** `sops/<service>.nix` + encrypted `<service>.yaml|.env`; most are one `self.lib.mkNsops { service; module; file; secret; target; restartUnits; [ownerOption|owner]; [groupOption|group]; [format]; [mode]; }`. Files with a different shape (several secrets, owner from another module, `home-assistant`, `bookstack`, `wifi-hotspot`, `hermes`, `node-red`, `matrix`) are written out by hand. `sops.age.keyFile` is set globally in `hosts--core--sops`.
 
### 6.6 Convenience commands (aliases on hosts)
`lswitch`, `ltest`, `lboot`, `lfup` (flake update), `nixhelp`; `nix run .#build-all` builds every host; `nix flake check`; `nix fmt`.
 
### 6.7 Overlays (`overlays/`)
 
Overlays belong to **nixlab only**. snowbank and snowstack use `pkgs.<stock>` or a `package` option and never assume an overlay exists.
 
```
overlays/
├── default.nix               # flake-parts module; defines flake.overlays.{additions,modifications,unstable-packages,stable-packages}
├── _comfyui-p5000.nix        # one plain overlay per concern; "_" keeps import-tree from evaluating it as a module
├── _pytorch-p5000.nix
└── _ollama-p5000.nix         # takes extra arguments (pinned inputs) before final: prev:
```
 
| Set | Purpose |
|---|---|
| `additions` | local packages from `pkgs/` |
| `modifications` | changes to existing packages; imports each `_*.nix` file and merges the results with `//` |
| `unstable-packages`, `stable-packages` | `pkgs.unstable`, `pkgs.stable`: separate nixpkgs instances |
 
Rules:
1. A new `_<name>.nix` does nothing until `default.nix` imports it **and** adds it to the merge line.
2. `//` is shallow: if two files define the same top-level attribute (for example `python3`), the right-hand one silently replaces the other. Keep both changes in one file, or change the merge to `lib.composeManyExtensions`.
3. `pkgs.unstable.*` and `pkgs.stable.*` do **not** receive `modifications`. A patch there must be added to that instance's `overlays` list.
4. A temporary fix is limited to the broken version (`lib.optionals (old.version == "X")`), so a nightly input update does not apply it to a newer release. The file's first line says why it exists and links the upstream issue.
5. This guide does not record where `flake.overlays` is applied to hosts. Find it with `grep -rn 'overlays' ~/flakes/nixlab/{flake,hosts,policy}`, and prove each new overlay reaches a host (R14).
 
---
 
## 7. Cross-repository mechanics
 
### 7.1 Inputs and pins
```nix
# nixlab flake.nix (essentials)
snowbank  = { url = "github:Temhr/snowbank/<tag>";  inputs.nixpkgs.follows = "nixpkgs"; inputs.flake-parts.follows = "flake-parts"; inputs.import-tree.follows = "import-tree"; };
snowstack = { url = "github:Temhr/snowstack/<tag>"; inputs.nixpkgs.follows = "nixpkgs"; inputs.nixpkgs-unstable.follows = "nixpkgs-unstable";
              inputs.flake-parts.follows = "flake-parts"; inputs.import-tree.follows = "import-tree"; inputs.sops-nix.follows = "sops-nix";
              inputs.snowbank.follows = "snowbank"; };
hermes-agent.follows = "snowbank/hermes-agent";
```
Invariant: **exactly one snowbank revision in `flake.lock`**: `jq '[.nodes|to_entries[]|select(.key|startswith("snowbank"))]|length' flake.lock` prints `1`.
A tag survives `nix flake update`; a lock edited with `--override-input` does not, and a `path:` entry must never be committed.
 
### 7.2 Developing across repositories
```bash
export NIXFLAGS="--override-input snowbank path:$HOME/flakes/snowbank --override-input snowstack path:$HOME/flakes/snowstack"
nix flake check $NIXFLAGS
nix build .#nixosConfigurations.<host>.config.system.build.toplevel $NIXFLAGS
```
`NIXFLAGS` exists only in the terminal where exported. **Symptom of it being unset:** `attribute 'servc--x' missing` for a module just written. Never pass `--override-input` to `nix flake lock`. When snowstack is built alone against a local snowbank: `nix flake check --override-input snowbank path:../snowbank`.
 
### 7.3 Release order (dependencies first)
1. **snowbank**: merge, harness green, `git tag vX.Y.Z && git push origin main vX.Y.Z`.
2. **snowstack** (if needed): set its snowbank pin to the new tag (`sed -i 's#github:Temhr/snowbank/v[0-9.]*#github:Temhr/snowbank/vX.Y.Z#' flake.nix`), `nix flake lock`, add a `## A.B.C` section (no `v`) to `stacks/observability/CHANGELOG.md`, `nix flake check`, tag, push.
3. **nixlab**: set both tags in `flake.nix`, `nix flake lock`, check the single-snowbank invariant, run parity checks (§8), canary (§7.4), merge.
Never move or reuse a tag; a mistake gets a new patch version. Use shell variables for versions (`BANK_V=v0.4.0`) instead of placeholder text in commands.
 
### 7.4 Canary and rollout
- Never leave a feature branch checked out in a host's `~/nixlab` (the timers rebase it, update every input, push).
- To test a branch on one host: on the branch only, set `snow.services.fleet-gitops.pause = true;` in that host's file (never merge it). On the host: `sudo systemctl stop fleet-gitops-pull.timer flake-update.timer nixos-upgrade.timer`, `git fetch && git switch <branch>`, `sudo nixos-rebuild switch --flake .#$(hostname)`, run `mon-check`, then switch back to `main` and rebuild (that restores the timers). The branch must pin **tagged** snowbank/snowstack: the host builds from GitHub, not your workstation.
- A pure-parity change (identical derivations) needs no canary; a behaviour change always does.
 
### 7.5 Rollback
`git revert -m 1 <merge>` on nixlab `main` restores the previous pins. Safety tags `pre-three-repo` exist in nixlab and the archived `observability` repository. State paths, unit names and uids are never changed by refactors, so reverting does not need data migration.
 
---
 
## 8. The verification toolkit
 
### 8.1 Layers of proof
| Layer | Command | Proves |
|---|---|---|
| Static | `nix fmt`; `grep -rniE 'nixlab|specialArgs|allHosts|hostMeta|config\.nixlab' <repo>/services` (snowbank) / `grep -rni nixlab <repo>/stacks` (snowstack) | style; boundary rules |
| Module builds alone | `nix build .#checks.x86_64-linux.harness-<name> --no-link` (snowbank) | no hidden consumer dependency |
| Repo tests | `nix flake check` (each repo) | rendered configs valid, rules tested, docs/option reference fresh |
| Whole fleet builds | `nix run .#build-all` (nixlab) | every host evaluates and builds |
| **Parity** | `nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath` before/after | a refactor changed nothing |
| Stack output parity | `nix build .#packages.x86_64-linux.fingerprint` (snowstack) before/after, diff after normalising store hashes | rendered monitoring config unchanged |
| Runtime | `nix run github:Temhr/snowstack/<tag>#mon-check` on the host | services, endpoints, targets, rules, alert delivery |
 
### 8.2 Helper functions (put in `~/helpers.sh`, `source` in every terminal)
```bash
export NIXLAB=$HOME/flakes/nixlab BANK=$HOME/flakes/snowbank STACK=$HOME/flakes/snowstack BASE=$HOME/baseline
export HOSTS="nixace nixnas1 nixnas2 nixsun nixtop nixvat nixzen"; mkdir -p "$BASE"
 
drvs() {   # drvs <label> : one derivation path per host; two equal files = identical builds
  mkdir -p "$BASE/drv"; cd "$NIXLAB" || return 1
  for h in $HOSTS; do echo "$h $(nix eval --raw ".#nixosConfigurations.$h.config.system.build.toplevel.drvPath" $NIXFLAGS)"; done > "$BASE/drv/$1"
}
drvdiff() { diff "$BASE/drv/$1" "$BASE/drv/$2" && echo "IDENTICAL: $1 == $2"; }
 
snap() {   # snap <label> : behavioural snapshot (units with store hashes normalised, ports, timers, secrets, users, probe targets)
  local out="$BASE/$1" h p a; rm -rf "$out"; mkdir -p "$out"; cd "$NIXLAB" || return 1
  for h in $HOSTS; do
    p=$(nix build ".#nixosConfigurations.$h.config.system.build.toplevel" --no-link --print-out-paths $NIXFLAGS) || return 1
    mkdir -p "$out/$h/units"
    for u in "$p"/etc/systemd/system/*.service "$p"/etc/systemd/system/*.timer; do
      [ -f "$u" ] && sed -E 's#/nix/store/[a-z0-9]{32}-#/nix/store/#g' "$u" > "$out/$h/units/$(basename "$u")"; done
    for a in networking.firewall.allowedTCPPorts networking.firewall.allowedUDPPorts systemd.tmpfiles.rules; do
      nix eval --json ".#nixosConfigurations.$h.config.$a" $NIXFLAGS > "$out/$h/$a.json"; done
    nix eval --json ".#nixosConfigurations.$h.config.systemd.timers" --apply builtins.attrNames $NIXFLAGS > "$out/$h/timers.json"
    nix eval --json ".#nixosConfigurations.$h.config.sops.secrets" $NIXFLAGS --apply 'builtins.mapAttrs (_: s: { inherit (s) owner group restartUnits; })' > "$out/$h/sops-secrets.json"
    nix eval --json ".#nixosConfigurations.$h.config.users.users" $NIXFLAGS --apply 'builtins.mapAttrs (_: u: { inherit (u) uid group extraGroups; })' > "$out/$h/users.json"
    nix eval --json ".#nixosConfigurations.$h.config.services.observability.probes.tcpTargets" $NIXFLAGS > "$out/$h/probe-targets.json" 2>/dev/null || true
  done
}
snapdiff() { diff -ru "$BASE/$1" "$BASE/$2" && echo "IDENTICAL: $1 == $2"; }
```
Use: take `drvs before && snap before` on `main`; make the change on a branch; `drvs after && drvdiff before after`; `snap after && snapdiff before after`. **Always compare against a baseline taken on the same lock** (the nightly `flake-update` moves nixpkgs; compare across midnight and you compare nixpkgs too).
 
**Fingerprint of the observability stack:**
```bash
cd $STACK
FP=$(nix build .#packages.x86_64-linux.fingerprint $NIXFLAGS --no-link --print-out-paths) && \
rm -rf $BASE/obs-fp-new && cp -rL "$FP"/. $BASE/obs-fp-new && chmod -R u+w $BASE/obs-fp-new && \
sed -i -E 's#/nix/store/[a-z0-9]{32}-#/nix/store/#g' $BASE/obs-fp-new/*.json && \
diff -ru $BASE/obs-fp-old $BASE/obs-fp-new && echo "FINGERPRINT IDENTICAL"
```
Chain with `&&`: if the build fails nothing below runs, so a stale result is never compared. Avoid fixed `-o /tmp/…` out-links (a name owned by another user makes the build fail silently into a stale copy).
 
### 8.3 Reading a parity diff
After a pure move: empty. After an intended change: every diff line must be explained in the commit message. Never accept a diff in a port, uid, unit name, timer, state path or secret mapping without understanding it. A changed store-path *name* means a package changed.
 
---
 
## 9. Recipes
 
For every recipe: work on a branch, `git add -A` before any `nix` command, take a "before" (`drvs`/`snap`) on `main`, one logical change per commit.
 
### R1. Routine health check
```bash
cd ~/flakes/snowbank && git switch main && git pull && nix flake check
cd ~/flakes/snowstack && git switch main && git pull && nix flake check
cd ~/flakes/nixlab && git switch main && git pull && nix flake check && nix run .#build-all
jq '[.nodes|to_entries[]|select(.key|startswith("snowbank"))]|length' flake.lock   # 1
# on a host:
nix run github:Temhr/snowstack/<pinned-tag>#mon-check ; systemctl --failed
```
Also: after a night, `journalctl -u nixos-upgrade --since yesterday | tail` on two hosts; `git -C ~/nixlab log --oneline -3`.
 
### R2. Add a new service (snowbank)
1. Branch in snowbank. Create `services/<name>/default.nix` from template T1 (§10). Rules in §4.4.
2. Add `<name> = ["servc--<name>"];` inside `groups = { … };` of `flake/ci/harness.nix`.
3. `git add -A && nix build .#checks.x86_64-linux.harness-<name> --no-link`; run the boundary grep (must print nothing).
4. Add a catalogue line to the README and a CHANGELOG entry; commit.
5. Release (§7.3 step 1). Then use it (R3).
 
### R3. Use a service in nixlab
1. Bump the snowbank pin (or use `$NIXFLAGS` while developing).
2. `policy/ports.nix`: add `(lib.optionalAttrs (has "<name>") { snow.services.<name>.port = d <port>; })` (use the existing `has`/`d` helpers in that file). `policy/users.nix` needs no change (adds the main user to every service with `extraUsers`).
3. Secrets? Create `sops/<name>.nix` (template T2) and the encrypted file: `sops sops/<name>.yaml`.
4. Host file: import `self.nixosModules.servc--<name>` (+ `nsops--<name>`), set `snow.services.<name>.enable = true;` and per-host values.
5. `git add -A; nix flake check; nix run .#build-all`; `drvs`/`snap` show **only** the new host's additions; canary; merge.
 
### R4. Change a service's behaviour (existing option or default)
Edit in snowbank; run its harness; build nixlab against the working copy (`$NIXFLAGS`); compare drvs for hosts that use it: the diff must be exactly the intended unit/config change. Tag; bump pins. A new option with a default that reproduces today's behaviour is non-breaking; removing/renaming an option or changing a unit name/state path is breaking (R11).
 
### R5. Add a host
Edit `flake/data/hardware-meta.nix` (machine facts via `mkMachineMeta`), `flake/data/hosts-meta.nix` (`mkHostMeta { address; system; nixpkgsInput; homeUsers; systemUsers; primaryUser; … }`), create `hardware/<model>.nix` (registers `hardw--<machine>` via `mkHardwareProfile "<machine>"` + driver/mount imports) and `hosts/<hostname>.nix` (as §6.2). Start from `lib/_host-template.nix`. Monitoring is on by default through `profile-base`; the three timers come with it. Check: `nix flake check`, `nix build .#nixosConfigurations.<hostname>.config.system.build.toplevel`.
 
### R6. Add or change a home user
`flake/data/users-meta.nix` (identity, `account` for the NixOS user, `home` block with `defaultProfile` and `hostOverrides`), add the name to the host's `homeUsers`/`systemUsers` in `hosts-meta.nix`. Extra per-user-per-host modules live in `home/users/`. Home-manager modules are `home--*` in `flake.homeModules`.
 
### R7. Change the fleet's values
Fleet-wide: edit the relevant `policy/*.nix` (ports, fleet timers in `policy/fleet.nix`, observability defaults in `policy/base.nix`, role values in `policy/roles.nix`). One host: assign plainly in its host file (`mkForce` only if it collides with a plain value, e.g. a value set plainly by policy). Packages for ollama/comfyui: `policy/ai.nix`.
 
### R8. Add a stack (snowstack)
1. Confirm it composes ≥2 services; otherwise it is a service (R2).
2. `stacks/<id>/{README.md,CHANGELOG.md,stacks/<id>.nix}` (template T5); register `flake.nixosModules.stack--<id>`; flake-parts file args `{ self, inputs, ... }`; import services via `inputs.snowbank.nixosModules.servc--<name>`; options `services.<id>`; wiring per §5.1.
3. Domain content in plain files (`stacks/<id>/<topic>/…`) and feed it through service options.
4. `flake.nix`: add `(inputs.import-tree ./stacks/<id>/flake)` and `…/stacks`.
5. Tests: a harness host enabling it, toplevel build, double import, runbook/alert checks where relevant. Prefix its outputs with `<id>-` when a second stack exists.
6. CHANGELOG (`## X.Y.Z`), tag (§7.3 step 2). In nixlab: write an adapter in `stacks/<id>-nixlab.nix` (translation only) and import it from `profile-base`; fleet values go in `policy/`.
 
### R9. Extend observability
- **New scrape target (one host):** `snow.services.prometheus.extraScrapeConfigs = [ { job_name = "x"; static_configs = [ { targets = [ "127.0.0.1:9999" ]; } ]; } ];` in the host file.
- **New TCP probe:** add to `services.observability.probes.tcpTargets` (or register the service in the registry).
- **New receiver/route:** `snow.services.alertmanager.receivers` (additive).
- **Retention, interfaces, exposure:** `services.observability.*` in policy (fleet) or host file (one host).
- **New generic alert (snowstack):** add the rule in `stacks/observability/maintenance/alerts.nix` in the right group; add `docs/runbooks/<Alert>.md` from `_template.md`; add a rule unit test in `flake/ci/_tests`; add a `requires` gate if it depends on an optional exporter; run `nix flake check`; regenerate options docs if options changed; CHANGELOG; release.
- **New dashboard:** put the JSON in the Grafana service's dashboards folder (snowbank) and list its name in `snow.services.grafana.extraDashboards`; the dashboard lint check enforces uids/units.
- **Deploy:** release order §7.3; canary; `mon-check`.
 
### R10. Update nixpkgs and other inputs
Normal path: the nightly `flake-update` already updates every input on `main`. To do it deliberately: `nix flake update` in snowbank → `nix flake check` → tag; snowstack the same (keeping its snowbank pin) ; nixlab `nix flake update` → `nix flake check` → `nix run .#build-all` → canary. For `hermes-agent`, change the tag in snowbank's `flake.nix`, check the `hermes` harness and a host that runs it. Stable and unstable channels are both supported by the stack's tests.
 
### R11. Rename or remove an option/module/unit (breaking)
1. Decide it is worth it; list every user: `grep -rn '<old>' ~/flakes --include='*.nix' --include='*.md'` (hosts, `policy/`, `sops/`, `stacks/`, adapters, docs, golden files, regexes such as the timers regex).
2. Change snowbank; update **every** use in the **same** nixlab commit (including `nsops--*` modules and host import lists). Do not add aliases (see §3.2.3). Rename option paths and module names with a literal search-and-replace; beware overlaps (`services.observability-backup` is a substring of `systemd.services.observability-backup`).
3. For a unit rename also update the Grafana/Prometheus regexes and any alert/dashboard that names the unit; regenerate golden files with the check's own instructions.
4. CHANGELOG with a "Breaking" note; minor bump; release in order; canary.
 
### R12. Convert a secrets module to `mkNsops`
Only if the old file has: one secret, owner/group either `cfg.user`/`cfg.group`, `cfg.<option>` or a literal string, `restartUnits` a literal list. Replace the file by one `self.lib.mkNsops { … }` call (T2); parity: `drvs` identical and `sops-secrets.json` identical. Otherwise leave the file written out.
 
### R13. Add a policy value for a new service option
Add a guarded assignment to the right policy module (T3). Scalars `lib.mkDefault`/`mkOverride 900`; lists plain. Verify on a host that does *not* have the service (it must still evaluate) and one that does.
 
### R14. Add an overlay (nixlab)
1. Create `overlays/_<name>.nix`:
   ```nix
   # Why this exists; upstream link; when to remove it
   _final: prev: {
     <package> = prev.<package>.overrideAttrs (old: {
       patches = (old.patches or []) ++ prev.lib.optionals (old.version == "<broken version>") [
         (prev.fetchpatch {
           url = "<commit>.patch";
           hash = prev.lib.fakeHash;
         })
       ];
     });
   }
   ```
2. In `overlays/default.nix`, inside `modifications`, add `<name>Overlay = import ./_<name>.nix final prev;` and append `// <name>Overlay` to the merge line.
3. `git add overlays/`
4. Confirm it reaches a host: `nix eval ~/flakes/nixlab#nixosConfigurations.<host>.pkgs.<package>.patches --apply 'map (p: p.name)'`
5. Build the host, replace `fakeHash` with the `got:` value, then `nix fmt`, `nix flake check`, `nix run .#build-all`.
6. Behaviour change: canary (§7.4), then merge. No snowbank or snowstack release is needed.
7. Remove the file and its two lines in `default.nix` once nixpkgs ships the fix.
 
---
 
## 10. Templates (complete code)
 
### T1. Service module (snowbank `services/<name>/default.nix`)
```nix
{ self, ... }: let
  snow = self.lib.snow;
in {
  flake.nixosModules.servc--<name> = { config, lib, pkgs, ... }: let
    cfg = config.snow.services.<name>;
    inherit (snow.svc) mkServiceHardening mkFirewallPorts;
  in {
    options.snow.services.<name> = {
      enable = lib.mkEnableOption "<name>";
      port = lib.mkOption { type = lib.types.port; default = 8080; description = "TCP port the service listens on."; };
      listenAddress = lib.mkOption { type = lib.types.str; default = "127.0.0.1"; description = "Address to bind."; };
      dataDir = lib.mkOption { type = lib.types.str; default = "/var/lib/<name>"; description = "State directory."; };
      openFirewall = lib.mkOption { type = lib.types.bool; default = false; description = "Open the port on all interfaces."; };
      extraUsers = lib.mkOption { type = lib.types.listOf lib.types.str; default = []; description = "Users added to the service group so they can read its data."; };
      secretsEnvFile = lib.mkOption { type = lib.types.nullOr lib.types.path; default = null; description = "Environment file holding secrets (a path; the content never enters the store)."; };
    };
 
    config = lib.mkIf cfg.enable {
      assertions = [ { assertion = cfg.port != 0; message = "[snow.services.<name>] port must not be 0"; } ];
 
      users.groups.<name> = {};
      users.users = lib.mkMerge ([ { <name> = { isSystemUser = true; group = "<name>"; }; } ]
        ++ map (u: { ${u}.extraGroups = [ "<name>" ]; }) cfg.extraUsers);
 
      systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0770 <name> <name> -" ];
 
      systemd.services.<name> = {
        description = "<Name> daemon";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        serviceConfig = mkServiceHardening { writablePaths = [ cfg.dataDir ]; } // {
          ExecStart = "${pkgs.<name>}/bin/<name> --port ${toString cfg.port} --data ${cfg.dataDir}";
          User = "<name>"; Group = "<name>";
          Restart = "on-failure";
          EnvironmentFile = lib.optional (cfg.secretsEnvFile != null) cfg.secretsEnvFile;
        };
      };
 
      networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall (mkFirewallPorts {
        domain = null; listenAddress = cfg.listenAddress; servicePort = cfg.port;
      });
    };
  };
}
```
Harness entry: add `<name> = ["servc--<name>"];` to `groups`.
 
### T2. Secrets wiring (nixlab `sops/<name>.nix`)
Common shape:
```nix
{ self, ... }: {
  flake.nixosModules.nsops--<name> = self.lib.mkNsops {
    service = "<name>";                 # option name under snow.services
    module = "servc--<name>";           # service module to import
    file = ./<name>.yaml;               # encrypted file next to this one (path literal)
    secret = "<NAME>_ENV";              # sops secret name (keep stable: it is a key in the encrypted file)
    target = "secretsEnvFile";          # service option that receives the decrypted path
    restartUnits = [ "<name>.service" ];
    # format = "dotenv"; mode = "0400"; ownerOption = "webuiUser"; groupOption = "webuiGroup"; owner = "root"; group = "root";
  };
}
```
Written-out shape (several secrets / computed owner):
```nix
{ self, ... }: {
  flake.nixosModules.nsops--<name> = { config, lib, self, ... }: let cfg = config.snow.services.<name>; in {
    imports = [ self.nixosModules.servc--<name> ];
    options.snow.services.<name>.secretsFile = lib.mkOption { type = lib.types.path; default = ./<name>.yaml; };
    config = lib.mkIf cfg.enable {
      sops.secrets.<KEY> = { sopsFile = cfg.secretsFile; owner = cfg.user; group = cfg.group; restartUnits = [ "<name>.service" ]; };
      snow.services.<name>.secretsEnvFile = config.sops.secrets.<KEY>.path;
    };
  };
}
```
Encrypt: `sops sops/<name>.yaml`. Keep secret names stable (they are keys inside encrypted files).
 
### T3. Policy module (nixlab `policy/<topic>.nix`)
```nix
{ ... }: {
  flake.nixosModules.systm--policy--<topic> = { config, lib, pkgs, options, ... }: let
    has = n: lib.hasAttrByPath [ "snow" "services" n ] options;
  in {
    config = lib.mkMerge [
      (lib.optionalAttrs (has "<name>") {
        snow.services.<name>.<scalar> = lib.mkDefault <value>;          # fleet default (host plain assignment wins)
        # lists that must merge: plain, or lib.mkBefore; never wrap in mkDefault
      })
    ];
  };
}
```
Import it once from `hosts/common/profile-base.nix` (`self.nixosModules.systm--policy--<topic>` in its `imports` list). Needs `allHosts`/`hostMeta`? Add them to the module arguments (nixlab specialArgs).
 
### T4. Host entry (see §6.2) and a host-meta entry
Copy an existing host's `hosts-meta.nix` entry and change address, interfaces, `homeUsers`/`systemUsers`, `primaryUser`; run `nix flake check` — the constructor rejects unknown or missing fields with a real error.
 
### T5. Stack module (snowstack `stacks/<id>/stacks/<id>.nix`)
```nix
{ self, inputs, ... }: {
  flake.nixosModules.stack--<id> = { config, lib, ... }: let cfg = config.services.<id>; in {
    imports = [
      inputs.snowbank.nixosModules.servc--<a>
      inputs.snowbank.nixosModules.servc--<b>
    ];
    options.services.<id> = {
      enable = lib.mkEnableOption "the <id> stack";
      dataDir = lib.mkOption { type = lib.types.str; default = "/data"; description = "State root; each service gets a subdirectory."; };
    };
    config = lib.mkIf cfg.enable {
      snow.services.<a> = {
        enable = true;
        dataDir = lib.mkDefault "${cfg.dataDir}/<a>";                       # tunable → mkDefault
        extraScrapeConfigs = [ { job_name = "<b>"; static_configs = [ { targets = [ "127.0.0.1:${toString config.snow.services.<b>.port}" ]; } ]; } ];   # wiring → plain; port READ, not written
      };
      snow.services.<b>.enable = true;
    };
  };
}
```
 
### T6. Adapter (nixlab `stacks/<id>-nixlab.nix`)
```nix
{ self, inputs, ... }: {
  flake.nixosModules.stack--<id>-nixlab = { config, lib, hostMeta, ... }: {
    imports = [ inputs.snowstack.nixosModules.stack--<id> self.nixosModules.nsops--<a> ];
    services.<id> = {
      publicHost = lib.mkDefault hostMeta.address;            # translate facts; nothing else
    };
    snow.services.<a>.extraUsers = [ config.nixlab.mainUser ];  # plain list: a mkDefault list would be dropped when a host sets its own
  };
}
```
 
### T7. CHANGELOG entry (snowstack stack / snowbank)
```
## 0.7.1
 
- One-line summary. Breaking: <what, if anything>.
```
 
---
 
## 11. Troubleshooting catalogue
 
| Symptom | Cause | Fix |
|---|---|---|
| `error: Path 'x' … is not tracked by Git` / a new file is ignored | flakes see only tracked files; or an `import-tree` line points at a folder that no longer exists (empty folders are not tracked) | `git add -A`; remove the stale `import-tree` line from `flake.nix` |
| `attribute 'servc--x' missing` right after writing a module | local snowbank not used: `NIXFLAGS` unset in this terminal, or nixlab/snowstack pins an older tag | `echo $NIXFLAGS`; export the override; or tag and bump the pin |
| `option 'snow.services.x.y' does not exist` | a policy/host assignment on a host where the module is not imported (policy used `mkIf`), or a stale old option name after a rename | policy: use `optionalAttrs … hasAttrByPath`; rename leftovers by search |
| `infinite recursion` in a policy module | it reads `config` where it should read `options` to decide what to define | decide by `options`; read `config` only inside values |
| a list option lost the host's entries | a `mkDefault`/`mkOverride` list was assigned by policy/adapter | assign lists plainly (`mkBefore` if order matters) |
| `defined multiple times` for `flake.nixosModules.servc--x` | the module exists both in nixlab and via the shim | delete the nixlab copy (the shim is the single source) |
| duplicate declaration of module options | a module imported twice without `keyed` identity | wrap with `snow.keyed`; keep existing key strings |
| `options-doc-fresh` / "stale" check fails | an option moved/renamed and the generated reference is out of date | `OUT=$(nix build .#options-doc --no-link --print-out-paths); cat "$OUT" > stacks/observability/docs/reference/options.md` (never copy from a fixed `/tmp` path) |
| Fingerprint differs after a move | a rename missed an indirect spelling (`svc.observability-x`, `s.observability-x`) or a path-dependent CI reference | grep all spellings of the old name; fix; re-run |
| Docs/golden check fails after moving files | CI files assume the old repo root (`${self}/docs/...`, `cd ${self}`) | point them at `${self}/stacks/<id>/docs/...` |
| `nix flake lock` fetch error `…/v0.4.0A` (HTTP 422) | a placeholder (`vA`) was left in a command so the tag has a stray letter | use shell variables for versions; check `grep -n 'snowbank/v' flake.nix` |
| Release workflow cannot find notes | CHANGELOG heading has a `v` (`## v0.7.0`) | headings are `## 0.7.0` |
| nixlab lock gains a `path:` entry or two snowbank nodes | `--override-input` used with `nix flake lock`, or a missing `follows` | re-lock without overrides; add `inputs.snowbank.follows` to the snowstack input |
| `git rm` refuses ("local modifications") on a directory you are moving | the files were edited by earlier renames; your copy lives elsewhere | `git rm -rf` after confirming the new location has the files |
| A package differs only for hosts running ollama/comfyui | the policy did not supply the same package (acceleration label mismatch) | check `policy/ai.nix` condition and the host's `acceleration` |
| `mon-check` reports a unit missing after a rename | a unit name is part of the public interface and a regex/alert still names the old one | update the timers regex and alerts together (R11) |
| `tail: option used in invalid context -- 4` | `tail -N` form rejected by this system's coreutils | use `tail -n N` |
| An interactive `cp` prompt overwrote a file | `cp` aliased to `-i` | use `cat src > dest` or `command cp` |
| Canary host behaves like main after switching | timers pulled/rebased the checkout, or the branch pins untagged inputs | pause the timers (R-canary §7.4); pin tags |
| overlay has no effect | file not added to the merge line, the package comes from `pkgs.unstable`/`pkgs.stable`, or the set is not applied to the host | §6.7; check with R14 step 4 |
| a previously working overlay change vanished | a later `//` operand defines the same attribute | merge the changes or use `composeManyExtensions` |
 
---
 
## 12. Prompt preamble, checklists, known debts
 
### 12.1 Prompt preamble (paste before your task)
> You are maintaining three Nix flake repositories described in the attached guide: snowbank (services), snowstack (stacks), nixlab (the fleet). Obey the dependency direction (nixlab → snowstack → snowbank) and each repository's rules in the guide. For every change: say which repository and files; show complete file contents or exact search-and-replace edits; list the verification commands (harness, `nix flake check`, `drvs`/`snap` parity or an explained diff, fingerprint where relevant); say whether it is breaking, and in which order repositories must be released. Do not invent options: when you need a module's current options or a file's contents, ask me to run the command that prints them (`nix eval`, `cat`, `grep -n`). Never use aliases for renames, never put fleet names in snowbank/snowstack, never put secrets in options (only paths), never use `lib.mkIf` to guard assignments to options that may not exist (use `optionalAttrs … hasAttrByPath … options`).
 
Commands that give an LLM the missing facts:
```bash
cat ~/flakes/snowbank/services/<name>/default.nix                       # a service's real options
nix eval ~/flakes/nixlab#nixosConfigurations.<host>.config.snow.services.<name> --json   # a host's resolved values
nix flake metadata ~/flakes/nixlab --json | jq '.locks.nodes | keys'    # inputs in the lock
git -C ~/flakes/<repo> tag --sort=-v:refname | head -3                   # latest tags
grep -rn '<name>' ~/flakes/nixlab/{hosts,policy,sops,stacks} --include='*.nix'   # where a service is used
```
 
### 12.2 Checklist before merging to nixlab `main`
- [ ] Branch builds: `nix flake check`, `nix run .#build-all`.
- [ ] Pins are **tags** (`grep -n 'snowbank/v\|snowstack/v' flake.nix`); one snowbank revision in the lock; no `path:` entries.
- [ ] Parity: `drvs` identical for a pure change; otherwise `snap` diff fully explained.
- [ ] No secrets in the store (only paths); secret names unchanged; encrypted files present.
- [ ] No leftover temporary canary/pause lines in the branch.
- [ ] Behavioural change? canary done, `mon-check` green, rollback understood (§7.5).
- [ ] Remember the blast radius: merge = all hosts tonight, with reboot.
 
### 12.3 Checklist for a snowbank change
- [ ] Boundary grep clean; harness green; options described; defaults neutral.
- [ ] CHANGELOG; breaking changes marked; tag after merge; consumers' pins bumped in order.
 
### 12.4 Checklist for a snowstack change
- [ ] `nix flake check` green (including options-doc freshness, runbook coverage, goldens); fingerprint compared for refactors.
- [ ] No consumer names; no secrets modules; no ports written.
- [ ] `## X.Y.Z` section in the stack CHANGELOG; tag after merge; snowbank pin up to date.
 
### 12.5 Known debts and what not to assume exists
Not built (add when a second stack/consumer needs it): a claims mechanism (unique ports/paths/topic names across services), a per-host registry (`snow.registry`) replacing two copies of the homepage registry, shared dev-tools imported from snowbank, a coexistence matrix across stacks, multi-tenant ntfy, a `mkStack` constructor, per-stack output prefixes. Also: the CUDA label in ollama's `acceleration`; fleet-flavoured *content* (not logic) lives in the observability stack by design; `agent-infra` (nixlab) is unfinished and may be rebuilt; secrets modules not covered by `mkNsops` stay hand-written; `hermes-agent` is snowbank's only extra input. Do not assume any of the "not built" items exist when proposing changes; if a task needs one, say so and propose building it as its own change first.
