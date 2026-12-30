# The LibreLane 3.1.0rc1 shell the harden workflow runs the flow in (and
# `nix develop` gives locally), after the flake.nix of MichaelBell/ihp-cmos5l-7t
# (Apache-2.0); flake.lock is that repository's, so the closure is the one the
# FOSSi binary cache already holds.
{
  nixConfig = {
    extra-substituters = [
      "https://nix-cache.fossi-foundation.org"
    ];
    extra-trusted-public-keys = [
      "nix-cache.fossi-foundation.org:3+K59iFwXqKsL7BNu6Guy0v+uTlwsxYQxjspXzqLYQs="
    ];
  };

  inputs = {
    librelane.url = "github:librelane/librelane/3.1.0rc1";
  };

  outputs =
    {
      self,
      librelane,
      ...
    }:
    let
      nix-eda = librelane.inputs.nix-eda;
      devshell = librelane.inputs.devshell;
      nixpkgs = nix-eda.inputs.nixpkgs;
    in
    {
      legacyPackages = nix-eda.forAllSystems (
        system:
        import nixpkgs {
          inherit system;
          overlays = [
            nix-eda.overlays.default
            devshell.overlays.default
            librelane.overlays.default
          ];
        }
      );

      devShells = nix-eda.forAllSystems (
        system:
        let
          pkgs = self.legacyPackages.${system};
        in
        {
          default = pkgs.librelane-shell.override ({
            extra-packages = with pkgs; [
              gnumake
              gnugrep
              gawk
            ];
          });
        }
      );
    };
}
