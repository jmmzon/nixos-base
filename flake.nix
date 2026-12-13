{
  description = "Shared NixOS, nix-darwin and Home Manager aspects for an Umbriel/Noctalia desktop";

  # Third-party inputs are pinned to a commit, so `nix flake update` moves only
  # nixpkgs and home-manager. Bump a pin deliberately: change its revision,
  # review the upstream changes, then build and compare the hosts that use it.
  inputs = {
    # The dashboard (jmmzon/erebor-dashboard), pinned to a commit.
    dashboard = {
      url = "github:jmmzon/erebor-dashboard/fae9937871ea637e878b7442b9cccc439c506435";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    moonshine = {
      url = "github:hgaiser/moonshine/f803a216eb7625bc10f6a72c656b826be37d0a85";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    strata = {
      url = "github:jmmzon/strata/7899f338184f959792b0c85fb30d96ac8219b7ce";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Follows nixpkgs so its GPU stack matches the system driver.
    monstar = {
      url = "github:rockorager/monstar/e35803169227a53db8c6cec36de43c768ebf6097";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Follows nixpkgs: its own pin had glibc 2.42, older than the system Mesa
    # needs, so the GPU path failed and the window stayed transparent.
    claude-desktop-nix = {
      url = "github:tomsch/claude-desktop-nix/2e031393f6a82727e3f78ecdf6cbf576bff32c56";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    noctalia.url = "github:jmmzon/noctalia/4193c82eeede969c9e918b788a2eb7f676e33f1e";
    noctalia-greeter = {
      url = "github:jmmzon/noctalia-greeter/3f4ba2cccd89792878338353f884d890b8d34c04";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    umbriel.url = "github:jmmzon/umbriel/40cc240dbc511df6a6e65e5883f12d557f443ba8";
    millennium = {
      url = "github:SteamClientHomebrew/Millennium/6522c24e8bd3de41a7601ceb4e78a619930f1704?dir=packages/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    zen-browser = {
      url = "github:youwen5/zen-browser-flake/a2f628a11f83d9d05c90164a52470e558a826d69";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    helium = {
      url = "github:oxcl/nix-flake-helium-browser/8d7d83c3a3f3ba0b810a211f33664d6e49f4d412";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    darkly = {
      url = "github:Bali10050/Darkly/68720221c87b66b0f33d905c05677f8e0fb55f0c";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Follows nixpkgs so Vicinae uses the system's Qt, not a second copy.
    vicinae = {
      url = "github:vicinaehq/vicinae/a542bfe02dff2823e0b381b6dfd35c0fba98b893";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Vicinae's extension store (source only); the Bitwarden extension is
    # built from it in modules/vicinae.nix.
    vicinae-extensions = {
      url = "github:vicinaehq/extensions/c27cc657ec6a16f24c8b202bfbd3d9c600fdf632";
      flake = false;
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts/63bf28d1422cb81de4e64a29cb4c7b92ca5d97fc";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix/c60841d57ffe90c58b845298e873b63cca15afdd";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/0f13334274c6c670d300fbe7d1fef7d806e43465";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    import-tree.url = "github:vic/import-tree/eb1b52eaecc57f7c136d07ae8a93e724dfecac46";
    # Secure Boot: signed systemd-boot and unified kernel images (v1.2.0).
    lanzaboote = {
      url = "github:nix-community/lanzaboote/c1c5edd31802d181c8aa2c71588995d93425d650";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # Dendritic layout: every .nix file under modules/ is a flake-parts module
  # (import-tree skips paths with a `_`-prefixed component). Files contribute
  # NixOS, Home Manager and nix-darwin aspects to
  # flake.modules.{nixos,homeManager,darwin}.*, exported as the `modules`
  # output; modules/hosts/template builds nixosConfigurations.template from them.
  outputs = inputs: inputs.flake-parts.lib.mkFlake { inherit inputs; } (inputs.import-tree ./modules);
}
