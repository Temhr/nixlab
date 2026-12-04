{
  description = "Modular Nixlab Config";

  # ==========================================================================
  # INPUTS - External flake dependencies
  # ==========================================================================

  inputs = {
    # Core NixOS package collections (25.11 as default)
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-master.url = "github:nixos/nixpkgs/master";

    # flake-parts for dendritic pattern
    flake-parts.url = "github:hercules-ci/flake-parts";
    # import-tree recursively discovers every .nix file
    import-tree.url = "github:vic/import-tree";

    # Version Pinned Apps (2026-05-16).
    # https://github.com/NixOS/nixpkgs/blob/master/pkgs/by-name/ol/ollama/package.nix
    nixpkgs-ollama.url = "github:nixos/nixpkgs/8c7f61d1ad8f77d44c706f2738c729e4879049cf";
    # https://github.com/NixOS/nixpkgs/blob/master/pkgs/by-name/op/open-webui/package.nix
    nixpkgs-open-webui.url = "github:nixos/nixpkgs/910564c14c038f431076737ea6a7c20e656bb980";
    # ComfyUI Pin is in nixlab/overlays/_comfyui-p5000.nix

    # https://github.com/NousResearch/hermes-agent/tree/v2026.8.3 <- branch number
    hermes-agent.follows = "snowbank/hermes-agent";

    # User environment management
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Security & secrets management
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hardware support
    nixos-hardware.url = "github:NixOS/nixos-hardware";

    # Application-specific flakes
    zen-browser.url = "github:0xc000022070/zen-browser-flake";

    # Development tools
    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    snowbank = {
      url = "github:Temhr/snowbank/v0.5.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.import-tree.follows = "import-tree";
    };
    snowstack = {
      inputs.snowbank.follows = "snowbank";
      url = "github:Temhr/snowstack/v0.7.2";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-unstable.follows = "nixpkgs-unstable";
      inputs.sops-nix.follows = "sops-nix";
      inputs.flake-parts.follows = "flake-parts";
    };
  };

  # ================================================================
  # OUTPUTS - thin root, all logic lives in flake/parts/
  # ================================================================
  outputs = inputs @ {flake-parts, ...}:
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = [
        #"aarch64-linux"
        #"i686-linux"
        "x86_64-linux"
        #"aarch64-darwin"
        #"x86_64-darwin"
      ];
      imports = [
        (inputs.import-tree ./flake)
        (inputs.import-tree ./external)
        (inputs.import-tree ./hardware)
        (inputs.import-tree ./home)
        (inputs.import-tree ./hosts)
        (inputs.import-tree ./modules)
        (inputs.import-tree ./overlays)
        (inputs.import-tree ./policy)
        (inputs.import-tree ./shells)
        (inputs.import-tree ./sops)
        (inputs.import-tree ./stacks)
      ];
    };
}
