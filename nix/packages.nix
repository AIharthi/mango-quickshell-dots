{
  pkgs,
  system,
  inputs,
  rootPath,
}: let
  inherit (pkgs) lib;

  mkAuroraCrate = name: postInstallExtra:
    pkgs.stdenv.mkDerivation {
      pname = name;
      version = "2.1.0";
      src = lib.cleanSourceWith {
        src = rootPath + "/rust/${name}";
        filter = path: type:
          !(type == "directory" && baseNameOf path == "target");
      };

      nativeBuildInputs = [pkgs.cargo pkgs.rustc];

      buildPhase = ''
        runHook preBuild
        export HOME="$TMPDIR"
        cargo build --release --offline --locked
        runHook postBuild
      '';

      installPhase = ''
        runHook preInstall
        install -Dm755 "target/release/${name}" "$out/bin/${name}"
        ${postInstallExtra}
        runHook postInstall
      '';

      meta = {
        description = "Aurora Shell zero-dependency Rust binary (${name})";
        mainProgram = name;
        platforms = ["x86_64-linux" "aarch64-linux"];
      };
    };

  aurora-fm = mkAuroraCrate "aurora-fm" ''
    ln -sfn aurora-fm "$out/bin/mango-fm"
  '';
  aurora-backend = mkAuroraCrate "aurora-backend" "";
  aurora-powerd = mkAuroraCrate "aurora-powerd" "";
  aurora-editor = mkAuroraCrate "aurora-editor" "";
  aurora-player = mkAuroraCrate "aurora-player" "";
  aurora-link = mkAuroraCrate "aurora-link" "";

  qtExtraModules = lib.filter (p: p != null) [
    (pkgs.qt6.qtsvg or null)
    (pkgs.qt6.qtimageformats or null)
    (pkgs.qt6.qtmultimedia or null)
    (pkgs.qt6.qt5compat or null)
    (pkgs.qt6.qtwayland or null)
  ];

  qsBase =
    if pkgs ? quickshell
    then pkgs.quickshell
    else inputs.quickshell.packages.${system}.default;

  aurora-quickshell =
    if builtins.isFunction (qsBase.withModules or null)
    then qsBase.withModules qtExtraModules
    else
      pkgs.symlinkJoin {
        name = "aurora-quickshell";
        paths = [qsBase];
        nativeBuildInputs = [pkgs.makeWrapper];
        postBuild = ''
          if [ -x "$out/bin/qs" ]; then
            wrapProgram "$out/bin/qs" \
              --prefix QT_PLUGIN_PATH : "${lib.makeSearchPath "lib/qt-6/plugins" qtExtraModules}" \
              --prefix QML2_IMPORT_PATH : "${lib.makeSearchPath "lib/qt-6/qml" qtExtraModules}"
          fi
          if [ -x "$out/bin/quickshell" ]; then
            wrapProgram "$out/bin/quickshell" \
              --prefix QT_PLUGIN_PATH : "${lib.makeSearchPath "lib/qt-6/plugins" qtExtraModules}" \
              --prefix QML2_IMPORT_PATH : "${lib.makeSearchPath "lib/qt-6/qml" qtExtraModules}"
          fi
        '';
      };

  mangoPkg =
    if pkgs ? mangowc
    then pkgs.mangowc
    else inputs.mangowm.packages.${system}.default;

  awwwPkg =
    if pkgs ? awww
    then pkgs.awww
    else inputs.awww.packages.${system}.default;

  aurora-mango-session = pkgs.stdenv.mkDerivation {
    pname = "aurora-mango-session";
    version = "2.1.0";
    dontUnpack = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 "${rootPath}/system/mango-session" "$out/bin/mango-session"
      mkdir -p "$out/share/wayland-sessions"
      cat > "$out/share/wayland-sessions/mango.desktop" <<EOF
[Desktop Entry]
Encoding=UTF-8
Name=Aurora Shell (MangoWC)
DesktopNames=mango;wlroots
Comment=Aurora Shell Wayland Desktop on MangoWC
Exec=$out/bin/mango-session
Icon=mango
Type=Application
EOF
      runHook postInstall
    '';

    passthru.providedSessions = ["mango"];
  };

  aurora-fonts = pkgs.stdenv.mkDerivation {
    pname = "aurora-fonts";
    version = "2.1.0";
    src = rootPath + "/fonts";
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/share/fonts/truetype/aurora-shell"
      find . -type f -name '*.ttf' -exec cp -f {} "$out/share/fonts/truetype/aurora-shell/" \;
      runHook postInstall
    '';
  };

  aurora-sddm-theme = pkgs.stdenv.mkDerivation {
    pname = "aurora-sddm-theme";
    version = "2.1.0";
    dontUnpack = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      dst="$out/share/sddm/themes/aurora-island"
      src="${rootPath}/system/sddm-theme/aurora-island"
      fonts="${rootPath}/fonts"
      mkdir -p "$dst/fonts"
      install -Dm644 "$src/metadata.desktop" "$dst/metadata.desktop"
      install -Dm644 "$src/Main.qml" "$dst/Main.qml"
      install -Dm644 "$src/theme.conf" "$dst/theme.conf"
      install -Dm644 "$fonts/IBMPlexSans/IBMPlexSans-Regular.ttf" "$dst/fonts/IBMPlexSans-Regular.ttf"
      install -Dm644 "$fonts/IBMPlexSans/IBMPlexSans-Medium.ttf" "$dst/fonts/IBMPlexSans-Medium.ttf"
      install -Dm644 "$fonts/IBMPlexSans/IBMPlexSans-SemiBold.ttf" "$dst/fonts/IBMPlexSans-SemiBold.ttf"
      install -Dm644 "$fonts/IBMPlexSans/IBMPlexSans-Bold.ttf" "$dst/fonts/IBMPlexSans-Bold.ttf"
      install -Dm644 "$fonts/IBMPlexMono/IBMPlexMono-Bold.ttf" "$dst/fonts/IBMPlexMono-Bold.ttf"
      install -Dm644 "$fonts/JetBrainsMono/JetBrainsMono-Regular.ttf" "$dst/fonts/JetBrainsMono-Regular.ttf"
      install -Dm644 "$fonts/JetBrainsMono/JetBrainsMono-Bold.ttf" "$dst/fonts/JetBrainsMono-Bold.ttf"
      install -Dm644 "$fonts/SymbolsNerdFont/SymbolsNerdFont-Regular.ttf" "$dst/fonts/SymbolsNerdFont-Regular.ttf"
      runHook postInstall
    '';
  };

  optionalPkgs = builtins.filter (p: p != null) [
    (pkgs.qt6ct or null)
    (pkgs.yazi or null)
    (pkgs.cargo or null)
    (pkgs.rustc or null)
    (pkgs.cava or null)
    (pkgs.ffmpeg or null)
    (pkgs.mpv or null)
    (pkgs.hunspell or null)
    (pkgs.hunspellDicts.en_US or (pkgs.hunspellDicts.en-us or null))
    (pkgs.jq or null)
    (pkgs.xdg-utils or null)
    (pkgs.procps or null)
    (pkgs.avahi or null)
  ];

  aurora-deps = pkgs.symlinkJoin {
    name = "aurora-shell-deps-2.1.0";
    paths =
      [
        mangoPkg
        aurora-quickshell
        awwwPkg
        aurora-fm
        aurora-backend
        aurora-powerd
        aurora-editor
        aurora-player
        aurora-link
        aurora-mango-session
        aurora-fonts
        pkgs.matugen
        pkgs.python3
        pkgs.git
        pkgs.curl
        pkgs.foot
        pkgs.wlr-randr
        pkgs.grim
        pkgs.slurp
        pkgs.wl-clipboard
        pkgs.brightnessctl
        pkgs.libnotify
        pkgs.pipewire
        pkgs.wireplumber
        pkgs.pulseaudio
        pkgs.playerctl
        pkgs.gnome-keyring
        pkgs.polkit_gnome
        pkgs.adw-gtk3
        pkgs.xdg-desktop-portal
        pkgs.xdg-desktop-portal-wlr
        pkgs.xdg-desktop-portal-gtk
        # Desktop extras
        pkgs.wlsunset
        pkgs.wf-recorder
        pkgs.hyprpicker
        pkgs.satty
        pkgs.pavucontrol
        pkgs.swaylock
        pkgs.zip
        pkgs.unzip
        # Aurora Zsh & CLI tools
        pkgs.zsh
        pkgs.zsh-autosuggestions
        pkgs.zsh-fast-syntax-highlighting
        pkgs.zsh-history-substring-search
        pkgs.zsh-fzf-tab
        pkgs.starship
        pkgs.fzf
        pkgs.zoxide
        pkgs.eza
        pkgs.bat
        pkgs.fd
        pkgs.ripgrep
        pkgs.fastfetch
      ]
      ++ optionalPkgs;
    meta = {
      description = "Complete runtime, Zsh suite, and Rust backend dependency bundle for Aurora Shell 2.1";
      platforms = ["x86_64-linux" "aarch64-linux"];
    };
  };
in {
  inherit
    aurora-fm
    aurora-backend
    aurora-powerd
    aurora-editor
    aurora-player
    aurora-link
    aurora-quickshell
    aurora-mango-session
    aurora-fonts
    aurora-sddm-theme
    aurora-deps
    ;
}
