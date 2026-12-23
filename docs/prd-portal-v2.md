# Portal v2 — PRD

The portal (⌘Space, `bin/island-portal` + `native/island-picker.swift`) works well
from the keyboard. v2 makes it feel like an Omarchy app: one terminal theme for the
whole Mac, icons over words, the mouse as a first-class input, and a new view for
Claude token usage.

Mockups (interactive canvas, private): <https://claude.ai/artifact/H23JbxsyPGBuLG8UKCntEY>

Work through the phases in order. Each phase ships on its own: build, deploy,
check on screen, commit and push to `main`, then move on.

## Principles (from Omarchy)

- **One theme, everywhere.** The portal is themed by the same `island-theme-set`
  that themes Ghostty, Neovim, tmux, herdr, tuios and the wallpaper. Switching a
  theme from the portal switches all of them.
- **Terminal aesthetic.** A solid theme background, a 2 px accent border, JetBrains
  Mono Nerd Font throughout, and a status-line footer with a mode pill
  (`NORMAL` / `SEARCH`), like lualine.
- **Icons first, words on hover.** Meta (open count, tab count, workspace, saved
  date) is an icon plus a number; the full text is a tooltip.
- **Keyboard and mouse are equal.** Every action has a key and a click target.
  Nothing needs the mouse; nothing needs the keyboard.

## Phase 1 — Theming

- [x] **Solid style by default** (`ISLAND_PORTAL_STYLE=solid`): theme `BG`, 2 px
  `ACCENT` border, radius ~12, no blur. Keep glass as the opt-in
  `ISLAND_PORTAL_STYLE=glass`.
- [x] **Font:** JetBrains Mono Nerd Font (already installed) for the whole window,
  falling back to the system monospace font.
- [x] **Palette contract:** the portal reads every slot it needs from the theme:
  `BG`, `BG_ALT` (rail, footer and search panel), `BG_HIGHLIGHT` (selection),
  `FG`, `FG_DIM`, `ACCENT`, and the six colours `IRIS FOAM GOLD LOVE PINE ROSE`
  (group tiles, file types, charts) plus `GREEN`. Done as `--themes-dir` + `--theme`:
  the picker reads the theme's `colors.sh` itself.
- [x] **More themes**, each with `colors.sh`, Ghostty/Neovim/herdr/tuios names and a
  wallpaper, using Omarchy's palettes, Neovim plugins and wallpapers: Catppuccin
  Mocha, Gruvbox (Material), Everforest and Kanagawa. Later, maybe: Nord, Rosé Pine
  Dawn (light). Note: today's `rose-pine-moon` folder holds the Rosé Pine *main*
  palette (`#191724`).
- [x] **Themes view (⌘6):** a grid of theme cards (mini preview and swatches).
  Click or ↵ runs `island-theme-set <name>` and reopens the portal in the new colours.
- [ ] *(Later, with a light theme.)* **Light-theme check:** selection, tooltips and the glass style must all read
  well on Rosé Pine Dawn.

## Phase 2 — Mouse and icons

- [x] **Icon rail** on the left replaces the bottom text tabs: Categories ⌘1,
  Workspaces ⌘2, Saved groups ⌘3, Files ⌘4, Claude usage ⌘5; Themes ⌘6 at the
  bottom. Tooltips give the name and shortcut. Use SF Symbols (native, crisp at
  every size) instead of drawn paths.
- [x] **Rows:** hover highlight; a click selects, a double-click opens. A click on a group's chevron expands or collapses it.
- [x] **Hover actions** at the right of a row. On a tab: focus, add to group, close.
  On a group: open all, rename, delete. On a file: open, reveal, trash.
- [x] **Meta as icons:** a green dot with the open count, a tabs icon with the
  count, a workspace chip; tooltips carry "saved 22 Dec 2026", "Workspace 1", etc.
- [x] **Footer status line:** mode pill, current view and path, key caps with an
  icon; the key's meaning is in its tooltip.
- [x] **Files:** clickable breadcrumbs, and toolbar icons for up, new, hidden files
  and reveal in Finder.
- [x] Scroll-wheel and trackpad scrolling in every list (already native), and
  click-outside to close.
- [x] **Type scale** grows with the larger window (rows ~38 pt, 14–15 pt text).

## Phase 3 — Claude usage view (⌘5)

- [x] **Source:** `~/.claude/projects/**/*.jsonl`. Each assistant message has
  `message.usage` (`input_tokens`, `output_tokens`, `cache_creation_input_tokens`,
  `cache_read_input_tokens`), `message.model`, `timestamp`, `cwd` and `sessionId`.
  Skip `<synthetic>` messages, and count a message once per
  `message.id` + `requestId` (streamed replies repeat).
- [x] **Speed:** parse in Swift inside the picker, with an incremental cache in
  `~/.local/state/island-mac/claude-usage.json` (file size + offset per transcript),
  so opening the view stays instant over hundreds of MB of logs.
- [x] **Keep history:** Claude Code prunes transcripts after 30 days, so the cache
  keeps every reply it has read (a few hundred bytes each) and history outlives the logs.
- [x] **Show:**
  - Today: tokens and sessions.
  - The current 5-hour block: tokens, start and end, and time to reset.
  - The last 7 days.
  - The cache-hit rate.
  - Tokens per day for the last 14 days.
  - Tokens by model, and by project (the basename of `cwd`).
  - The token mix: cache reads, cache writes, written by Claude.
- [x] **Interaction:** the search field filters projects and models. A click on a
  project (or ↵ for the first one listed) opens its folder in the Files view; ⌘5 again
  reads the logs anew.
- **Open:** plan limits (the % of the 5-hour or weekly allowance) are not in the
  logs; leave them out unless Claude Code exposes them somewhere readable. Cost in
  dollars is off by default: subscription use isn't billed per token.

## Decisions (23 Dec 2026)

1. Solid Omarchy look by default; glass stays as an option.
2. Icon rail on the left.
3. Four extra themes, with Omarchy's palettes as the guide: Catppuccin, Gruvbox,
   Everforest, Kanagawa.
4. Monospace (JetBrains Mono) for everything.
