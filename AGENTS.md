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
