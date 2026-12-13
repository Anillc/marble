{
  inputs.robotnix.url = "github:nix-community/robotnix";
  inputs.kernelsu = {
    url = "github:tiann/KernelSU/v3.1.0";
    flake = false;
  };
  outputs = inputs@{
    self, nixpkgs, flake-parts, robotnix, kernelsu,
  }: flake-parts.lib.mkFlake { inherit inputs; } {
    systems = [ "x86_64-linux" ];
    perSystem = { self', pkgs, ... }: {
      # robotnix no longer signs builds inside the sandbox; run its release
      # script to produce the signed OTA directory used by the updater.
      packages.default = pkgs.runCommand "marble-otaDir" { } ''
        mkdir -p $out
        cd $out
        ${self.robotnixConfigurations.default.releaseScript} ${./keys}
      '';
      checks.default = self'.packages.default;
      devShells.default = pkgs.mkShell {
        buildInputs = with pkgs; [];
        nativeBuildInputs = with pkgs; [];
      };
    };
    flake.robotnixConfigurations.default = robotnix.lib.robotnixSystem ({ pkgs, ... }: {
      flavor = "lineageos";
      device = "marble";
      flavorVersion = "23.0";
      # robotnix's ccache support requires /var/cache/ccache to be present on
      # the builder and allowlisted via `extra-sandbox-paths`; the nixbot host
      # has neither, so the android build fails its fail-fast check.
      ccache.enable = false;
      # generate with "date +%s"
      buildDateTime = nixpkgs.lib.toIntBase10 (builtins.readFile ./build);
      # Keep the signature scheme used by already-flashed devices; this config
      # predates robotnix's stateVersion option.
      stateVersion = "1";

      apps.updater = {
        enable = true;
        flavor = "lineageos";
        url = "https://hydra.ani.llc/job/marble/marble/packages.x86_64-linux.default/latest/download/1/marble-otaDir/";
      };
      microg.enable = true;

      # workaround for https://github.com/nix-community/robotnix/issues/354
      product.extraConfig = "PRODUCT_PACKAGE_OVERLAYS += anillc/overlay";
      source.dirs."anillc/overlay".src = let
        url = "https://hydra.ani.llc/job/marble/marble/packages.x86_64-linux.default/latest/download/1/marble-otaDir/lineageos-marble.json";
      in pkgs.runCommand "overlay" {} ''
        VALUES=$out/packages/apps/Updater/app/src/main/res/values
        mkdir -p $VALUES
        cat > $VALUES/strings.xml << EOF
        <?xml version="1.0" encoding="utf-8"?>
        <resources>
            <string name="updater_server_url">${url}</string>
        </resources>
        EOF
      '';

      source.dirs."kernel/xiaomi/sm8450".postPatch = ''
        # kernelsu
        cp -r --no-preserve=mode ${kernelsu}/kernel drivers/kernelsu
        # update version after updating KernelSU
        sed -i 's/KSU_VERSION=16/KSU_VERSION=32302/' drivers/kernelsu/Kbuild
        echo "obj-\$(CONFIG_KSU) += kernelsu/" >> drivers/Makefile
        sed -i '/endmenu/isource "drivers/kernelsu/Kconfig"' drivers/Kconfig
        echo "CONFIG_KSU=y" >> arch/arm64/configs/vendor/marble_GKI.config
      '';
    });
  };
}
