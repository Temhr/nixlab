# nixlab
 
**A declarative NixOS fleet for laptops, desktops and homelab servers, built as three layered flakes.**
 
| Repository | In one sentence |
|---|---|
| **<ins>nixlab</ins>** | The fleet: its machines, hosts, users, secrets wiring and policy. |
| **[snowstack](https://github.com/Temhr/snowstack)** | Stacks that wire several services together behind one option surface. |
| **[snowbank](https://github.com/Temhr/snowbank)** | Reusable, fleet-agnostic NixOS service modules and their shared helpers. |
 
## Highlights
 
- **Declarative:** every system is described in version-controlled Nix.
- **Modular:** machines are assembled from features and profiles, not copied configurations.
- **Independent identities:** hardware, host and user are described separately.
- **Reusable:** services know nothing about the fleet that runs them.
- **Central policy:** fleet-wide values live in one place.
- **Isolated dependencies:** each repository depends only on the layers below it.
- **Automated:** hosts update, upgrade and reboot on timers.
- **Verifiable:** refactors are proved by comparing derivations.
 
## How to read this document
 
The document narrows in scope and grows in density. **Part I** applies to any Nix system, **Part II** to all three repositories, and **Part III** to this one. Each part assumes everything before it.
 
| I want to… | Go to |
|---|---|
| Install a machine | [First install](#24-operations) |
| Run day-to-day commands | [Operations](#24-operations) |
| Understand what happens overnight | [Deployment](#25-deployment) |
| Add a host, user, service or secret | [How-to guides](#26-how-to-guides) |
| Fix an error | [Troubleshooting](#27-troubleshooting) |
 
## Table of contents
 
- **[Part I: Nix and NixOS](#part-i-nix-and-nixos)**
  - [1. Declarative configuration management](#1-declarative-configuration-management)
  - [2. Flakes](#2-flakes)
  - [3. The module system](#3-the-module-system)
  - [4. Extending a system](#4-extending-a-system)
  - [5. Composing large flakes](#5-composing-large-flakes)
  - [6. Design principles](#6-design-principles)
- **[Part II: The project](#part-ii-the-project)**
  - [7. Architecture](#7-architecture)
  - [8. Governance](#8-governance)
  - [9. Services in snowbank](#9-services-in-snowbank)
  - [10. Stacks in snowstack](#10-stacks-in-snowstack)
  - [11. Consuming services and stacks](#11-consuming-services-and-stacks)
  - [12. Catalogue](#12-catalogue)
  - [13. Verification](#13-verification)
  - [14. Cross-repository development](#14-cross-repository-development)
  - [15. Extending the project](#15-extending-the-project)
- **[Part III: nixlab](#part-iii-nixlab)**
  - [16. The fleet at a glance](#16-the-fleet-at-a-glance)
  - [17. Repository layout](#17-repository-layout)
  - [18. Metadata](#18-metadata)
  - [19. Builders and build flows](#19-builders-and-build-flows)
  - [20. Profiles and module names](#20-profiles-and-module-names)
  - [21. Fleet policy](#21-fleet-policy)
  - [22. Secrets wiring](#22-secrets-wiring)
  - [23. Observability](#23-observability)
  - [24. Operations](#24-operations)
  - [25. Deployment](#25-deployment)
  - [26. How-to guides](#26-how-to-guides)
  - [27. Troubleshooting](#27-troubleshooting)
  - [28. Reference](#28-reference)
 
---
 
# Part I: Nix and NixOS
 
## 1. Declarative configuration management
 
You describe the system you want, and tooling builds it. You don't record the steps taken to get there.
 
- **Nix language:** a pure, functional, lazily evaluated language for describing builds and configurations.
- **Derivation:** a precise build recipe (inputs, environment, steps) produced by evaluating Nix expressions.
- **Nix store:** `/nix/store`, where build outputs are kept immutably under hashed paths.
- **Nixpkgs:** the community collection of packages, library functions and NixOS modules.
- **NixOS:** a Linux distribution whose packages, services, users and kernel are all declared in Nix.
- **Generation:** each activated system is kept as a generation, so you can boot or switch back to an earlier one.
 
A system's build result is its *toplevel derivation*. If two configurations produce the same derivation path, they build the same system.
 
## 2. Flakes
 
A flake is a source tree with a root `flake.nix` that declares:
 
- **inputs:** other flakes and sources it depends on
- **outputs:** what it provides, such as systems, modules, packages, apps and checks
- **flake.lock:** the exact revision of every input
 
| Mechanism | Effect |
|---|---|
| `inputs.x.inputs.nixpkgs.follows = "nixpkgs"` | Input `x` reuses your `nixpkgs` instead of locking its own. |
| `--override-input x path:/dir` | Builds against a local checkout for one command. |
| Tag-pinned URL | `nix flake update` resolves the same tag again, so the input stays put. |
 
A flake in a Git repository **sees only tracked files**. Run `git add` on new files before evaluating them.
 
## 3. The module system
 
A NixOS or Home Manager **module** declares *options* (typed settings), defines *config* (values for options), or both. All imported modules are merged into one configuration.
 
### Priorities
 
When several modules define one option, only the definitions with the **lowest priority number** are kept.
 
```
  strongest   lib.mkForce          50
      │       plain assignment    100
      │       lib.mkOverride 900  900
      ▼       lib.mkDefault      1000
  weakest     option's default   1500
```
 
- Definitions at equal priority are **merged** where the type allows it. Lists concatenate; two different scalar values are an error.
- A list wrapped in a weaker priority is **discarded** when a stronger definition exists. It is not merged.
- `lib.mkBefore` changes the *order* of list items, not their priority.
 
### Conditional configuration
 
| Construct | Use when | Behaviour |
|---|---|---|
| `lib.mkIf cond { … }` | The option is known to exist | Keeps the attribute names, so naming a missing option still fails even if `cond` is false. |
| `lib.optionalAttrs cond { … }` | The option may not exist | Removes the attributes entirely. |
 
Decide which definitions to make by inspecting `options`, not `config`. Reading `config` for that decision can cause infinite recursion.
 
## 4. Extending a system
 
- **Overlays** are `final: prev: { … }` functions that add to or change a package set.
- **`specialArgs`** passes extra arguments to every module in a system. It is convenient, but a module that reads them only works where they are supplied.
- **Secrets** must not enter the Nix store, which is readable by local users. Modules should accept **file paths** and let an activation-time tool such as sops-nix or agenix create the files.
 
## 5. Composing large flakes
 
[flake-parts](https://github.com/hercules-ci/flake-parts) lets many files contribute to one flake's outputs. [import-tree](https://github.com/vic/import-tree) imports every `.nix` file under a directory. Together they give **self-registering modules**:
 
| Mechanism | How it works |
|---|---|
| **Discovery** | import-tree evaluates every `.nix` file, skipping any path with an `_`-prefixed segment. |
| **Registration** | Each file assigns its own output, such as `flake.nixosModules.<name>`. There is no central list. |
| **Consumption** | Other files refer to `self.nixosModules.<name>`, which resolves lazily, so load order doesn't matter. |
| **Contract** | Nothing depends on a file's location. Keep the registered name and the file can move anywhere. |
 
```nix
{ ... }: {
  flake.nixosModules.example = { config, lib, ... }: {
    options.example.enable = lib.mkEnableOption "example";
    config = lib.mkIf config.example.enable { /* … */ };
  };
}
```
 
Private helpers and tests go in `_`-prefixed paths and are imported relatively by the file that owns them.
 
## 6. Design principles
 
| Principle | Meaning |
|---|---|
| **Modular configuration** | Small modules with one job, switched on by options. |
| **Separation of concerns** | What a thing *does*, how things *connect* and which *values* you use are kept apart. |
| **The Dendritic Pattern** | Systems are grown from features: **Features → Profiles → Hosts**. |
| **Self-registration** | Adding a feature means adding a file, not editing a list. |
| **Dependency isolation** | Dependencies point one way, and lower layers never refer to higher ones. |
| **Secrets as paths** | Configuration names where a secret is, never what it says. |
| **Parity as proof** | A refactor is correct when derivations don't change. |
 
---
 
# Part II: The project
 
## 7. Architecture
 
```
   nixlab  ───pins───►  snowstack  ───pins───►  snowbank  ───pins───►  nixpkgs
  (a fleet)              (stacks)            (services + helpers)
```
 
A **service** knows how to run one program. A **stack** knows how services fit together. A **fleet** knows which machines exist and which values to use.
 
| Repository | Holds | May know about | Must never contain |
|---|---|---|---|
| **nixlab** | Hosts, hardware, users, secrets wiring, policy, adapters, overlays, desktop and app modules | Everything below it | (no restriction) |
| **snowstack** | Stacks and their domain content | snowbank, nixpkgs | Fleet names, host metadata, secrets-manager modules, service logic, port numbers |
| **snowbank** | Service modules, helper library, test harness | nixpkgs (plus `hermes-agent`) | Fleet names, `specialArgs` reads, secrets managers, wiring between services, assumptions about a consumer's overlays |
 
`hermes-agent`, the upstream flake wrapped by the `hermes` service, is snowbank's one deliberate extra dependency. snowstack also uses `sops-nix`, but only in its test harness.
 
## 8. Governance
 
### Where does a new thing go?
 
| It is… | It goes in |
|---|---|
| A self-hosted service anyone could run | **snowbank** `services/<name>/` |
| Several services wired behind one switch | **snowstack** `stacks/<id>/` |
| A value, port, path, user or package choice | **nixlab** `policy/` (or a host or profile file) |
| A host, user or machine | **nixlab** `flake/data/` plus `hosts/`, `home/` or `hardware/` |
| Anything that reads host metadata, secrets or `config.nixlab.*` | **nixlab** |
 
### Naming
 
| Item | Convention |
|---|---|
| Module names | `<prefix>--<name>`, such as `servc--loki` or `stack--observability` |
| Service options | `snow.services.<name>` |
| Stack options | `services.<id>` |
| State and identities | Default `/var/lib/<name>`, with a user and group named after the service |
| Assertion messages | Prefixed `[snow.services.<name>]` |
| Versions | Tags `vX.Y.Z`; changelog headings `## X.Y.Z` (no `v`) |
| Commits | Imperative and scoped. Move code **or** change behaviour, not both. |
 
### Public interfaces and breaking changes
 
Exported module names, documented options, state paths, unit names and user identities are public. Changing any of them is breaking. Before 1.0, a minor release may break.
 
Renames are made everywhere in one coordinated change, **without aliases**. An option declared under an aliased path conflicts with the alias. See [Renaming or removing](#15-extending-the-project).
 
## 9. Services in snowbank
 
```
 services/<name>/default.nix          core/                          flake/ci/harness.nix
 ───────────────────────────          ───────────────────            ─────────────────────────
 flake.nixosModules.servc--<name>     flake.lib.snow.svc    ◄─ used  one check per service:
 options.snow.services.<name>.*       flake.lib.snow.keyed     by    a bare NixOS system that
 config = mkIf cfg.enable { … }       (+ <name>Rendered, …)    every imports the module with
                                                               module the service disabled
```
 
Importing a module starts nothing.
 
### Service rules
 
1. **One namespace:** `options.snow.services.<name>.*`. Companion files of one service may share it.
2. **No siblings:** never set another service's options or import its module.
3. **No consumer:** no fleet names, `config.nixlab.*` or `specialArgs`. Take typed options instead.
4. **No secrets manager:** credentials arrive as paths (`secretsEnvFile`, `environmentFile`, `credentialsFile`).
5. **Neutral defaults:** `/var/lib/<name>`, loopback, firewall closed, no pinned uid.
6. **Hardened:** `serviceConfig` is built with `mkServiceHardening`.
7. **Escape hatches:** anything a stack may inject is an option (`extraScrapeConfigs`, `receivers`, `ruleGroups`, `checklist`).
8. **Gated and described:** all config under `lib.mkIf cfg.enable`, and every option has a description.
9. **Shared data:** expose `extraUsers` when other users must read it.
 
### Helper library (`snow.svc`)
 
| Helper | Purpose |
|---|---|
| `mkServiceHardening` | The systemd sandbox settings, merged with `ExecStart` and friends |
| `mkNginxVirtualHost` | A consistent reverse-proxy virtual host |
| `mkFirewallPorts` | Ports to open (none when bound to loopback) |
| `mkSslAssertion` | Checks that SSL options are consistent |
| `mkDataDirPermissionsService` | Waits for a late mount, then fixes `dataDir` ownership |
| `mkWalSelfHeal` | Quarantines a corrupt write-ahead log after a crash loop |
| `snow.keyed` | Gives a module a stable identity so a double import is harmless |
 
<details>
<summary><b>Hardening flags</b></summary>
 
```nix
serviceConfig = snow.svc.mkServiceHardening {
  writablePaths    = [ cfg.dataDir ];
  allowNetwork     = true;   # false isolates the service from the network
  allowUnixSockets = true;   # false also forbids AF_UNIX
  allowDevices     = false;  # true for GPU/hardware; relaxes kernel protections
  allowJIT         = false;  # true for JIT runtimes (Node.js, CUDA, Alloy)
  extraHardening   = false;  # true adds the strict set (empty capabilities, UMask=0077, …)
} // { ExecStart = "…"; };
```
 
Deviate through these flags. Don't hand-roll sandboxing.
 
</details>
 
## 10. Stacks in snowstack
 
A directory is a stack only if all of these hold:
 
1. It composes **two or more** snowbank services.
2. It registers `nixosModules.stack--<id>` with one surface, `services.<id>`, and one `enable`. Importing it starts nothing.
3. **Tunables** use `lib.mkDefault`; **wiring** (datasources, scrape jobs, receivers) is plain and additive. It never uses `mkForce` and never writes port numbers.
4. It contains no service logic. It may carry **domain content** (alert rules, dashboards, runbooks, checklists) and feed it to services through their options.
5. It names no consumer and uses no secrets manager.
6. It does not import other stacks.
7. Fleet facts arrive through an **adapter** written by the consumer.
 
A host can therefore override a tunable either on the stack's surface or directly on the underlying service.
 
## 11. Consuming services and stacks
 
Pin tags, never branches, and keep **one** snowbank revision in the lock:
 
```nix
inputs = {
  snowbank  = { url = "github:Temhr/snowbank/<tag>";  inputs.nixpkgs.follows = "nixpkgs"; };
  snowstack = {
    url = "github:Temhr/snowstack/<tag>";
    inputs.nixpkgs.follows = "nixpkgs";
    inputs.snowbank.follows = "snowbank";
  };
};
```
 
A consumer connects the layers in four places:
 
```
 snowbank                          snowstack         nixlab
 ────────────────────────────      ──────────────    ────────────────────────────
 services/<name>/ servc--<name> ─► stacks/<stack>    external/services.nix (shim)
 core/ (snow.svc helpers)          stack--<stack> ◄─ stacks/<stack>.nix (adapter)
 flake/ci/harness.nix              wires snowbank    policy/ (service values)
                                   services          sops/ (secret files)
```
 
| Piece | Job | Location in nixlab |
|---|---|---|
| **Shim** | Re-exports snowbank's `servc--*` modules as if they were local | `external/services.nix` |
| **Policy** | Supplies values for shared services; declares no options and defines no units | `policy/` |
| **Adapter** | Translates fleet facts into a stack's options; contains no service logic | `stacks/` |
| **Secrets** | Turns encrypted files into the paths services expect | `sops/` |
 
## 12. Catalogue
 
### Services
 
The authoritative options are in each `services/<name>/default.nix`.
 
| Group | Services |
|---|---|
| Applications | `bookstack`, `comfyui` (with `-extensions` and `-models`), `glance`, `hermes`, `home-assistant`, `homepage`, `matrix`, `node-red`, `ollama`, `syncthing`, `waydroid`, `wiki-js`, `zola` |
| Infrastructure | `fleet-gitops`, `wifi-hotspot`, `state-backup`, `maintenance-log` |
| Observability | `prometheus`, `alertmanager`, `loki`, `alloy`, `grafana`, `ntfy`, `host-exporters` |
 
### Observability default ports
 
| Service | Port | Service | Port |
|---|---|---|---|
| Prometheus | 9090 | ntfy | 2586 |
| Alertmanager | 9093 | Alloy | 12345 |
| Grafana | 3101 | Node exporter | 9100 |
| Loki (gRPC) | 3100 (9096) | smartctl / blackbox | 9633 / 9115 |
 
### The observability stack
 
`stack--observability` composes Prometheus, Alertmanager, ntfy, Loki, Alloy, Grafana, host exporters, a maintenance log and state backups. It ships about 60 alerts with runbooks, plus dashboards and health scripts.
 
| Surface (`services.observability.*`) | Controls |
|---|---|
| `enable`, `dataDir`, `openFirewall` | The stack as a whole |
| `access.{interfaces,expose}`, `publicHost` | Who can reach what |
| `probes.{gateway,icmpTargets,tcpTargets}` | Reachability checks |
| `notifications.{ntfyAuth,topics,…}` | Alert delivery |
| `prometheus.*`, `loki.*` | Retention, scraping, maintenance alerts |
| `integrations.*` | Optional extras such as Traefik and NVIDIA |
 
| Output | Meaning |
|---|---|
| `nixosModules.stack--observability`, `.default` | The stack |
| `lib.observabilityHostChecks` | Validates the rendered configs of a consumer's real hosts |
| `packages.fingerprint` | Normalised dump of rendered configs and units |
| `apps.mon-check`, `mon-snapshot`, `mon-unitdiff` | Operations scripts |
| `checks.*` | The stack's tests |
 
## 13. Verification
 
| Layer | Command | Proves |
|---|---|---|
| Format | `nix fmt` | Consistent style (alejandra) |
| Boundary | `grep -rniE 'nixlab\|specialArgs\|allHosts\|hostMeta' services/` (snowbank), `grep -rniE 'nixlab' stacks/` (snowstack) | No consumer leakage (code and comments; snowstack's README may mention it) |
| Isolation | `nix build .#checks.x86_64-linux.harness-<name>` (snowbank) | A module builds with nothing from a consumer |
| Repository | `nix flake check` | Configs, rules, docs and hooks pass |
| Fleet | `nix run .#build-all` (nixlab) | Every host builds |
| Parity | Compare `toplevel.drvPath` before and after | A refactor changed nothing |
| Rendered output | Compare `packages.fingerprint` (snowstack) | Monitoring config is unchanged |
| Runtime | `mon-check` on a host | Units, endpoints, targets, rules and alert links work |
 
snowstack's checks include `promtool`, `amtool`, Loki and Alloy validation, rule unit tests, runbook coverage for every alert, dashboard lint, shellcheck, double-import and option-reference freshness. `nix build .#vm-smoke` boots the whole stack in a VM (needs KVM).
 
The harness builds each service **disabled**, so consumers remain the real integration test.
 
<details>
<summary><b>Parity helpers</b> (save as <code>~/helpers.sh</code> and <code>source</code> it)</summary>
 
```bash
export NIXLAB=$HOME/flakes/nixlab BASE=$HOME/baseline
export HOSTS="nixace nixnas1 nixnas2 nixsun nixtop nixvat nixzen"
 
drvs() {   # drvs <label>: one derivation path per host
  mkdir -p "$BASE/drv"; cd "$NIXLAB" || return 1
  for h in $HOSTS; do
    echo "$h $(nix eval --raw ".#nixosConfigurations.$h.config.system.build.toplevel.drvPath" $NIXFLAGS)"
  done > "$BASE/drv/$1"
}
drvdiff() { diff "$BASE/drv/$1" "$BASE/drv/$2" && echo "IDENTICAL: $1 == $2"; }
 
snap() {   # snap <label>: units, ports, timers, secrets and users
  local out="$BASE/$1" h p a u; rm -rf "$out"; mkdir -p "$out"; cd "$NIXLAB" || return 1
  for h in $HOSTS; do
    local c=".#nixosConfigurations.$h.config"
    p=$(nix build "$c.system.build.toplevel" --no-link --print-out-paths $NIXFLAGS) || return 1
    mkdir -p "$out/$h/units"
    for u in "$p"/etc/systemd/system/*.service "$p"/etc/systemd/system/*.timer; do
      [ -f "$u" ] && sed -E 's#/nix/store/[a-z0-9]{32}-#/nix/store/#g' "$u" > "$out/$h/units/$(basename "$u")"
    done
    for a in networking.firewall.allowedTCPPorts networking.firewall.allowedUDPPorts systemd.tmpfiles.rules; do
      nix eval --json "$c.$a" $NIXFLAGS > "$out/$h/$a.json"
    done
    nix eval --json "$c.systemd.timers" --apply builtins.attrNames $NIXFLAGS > "$out/$h/timers.json"
    nix eval --json "$c.sops.secrets" $NIXFLAGS \
      --apply 'builtins.mapAttrs (_: s: { inherit (s) owner group restartUnits; })' > "$out/$h/sops.json"
    nix eval --json "$c.users.users" $NIXFLAGS \
      --apply 'builtins.mapAttrs (_: u: { inherit (u) uid group extraGroups; })' > "$out/$h/users.json"
  done
}
snapdiff() { diff -ru "$BASE/$1" "$BASE/$2" && echo "IDENTICAL: $1 == $2"; }
```
 
Run `drvs before && snap before` on `main`, make the change on a branch, then `drvs after && drvdiff before after`. Compare on the **same lock file**, or you will also be comparing nixpkgs revisions.
 
After a pure move the diff is empty. After an intended change, explain every line, especially ports, uids, unit names, timers, state paths and secret mappings.
 
</details>
 
<details>
<summary><b>Comparing fingerprints</b> (run in the snowstack checkout)</summary>
 
Build into `$BASE/obs-fp-old` before the change and `$BASE/obs-fp-new` after it:
 
```bash
export BASE=$HOME/baseline; OUT=$BASE/obs-fp-new      # use obs-fp-old for the first run
FP=$(nix build .#packages.x86_64-linux.fingerprint $NIXFLAGS --no-link --print-out-paths) &&
rm -rf "$OUT" && mkdir -p "$BASE" && cp -rL "$FP"/. "$OUT" && chmod -R u+w "$OUT" &&
sed -i -E 's#/nix/store/[a-z0-9]{32}-#/nix/store/#g' "$OUT"/*.json
 
diff -ru $BASE/obs-fp-old $BASE/obs-fp-new && echo "FINGERPRINT IDENTICAL"
```
 
</details>
 
## 14. Cross-repository development
 
Keep the checkouts side by side, for example `~/flakes/{nixlab,snowbank,snowstack}`.
 
```bash
export NIXFLAGS="--override-input snowbank path:$HOME/flakes/snowbank --override-input snowstack path:$HOME/flakes/snowstack"
nix flake check $NIXFLAGS
nix build .#nixosConfigurations.<host>.config.system.build.toplevel $NIXFLAGS
```
 
`NIXFLAGS` exists only in the shell that exported it. **Never** pass `--override-input` to `nix flake lock`, and never commit a `path:` lock entry.
 
### Release order
 
Dependencies are released before their consumers.
 
```
 snowbank                  snowstack                        nixlab
 ─────────────────         ──────────────────────           ──────────────────────
 check, merge        ──►   bump snowbank pin, lock    ──►   bump both tags, lock
 tag vX.Y.Z, push          changelog, check                 one snowbank revision?
                           tag vA.B.C, push                 parity, canary, merge
```
 
- snowstack's release workflow reads the `## A.B.C` section of the stack's `CHANGELOG.md`.
- Never move or reuse a tag. Fix a bad release with a new patch version.
- Tags starting `observability-v…` in snowstack are imported history, not releases.
- Confirm the lock holds one snowbank revision. This should print `1`:
 
```bash
jq '[.nodes|to_entries[]|select(.key|startswith("snowbank"))]|length' flake.lock
```
 
## 15. Extending the project
 
### A new service (snowbank)
 
1. Create a branch and `services/<name>/default.nix` from the template below.
2. Add `<name> = ["servc--<name>"];` to `groups` in `flake/ci/harness.nix`, including any companions.
3. `git add -A`, build the harness check and run the boundary grep.
4. Add a catalogue line and a changelog entry.
5. Merge, tag and push. Then [use it in nixlab](#26-how-to-guides).
 
<details>
<summary><b>Service module template</b></summary>
 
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
      port = lib.mkOption { type = lib.types.port; default = 8080; description = "Listening port."; };
      listenAddress = lib.mkOption { type = lib.types.str; default = "127.0.0.1"; description = "Bind address."; };
      dataDir = lib.mkOption { type = lib.types.str; default = "/var/lib/<name>"; description = "State directory."; };
      openFirewall = lib.mkOption { type = lib.types.bool; default = false; description = "Open the port."; };
      extraUsers = lib.mkOption { type = lib.types.listOf lib.types.str; default = []; description = "Users added to the service group."; };
      secretsEnvFile = lib.mkOption { type = lib.types.nullOr lib.types.path; default = null; description = "Path to an environment file with secrets."; };
    };
 
    config = lib.mkIf cfg.enable {
      users.groups.<name> = {};
      users.users = lib.mkMerge ([ { <name> = { isSystemUser = true; group = "<name>"; }; } ]
        ++ map (u: { ${u}.extraGroups = [ "<name>" ]; }) cfg.extraUsers);
 
      systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0770 <name> <name> -" ];
 
      systemd.services.<name> = {
        description = "<Name> daemon";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        serviceConfig = mkServiceHardening { writablePaths = [ cfg.dataDir ]; } // {
          ExecStart = "${pkgs.<name>}/bin/<name> --port ${toString cfg.port}";
          User = "<name>";
          Group = "<name>";
          Restart = "on-failure";
          EnvironmentFile = lib.optional (cfg.secretsEnvFile != null) cfg.secretsEnvFile;
        };
      };
 
      networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall (mkFirewallPorts {
        domain = null;
        inherit (cfg) listenAddress;
        servicePort = cfg.port;
      });
    };
  };
}
```
 
</details>
 
### A new stack (snowstack)
 
1. Check it against the [stack rules](#10-stacks-in-snowstack).
2. Create `stacks/<id>/` with `README.md`, `CHANGELOG.md`, `stacks/<id>.nix` and any domain content as plain files.
3. Add `(inputs.import-tree ./stacks/<id>/flake)` and `(inputs.import-tree ./stacks/<id>/stacks)` to `flake.nix`, for the folders that exist.
4. Test with a harness host, a toplevel build and a double import. Every alert needs a runbook.
5. Once a second stack exists, prefix check and package names with `<id>-`.
6. Release, then write an adapter in the consumer.
 
<details>
<summary><b>Stack module template</b></summary>
 
```nix
{ inputs, ... }: {
  flake.nixosModules.stack--<id> = { config, lib, ... }: let cfg = config.services.<id>; in {
    imports = [
      inputs.snowbank.nixosModules.servc--<a>
      inputs.snowbank.nixosModules.servc--<b>
    ];
    options.services.<id> = {
      enable = lib.mkEnableOption "the <id> stack";
      dataDir = lib.mkOption { type = lib.types.str; default = "/data"; description = "State root."; };
    };
    config = lib.mkIf cfg.enable {
      snow.services.<a> = {
        enable = true;
        dataDir = lib.mkDefault "${cfg.dataDir}/<a>";   # tunable
        extraScrapeConfigs = [                          # wiring (if <a> offers it)
          {
            job_name = "<b>";
            static_configs = [ { targets = [ "127.0.0.1:${toString config.snow.services.<b>.port}" ]; } ];
          }
        ];
      };
      snow.services.<b>.enable = true;
    };
  };
}
```
 
</details>
 
### A new alert or dashboard
 
- **Alert:** add the rule to `stacks/observability/maintenance/alerts.nix`, a runbook at `docs/runbooks/<Alert>.md` (from `_template.md`) and a rule test under `flake/ci/_tests`. Add a `requires` gate if it needs an optional exporter.
- **Dashboard:** add the JSON to the Grafana service in snowbank, then list its name in `snow.services.grafana.extraDashboards`.
- **Option changes:** regenerate the reference from the snowstack root:
 
```bash
OUT=$(nix build .#options-doc --no-link --print-out-paths)
cat "$OUT" > stacks/observability/docs/reference/options.md
```
 
### Changing an existing module
 
- **Refactor:** every consumer's derivation must stay identical.
- **Behaviour change:** the diff must contain exactly the intended change.
- **New option:** not breaking if its default reproduces current behaviour.
 
### Renaming or removing
 
1. Find every use across all three checkouts, including docs, golden files and regexes that name units.
2. Update the module, then every consumer reference in **one** commit.
3. Mark the change **Breaking** in the changelog, bump the minor version, release in order and canary.
 
Beware of overlapping strings during search-and-replace (`services.observability-backup` also matches inside `systemd.services.observability-backup`).
 
---
 
# Part III: nixlab
 
## 16. The fleet at a glance
 
| Role | Hosts |
|---|---|
| Desktops and laptops | `nixace`, `nixsun`, `nixtop`, `nixvat`, `nixzen` |
| NAS | `nixnas1`, `nixnas2` |
 
The fleet is `x86_64-linux`, built from `nixos-26.05` or `nixos-unstable` per host. The main user is `temhr`.
 
Three kinds of metadata describe what exists, and builders turn it into configuration:
 
```
                              flake.nix
              ┌───────────────────┼───────────────────┐
              ▼                   ▼                   ▼
        hardwareMeta           hostsMeta          usersMeta          ← flake/data/
      (physical facts)     (network identity)      (who)
              ▼                   ▼                   ▼
      mkHardwareProfile         mkHost          mkHomeUsersForHost   ← flake/builders/
              └───────────────────┼───────────────────┘
                                  ▼
                        Profile Composition
              (hardware/, hosts/, home/ profile-*.nix)
                                  ▼
        flake.nixosConfigurations.<host>  +  home-manager.users.<user>
```
 
## 17. Repository layout
 
```
nixlab/
├── flake.nix                 # delegates to flake-parts + import-tree; pins snowbank and snowstack
├── flake.lock
├── .sops.yaml                # age recipient rules
├── flake/
│   ├── data/                 # pure attrsets: hosts, users, hardware
│   ├── schema/               # option declarations and mk*Meta constructors
│   ├── builders/             # fleet.nix (mkFleet), nsops.nix (mkNsops)
│   ├── ci/                   # checks, apps, packages, observability integration
│   └── pkgs.nix              # overlays and nixpkgsConfig
├── external/services.nix     # the snowbank shim
├── policy/                   # systm--policy--* and the service registry
├── hardware/
│   ├── common/{drivers,mounts}/, profile-*.nix
│   └── <machine>.nix
├── hosts/
│   ├── common/{core,apps,desktop,automation,hardware,debug}/, profile-*.nix
│   └── <hostname>.nix
├── home/
│   ├── common/{core,apps,shell}/, profile-*.nix
│   ├── files/bash/
│   └── users/                # per user@host extra modules
├── modules/nixos/system/cachix.nix
├── stacks/
│   ├── observability.nix     # adapter
│   └── agent-infra.nix       # local stack, unfinished
├── sops/                     # nsops--* modules and encrypted files
├── overlays/  shells/  cachix/  pkgs/
├── lib/_host-template.nix    # reference only, never imported
├── docs/{wiki,migration}/
└── bin/                      # hand-run scripts
```
 
### Entry point
 
`flake.nix` only delegates:
 
```nix
outputs = inputs @ { flake-parts, ... }:
  flake-parts.lib.mkFlake { inherit inputs; } {
    systems = [ "x86_64-linux" ];
    imports = [
      (inputs.import-tree ./flake)     # data, schema, builders, pkgs, ci
      (inputs.import-tree ./external)  # snowbank shim
      (inputs.import-tree ./policy)    # systm--policy--*, serviceRegistry
      (inputs.import-tree ./hardware)  # hardw--*
      (inputs.import-tree ./home)      # home--*
      (inputs.import-tree ./hosts)     # hosts--* and nixosConfigurations
      (inputs.import-tree ./modules)   # nixlab-only modules
      (inputs.import-tree ./stacks)    # adapters and local stacks
      (inputs.import-tree ./overlays)  # flake.overlays.*
      (inputs.import-tree ./shells)    # devShells
      (inputs.import-tree ./sops)      # nsops--*
    ];
  };
```
 
Key inputs are tag-pinned `snowbank` and `snowstack`, `hermes-agent` (which follows `snowbank/hermes-agent`), `sops-nix`, `home-manager` and several nixpkgs channels.
 
### Directory reference
 
| Folder | What a file here becomes | Requirement |
|---|---|---|
| `flake/` | Orchestration every other folder depends on | Depends on no other folder's internals |
| `external/` | Re-exported snowbank services | A name defined here and locally is a duplicate-definition error |
| `policy/` | Fleet values | Sets options; declares none, defines no units |
| `hardware/` | Machine and hardware-role modules | Never keys off the hostname; mount modules take devices and peers as options |
| `hosts/` | NixOS systems and features | `core/` is unconditional; `apps/` and friends have options; `debug/` is never in a profile |
| `home/` | Home Manager modules | Per-user layer only; system daemons belong in `hosts/` |
| `modules/` | The few nixlab-only modules | Services belong in snowbank |
| `stacks/` | Adapters and local stacks | Translate or compose; no service logic |
| `sops/` | Secrets wiring | One module and one encrypted file per service |
| `overlays/`, `shells/`, `cachix/`, `pkgs/` | Single-purpose outputs | One thing per file |
| `lib/`, `bin/`, `docs/` | Templates, scripts, notes | Never part of a system |
 
<details>
<summary><b><code>flake/</code> file by file</b></summary>
 
| File | Responsibility | Output | Must |
|---|---|---|---|
| `data/hardware-meta.nix` | Per-machine hardware facts | `flake.lib.hardwareMeta` | Be pure data built with `mkMachineMeta` |
| `data/hosts-meta.nix` | Addresses, interfaces, channel, users | `flake.lib.hostsMeta` | Be pure data built with `mkHostMeta` |
| `data/users-meta.nix` | Accounts, groups and home settings | `flake.lib.usersMeta` | Be a pure attrset |
| `schema/options.nix` | Makes `flake.lib` and `flake.homeModules` mergeable | Option declarations | Stay declaration-only |
| `schema/hardware.nix`, `hosts.nix` | Constructors with validation and defaults | `mkMachineMeta`, `mkHostMeta` | Reject mistyped fields, never yield silent `null` |
| `builders/fleet.nix` | `mkFleet` and the builders | `flake.lib.mk*` | Take all inputs as arguments |
| `builders/nsops.nix` | The common secrets-module shape | `flake.lib.mkNsops` | Handle names and paths, never values |
| `pkgs.nix` | Overlays and `nixpkgsConfig` | `flake.lib.overlays`, `.nixpkgsConfig` | Be the only definition |
| `ci/checks.nix` | Pre-commit hooks and formatter | `checks`, `formatter` | Be unused by hosts |
| `ci/apps.nix` | `build-all` | `apps.build-all` | Same |
| `ci/packages.nix` | Imports `pkgs/` | `packages` | Same |
| `ci/observability-integration.nix` | Runs snowstack's host checks on `nixnas1` and `nixsun` (one per channel) | `checks` | Call the upstream hook, not copy it |
 
</details>
 
## 18. Metadata
 
Physical hardware, host identity and user identity are independent axes. Any user can be assigned to any host, and one hardware role can serve several machines.
 
| Axis | Question | File | Keyed by | Independent of |
|---|---|---|---|---|
| `hardwareMeta` | What is this physical machine? | `flake/data/hardware-meta.nix` | Machine name | Hostname, users |
| `hostsMeta` | Which system is this on the network? | `flake/data/hosts-meta.nix` | Hostname | Physical hardware |
| `usersMeta` | Who is each user? | `flake/data/users-meta.nix` | Username | Hostname, hardware |
 
**Machine names are not hostnames.** `hardw--zb17g1-k3` or `m720q-nas1` names a physical box; `nixace` names a system.
 
### Hardware
 
```nix
zb17g1-k3 = mkMachineMeta {
  cpuVendor = "intel";
  initrdAvailableKernelModules = [ "xhci_pci" "ehci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" "rtsx_pci_sdmmc" ];
  kernelModules = [ "kvm-intel" ];
};
```
 
### Hosts
 
```nix
nixace = mkHostMeta {
  address = "10.0.0.200";
  homeUsers   = [ "temhr" ];          # Home Manager profiles
  systemUsers = [ "temhr" "guest" ];  # NixOS accounts
  primaryUser = "temhr";              # becomes nixlab.mainUser
  # also: ethIface, wifiIface, hostId, nixpkgsInput, …
};
```
 
### Users
 
Each user has up to three blocks:
 
```nix
temhr = {
  account = {                      # passed verbatim to users.users.temhr
    isNormalUser = true;
    uid = 1000;
    group = "temhr";
    extraGroups = [ "wheel" "networkmanager" /* … */ ];
    openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAA…" ];
  };
  groupConfig.gid = 1000;          # extra attributes for the user's group
  home = {                         # Home Manager layer
    gitName = "Temhr";
    gitEmail = "9110264+Temhr@users.noreply.github.com";
    defaultProfile = "desktop";
    hostOverrides = {
      nixnas1 = { profile = "minimal"; };
      nixace  = { extraModules = [ self.homeModules.temhr-nixace-extra ]; };
      # …
    };
  };
};
```
 
| User | Account | Home Manager | Notes |
|---|---|---|---|
| `temhr` | uid and gid 1000, in `wheel` | Yes | `minimal` on the NAS hosts; an extra module on each desktop or laptop |
| `guest` | uid and gid 1100 | No | No privileges and no SSH key; local login only |
 
### Escape hatches
 
Use these only when something is genuinely unique:
 
- `home/users/<user>-<host>.nix`, wired through `home.hostOverrides.<host>.extraModules`
- `hardwareMeta.<machine>.extraConfig` for unusual boot requirements
 
## 19. Builders and build flows
 
`mkFleet` receives the metadata, overlays, `nixpkgsConfig`, inputs, `self` and common modules explicitly, then publishes these:
 
| Function | Consumes | Does |
|---|---|---|
| `mkHardwareProfile "<machine>"` | `hardwareMeta` | Filesystem layout, initrd, kernel modules, microcode |
| `mkHost { name; modules; }` | `hostsMeta`, overlays, `nixpkgsConfig` | Assembles a `nixosConfiguration` |
| `mkHomeUser`, `mkHomeUsersForHost` | `hostsMeta`, `usersMeta` | Home Manager profiles for a host |
| `mkSystemUser`, `mkSystemUsersForHost`, `mkSystemGroupsForHost`, `mkSystemPolicyForHost` | `hostsMeta`, `usersMeta` | NixOS accounts, groups and related settings |
| `mkNsops { … }` | Arguments | An `nsops--<service>` secrets module |
 
A login account (`systemUsers`) and a Home Manager profile (`homeUsers`) are separate assignments.
 
### Host build flow
 
```
hosts/<hostname>.nix
  → modules = [ hardw--<machine>, hosts--<hostname>, hosts--profl--*, … ]
       hardw--<machine> imports (self.lib.mkHardwareProfile "<machine>")
         → asserts hardwareMeta.<machine> exists
         → sets fileSystems/swapDevices and boot settings
  → self.lib.mkHost { name; modules; }
    → asserts hostsMeta.<hostname> exists
    → resolves nixpkgsInput and system
    → injects specialArgs: allHosts, hostMeta, self, inputs, flakePath, nixpkgsSource, self'
    → composes common modules ++ modules ++ [ hostName, hostId, pkgs pin, registry pin ]
      → flake.nixosConfigurations.<hostname>
```
 
Those `specialArgs` are available to nixlab modules only.
 
### Home Manager build flow
 
```
hosts--core--home-manager-config (imported by hosts--profl--base)
  → home-manager.users = self.lib.mkHomeUsersForHost config.networking.hostName
    → for each user in hostsMeta.<hostname>.homeUsers:
      → self.lib.mkHomeUser { username; hostName; }
        → resolves usersMeta.<user>.home.hostOverrides.<hostName> or {}
        → imports home--profl--base ++ (optional) home--profl--desktop ++ extraModules
        → sets home.username, homeDirectory, stateVersion and git identity
```
 
NixOS accounts follow the same pattern through `mkSystemUsersForHost`, consumed by `hosts/common/core/-users.nix`.
 
## 20. Profiles and module names
 
| Prefix | Layer |
|---|---|
| `hardw--<machine>` | One per physical machine |
| `hardw--profl--` | Hardware role compositions |
| `hardw--core--` | Universal hardware modules |
| `hardw--mounts--` | Filesystem, NFS and ZFS mounts |
| `hosts--<hostname>` | Host identity and feature selections |
| `hosts--profl--` | NixOS profile compositions |
| `hosts--core--` | Universal NixOS modules |
| `hosts--deskt--` | Desktop-only modules |
| `hosts--apps--` | Toggleable applications |
| `hosts--autom--` | Fleet-specific scheduled tasks |
| `hosts--hardw--` | Shared hardware concerns |
| `hosts--debug--` | Opt-in diagnostics |
| `home--profl--` | Home Manager profile compositions |
| `home--core--`, `home--apps--`, `home--shell--` | Universal, toggleable and shell modules for users |
| `nsops--<service>` | Secrets wiring |
| `servc--<name>` | Services from snowbank, via the shim |
| `stack--<name>` | Adapters and local stacks |
| `systm--` | Cross-cutting modules (`systm--policy--*`, `systm--cachix`) |
 
```
# nix flake show (abbreviated)
├───nixosConfigurations
│   ├───nixace, nixnas1, nixnas2, nixsun, nixtop, nixvat, nixzen
├───nixosModules
│   ├───hardw--zb17g4-p5, hardw--profl--workstation-nvidia, hosts--nixace, servc--glance,
│   │   nsops--glance, systm--policy--ports, stack--observability, …
├───homeModules
│   ├───home--profl--base, home--profl--desktop, home--core--config-git, home--apps--browsers, …
```
 
| Side | Profile | Composed of | Applies to |
|---|---|---|---|
| Hardware | `mkHardwareProfile` (function) | Filesystem layout, boot facts, microcode | Every machine file |
| Hardware | `hardw--profl--workstation-nvidia` | NVIDIA driver, local `/data`, mirror-peer NFS | NVIDIA workstations and laptops |
| NixOS | `hosts--profl--base` | Boot, networking, Nix, SSH, sops, policy, GitOps timers, homepage, observability adapter, Home Manager, automation | Every host |
| NixOS | `hosts--profl--desktop` | Dev, gaming, media, productivity, virtualisation, desktop policy | Desktops and laptops |
| NixOS | `hosts--profl--nas` | Phone-media backup, NAS policy | NAS hosts |
| Home | `home--profl--base` | Git, SSH, fastfetch, XDG folders, launchers, bash | Every Home Manager user |
| Home | `home--profl--desktop` | Browsers, terminals, virt-manager setting | Users resolved to `desktop` |
 
## 21. Fleet policy
 
`policy/` holds this fleet's values. `profile-base` imports the fleet-wide modules; role modules come from the desktop or NAS profile.
 
| Module | File | Sets | Style |
|---|---|---|---|
| `systm--policy--ports` | `ports.nix` | Default port per service | `mkDefault` |
| `systm--policy--users` | `users.nix` | `nixlab.mainUser` in every service's `extraUsers`; syncthing's `extraGroups` | `mkBefore` for `extraUsers` |
| `systm--policy--hostdata` | `hostdata.nix` | Host addresses for glance, homepage and bookstack | From `allHosts` and `hostMeta` |
| `systm--policy--fleet` | `fleet.nix` | GitOps timers: repo, user, checkout, SSH key, reboot | `mkOverride 900` |
| `systm--policy--base` | `base.nix` | Homepage and observability on every host | **Plain** |
| `systm--policy--desktop`, `--nas` | `roles.nix` | Expected mounts and access interfaces | Plain |
| `systm--policy--ai` | `ai.nix` | CUDA ollama and comfyui packages from overlays | Package choice |
| `self.lib.serviceRegistry` | `registry.nix`, `_service-registry.nix` | Service list read by the observability adapter | Data |
 
### Overriding policy from a host
 
| Policy set the value with | A host overrides it with |
|---|---|
| `mkDefault` or `mkOverride 900` | A plain assignment |
| A plain assignment (`base.nix`, `roles.nix`) | `lib.mkForce`, or for a stack tunable, the underlying service option |
 
For lists, a plain host assignment **adds to** a plain policy list. Use `mkForce` to replace it.
 
### Fleet default ports
 
| Service | Port | Service | Port |
|---|---|---|---|
| node-red | 1880 | bookstack | 6875 |
| homepage | 3000 | home-assistant | 8123 |
| wiki-js | 3001 | comfyui | 8188 |
| zola | 3003 | syncthing GUI | 8384 |
| glance | 3004 | hermes dashboard | 9119 |
| ollama web UI / API | 3007 / 11434 | | |
 
### The guard
 
Policy may be imported on hosts that lack a service, so each block checks `options` first:
 
```nix
{ ... }: {
  flake.nixosModules.systm--policy--<topic> = { lib, options, ... }: let
    has = n: lib.hasAttrByPath [ "snow" "services" n ] options;
  in {
    config = lib.mkMerge [
      (lib.optionalAttrs (has "<name>") {
        snow.services.<name>.<option> = lib.mkDefault <value>;
      })
    ];
  };
}
```
 
## 22. Secrets wiring
 
sops-nix manages age-encrypted files in `sops/`: `.yaml`, or `.env` with `format = "dotenv"` for `KEY=VALUE` consumers such as Alertmanager.
 
Each `nsops--<service>` module:
 
1. imports `servc--<service>`
2. declares `snow.services.<service>.secretsFile`, defaulting to the file beside it
3. declares the `sops.secrets` entries when the service is enabled
4. passes each decrypted path to a service option, never editing `systemd.services.*`
 
Most are a single `mkNsops` call:
 
```nix
{ self, ... }: {
  flake.nixosModules.nsops--<service> = self.lib.mkNsops {
    service = "<service>";               # name under snow.services
    module = "servc--<service>";
    file = ./<service>.yaml;
    secret = "<SERVICE>_ENV";            # key inside the encrypted file: keep it stable
    target = "secretsEnvFile";           # option that receives the path
    restartUnits = [ "<service>.service" ];
    # format, mode, owner, group, ownerOption, groupOption as needed
  };
}
```
 
Write the module by hand when it needs several secrets or derives ownership from another module. `sops.age.keyFile` is set once, in `hosts--core--sops`.
 
## 23. Observability
 
The stack is on every host. Its pieces come from three places:
 
```
 snowbank (services)               snowstack (stack)                          nixlab
 ───────────────────               ───────────────────────────────            ──────────────────────────────────────────
 servc--prometheus, -loki, …  ◄──  stack--observability (aggregator)  ◄───    stacks/observability.nix  (adapter)
                                   lib.observabilityHostChecks        ◄───    flake/ci/observability-integration.nix
                                                                              policy/base.nix, policy/roles.nix
                                   (test stand-ins for secrets only)          sops/observability-*.nix  (real secrets)
```
 
### The adapter
 
`stacks/observability.nix` registers nixlab's own `stack--observability`, which imports snowstack's module of the same name. The two live in different flakes (`self` and `inputs.snowstack`). Hosts only ever import nixlab's.
 
| nixlab fact | Becomes |
|---|---|
| `hostMeta.address`, `hostMeta.gateway` | `publicHost`, `probes.gateway` (`mkDefault`) |
| The service registry | `probes.tcpTargets` for each enabled service |
| `sops/alertmanager.env`, `sops/grafana.yaml` | `secretsFile` of the two `nsops--observability-*` modules |
| `nixlab.mainUser` | `extraUsers` on loki, grafana, alloy, ntfy and prometheus |
| Earlier fleet behaviour | NVIDIA Xid alert, ZFS member and scrub alerts, dashboard `timersRegex` |
 
### Fleet policy
 
```nix
# policy/base.nix: every host
services.observability = {
  enable = true;
  openFirewall = false;
  dataDir = "/data";
  access.expose = [ "grafana" "ntfy" "prometheus" ];
  notifications.ntfyAuth.enable = false;
  notifications.topics.storage.matchers = [ "category=~\"storage|backup\"" ];
  loki = { maintenance.enable = true; retention = "168h"; };  # maintenance log keeps 2 years
  prometheus = {
    maintenance.enable = true;
    maintenance.exporters.smartctl.enable = true;
    scrapeInterval = "60s";
    retention = "7d";
    retentionSize = "4GB";
  };
};
```
 
| Role | Expected mounts | Access interfaces |
|---|---|---|
| Desktop | `/data` | Wired and Wi-Fi |
| NAS | `/mirror` | Wired only |
 
A service is reachable from the network only if it is in `access.expose` **and** an interface is in `access.interfaces`. `base.nix` also enables homepage separately, listening on `0.0.0.0` with its port open.
 
### Per-host changes
 
```nix
services.observability.prometheus.retentionSize = lib.mkForce "20GB";   # policy value is plain
snow.services.grafana.extraDashboards = [ "zfs-monitoring" ];           # ZFS host
snow.services.prometheus.extraScrapeConfigs = [
  { job_name = "x"; static_configs = [ { targets = [ "127.0.0.1:9999" ]; } ]; }
];
```
 
Add receivers through `snow.services.alertmanager.receivers`. Generic alerts and dashboards belong in snowstack.
 
### Operating and upgrading
 
```bash
nix run github:Temhr/snowstack/<tag>#mon-check                   # health
nix run github:Temhr/snowstack/<tag>#mon-check -- --fire-test    # alert → Alertmanager → ntfy
nix run github:Temhr/snowstack/<tag>#mon-snapshot -- /tmp/before # compare before and after
sudo maintenance-log --section II.4 --task "Applied updates" --status completed
```
 
`<tag>` is the one in `inputs.snowstack.url`. If ntfy authentication is on, the fire test also needs `MON_NTFY_AUTH=reader:<password>`.
 
To upgrade, read the changelogs, follow the [release order](#14-cross-repository-development), then [canary](#25-deployment) one host.
 
## 24. Operations
 
### First install
 
```bash
# From a NixOS installer: partition, format and mount at /mnt
nixos-generate-config --root /mnt
git clone https://github.com/Temhr/nixlab.git /mnt/home/temhr/nixlab
cd /mnt/home/temhr/nixlab
# 1. Add the host (see How-to guides).
# 2. Put the age key at /mnt/var/lib/sops-nix/key.txt, and make sure it is a recipient.
git add -A
nixos-install --root /mnt --flake .#<hostname>
reboot
```
 
### Daily commands
 
```bash
lswitch   # sudo nixos-rebuild switch --flake $NIXLAB
ltest     # sudo nixos-rebuild test   --flake $NIXLAB
lboot     # sudo nixos-rebuild boot   --flake $NIXLAB && sudo reboot
lfup      # nix flake update          --flake $NIXLAB
nixhelp   # full alias reference
 
nix flake check        # evaluation, hooks, observability integration
nix run .#build-all    # build every host without switching
nix fmt
```
 
### Health check
 
```bash
# In each checkout, on main:
git pull && nix flake check
# In nixlab:
nix run .#build-all
# On a host:
nix run github:Temhr/snowstack/<tag>#mon-check
systemctl --failed
journalctl -u nixos-upgrade --since yesterday | tail -n 20
git -C ~/nixlab log --oneline -n 3
```
 
## 25. Deployment
 
Every host runs three timers from snowbank's `fleet-gitops` service, configured by `policy/fleet.nix`:
 
| Unit | Schedule | What it does |
|---|---|---|
| `nixos-upgrade` | 02:00 + up to 30 min | Builds `github:Temhr/nixlab` (`main`), `operation = "boot"`, **reboots** |
| `flake-update` | 23:40 + up to 1 h | In `~/nixlab`: pull with rebase, update **all** inputs, commit and push `flake.lock` |
| `fleet-gitops-pull` | 1 min after boot, then hourly | `git pull --rebase` in `~/nixlab` |
 
> [!WARNING]
> **Merging to `main` deploys to every host that night, with a reboot.**
 
- Don't leave a feature branch checked out in a host's `~/nixlab`. The timers will rebase it, update it and try to push.
- Tagged snowbank and snowstack inputs stay put through nightly updates.
- Other automation (`nix-gc`, home backup, ping watchdog, phone media) lives in `hosts/common/automation/`.
 
### Canary
 
Any behaviour change gets a canary. A change with identical derivations doesn't need one.
 
1. On the branch only, add `snow.services.fleet-gitops.pause = true;` to the canary's host file. **Never merge this line.**
2. Make sure the branch pins **tagged** versions, since the host builds from GitHub.
3. On the host:
 
```bash
sudo systemctl stop fleet-gitops-pull.timer flake-update.timer nixos-upgrade.timer
cd ~/nixlab && git fetch && git switch <branch>
sudo nixos-rebuild switch --flake .#$(hostname)
nix run github:Temhr/snowstack/<tag>#mon-check
# when finished:
git switch main && sudo nixos-rebuild switch --flake .#$(hostname)   # restores timers
```
 
### Before merging
 
- [ ] `nix flake check` and `nix run .#build-all` pass.
- [ ] Inputs are tags, with one snowbank revision and no `path:` entries.
- [ ] Parity is identical, or every difference is explained.
- [ ] No canary lines remain.
- [ ] Behaviour changes were canaried, and you know the rollback.
 
### Rollback
 
```bash
git revert -m 1 <merge-commit>   # on main: restores the previous pins
```
 
The `pre-three-repo` tags are a last resort.
 
### Updating inputs deliberately
 
Update and release snowbank first, then snowstack, then nixlab. For `hermes-agent`, change the tag in **snowbank's** `flake.nix` and check the `hermes` harness.
 
## 26. How-to guides
 
For every change: work on a branch, run `git add -A` before Nix commands and take a parity baseline on `main`.
 
<details>
<summary><b>Add a host</b></summary>
 
**1. Capture hardware facts** on the machine (this changes nothing):
 
```bash
nixos-generate-config --show-hardware-config
```
 
Add only machine-specific facts to `flake/data/hardware-meta.nix`:
 
```nix
<machine> = mkMachineMeta {
  cpuVendor = "intel";   # or "amd"
  initrdAvailableKernelModules = [ "xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" ];
  kernelModules = [ "kvm-intel" ];
};
```
 
**2. Create `hardware/<machine>.nix`.** Don't paste in the generated file.
 
```nix
{ self, ... }: {
  flake.nixosModules.hardw--<machine> = { ... }: {
    imports = [
      (self.lib.mkHardwareProfile "<machine>")
      self.nixosModules.hardw--profl--workstation-nvidia   # if it has an NVIDIA GPU
    ];
    # driver-nvidia.driver-branch = "l580";   # only to differ from the profile default, "l470"
  };
}
```
 
**3. Add it to `flake/data/hosts-meta.nix`:**
 
```nix
<hostname> = mkHostMeta {
  address = "10.0.0.XXX";
  ethIface = "enp0s31f6";            # ip link
  wifiIface = "wlp3s0";              # "" if none
  hostId = "XXXXXXXX";               # head -c 8 /etc/machine-id
  nixpkgsInput = "nixpkgs-stable";   # or "nixpkgs-unstable"
  homeUsers = [ "temhr" ];
  systemUsers = [ "temhr" "guest" ];
  primaryUser = "temhr";
};
```
 
**4. Create `hosts/<hostname>.nix`** (see also `lib/_host-template.nix`):
 
```nix
{ self, ... }: {
  flake.nixosConfigurations.<hostname> = self.lib.mkHost {
    name = "<hostname>";
    modules = [
      self.nixosModules.hardw--<machine>        # machine name, not hostname
      self.nixosModules.hosts--<hostname>
      self.nixosModules.hosts--profl--base      # required
      self.nixosModules.hosts--profl--desktop   # or hosts--profl--nas
    ];
  };
 
  flake.nixosModules.hosts--<hostname> = { ... }: {
    gShells.DE = "plasma6";      # desktop profile
    system.stateVersion = "<release first installed>";
  };
}
```
 
Don't set the main user or Home Manager users here. They come from metadata.
 
**5. Verify and deploy:**
 
```bash
git add -A && nix flake check
nix eval .#nixosConfigurations.<hostname>.config.boot.initrd.availableKernelModules --json
sudo nixos-rebuild switch --flake .#<hostname>
```
 
Check that the module list matches step 1.
 
</details>
 
<details>
<summary><b>Add a user</b></summary>
 
**1. Add to `flake/data/users-meta.nix`:**
 
```nix
rhmet = {
  account = {
    isNormalUser = true;
    group = "rhmet";
    extraGroups = [ "networkmanager" ];
    openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAA… rhmet" ];
  };
  home = {   # omit for an account without Home Manager
    gitName = "Rhmet";
    gitEmail = "rhmet@example.com";
    defaultProfile = "desktop";
    hostOverrides = {};
  };
};
```
 
**2. Add the name** to `systemUsers` (and `homeUsers`) for each host in `hosts-meta.nix`.
 
**3. Optional per-host extras**, in `home/users/<user>-<host>.nix`:
 
```nix
{ ... }: {
  flake.homeModules.<user>-<host>-extra = { pkgs, ... }: {
    home.packages = [ pkgs.nvtopPackages.nvidia ];
  };
}
```
 
Then set `home.hostOverrides.<host>.extraModules = [ self.homeModules.<user>-<host>-extra ];`.
 
**4. Verify:** `git add -A && nix flake check`, then rebuild.
 
</details>
 
<details>
<summary><b>Use a service on a host</b></summary>
 
For a new module, [create it in snowbank](#15-extending-the-project) first.
 
1. Bump the snowbank tag, or use `$NIXFLAGS` while developing.
2. Add a fleet port in `policy/ports.nix`, following the existing guarded entries. `users.nix` needs no edit.
3. [Add secrets](#22-secrets-wiring) if needed.
4. In `hosts/<hostname>.nix`:
 
```nix
# in modules = [ … ]
self.nixosModules.servc--<name>
self.nixosModules.nsops--<name>       # if it has secrets
 
# in hosts--<hostname>
snow.services.<name> = {
  enable = true;
  openFirewall = true;                # also set listenAddress to reach it remotely
  listenAddress = "0.0.0.0";
  dataDir = "/data/<name>";
};
```
 
5. Optionally expose `/metrics` through `extraScrapeConfigs`, and register the service for TCP probing.
6. Verify that only the intended host changed.
 
</details>
 
<details>
<summary><b>Add a secret</b></summary>
 
1. Create `sops/<service>.nix` ([shape](#22-secrets-wiring)).
2. Create the encrypted file with `sops sops/<service>.yaml`.
3. Import `self.nixosModules.nsops--<service>` in the host.
4. `git add -A && nix flake check`, then rebuild.
 
A new machine's age key must be listed in `.sops.yaml`, and existing files re-keyed with `sops updatekeys <file>`.
 
</details>
 
<details>
<summary><b>Change a fleet value</b></summary>
 
- **Every host:** edit the matching module in `policy/`.
- **One host:** override it in the host file ([which form](#21-fleet-policy)).
- **A new option:** add a guarded assignment, then check one host with the service and one without.
 
</details>
 
## 27. Troubleshooting
 
| Symptom | Cause | Fix |
|---|---|---|
| Path "is not tracked by Git", or a new file is ignored | Untracked file, or an `import-tree` line for a folder that no longer exists | `git add -A`; remove the stale line |
| `attribute 'servc--x' missing` | `NIXFLAGS` unset, or the pinned tag is older | Export it, or tag and bump |
| `option 'snow.services.x.y' does not exist` | Unguarded policy, or a leftover renamed option | Use the guard; search for the old name |
| `conflicting definition values` | Two plain assignments, often host against `base.nix` | Use `mkForce` in the host |
| Infinite recursion in policy | Deciding what to define from `config` | Decide from `options` |
| A list lost entries | It was wrapped in `mkDefault` or `mkOverride` | Assign it plainly |
| Duplicate definition of `servc--x` | Module exists locally and through the shim | Delete the local copy |
| Duplicate option declaration | Module imported twice without identity | Wrap with `snow.keyed` |
| Option reference check fails | Generated docs are stale | [Regenerate](#15-extending-the-project) |
| Fingerprint differs after a move | A rename missed an indirect spelling | Search every spelling |
| Checks fail after moving files | CI assumes the old paths | Point them at the new ones |
| Lock fetch fails on an odd tag | Placeholder text left in the URL | Fix the tag in `flake.nix` |
| Two snowbank nodes or a `path:` lock entry | Missing `follows`, or locked with overrides | Fix and re-lock |
| Release notes not found | Changelog heading has a `v` | Use `## X.Y.Z` |
| `mon-check` reports a missing unit | A regex or alert names the old unit | Update them together |
| ollama or comfyui package differs | Policy condition and `acceleration` disagree | Check `policy/ai.nix` |
 
## 28. Reference
 
### Glossary
 
| Term | Meaning here |
|---|---|
| **Adapter** | Module translating fleet facts into a stack's options |
| **Canary** | One host that runs a change before the rest |
| **Parity** | Identical derivations before and after a change |
| **Policy** | Fleet values for shared modules |
| **Shim** | The re-export of snowbank services |
| **Wiring / tunable** | A connection between services / a value meant to be changed |
 
### Commands for current facts
 
```bash
nix eval .#nixosConfigurations.<host>.config.snow.services.<name> --json   # resolved values
nix flake metadata --json | jq '.locks.nodes | keys'                       # locked inputs
git -C ~/flakes/<repo> tag --sort=-v:refname | head -n 3                   # latest tags
grep -rn '<name>' hosts policy sops stacks                                 # where it is used
```
 
### Known limitations and roadmap
 
These are **not built yet**:
 
- Claims checking for unique ports, paths and topic names
- A per-host service registry (`snow.registry`), replacing the two copies of the homepage registry
- Shared developer tooling exported by snowbank
- Cross-stack coexistence tests, output prefixes and a `mkStack` constructor
- Multi-tenant ntfy
 
Also:
 
- ollama's `acceleration` still uses a GPU-specific CUDA label.
- `stacks/agent-infra.nix` is unfinished.
 
### Further documentation
 
- [snowbank README](https://github.com/Temhr/snowbank): service catalogue and module rules
- [snowstack README](https://github.com/Temhr/snowstack): stacks, testing and releases
- `docs/wiki/`: how-to notes
- `docs/migration/`: how the project was split into three repositories
 
### Acknowledgments
 
- [Misterio77](https://github.com/Misterio77/nix-starter-configs): base configuration structure
- [EmergentMind](https://www.youtube.com/@Emergent_Mind): educational videos
- [Vimjoyer](https://www.youtube.com/@vimjoyer): educational videos
- The NixOS community for extensive documentation and support
- Little, by little, by a lot: rewritten almost entirely with Claude
