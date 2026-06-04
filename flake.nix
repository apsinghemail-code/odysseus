{
  description = "Odysseus AI Workspace Environment";

  # Defines the source of our packages. Pinned to the 26.05 branch for stability.
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    flake-utils.url = "github:numtide/flake-utils";
  };

  # Nix code is split out of this file (cf. the native-nix effort in issue #605):
  #   nix/lib.nix                       — mkRuntimeLibs / mkPythonEnv /
  #                                       mkOdysseusPackage / mkContainer
  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    let
      inherit (import ./nix/lib.nix)
        mkOdysseusPackage
        mkContainer
        ;
    in
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        # Default app package (no extra packages); ./. is the flake root.
        odysseus = mkOdysseusPackage pkgs ./. (ps: [ ]);
      in
      {
        # The dev shell is defined in nix/shell.nix so it
        # also works via a bare `nix-shell nix/shell.nix`. Pass the flake's
        # pinned pkgs so `nix develop` uses the locked nixpkgs.
        devShells.default = import ./nix/shell.nix { inherit pkgs; };

        packages = {
          default = odysseus;
          container = mkContainer pkgs odysseus;
        };
      }
    );
}
