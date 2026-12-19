# Aurora Shell 2.1 (MangoWC + Quickshell)

[![Codebase](https://img.shields.io/badge/Codebase-141%2C435%20lines-a7c080?style=flat-square&labelColor=2d353b)](#codebase-size)

A reactive, pure-Rust-accelerated Wayland desktop shell built around **MangoWC** (`mangowm` + `scenefx`) and **Quickshell**, hardened for **NixOS, Arch Linux / CachyOS, Fedora, Debian / Ubuntu, Gentoo, openSUSE, and Void Linux** (`systemd`, `OpenRC + elogind`, and `runit`), across both **desktop PCs and laptops** with multi-monitor support.

---

## Visual Showcase

| Default Mode (Dynamic Island) | Split Islands (3 Pods + Control Center) | Blur Mode (Frosted Glass + Alerts) |
| --- | --- | --- |
| ![Default Mode](docs/assets/showcase-default.png) | ![Split Islands](docs/assets/showcase-split.png) | ![Blur Mode](docs/assets/showcase-blur.png) |

| Sequoia Bar (macOS Menu Bar) | Simple Mode (Flat Bar + Doctor) | Spotlight Multi-Mode Launcher (`Super + Space`) |
| --- | --- | --- |
| ![Sequoia Bar](docs/assets/showcase-sequoia.png) | ![Simple Mode](docs/assets/showcase-simple.png) | ![Multi-Mode Launcher](docs/assets/showcase-launcher.png) |

| Built-in Settings (`Super + S`) | Aurora Rust File Manager (`Super + Shift + E`) | Capture Studio (`Super + Shift + S`) |
| --- | --- | --- |
| ![Settings App](docs/assets/showcase-settings.png) | ![aurora-fm](docs/assets/showcase-files.png) | ![Capture Studio](docs/assets/showcase-studio.png) |

> Regenerate all 9 screenshots cleanly from a live session at any time via `./docs/update-showcase.sh`.

---

## Highlights

- **Pure-Rust System Backend (`rust/aurora-backend` v2.1.0) & Hardware Capabilities (`DeviceCaps`)**: Zero-dependency `std`-only Rust daemon (`#![forbid(unsafe_code)]`) powering cross-distro App Store search/catalog/updates/plans (`store`), Multi-Distro System Debloater (`debloat`), and package/service inspection (`distro`, `services`, `service-action`, `power`, `kill-proc`) for **NixOS** (`nix`, flakes/channels, generations, `nixpkgs`), **Arch Linux / CachyOS** (`pacman`, `paru`/`yay`, AUR RPC, `checkupdates`), **Fedora** (`rpm`/`dnf5`/`dnf`, RPM Fusion), **Debian / Ubuntu** (`apt`/`dpkg`, DEB822 `.sources` + `.list` repos), and **Gentoo** (`Portage`, `@world`, overlays, `preserved-rebuild`) across both **systemd** (`loginctl` / `systemctl`) and **OpenRC + elogind + openrc-user**. All persistent background daemons and periodic pollers (`telemetry --watch`, `spectrum` via `cava` or radix-2 PCM FFT, `clipboard watch`, `pip watch`, `weather` `wttr.in` 30-min cache, `lyrics` local `.lrc` sidecars + `LRCLIB` SHA-256 cache, `probe`/`battery`, `hwmon`/`processes`/`services`, `aurora-fm serve`, and `aurora-powerd daemon`) run in zero-dependency pure Rust resolved across FHS/Nix paths via `scripts/run-bin.sh`, alongside 12-check **Aurora Doctor** (`doctor`).
- **Live Audio Spectrum Visualizer, Synced Lyrics, Floating App Dock (`Super + Alt + B`) & Interactive Desktop Widgets (`Super + Alt + G`)**: Demand-driven real-time equalizer visualizer (`cava` or pure-Rust PCM FFT, `Mirror`/`Bars`/`Dots` styles) + time-synced `.lrc` / `LRCLIB` lyrics integrated into **MediaCard**, **Stage Hub**, **Lock Screen**, and **Top Bar Media Pills** (0% idle CPU when paused); optional **Floating Auto-Hiding / Intellihide App Dock** (`Bottom`/`Left`/`Right`, parabolic hover magnification, live MangoWC running apps & right-click window manager); and optional **Wallpaper-Layer Desktop Widgets** (`WlrLayer.Bottom`, click-through masking, 16px snap-to-grid dragging & lock mode) featuring Kinetic Clock, Spinning Vinyl Media Platter, Telemetry Rings & CPU Sparkbars, Ambient Weather, and live-synced Quick Tasks Sticky Note.
- **Dedicated Sequoia Bar, Split Islands, Simple Bar & Dynamic Island (`4` Bar UIs x Dedicated Hubs x `7` Visual Modes)**: **Dynamic Island** and **Modular Pill** share a morphing top capsule (`DynamicIsland`) with content-fitted **Cupertino**, **Stage**, **Cockpit**, or **Bento** Hubs; **Split Islands** (`SplitBar` + `SplitHub`) provides three stationary Sequoia glass pods with click-through gaps and anchored per-pod popovers (Left Spaces & Quick Hub, Center Media/Focus Timer, Right Control Center & Notifications); **Sequoia Bar** (`SequoiaBar` + `SequoiaHub`) runs as a full-width macOS menu bar with top-right Control Center, Notification Center, and centered Spotlight; **Simple Bar** (`SimpleBar`) delivers a flat zero-radius productivity bar with launcher/media/workspace-name controls, live system/audio/mic-mute/ethernet-share/file-op indicators, and hover battery telemetry. Universal `!Theme.reducedMotion`-gated M3 springy motion (including `!ShellState.reducedMotion` transitions in `simple` mode) plus inline declarative `LazyLoader` modals and shared `MangoState` PipeWire + single `mmsg` watchers keep idle RAM low (`~161 MB` cold RSS).
- **Multi-Distro System Debloater (`Super + Alt + D`)**: Built-in Rust-backed debloater in Settings (`DebloatPage`) with protected core-package and essential-unit guards across **Arch / CachyOS**, **Fedora**, **Debian / Ubuntu**, **Gentoo**, and **NixOS**, offering curated bloat catalogs, background service toggles, 1-click package-manager/orphan/journal/cache optimizations (`pacman`, `dnf5`, `apt`, `emerge`/`eclean`, `nix-collect-garbage`), package snapshots, and debloat history with 1-click restore.
- **Native Aurora App Store (`Super + Alt + S`)**: NixOS (`nix profile` + `nixpkgs`), Arch (`pacman` + `paru`/`yay` AUR search & `paru-bin` setup helper), Fedora (`dnf5`/`dnf` + RPM Fusion setup helper), Debian / Ubuntu (`apt`/`dpkg`), Gentoo Portage, and **Flatpak / Flathub** discovery catalog, live search, batch install queue, installed manager (`Launch` action & keyboard navigation), and pending update checks backed by `aurora-backend store`.
- **Multi-Mode Launcher (`Super + Space` / `Super + V` / `Super + ;`)**: Backed by persistent warm `LauncherIndex` icon/app caching and lazy mode loaders for zero-hitch opening: fuzzy App Launcher with `Pin Top` / `Terminal` / `Hide` app actions, **Live Window Jump** (`@` / `Alt+7` / `Ctrl+F` float / `Shift+Del` close / inline 1–9 tag mover), **Direct Shell Runner** (`$ <cmd>`, Enter in terminal or Shift+Enter in background), URL/path launch, and expanded Web Bangs (`!g`, `!gh`, `!yt`, `!aw`, `!aur`, `!fed`, `!gw`, `!rs`, `!crates`, `!npm`, `!py`, `!nix`, `!nw`, `!mdn`, `!maps`, `!tr`, `!w`), plus built-in **Snippets Vault** (`;` prefix or `Super + ;`, `0600`-locked JSON store, frecency sorting, inline editing, tag chips, pinning & dynamic `{{date}}`/`{{time}}`/`{{iso}}`/`{{uuid}}` placeholders), **Clipboard History Manager** (`cb ` / `Super + V` with filters, inline preview, Save-as-Snippet & live PNG image history), pure recursive-descent **Math, Hex/Octal/Binary, Unit Converter, WCAG 2.1 Color/Contrast Inspector, World Clock (`time`), Unix Epoch/ISO Converter (`now`/`epoch`), UUID v4, Password, UTF-8 Base64 & URL** dev utilities (`=`), **Quick Desktop Commands** (`>` with live status pills), and **Emoji / Nerd Font Glyph Picker** (`:` with category tabs & recent strip).
- **Open Window Switcher & Workspace Sessions (`Super + W`) & Power Overlay (`Super + Escape`)**: Fast client switcher across monitors/tags via `mmsg get all-clients` with GPU layer transition caching, filter pills (`All`/`This Screen`/`Floating`/`Occupied Tags`), inline 1–9 tag mover (`Alt+1..9`), `Ctrl+G`/`Ctrl+O`/`Ctrl+F`/`Ctrl+M`/`Ctrl+W` actions, and **Workspace Sessions** (`workspaces` backend with `rename` and `--skip-running` restore) via verified `.desktop`, Flatpak, and `PATH` launchers; plus full-screen 3x2 animated Power Overlay (`Lock`, `Suspend`, `Hibernate`, `Logout`, `Reboot`, `Poweroff`) with keyboard shortcuts (`L/S/H/E/R/P`), 4s confirmation progress indicator, and cross-init power routing.
- **Alerts & Agenda Hub (`Super + Shift + N`)**: Unified Notification Center with urgency filters, `30m`/`1h` DND snooze presets, relative timestamps, thumbnail previews & `Undo Clear`, interactive **Month Calendar** with ISO week numbers & copy-date, **Pomodoro Timer (inline work/break presets) & Lap Stopwatch (fastest/slowest lap highlights)** docked live in the bar, compact opt-in **Weather Card** (`wttr.in` 30-min cache + 3-day forecast & `°C`/`°F` toggle), and persistent **Quick Scratchpad & Interactive Tasks Checklist** (`Tasks`/`Raw` toggle backed by markdown `- [ ]` / `- [x]` lines, inline add, animated check rows, `Prune` completed tasks & Clear/Undo).
- **Animated Wayland Lock Screen & Configurable Qt6 SDDM Theme Manager (`aurora-island`)**: Smooth entrance/exit zoom & glass-sheen animations, 12h/24h stacked clock, `~/.face` avatar fallback, PAM verification (`pam/lock`), plus a dedicated **Login & SDDM** settings page (`Settings -> Privacy & Login -> Login & SDDM`) with **1-click SDDM & Aurora Island theme installation/repair without re-running `install.sh`**, theme switching, `sddm-greeter-qt6 --test-mode` preview, `aurora-island` customization (`Centered Island` / `Split Hero` / `Minimal Compact` layouts, scrim/card opacity, background mode, clock/date/greeting options), and DisplayServer/NumLock/Auto-Login setup.
- **Persistent Device Sleep Timer**: Pure-Rust `aurora-backend sleep-timer` watchdog with countdown synced across **Power Overlay (`Super + Escape`)**, **Settings -> System & Power**, **App Launcher**, **Aurora Video Player**, and top bar countdown chips, fading PipeWire audio and executing `poweroff` (default), `suspend`, or `hibernate`.
- **Aurora Writer (`rust/aurora-editor`, `Super + Shift + W`) & Aurora Video Player (`rust/aurora-player`, `Super + Shift + V`)**: Zero-dependency Rust + Quickshell desktop apps: a school & career writing suite (10 academic/career templates, multi-tab Markdown editing + RichText live preview, APA/MLA/Chicago/IEEE citation builder, Flesch-Kincaid readability analytics, Hunspell spellcheck, and pure-Rust PDF 1.4 / RTF / HTML / TXT export) and a cinema video player (safe `QtMultimedia` playback + `mpv` handoff, `ffprobe` track/chapter inspection, synchronized SRT/VTT subtitles, A-B loop, frame screenshots, bookmarks, watch history, and integrated Sleep Timer).
- **Live Matugen, Slideshow & Preset Theming**: Syncs wallpapers (`awww` or `swww` auto-detected, `.avif`/`.bmp` supported) with optional timed **Wallpaper Slideshow**, 16 dark/light presets, 8 one-click vibes, seed accent generator, saved custom theme manager, and JSON custom theme import across Quickshell, MangoWC, GTK 3/4 + `color-scheme` portal preference, **Foot**, Qt6ct, Zed, **Aurora Zsh / Starship / FZF**, and SDDM (`flock`-serialized updates). See [`docs/THEMING.md`](docs/THEMING.md).
- **Organized Categorized Aurora Settings (`Super + S`)**: Labeled 5-section sidebar (**Look & Shell**, **Workspace**, **Hardware**, **Apps & Terminal**, **System**) with inline `Ctrl+K`/`Ctrl+F` search (deep-linking straight to inner tabs), smart grouped **Top Bar** switcher, **Login & SDDM**, **Files & Capture**, warm RAM panel caching (`warmPanelCache`), **UI Animation Speed**, **Terminal & Zsh Studio** (`Foot` + `Aurora Zsh`), **App Store**, **Debloater** (`Super + Alt + D`), **System Doctor**, and Backup/Safe Resets.
- **Modular XDG Aurora Zsh Customization (`config/zsh/` + `config/starship.toml`)**: Clean XDG setup linked via `~/.zshenv` (`ZDOTDIR=~/.config/zsh`) featuring a zero-blocking async Git worker prompt, **Foot** OSC 7 & OSC 133 shell integration, live wallpaper/Matugen `zstat` theme hot-reload (including FZF + syntax highlighting colors), 24h cached styled completion menu, power ZLE shortcuts (`Esc Esc` sudo toggle, `Ctrl+Z` fg resume, `Ctrl+O` Wayland clipboard copy), Gentoo/Arch/Fedora helpers, Starship preset & plugins.
- **Full Cross-Distro Auto-Installer (`install.sh`)**: Automatically installs full runtime apps, codecs, Qt6 Multimedia, `hunspell`, `sddm`, polkit, NetworkManager/BlueZ/UPower, PipeWire/WirePlumber, Flatpak + Flathub, and daemons across **NixOS**, **Arch / CachyOS**, **Fedora**, **Debian / Ubuntu**, **Gentoo**, **openSUSE**, and **Void Linux** (including upstream source builds for `scenefx`/`mangowm`/`quickshell`/`awww`/`matugen` when missing from distro repos), bootstraps `rustup` if absent, builds all **5** `--locked` std-only Rust crates (`aurora-fm`, `aurora-backend`, `aurora-powerd`, `aurora-editor`, `aurora-player`), links `~/.local/bin/` & `.desktop` entries, and configures SDDM & services.
- **Android Quick Share & Bidirectional Wi-Fi Audio Bridge (`rust/aurora-link` + [`AIharthi/aurora-link-android`](https://github.com/AIharthi/aurora-link-android))**: Zero-dependency `std`-only Rust daemon (`#![forbid(unsafe_code)]`) implementing Google/Samsung **Android Quick Share** (`_FC9F5ED42C8A._tcp`, UKEY2 P-256 ECDH + SecureMessage AES-256-CBC/HMAC-SHA256 + 4-digit PIN consent) to receive and send files/text over local Wi-Fi with no extra phone app, plus a low-latency **Wi-Fi Audio Bridge** (`PC Output -> Android Speaker`, `Android Mic -> PipeWire Virtual Mic`, `Android Audio -> PC Speakers`) paired with the companion Material 3 Android APK in [`AIharthi/aurora-link-android`](https://github.com/AIharthi/aurora-link-android).
- **Zero-Dependency Rust File Manager (`rust/aurora-fm`)**: `std`-only pure Rust backend (`Cargo.lock` tracked) with **Batch Rename** modal (`F2` + atomic undo), **Properties & 3×3 Chmod Matrix** modal (`Alt+Return`), async **Git Status**, streaming SHA-256 checksums, folder sizing, customizable UI (`List`, `Grid`, `Miller`, `Dual-Pane F3`), archives, Lightbox, XDG Trash, and 1-click launch to **Aurora Writer** / **Aurora Video Player**. See [`docs/FILE_MANAGER.md`](docs/FILE_MANAGER.md).
- **Idempotent Multi-Machine Configs**: Machine-specific overrides stay in `~/.config/mango/local.conf` (`source_optional`) and `~/.config/quickshell/shell-prefs.json`, preserved cleanly across `./install.sh` re-runs.

<details>
<summary><strong>Explore Deep-Dive Documentation (Themes, Vibes, File Manager & Keybinds)</strong></summary>

- **[Theming, 7 Modes, 8 Vibes & 16 Presets](docs/THEMING.md)**: Complete Matugen pipeline, wallpaper engine selection, palette validation, and CLI flags.
- **[Aurora File Manager (`rust/aurora-fm`)](docs/FILE_MANAGER.md)**: Workflow presets (`Finder Columns`, `Minimal Zen`, `Media Gallery`, `Commander`), SHA-256/folder-size inspector, and NDJSON `serve` protocol.
- **[Keybindings & Quickshell IPC](docs/KEYBINDS.md)**: Full MangoWC keyboard/mouse/touchpad table, PiP controls, and `qs ipc call aurora ...` commands.

</details>

---

## Repository Layout

```text
.
├── install.sh                    # Full cross-distro auto-installer (NixOS/Arch/Fedora/Debian/Ubuntu/Gentoo/openSUSE/Void)
├── uninstall.sh                  # Clean uninstaller (--dry-run, --with-session, --with-sddm, --restore-backup)
├── flake.nix                     # NixOS Flake (packages.aurora-deps, nixosModules.aurora-shell, homeManagerModules.aurora-shell)
├── nix/                          # Declarative Nix derivations (packages.nix, nixos-module.nix, home-manager-module.nix)
├── fonts/                        # Bundled IBM Plex Sans/Mono, JetBrains Mono & Symbols Nerd Font + THIRD_PARTY_LICENSES.md
├── docs/                         # Detailed guides (THEMING.md, FILE_MANAGER.md, KEYBINDS.md) + update-showcase.sh
├── rust/
│   ├── aurora-fm/                # Zero-dependency std-only Rust file manager (~/.local/bin/aurora-fm)
│   ├── aurora-backend/           # Zero-dependency std-only Rust backend (SDDM manager, Sleep Timer, telemetry, store, debloat, weather, doctor)
│   ├── aurora-powerd/            # Zero-dependency std-only Rust power profile & cpufreq daemon
│   ├── aurora-editor/            # Zero-dependency std-only Rust school & career editor engine (Markdown, citations, PDF/RTF/HTML export)
│   ├── aurora-player/            # Zero-dependency std-only Rust video player backend (ffprobe, SRT/VTT subtitles, library, bookmarks, mpv handoff)
│   └── aurora-link/              # Zero-dependency std-only Rust Android Quick Share & bidirectional Wi-Fi audio bridge daemon
├── config/
│   ├── mango/                    # MangoWC config, mode.conf, theme.conf, autostart.sh
│   ├── quickshell/               # shell.qml, Theme, ShellState, components/, settings/, files/, editor/, player/, scripts/
│   ├── matugen/                  # Matugen config & templates (Quickshell, GTK 3/4, MangoWC, Foot, Zsh)
│   ├── foot/                     # Foot terminal config + live color palette
│   ├── zsh/                      # Modular XDG Aurora Zsh config (.zshenv, .zshrc, async Git prompt, completions, keybinds, aliases, plugins)
│   ├── starship.toml             # Aurora-palette Starship prompt preset
│   └── xdg-desktop-portal/       # Wayland screencast/screenshot portal configuration
└── system/
    ├── mango-session             # /usr/local/bin/mango-session wrapper (auto dbus-run-session fallback)
    ├── mango.desktop             # /usr/share/wayland-sessions/mango.desktop (Aurora Shell)
    └── sddm-theme/aurora-island/ # Qt6 SDDM theme (Island/Split/Minimal layouts synced live via aurora-backend sddm)
```

### Codebase Size

Measured across tracked code and configuration files in `git ls-files` (excluding Markdown docs, license texts, `Cargo.lock`, fonts, and PNG assets):

| Component | Files | Total Lines | Non-Blank Lines |
| --- | ---: | ---: | ---: |
| QML (Quickshell UI & SDDM) | 94 | 85,079 | 76,381 |
| Shell (Bash / POSIX sh) | 27 | 14,369 | 13,177 |
| Rust (`aurora-backend`) | 24 | 19,339 | 18,224 |
| Rust (`aurora-fm`) | 11 | 4,924 | 4,602 |
| Rust (`aurora-editor`) | 10 | 3,505 | 3,217 |
| Rust (`aurora-player`) | 8 | 2,060 | 1,917 |
| Rust (`aurora-powerd`) | 6 | 1,659 | 1,513 |
| Rust (`aurora-link`) | 11 | 7,158 | 6,689 |
| Config, CSS Templates, Nix & CI | 49 | 3,342 | 3,090 |
| **Total (Code & Config)** | **240** | **141,435** | **128,810** |

---

## Dependencies

### Required vs. Optional Matrix

| Category | Tools / Packages | Purpose |
| --- | --- | --- |
| **Core (Required)** | `mango` (`mangowm` + `scenefx`), `quickshell` (`qs`), `python3`, `qt6-svg`, `qt6-imageformats`, `qt6-multimedia`, `qt6-5compat` | Compositor, QML bar/island/lock/polkit/settings/player, helper backend scripts |
| **Build (Rust Backends)** | `cargo` + `rustc` (auto-bootstrapped via `rustup` if absent) | Compiles all 6 zero-dependency Rust backends (`aurora-fm`, `aurora-backend`, `aurora-powerd`, `aurora-editor`, `aurora-player`, `aurora-link`) offline |
| **Writer & Video Player** | `mpv`, `ffmpeg` (`ffprobe`), `hunspell` + dictionaries, `qt6-multimedia` | Cinema playback (`QtMultimedia` + `mpv` handoff), track/chapter probe, frame capture, school/career spellcheck |
| **Theming & Wallpapers** | `matugen`, `awww` (or `swww`), `adw-gtk-theme` / `adw-gtk3` | Material You wallpaper extraction, Wayland transitions, GTK/Qt6/Zed/SDDM sync |
| **Audio & Displays** | `pipewire`, `wireplumber`, `pipewire-pulse` (`pactl`), `wlr-randr` | Volume/mic mixer sliders, sink cycler, audio fade on sleep timer, per-monitor layout, scaling, VRR |
| **Utilities (Recommended)** | `grim`, `slurp`, `wl-clipboard` (`wl-copy`, `wl-paste`), `libnotify`, `gnome-keyring`, `xdg-desktop-portal{,-wlr,-gtk}`, `foot`, `curl` | Area/window/full screenshots, color picker, clipboard history, weather/lyrics fetch, keyring |
| **Aurora Zsh & CLI (Recommended)** | `zsh`, `fzf`, `zoxide`, `eza`, `bat`, `fd`, `ripgrep`, `starship`, `yazi`, `fastfetch` | Modular XDG Zsh with async Git prompt, OSC 7/133, FZF previews, live Matugen palette sync |
| **Display Manager & System** | `sddm` (Qt6 greeter), `networkmanager` (`nmcli`), `bluez`, `avahi`, `upower`, `flatpak`, `wf-recorder`, `playerctl`, `brightnessctl`, `wlsunset`, `hyprpicker`, `satty`/`swappy`, `swaylock`, `pavucontrol`, `qt6ct`, `zip`, `unzip` | Configurable SDDM login theme (`aurora-island`), networking/BT/mDNS/battery daemons, Flathub apps, recording, media/OSD, night light, archives |

> **One-Command Full Auto-Install (`./install.sh`)**: You do **not** need to run manual package commands below. Running `./install.sh` automatically detects your distro (**NixOS, Arch / CachyOS, Fedora, Debian / Ubuntu, Gentoo, openSUSE, or Void Linux**), installs every runtime app, audio/video codec, Qt6 module (`qt6-wayland`, `qt6-declarative`, `qt6-svg`, `qt6-imageformats`, `qt6-multimedia`, `qt6-5compat`), `cava`, `mpv`, `ffmpeg`, `hunspell`, browser fallback (`firefox` if no browser is installed), Zsh suite & plugins, compiles/links upstream `scenefx` / `mangowm` / `quickshell` / `awww` / `matugen` when absent, compiles all 5 pure-Rust binaries, installs fonts, SDDM `aurora-island` theme, XDG user dirs, and enables systemd / OpenRC / runit, PipeWire, and Flathub daemons:
>
> ```bash
> git clone https://github.com/AIharthi/mango-quickshell-dots.git
> cd mango-quickshell-dots
> ./install.sh
> ```

<details>
<summary><strong>Manual Package Reference Only (Not Needed — ./install.sh Installs All of These Automatically Unless You Pass --skip-deps)</strong></summary>

`./install.sh` automatically installs all of the following (pass `--skip-deps` only if you manage packages yourself):

#### NixOS (Flakes & Home Manager)

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    aurora-shell.url = "github:AIharthi/mango-quickshell-dots";
  };

  outputs = { self, nixpkgs, aurora-shell, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        aurora-shell.nixosModules.default
        {
          programs.aurora-shell = {
            enable = true;
            enableZsh = true;
            # Optional:
            # sddm.enable = true;
            # powerd.enable = true;
          };
        }
      ];
    };
  };
}
```

Or install all runtime packages & Rust backends straight into your user Nix profile (zero root required):

```bash
nix --extra-experimental-features "nix-command flakes" profile install .#aurora-deps
./install.sh
```

#### Arch Linux

```bash
# Official repositories (installed automatically by ./install.sh)
sudo pacman -S --needed \
  base-devel pkgconf cmake meson ninja \
  mangowm matugen foot curl jq bc socat pacman-contrib fontconfig xdg-utils xdg-user-dirs \
  wlr-randr grim slurp wl-clipboard brightnessctl libnotify \
  pipewire wireplumber pipewire-pulse pipewire-alsa pipewire-jack playerctl pavucontrol cava \
  ffmpeg mpv hunspell hunspell-en_us flatpak \
  gst-plugins-base gst-plugins-good gst-plugins-bad gst-libav \
  xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
  dbus polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit python \
  adw-gtk-theme papirus-icon-theme qt6ct rust firefox \
  ttf-ibm-plex ttf-jetbrains-mono ttf-nerd-fonts-symbols noto-fonts noto-fonts-emoji \
  qt6-declarative qt6-wayland qt6-svg qt6-imageformats qt6-multimedia qt6-5compat \
  sddm networkmanager bluez bluez-utils upower \
  wlsunset wf-recorder hyprpicker satty swaylock zip unzip p7zip \
  zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide eza bat fd ripgrep starship yazi fastfetch

# AUR packages (paru bootstrapped & installed automatically by ./install.sh)
yay -S --needed quickshell awww-git

# Core services enabled automatically by ./install.sh:
sudo systemctl enable --now NetworkManager bluetooth upower udisks2 rtkit-daemon polkit
sudo systemctl enable --force sddm
```

#### Fedora

```bash
sudo dnf install -y dnf5-plugins || sudo dnf install -y dnf-plugins-core
sudo dnf copr enable -y dennemann/MangoWC
sudo dnf copr enable -y errornointernet/quickshell
sudo dnf copr enable -y scottames/awww
sudo dnf install -y "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm"

sudo dnf install -y --skip-unavailable \
  mangowc quickshell awww \
  foot curl jq bc socat fontconfig xdg-utils xdg-user-dirs wlr-randr grim slurp wl-clipboard brightnessctl libnotify \
  dbus polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit \
  pipewire pipewire-pulseaudio pipewire-alsa pipewire-jack-audio-connection-kit wireplumber playerctl cava \
  ffmpeg mpv hunspell hunspell-en flatpak firefox \
  gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugins-bad-free gstreamer1-plugin-libav \
  xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
  python3 adw-gtk3-theme papirus-icon-theme jetbrains-mono-fonts ibm-plex-sans-fonts ibm-plex-mono-fonts \
  google-noto-sans-fonts google-noto-emoji-fonts \
  qt6-qtdeclarative qt6-qtwayland qt6-qtsvg qt6-qtimageformats qt6-qtmultimedia qt6-qt5compat \
  sddm wlsunset satty swappy wf-recorder hyprpicker pavucontrol qt6ct bluez NetworkManager upower swaylock zip unzip p7zip p7zip-plugins \
  zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide bat fd-find ripgrep fastfetch yazi \
  gcc gcc-c++ pkgconf-pkg-config cmake meson ninja-build cargo rust

cargo install --locked matugen
sudo systemctl enable --now NetworkManager bluetooth upower udisks2 rtkit-daemon polkit
sudo systemctl enable --force sddm
```

#### Debian / Ubuntu

```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  python3 git curl foot jq bc socat wlr-randr grim slurp wl-clipboard \
  brightnessctl libnotify-bin dbus-user-session polkitd policykit-1-gnome gnome-keyring udisks2 gvfs rtkit \
  pipewire wireplumber pipewire-pulse pipewire-alsa pipewire-jack pulseaudio-utils playerctl cava \
  ffmpeg mpv hunspell hunspell-en-us flatpak firefox \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav \
  sddm network-manager bluez upower xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
  xdg-user-dirs fontconfig xdg-utils fonts-ibm-plex fonts-jetbrains-mono fonts-noto-core fonts-noto-color-emoji \
  adwaita-icon-theme papirus-icon-theme zip unzip p7zip-full pavucontrol qt6ct swaylock wlsunset wf-recorder swappy \
  zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide eza bat fd-find ripgrep fastfetch starship yazi cargo rustc \
  build-essential pkg-config cmake meson ninja-build qt6-base-dev qt6-declarative-dev qt6-wayland qt6-wayland-dev \
  qt6-tools-dev qt6-tools-dev-tools qt6-shadertools-dev libqt6svg6 qt6-svg-plugins qt6-image-formats-plugins qt6-multimedia-dev \
  qml6-module-qtquick-controls qml6-module-qtquick-layouts qml6-module-qtquick-window qml6-module-qtmultimedia \
  qml6-module-qt5compat-graphicaleffects libwayland-dev libwlroots-dev wayland-protocols \
  libdrm-dev libgbm-dev libxkbcommon-dev libpixman-1-dev libinput-dev libpam0g-dev libpipewire-0.3-dev \
  libjemalloc-dev libcli11-dev spirv-tools glslang-tools libdisplay-info-dev libliftoff-dev

# ./install.sh automatically installs cargo tools (matugen) and compiles missing upstream Wayland components (scenefx, mangowm, quickshell, awww),
# configures Flathub + SDDM + system daemons, or on NixOS-enabled hosts uses flake bundle .#aurora-deps
```

#### Gentoo (`systemd` or `OpenRC + elogind`)

Enable the **GURU** overlay (`eselect repository enable guru && emaint sync -r guru`) and accept `~amd64` keywords for `gui-libs/scenefx`, `gui-wm/mangowm`, `gui-apps/quickshell`, `x11-misc/matugen`, `gui-apps/awww`, and `gui-apps/wlr-randr`:

```bash
sudo emerge --ask --verbose \
  gui-wm/mangowm gui-apps/quickshell x11-misc/matugen gui-apps/awww \
  gui-apps/wlr-randr gui-apps/foot gui-apps/grim gui-apps/slurp \
  gui-apps/wl-clipboard gui-apps/wlsunset gui-apps/wf-recorder gui-apps/satty gui-apps/swaylock \
  app-misc/brightnessctl x11-libs/libnotify net-misc/curl app-misc/jq sys-devel/bc \
  media-fonts/ibm-plex media-fonts/jetbrains-mono media-fonts/symbols-nerd-font media-fonts/noto-emoji \
  media-libs/fontconfig x11-misc/xdg-utils x11-misc/xdg-user-dirs x11-themes/adw-gtk3 x11-themes/papirus-icon-theme \
  sys-apps/xdg-desktop-portal gui-libs/xdg-desktop-portal-wlr sys-apps/xdg-desktop-portal-gtk \
  sys-auth/polkit gnome-base/gnome-keyring gnome-extra/polkit-gnome sys-fs/udisks gnome-base/gvfs \
  media-video/pipewire media-video/wireplumber media-sound/playerctl media-sound/pavucontrol media-sound/cava \
  media-video/ffmpeg media-video/mpv app-text/hunspell app-dicts/myspell-en www-client/firefox-bin \
  net-misc/networkmanager net-wireless/bluez sys-power/upower sys-apps/flatpak x11-misc/sddm x11-misc/qt6ct \
  dev-qt/qtdeclarative dev-qt/qtwayland dev-qt/qtsvg dev-qt/qtimageformats dev-qt/qtmultimedia dev-qt/qt5compat \
  app-shells/zsh app-shells/fzf app-shells/zoxide sys-apps/eza sys-apps/bat sys-apps/fd sys-apps/ripgrep \
  app-shells/starship app-misc/yazi app-misc/fastfetch app-arch/zip app-arch/unzip app-arch/p7zip dev-lang/rust
```

#### openSUSE (`Tumbleweed` / `Leap`)

```bash
sudo zypper --non-interactive install --no-recommends \
  python3 git curl foot jq bc socat wlr-randr grim slurp wl-clipboard \
  brightnessctl libnotify-tools polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit \
  pipewire pipewire-pulseaudio pipewire-alsa pipewire-jack wireplumber playerctl cava \
  xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs \
  sddm NetworkManager bluez upower flatpak ffmpeg mpv hunspell myspell-en_US MozillaFirefox \
  qt6-declarative-imports qt6-wayland libQt6Svg6 qt6-svg qt6-imageformats qt6-multimedia qt6-qt5compat-imports cargo rust \
  adw-gtk3 papirus-icon-theme google-noto-coloremoji-fonts \
  zsh fzf zoxide eza bat fd ripgrep starship yazi fastfetch \
  wlsunset wf-recorder swaylock swappy pavucontrol qt6ct zip unzip 7zip gcc-c++ pkg-config cmake meson ninja
```

#### Void Linux (`XBPS` + `runit` / `elogind`)

```bash
sudo xbps-install -Sy \
  python3 git curl foot jq bc socat wlr-randr grim slurp wl-clipboard \
  brightnessctl libnotify dbus elogind polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit \
  pipewire alsa-pipewire libjack-pipewire wireplumber playerctl cava \
  xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs xdg-utils \
  sddm NetworkManager bluez upower flatpak ffmpeg mpv hunspell hunspell-en_US firefox \
  qt6-declarative qt6-wayland qt6-svg qt6-imageformats qt6-multimedia qt6-5compat cargo rust \
  adw-gtk3 papirus-icon-theme noto-fonts-emoji \
  zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide eza bat fd ripgrep starship yazi fastfetch \
  wlsunset wf-recorder swaylock swappy pavucontrol qt6ct zip unzip p7zip base-devel cmake meson ninja pkg-config
```

</details>

---

## Installation & Removal

### Install

```bash
git clone https://github.com/AIharthi/mango-quickshell-dots.git
cd mango-quickshell-dots

# Preview everything first (makes zero disk changes)
./install.sh --dry-run

# Full auto-install (installs missing distro deps, codecs, daemons & Zsh plugins, builds missing upstream Wayland packages if needed, backs up ~/.config entries, preserves local.conf & saved prefs, bootstraps rustup if needed, builds/verifies aurora-fm + aurora-backend + aurora-powerd + aurora-editor + aurora-player, installs ~/.local/bin symlinks, desktop entries, fonts, Wayland session, aurora-powerd/system services, and SDDM theme when SDDM is present)
./install.sh

# Optional flags:
#   --skip-deps            Skip automatic distro dependency & Zsh plugin downloads
#   --skip-upstream-build  Skip building missing upstream Wayland packages (scenefx/mangowm/quickshell/awww) from source
#   --skip-daemons         Skip enabling/starting system and user services (NetworkManager/BlueZ/UPower/SDDM/PipeWire/Flathub)
#   --skip-session         Skip installing /usr/local/bin/mango-session & /usr/share/wayland-sessions/mango.desktop
#   --skip-powerd          Skip installing & enabling the aurora-powerd hardware power daemon
#   --with-sddm            Force SDDM theme installation (/usr/share/sddm/themes/aurora-island); default auto-detects SDDM
#   --skip-sddm            Skip SDDM theme installation
#   --default-zsh          Set Zsh as your default login shell instead of Bash (via chsh)
#   --no-system            Skip all root/system actions (pacman/dnf/apt/emerge/zypper/xbps-install/session/sddm/powerd/daemons/chsh)
#   --skip-build           Skip compiling rust/aurora-fm, rust/aurora-backend, rust/aurora-powerd, rust/aurora-editor, and rust/aurora-player
#   --skip-fonts           Skip copying bundled fonts (if using distro packages)
#   --no-backup            Skip timestamped backup
```

### Uninstall

```bash
# Preview removals
./uninstall.sh --dry-run

# Remove installed configs, bundled fonts, and optional system hooks (prompts for confirmation, or pass --yes)
./uninstall.sh --with-session --with-sddm --with-powerd --restore-backup
```

`--restore-backup` restores the most recent `~/.config-backup-aurora-*` (or legacy `~/.config-backup-mango-*`) backup (or pass `--backup <dir>`). Pass `--keep-fonts` to keep bundled fonts.

---

## Quick Start & Keybinds Overview

1. Drop wallpapers into `~/Pictures/Wallpapers/` and open **Theme Switcher (`Super + Shift + T`)**.
2. Press **`Super + S`** to open **Aurora Settings** (categorized sidebar with inline search, section tabs, **Login & SDDM**, **Sleep Timer**, and **Terminal & Zsh Studio**; per-machine overrides go to `~/.config/mango/local.conf`) or **`Super + Alt + S`** for the **App Store**.
3. Press **`Super + Shift + E`** for the Rust-backed **Dynamic File Manager**, **`Super + Shift + W`** for **Aurora Writer**, and **`Super + Shift + V`** for **Aurora Video Player**.

<details>
<summary><strong>Essential Shortcuts (see docs/KEYBINDS.md for all bindings & IPC)</strong></summary>

| Shortcut | Action |
| --- | --- |
| `Super + Return` / `B` / `Z` | Default terminal (`foot`) / browser / code editor (`launch-app.sh`) |
| `Super + Space` / `Super + A` | Multi-Mode Launcher (Apps, `@` Windows, `$ ` Run, `; ` Snippets, `=` Calc/Epoch/Clock/UUID/B64, `>` Commands & Sleep Timer, `:` Emoji, `cb ` Clipboard) |
| `Super + ;` | Toggle Snippets Vault (pinning, copy, password-manager exclusion) |
| `Super + V` | Clipboard History Manager (pin, search, copy, clear) |
| `Super + W` | Open Window Switcher & Workspace Sessions across tags and monitors |
| `Super + Shift + W` | Toggle **Aurora Writer** (`aurora-editor`: school & career Markdown/Citation/PDF studio) |
| `Super + Shift + V` | Toggle **Aurora Video Player** (`aurora-player`: QtMultimedia + `mpv`, subtitles, Sleep Timer) |
| `Super + Shift + S` | Toggle Capture Studio (screenshots gallery, area/window/full capture, color picker, recordings) |
| `Super + Escape` | Full-Screen Power Overlay & **Device Sleep Timer** (`L` Lock, `S` Suspend, `H` Hibernate, `E` Logout, `R` Reboot, `P` Poweroff) |
| `Super + Shift + G` | Toggle Game Mode (Simple mode/bar, enables DND & Keep Awake, pauses slideshow & idle auto-lock) |
| `Super + Shift + N` | Alerts & Agenda Hub (Notifications, Calendar, Timer/Stopwatch, Weather, Scratchpad) |
| `Super + D` | Dynamic Island Hub |
| `Super + /` | Interactive Keybind Cheat Sheet Overlay |
| `Super + Shift + E` / `Super + Alt + E` | File Manager / Dynamic Island Quick Files |
| `Super + S` / `Super + Alt + S` | Settings App / Aurora App Store |
| `Super + Shift + T` | Theme & Wallpaper Switcher |
| `Super + P` / `Shift + P` / `Alt + P` | Toggle Picture-in-Picture / Cycle Corner / Re-Snap |
| `Print` / `Super + =` / `Shift + =` / `Ctrl + =` | Interactive Photo Snip / Fullscreen / Focused Window Screenshot |
| `Shift + Print` / `Super + Shift + R` | Interactive Video Snip / Toggle Screen Recording |
| `Super + Alt + C` | Eyedropper Color Picker (`#RRGGBB`) |
| `Super + Shift + L` | Animated Quickshell Lock Screen (`WlSessionLock` + PAM, with external fallbacks) |
| `Super + Q` / `Super + 1..9` / `Super + N` | Close window / Switch tag / Cycle layout |
| `Super + R` / `Super + M` | Reload MangoWC / Quit session |

</details>

---

## Troubleshooting

- **OpenRC / Gentoo startup (`dbus`, PipeWire, Power menu)**: Launch via `mango-session` (automatically wraps with `dbus-run-session` when `$DBUS_SESSION_BUS_ADDRESS` is unset). `autostart.sh` launches `gentoo-pipewire-launcher` if present, otherwise starts `pipewire`, `pipewire-pulse`, and `wireplumber` without requiring `systemctl --user`. Ensure `sys-auth/elogind` is running so `loginctl` power/lock actions work.
- **Desktop Portals (`xdg-desktop-portal-wlr`)**: Screen sharing and screenshots require `$XDG_CURRENT_DESKTOP=mango` and a running DBus user session; `config/xdg-desktop-portal/mango-portals.conf` is copied to `~/.config/xdg-desktop-portal/`.
- **`awww` vs `swww` wallpapers**: Both `awww` and `swww` are supported automatically (`awww` takes precedence if both exist). On fresh boot with zero wallpapers or without `matugen`, `apply-theme.sh --init` automatically renders the built-in `catppuccin-mocha` dark palette so the bar always renders cleanly on boot.
- **SDDM theme live sync (`aurora-island`)**: Installed automatically when SDDM is present (or pass `./install.sh --with-sddm`, or click **Install SDDM & Aurora Theme** / **Install / Repair Theme Only** anytime directly inside **Settings -> Login & SDDM** without re-running `install.sh`). Installs to `/usr/share/sddm/themes/aurora-island` (keeping `Main.qml` root-owned while giving your user write access to `theme.conf` and `background.img`). Customize layout (`Centered Island`, `Split Hero`, `Minimal Compact`), scrim/card opacity, greeting, clock/date, active SDDM theme, DisplayServer, and Auto-Login directly in **Settings -> Login & SDDM** (also linked from **Settings -> Privacy**). Preview cleanly with `sddm-greeter-qt6 --test-mode --theme /usr/share/sddm/themes/aurora-island`.
- **Rust backends (`aurora-fm` / `aurora-backend` / `aurora-powerd` / `aurora-editor` / `aurora-player`) missing**: Ensure `cargo` and `rustc` (or Nix `.#aurora-deps`) are available and re-run `./install.sh` (or run `qs ipc call aurora openDoctor` to diagnose missing tools/services).

---

## License

- Dotfiles, QML components, shell scripts, `rust/aurora-fm`, `rust/aurora-backend`, `rust/aurora-powerd`, `rust/aurora-editor`, and `rust/aurora-player`: [MIT License](LICENSE)
- Bundled fonts (`fonts/IBMPlexSans/`, `fonts/IBMPlexMono/`, `fonts/JetBrainsMono/` SIL OFL 1.1 & `fonts/SymbolsNerdFont/` MIT): see [`fonts/THIRD_PARTY_LICENSES.md`](fonts/THIRD_PARTY_LICENSES.md)
