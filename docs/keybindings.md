# Keybindings

## AeroSpace (window manager)

**Hyper = Caps Lock = ⌘⌃⌥** (via the Hyperkey app). Defined in
`config/aerospace/aerospace.toml`.

| Keys | Action |
|------|--------|
| Hyper + H / J / K / L | Focus left / down / up / right |
| Hyper + Shift + H / J / K / L | Move window left / down / up / right |
| Hyper + S / D | Shrink / grow window |
| Hyper + T | Tiling layout |
| Hyper + A | Accordion layout |
| Hyper + M | Maximize: fill the screen (press again to go back to tiling) |
| Hyper + F | Toggle floating / tiling |
| Hyper + 1–9, 0 | Switch to desktop 1–10 (0 = workspace 10) |
| Hyper + Shift + 1–9, 0 | Move window to desktop 1–10 |
| Hyper + Tab | Previous desktop (back-and-forth) |
| Hyper + Shift + Tab | Move workspace to next monitor |
| Hyper + ; | Enter service mode (key is `ö` on a DE keyboard) |

**Service mode** (after Hyper + ;):

| Key | Action |
|-----|--------|
| Esc | Reload config & exit |
| R | Flatten / reset the layout |
| Backspace | Close all windows but the focused one |
| Hyper + Shift + H/J/K/L | Join window with neighbor (build splits) |

> Maximize is a plain toggle with no special mode, so every other shortcut keeps
> working. Focusing another window (Hyper + H/J/K/L) un-maximizes the current one.

> The Hyper key is the full ⌘⌃⌥ chord, so plain `Option+key` (e.g. `Option+L` = `@`
> on a German layout) is unaffected. Keybindings are QWERTZ-aware (Z/Y swapped).

## Portal (⌘Space)

**⌘ + Space** opens the portal: apps, every open Chrome tab, saved tab groups, a file
browser, Claude Code usage and the themes, in one popup. Spotlight moves to
**Option + Space**. The portal has its own repo,
[portal](https://github.com/m-holmes-de/portal), which island-mac installs into
`~/.local/share/portal`; every view and key is in its
[guide](https://github.com/m-holmes-de/portal/blob/main/docs/guide.md).

## Function keys

**F9 is a plain F9** — no `fn` needed — on Apple keyboards. Its fast-forward media
function is gone; every other top-row key keeps its media function. Done by
`island-keymap` (a `hidutil` remap merged alongside Hyperkey's Caps Lock entry and
re-applied every 30 s by the `com.island-mac.keymap` LaunchAgent, since the remap
table resets on reboot and other tools rewrite it). `island-keymap status` shows the
state; `island-keymap uninstall` restores the media key.

## tmux

Prefix is **Ctrl+Space** (with **Ctrl+b** as a fallback). Defined in
`config/tmux/tmux.conf`. `<prefix>` below means press the prefix, release, then the key.

| Keys | Action |
|------|--------|
| `<prefix>` - | Split pane vertical |
| `<prefix>` v | Split pane horizontal |
| `<prefix>` x | Kill pane |
| `<prefix>` h | Enter copy mode (scrollback) |
| `<prefix>` c / k / r | New / kill / rename window |
| `<prefix>` C / K / R | New / kill / rename session |
| `<prefix>` q | Reload tmux config |
| Ctrl+Opt+arrows | Move between panes |
| Ctrl+Opt+Shift+arrows | Resize the focused pane |
| Alt + 1–9 | Select window 1–9 |
| Alt + ←/→ | Previous / next window |
| Alt + Shift + ←/→ | Move window left / right |
| Alt + ↑/↓ | Previous / next session |

**Standard windows:** every new session auto-opens four windows —
`claude / server / yazi / term` (yazi auto-starts in its window). See
`bin/island-tmux-windows`.

## tuios

A terminal window manager for AI coding agents (alongside herdr), themed by
`island-theme-set`. Config in `config/tuios/config.toml`. Launch a project in it
with **Ctrl+F** at a shell prompt (`island-tuios-sessionizer`), or run Claude Code
in a branch-named pane with `island-ai-tuios`.

Leader is **Ctrl+Space** (`tmux` preset), same as herdr. After the leader:

| Keys | Action |
|------|--------|
| v / % / \| | Split side by side |
| - | Split top / bottom |
| Space / w | Workspace switcher |
| Tab | Cycle layout (BSP / master-stack / scrolling) |
| h / j / k / l | Focus pane left / down / up / right |

While typing in a pane (terminal mode):

| Keys | Action |
|------|--------|
| Alt + H / J / K / L | Resize the focused pane |
| Ctrl + J / K | Move down / up in any list |

New sessions tile master-stack; the session rail is on the left. Full cheatsheet:
`tuios keybinds cheatsheet tmux`.

## Shell (zsh)

| Keys | Action |
|------|--------|
| Ctrl+F | `island-tuios-sessionizer` — fzf project picker, opens in tuios |
| Ctrl+R | fzf history search |
| `theme` | Launch the theme picker (`island-theme-select`) |
| `island` | Launch the control-center TUI |

The shell uses vi mode (`bindkey -v`).
