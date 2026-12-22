{
  description = "Darwin system configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";

    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      nix-darwin,
      home-manager,
      ...
    }:
    let
      inherit (nixpkgs) lib;

      # Per-machine identity and enabled layers, rendered by chezmoi from its data.
      machine = import ./machine.nix;

      # A layer named N can ship modules in-repo (modules/N) and/or from a private
      # overlay clone (overlays/N, a chezmoi-managed external). Missing files are
      # skipped, so a machine whose overlay clone hasn't landed yet still builds.
      layerModules =
        fileName: layers:
        builtins.filter builtins.pathExists (
          lib.concatMap (name: [
            (./modules + "/${name}/${fileName}")
            (./overlays + "/${name}/${fileName}")
          ]) layers
        );

      # Layers that gate only chezmoi targets, through their .chezmoilayers/ manifest,
      # and so ship no Nix modules.
      moduleLessLayers = [
        "factory"
        "gpd-win-max-2"
      ];

      # A layer is "known" if it has a module dir in either root or is module-less.
      # A typo in machine.layers otherwise contributes nothing silently while the
      # rebuild still reports success, so warn (don't fail) when one is neither.
      knownLayer =
        name:
        builtins.elem name moduleLessLayers
        || builtins.pathExists (./modules + "/${name}")
        || builtins.pathExists (./overlays + "/${name}");

      mkSystem =
        machine:
        let
          layers = map (
            name:
            lib.warnIf (!knownLayer name) "machine layer '${name}' has modules in neither modules/ nor overlays/ — typo?" name
          ) machine.layers;
        in
        nix-darwin.lib.darwinSystem {
          specialArgs = { inherit inputs machine; };
          modules = [
            ./modules/shared/darwin.nix
            home-manager.darwinModules.home-manager
            {
              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                backupFileExtension = "backup";

                users.${machine.username}.imports = [
                  ./modules/shared/home.nix
                ]
                ++ layerModules "home.nix" layers;

                extraSpecialArgs = { inherit inputs machine; };
              };
            }
          ]
          ++ layerModules "darwin.nix" layers;
        };

      # Eval-only fixtures: every in-repo layer alone, plus everything at once.
      onlyDirs = lib.filterAttrs (_: type: type == "directory");
      inRepoLayers = lib.filter (name: name != "shared") (
        builtins.attrNames (onlyDirs (builtins.readDir ./modules))
      );
      overlayLayers = lib.optionals (builtins.pathExists ./overlays) (
        builtins.attrNames (onlyDirs (builtins.readDir ./overlays))
      );
      testFor = layers: mkSystem (machine // { inherit layers; });
    in
    {
      # The machine's own attr is merged last so it always wins a name collision
      # with a test fixture.
      darwinConfigurations = {
        test-minimal = testFor [ ];
        test-all = testFor (lib.unique (inRepoLayers ++ overlayLayers));
      }
      // lib.listToAttrs (map (name: lib.nameValuePair "test-${name}" (testFor [ name ])) inRepoLayers)
      // {
        ${machine.hostname} = mkSystem machine;
      };

      # Expose the package set, including overlays, for convenience.
      darwinPackages = self.darwinConfigurations.${machine.hostname}.pkgs;
    };
}
