{
  description = "dl_shareit local sharing MVP";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    android-nixpkgs = {
      url = "github:tadfisher/android-nixpkgs/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, android-nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      android-sdk = android-nixpkgs.sdk.${system} (sdkPkgs: with sdkPkgs; [
        cmdline-tools-latest
        build-tools-35-0-0
        build-tools-36-1-0
        platform-tools
        platforms-android-34
        platforms-android-35
        platforms-android-36
        ndk-28-2-13676358
        cmake-3-22-1
      ]);
      gsettingsSchemaPackages = with pkgs; [
        gtk3
        gsettings-desktop-schemas
      ];
      gsettingsSchemaPath = pkgs.lib.concatMapStringsSep ":" (pkg:
        "${pkg}/share/gsettings-schemas/${pkg.name}"
      ) gsettingsSchemaPackages;

      dl_shareit = pkgs.stdenv.mkDerivation {
        pname = "dl_shareit";
        version = "1.0.0";

        src = pkgs.fetchurl {
          url = "https://github.com/lluz55/dl_shareit/releases/download/v1.0.0/dl_shareit-linux-x64.tar.gz";
          hash = "sha256-oyrISTJPv0HLdzrZiSjkPrDQu+JqaTAN38c+oq22/pI=";
        };

        sourceRoot = ".";

        nativeBuildInputs = [ pkgs.makeWrapper ];

        dontBuild = true;

        installPhase = ''
          runHook preInstall

          mkdir -p $out/share/dl_shareit $out/bin
          cp -r . $out/share/dl_shareit/
          chmod +x $out/share/dl_shareit/dl_shareit

          makeWrapper $out/share/dl_shareit/dl_shareit $out/bin/dl_shareit \
            --prefix XDG_DATA_DIRS : "${gsettingsSchemaPath}"

          runHook postInstall
        '';

        meta.mainProgram = "dl_shareit";
      };
    in {
      packages.${system} = {
        default = dl_shareit;
        inherit dl_shareit android-sdk;
      };

      apps.${system}.default = {
        type = "app";
        program = "${dl_shareit}/bin/dl_shareit";
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          flutter
          dart
          go
          jdk17
          android-tools
          android-sdk
          cmake
          ninja
          pkg-config
          clang
          zenity
          gtk3
          glib
          gsettings-desktop-schemas
          libepoxy
        ];

        ANDROID_HOME = "${android-sdk}/share/android-sdk";
        ANDROID_SDK_ROOT = "${android-sdk}/share/android-sdk";
        ANDROID_NDK_HOME = "${android-sdk}/share/android-sdk/ndk/28.2.13676358";
        ANDROID_NDK_ROOT = "${android-sdk}/share/android-sdk/ndk/28.2.13676358";
        JAVA_HOME = pkgs.jdk17.home;

        shellHook = ''
          echo "dl_shareit dev shell"
          echo "Android SDK: ${android-sdk}/share/android-sdk"
          echo "Commands: flutter pub get | flutter test | flutter run -d linux"
          export XDG_DATA_DIRS="${gsettingsSchemaPath}''${XDG_DATA_DIRS:+:}$XDG_DATA_DIRS"

          export GRADLE_USER_HOME="$PWD/.gradle"
          mkdir -p "$GRADLE_USER_HOME"
          aapt2_dir="$(find /nix/store -maxdepth 1 -type d -name '*build-tools-35-0-0-35' -print -quit 2>/dev/null)"
          aapt2_path="$aapt2_dir/aapt2"
          if [ ! -x "$aapt2_path" ]; then
            aapt2_path=""
          fi
          if [ -n "$aapt2_path" ]; then
            gradle_props="$GRADLE_USER_HOME/gradle.properties"
            if [ -f "$gradle_props" ]; then
              grep -v '^android\.aapt2FromMavenOverride=' "$gradle_props" > "$gradle_props.tmp" || true
              mv "$gradle_props.tmp" "$gradle_props"
            fi
            printf 'android.aapt2FromMavenOverride=%s\n' "$aapt2_path" >> "$gradle_props"
            echo "AAPT2: $aapt2_path"
          else
            echo "warning: AAPT2 build-tools 35.0.0 not found in /nix/store"
          fi
        '';
      };
    };
}
