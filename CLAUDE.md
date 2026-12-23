# Island-mac — Base macOS setup via Homebrew

## What is this?
Island-mac installs a base set of apps (via Homebrew), the AeroSpace tiling window
manager, and a themed terminal environment (Ghostty/tmux/Neovim/Yazi/Starship) on
macOS. It is the macOS counterpart to `island` (the Linux/Hyprland repo) and reuses
the same migration-based, idempotent install architecture. User-facing docs:
`README.md`, `docs/keybindings.md`, `docs/architecture.md`.

## Project structure
- `install.sh` - Entry point, sources install phases in order
- `Brewfile` - Single source of truth for installed packages (formulae + casks)
- `bin/` - CLI tools, all prefixed with `island-`
- `config/` - Default configs, copied to `~/.config/` on install (never overwrites)
- `default/` - Home-directory dotfiles (e.g. `.zshrc`), copied to `$HOME` (never overwrites)
- `install/` - Install phase scripts (preflight, packaging, config, post-install)
- `migrations/` - Timestamped migration scripts for evolving deployed configs
- `native/` - Swift sources for native helpers, compiled on install (`island-picker`)
- `themes/` - Theme palettes (`<name>/colors.sh` + optional `wallpapers/`)
- `templates/` - `{{THEME_VAR}}` templates rendered into `~/.config/` on theme switch
- `docs/` - Documentation

## Key paths at runtime
- Install location: `~/.local/share/island-mac/`
- Migration state: `~/.local/state/island-mac/migrations/`
- User configs: `~/.config/<app>/` (e.g. `~/.config/ghostty/`)

## Development commands
- `island` - Control-center TUI (gum): switch theme, update apps. Theme-aware
  (sources the active theme's `colors.sh` so its colors match). Add an action by
  adding a menu line + a `case` branch in `bin/island`.
- `./install.sh` - Run full install (idempotent, safe to re-run)
- `island-migrate` - Run pending migrations only
- `island-pkg-add <formula>` / `island-pkg-add --cask <app>` - Add a package idempotently
- `island-config-refresh <name>` - Reset a deployed config to the island-mac default
- `island-portal` - The portal on ⌘Space (`cmd-space` in AeroSpace; Spotlight is moved
  to Option+Space): apps (listed by the picker itself), all open Chrome tabs by category
  (`~/.config/island-mac/tab-categories.conf`) or AeroSpace workspace, and saved tab
  groups (`~/.config/island-mac/tab-groups/*.tabs`), plus a yazi-style file browser (⌘4,
  done by the picker itself in Swift), a Claude Code token-usage dashboard (⌘5: reads
  `~/.claude/projects/**/*.jsonl`, cached in `~/.local/state/island-mac/claude-usage.json`)
  and a theme picker (⌘6: runs `island-theme-set`).
  The picker reads `themes/<name>/colors.sh` itself (`--themes-dir`, `--theme`). The picker's live actions call back
  into it as `island-portal --do <verb> ...` and reload with `island-portal --rows`.
  `island-chrome-tabs` is its old name, kept as an alias
- `island-portal-hub` - Mirrors the saved tab groups into the Link hub, a Claude artifact
  (id in `~/.config/island-mac/hub.conf`): `plan <areas dump> <links dump>` pulls hub-only
  links into the groups and writes the hub's changes as batches, which the Claude Code
  command `/hub-sync` (`claude/commands/hub-sync.md`) sends. The portal leads; a group's
  `# area:` line is its area id in the hub. Reads the groups through
  `island-portal --export` / `--page-keys` and writes them through `--do import`
- `island-picker-build` - Compiles `native/island-picker.swift` (the picker popup)
  into `~/.local/state/island-mac/bin/`; `island-portal` falls back to `choose`
  without it. Rebuild after editing the Swift source.
- `island-keymap [apply|install|uninstall|status]` - F9 as a plain F9 (no fn) via
  `hidutil`; merges into the per-keyboard remap table Hyperkey also uses (never
  replace it) and is kept applied by the `com.island-mac.keymap` LaunchAgent

## Coding conventions
- All scripts use `#!/bin/bash` with `set -eEo pipefail` (entry points)
- Scripts under `install/` and `migrations/` may omit shebangs (they are sourced/run via bash)
- Two spaces for indentation, no tabs
- Use `[[ ]]` for string/file tests, `(( ))` for numeric
- Quote variables in double quotes except inside `[[ ]]`
- All `bin/` scripts are prefixed `island-`
- The `Brewfile` is the package manifest — `brew "x"` for formulae, `cask "x"` for GUI apps

## Packaging — Homebrew, no sudo
- Homebrew must NOT run as root; never add `sudo` to install scripts.
- The `Brewfile` is the source of truth. `brew bundle` is idempotent (skips installed).
- `island-pkg-add` both installs AND appends to the `Brewfile` so installs stay reproducible.
- Casks that move apps into `/Applications` may prompt for a password — they can't be
  installed in a non-interactive context (this is why ghostty must be installed interactively).

## CRITICAL: Migration-first rule
Any change to deployed configs (`~/.config/`) MUST go through a migration.
- `config/` holds defaults for NEW installs only (deployed via `cp -n`, never overwrites)
- To update configs on existing installs, create a migration in `migrations/`
- Update `config/` defaults AND create a migration — both are required
- Migrations must be idempotent (safe to run if the change is already applied)
- Never force-copy from `config/` to `~/.config/` — that destroys user customizations
  (the deliberate, interactive exception is `island-config-refresh`)

## Idempotency patterns
- `brew bundle` / `brew install` skip already-installed packages
- `mkdir -p` for directory creation
- `cp -n` / `cp -Rn` for config deployment (no-clobber)
- Migration state files in `~/.local/state/island-mac/migrations/` prevent re-execution

## Theming
Ported from the Linux `island` repo (desktop theming omitted — macOS only does
terminal apps + wallpaper). Targets: **ghostty, tmux, neovim, starship, herdr, tuios, iterm2, wallpaper**.

- `themes/<name>/colors.sh` defines a `THEME_*` palette + app hooks
  (`THEME_GHOSTTY`, `THEME_NVIM_PLUGIN`, `THEME_NVIM_COLORSCHEME`, `THEME_HERDR`, `THEME_TUIOS`).
- `templates/*.tpl` hold `{{THEME_VAR}}` placeholders. `island-theme-set` sources
  the palette, sed-substitutes every `THEME_*` var, and writes:
  - `templates/ghostty-config.tpl` -> `~/.config/ghostty/config`
  - `templates/tmux-theme.conf.tpl` -> `~/.config/tmux/theme.conf` (sourced by tmux.conf)
  - rewrites `~/.config/nvim/lua/plugins/island-theme.lua` (active colorscheme)
  - rewrites the `[theme].name` in `~/.config/herdr/config.toml` (`THEME_HERDR`,
    a herdr built-in theme) and hot-reloads the running herdr server
  - rewrites `appearance.theme` in `~/.config/tuios/config.toml` (`THEME_TUIOS`,
    a tuios built-in theme) and runs `tuios config apply` to hot-reload the daemon
  - generates an iTerm2 `island-mac` dynamic profile by parsing the same Ghostty
    bundled theme (`THEME_GHOSTTY`) into `~/Library/Application Support/iTerm2/
    DynamicProfiles/island-mac.json` (iTerm2 hot-reloads it; select the profile once)
  - sets the macOS wallpaper to the theme's first `wallpapers/` image
- State: `~/.local/state/island-mac/current-theme`.
- `island-theme-set <name> [--dark]` applies a theme; `island-theme-select` is an
  fzf picker (pops up inside tmux, like tmux-sessionizer).
- yazi is themed statically (Rose Pine in `config/yazi/`), not switched — matches island.
- The ghostty template MUST keep `macos-option-as-alt = false` (regeneration would
  otherwise drop it and break Option+L = @).
- Themes available: `rose-pine-moon` (default), `one-dark-pro`, `tokyo-night`, and from
  Omarchy's palettes `catppuccin`, `gruvbox`, `everforest`, `kanagawa` (their wallpapers
  come from Omarchy too). Optional per-theme vars: `THEME_GREEN` (portal "open" dots), `THEME_WALLPAPER`
  (the default wallpaper's file name in `wallpapers/`; else the first one),
  `THEME_NVIM_NAME` (lazy.nvim name, e.g. catppuccin), and an empty `THEME_TUIOS`
  imports the Ghostty theme into tuios.

## Testing
Run `./install.sh` on a macOS machine. It is idempotent. Run it twice — the second
run should install nothing new and skip every completed migration.

## Reference
- Linux counterpart and shared design: `../island` (`CLAUDE.md`, `AGENTS.md`)
- Homebrew Bundle: https://github.com/Homebrew/homebrew-bundle
- Ghostty config: https://ghostty.org/docs/config
