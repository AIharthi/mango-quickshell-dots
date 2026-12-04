# Aurora Shell (`mango-quickshell-dots`) Repository Guidelines

## Showcase Screenshots (Mandatory on Every Update)

Whenever any commit changes UI, visual modes, bar styles, components, animations, Settings pages, File Manager views, or user-facing features:

1. **Deploy locally first**:
   ```bash
   ./install.sh --no-system --skip-fonts --reload
   ```
2. **Regenerate all showcase screenshots** inside a live MangoWC + Quickshell session:
   ```bash
   ./docs/update-showcase.sh
   ```
   This switches cleanly to an empty MangoWC workspace tag, captures all 9 views under `docs/assets/showcase-*.png`, closes temporary overlays, and restores your active tag, bar style, and visual mode.
3. **Visually inspect every updated PNG** in `docs/assets/` before committing to verify layout crispness, no clipping, and no overlapping windows.
4. **Keep documentation in sync**:
   - Update `README.md` (Visual Showcase gallery, Codebase Size table & badge, feature highlights).
   - Update `docs/KEYBINDS.md`, `docs/THEMING.md`, and `docs/FILE_MANAGER.md` when bindings, IPC commands, modes, or pages change.

## Motion & Design Rules (`DESIGN.md`)

- Use `Theme.animFast`, `Theme.animNormal`, `Theme.animSlow`, and `Theme.m3Springy` with `Easing.OutCubic` / `Easing.InCubic`.
- Gate **every** `Behavior`, `Transition`, `NumberAnimation`, `ColorAnimation`, `RotationAnimation`, and `SequentialAnimation` with `enabled: !Theme.reducedMotion` (or `running: ... && !Theme.reducedMotion`) so `Simple` mode and `ShellState.reducedMotion` collapse cleanly to `0ms`.
- Never bind `PanelWindow.visible` directly to `root.isOpen` on animated modals; keep `visible: root.isOpen || root._closing` (or keep `visible: true` while `LazyLoader` is active) so exit transitions finish before unload.
- Preserve `layer_rule=no_blur:1,no_shadow:1,no_animation:1` for `quickshell-*` surfaces in `config/mango/config.conf`; all shell UI animations live in QML.

## Engineering & CI Verification

Before committing or pushing:
- Zero hardcoded `/home/` paths in `config/`, `system/`, `install.sh`, `uninstall.sh`, `rust/`, or `docs/update-showcase.sh`.
- All 3 Rust crates (`rust/aurora-fm`, `rust/aurora-backend`, `rust/aurora-powerd`) must keep zero external crate dependencies (`#![forbid(unsafe_code)]`, tracked `Cargo.lock`), clean `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, and passing `cargo test`.
- Run `sh -n system/mango-session`, `bash -n` on all `.sh` files, Python AST checks on embedded `<<'PY'` blocks, `./install.sh --dry-run --no-system --skip-build`, and `./uninstall.sh --dry-run`.

## Architecture Map

- `config/quickshell/`: Quickshell QML shell (singletons `Theme`, `ShellState`, `MangoState`, `MediaAudioState`), `components/`, `settings/`, `scripts/` (Bash wrappers with embedded `<<'PY'` Python).
- `config/mango/`: MangoWC config, `autostart.sh`, generated `theme.conf`/`mode.conf`/`local.conf` (user-owned, never overwritten).
- `config/zsh/`, `config/starship.toml`: Zsh suite; generated `theme.zsh` and `prefs.zsh` are rewritten by scripts.
- `rust/aurora-{fm,backend,powerd}`: std-only crates; scripts prefer `aurora-backend` from `~/.config/quickshell/bin` then `$PATH`.
- `nix/`, `flake.nix`: NixOS and Home Manager modules; `system/`: session files and SDDM theme.

## Cross-Distro Rules

- Support Arch/CachyOS, Fedora, Gentoo, NixOS and Ubuntu. Never assume FHS paths: also search `$XDG_DATA_DIRS`, `/run/current-system/sw`, `~/.nix-profile` and `/etc/profiles/per-user/$USER`.
- Guard system-modifying actions on NixOS (`/etc/NIXOS`) and explain the declarative alternative.
- Treat empty `XDG_*` variables as unset: use `os.environ.get(K) or default` in Python and `${K:-default}` in Bash.
- Scope `pgrep`/`pkill` with `-u "$UID"`; never touch other users' processes.

## QML & Script Invariants

- Every `Theme.*` token used in QML must exist in `Theme.qml`.
- No em-dashes in QML UI copy.
- Gate imperative animations (`xAnim.restart()`) with `!Theme.reducedMotion` as well as declarative ones.
- Embedded Python must parse (`ast.parse`) and all `.sh` files must pass `bash -n` and `shellcheck -S warning`; CI also checks Zsh syntax, JSON validity and Theme tokens.
- Recompute the README Codebase Size table and badge from `git ls-files` as the last edit of a change.
