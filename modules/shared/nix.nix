{
  flake,
  pkgs,
  lib,
  ...
}:
let
  inherit (flake) inputs;
  inherit (inputs) self;
in
{
  nixpkgs = {
    config = {
      allowBroken = true;
      allowUnsupportedSystem = true;
      allowUnfree = true;
      #allowInsecure = true;
      # vue-language-server pins pnpm-10.34.0 as a build-time dep; upstream
      # marked it insecure (CVE-2026-55xxx) but hasn't bumped the pin. pnpm
      # here is sandboxed build tooling only, so allow this exact version.
      permittedInsecurePackages = [ "pnpm-10.34.0" ];
    };
    overlays = [
      inputs.rust-overlay.overlays.default
      inputs.emacs-overlay.overlays.default
    ]
    ++ lib.attrValues self.overlays;
  };

  # but NIX_PATH is still used by many useful tools, so we set it to the same value as the one used by this flake.
  # Make `nix repl '<nixpkgs>'` use the same nixpkgs as the one used by this flake.
  environment.etc."nix/inputs/nixpkgs".source = "${inputs.nixpkgs}";

  nix =
    let
      nixpkgs = inputs.nixpkgs;
    in
    {
      nixPath = [ "nixpkgs=${nixpkgs}" ]; # Enables use of `nix-shell -p ...` etc
      registry.nixpkgs.flake = nixpkgs; # Make `nix shell` etc use pinned nixpkgs
      gc = {
        automatic = true;
        options = "--delete-older-than 1w";
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
        interval = {
          Hour = 13;
          Minute = 0;
        };
      };
      settings = {
        # https://github.com/NixOS/nix/issues/9574
        nix-path = lib.mkForce "nixpkgs=/etc/nix/inputs/nixpkgs";
        max-jobs = "auto";
        system-features =
          [ ]
          ++ (
            if pkgs.stdenv.hostPlatform.isDarwin then
              [
                "apple-virt"
                "nixos-test"
                "big-parallel"
              ]
            else
              [ "kvm" ]
          );
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        # I don't have an Intel mac.
        extra-platforms = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin "aarch64-darwin x86_64-darwin";
        # Nullify the registry for purity.
        flake-registry = builtins.toFile "empty-flake-registry.json" ''{"flakes":[],"version":2}'';
        trusted-users = [
          "root"
          (
            if pkgs.stdenv.hostPlatform.isDarwin then
              flake.config.people.myself # "@admin"
            else
              "@wheel"
          )
        ];
      };
    };
}
