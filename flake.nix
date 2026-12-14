{
  inputs.robotnix.url = "github:nix-community/robotnix";
  inputs.kernelsu = {
    url = "github:tiann/KernelSU/v3.3.2";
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
        # AOSP 16 writes marble-<version>-factory-<hash>.zip, while robotnix's
        # release script still moves marble-factory-<version>.zip.
        cp ${self.robotnixConfigurations.default.releaseScript} $TMPDIR/release.sh
        chmod u+w $TMPDIR/release.sh
        substituteInPlace $TMPDIR/release.sh \
          --replace 'mv $PRODUCT-factory-$VERSION.zip' 'mv $PRODUCT-$VERSION-factory-*.zip'
        cd $out
        $TMPDIR/release.sh ${./keys}
      '';
      checks.default = self'.packages.default;
      devShells.default = pkgs.mkShell {
        buildInputs = with pkgs; [];
        nativeBuildInputs = with pkgs; [];
      };
    };
    flake.robotnixConfigurations.default = robotnix.lib.robotnixSystem ({ pkgs, config, ... }: {
      flavor = "lineageos";
      device = "marble";
      flavorVersion = "23.0";
      # /var/cache/ccache is provided and allowlisted on the builder host.
      ccache.enable = true;
      # generate with "date +%s"
      buildDateTime = nixpkgs.lib.toIntBase10 (builtins.readFile ./build);
      # Keep the signature scheme used by already-flashed devices; this config
      # predates robotnix's stateVersion option.
      stateVersion = "1";

      # robotnix >= 08685332 dropped the per-app APEX payload mappings that
      # stateVersion < "3" used. Restore them so already-flashed devices keep
      # the same APK signing keys; APKs that never had a key of their own get
      # the release key, matching robotnix's stateVersion "3" mapping.
      signing.keyMappings = {
        "packages/modules/Wifi/OsuLogin/certs/com.android.hotspot2.osulogin" = "com.android.hotspot2.osulogin";
        "packages/modules/Wifi/service/ServiceWifiResources/resources-certs/com.android.wifi.resources" = "com.android.wifi.resources";
        "packages/modules/Connectivity/service/ServiceConnectivityResources/resources-certs/com.android.connectivity.resources" = "com.android.connectivity.resources";
        "packages/modules/AdServices/adservices/apk/com.android.adservices.api" = "com.android.adservices.api";
        "packages/modules/Permission/SafetyCenter/Resources/com.android.safetycenter.resources" = "com.android.safetycenter.resources";
        "packages/modules/Uwb/service/ServiceUwbResources/resources-certs/com.android.uwb.resources" = "com.android.uwb.resources";
        "packages/modules/Wifi/WifiDialog/certs/com.android.wifi.dialog" = "com.android.wifi.dialog";
      };
      signing.extraApks = {
        "com.android.appsearch.apk.apk" = "${config.device}/releasekey";
        "HalfSheetUX.apk" = "com.android.nearby.halfsheet";
        "HealthConnectBackupRestore.apk" = "${config.device}/releasekey";
        "HealthConnectController.apk" = "${config.device}/releasekey";
        "FederatedCompute.apk" = "${config.device}/releasekey";
      };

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
        # kernel/include/uapi is a symlink to the repo-level uapi/; only kernel/
        # is copied here, so materialise the headers instead.
        rm drivers/kernelsu/include/uapi
        cp -r --no-preserve=mode ${kernelsu}/uapi drivers/kernelsu/include/uapi
        # update version after updating KernelSU (30000 + rev-list --count)
        sed -i 's/KSU_VERSION=16/KSU_VERSION=32767/' drivers/kernelsu/Kbuild
        echo "obj-\$(CONFIG_KSU) += kernelsu/" >> drivers/Makefile
        sed -i '/endmenu/isource "drivers/kernelsu/Kconfig"' drivers/Kconfig
        echo "CONFIG_KSU=y" >> arch/arm64/configs/vendor/marble_GKI.config
      '';
    });
  };
}
