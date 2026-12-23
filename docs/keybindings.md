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

**⌘ + Space** opens the portal: one search over your apps, every open Chrome tab
and your saved tab groups. Spotlight moves to **Option + Space**. Colours follow the
active island theme.

**Typing** finds open tabs first, then apps (by name, word start or initials:
`chr` → Chrome, `vsc` → Visual Studio Code), then saved groups and the tabs in
them. Enter on an app opens it, or switches to it when it is already running.

With an empty search, every view starts with **Recent**: the four tabs you used
last, reachable from anywhere in the portal with **⌘Q ⌘W ⌘E ⌘R**. "Last used" is
pieced together from Chrome's history, the tabs you jumped to through the portal
and the tab showing in each Chrome window (front window first); when you open the
portal from Chrome, the tab you are on is left out.

Below that, the portal shows one of three views (switch with the keys
below or by clicking their icons in the rail on the left; the last one is remembered):

| View | Shows |
|---|---|
| **⌘1 Categories** | Open tabs sorted by site (Area9 Studio, Mail & Calendar, Docs & Drive, Code, Local dev, AI…), from `~/.config/island-mac/tab-categories.conf`. Tabs no rule matches are grouped by domain, or under "Other" |
| **⌘2 Workspaces** | Open tabs grouped by Chrome window, labelled with the window's AeroSpace workspace |
| **⌘3 Saved groups** | Your saved groups, collapsed to one row each: a green "● 7" counts its open tabs, "󰓩 17" all of them (hover for the words and the date it was saved). → shows a group's tabs, ← hides them again (or click the group); while you search, matching groups open by themselves. Tabs that are open right now have a green ● |
| **⌘4 Files** | A file browser after yazi, with a preview column — see "Files (⌘4)" below |
| **⌘5 Claude usage** | Claude Code's token use, read from its logs (`~/.claude/projects`): today, the current 5-hour block and when it resets, the last 7 days, the cache-hit rate, tokens per day for 14 days, and the last 30 days by model, by project and by kind of token. Type to filter projects and models; click a project to open it in Files; ⌘5 again refreshes. Cached in `~/.local/state/island-mac/claude-usage.json`, so history outlives Claude Code's 30-day log pruning |
| **⌘6 Themes** | The island themes, each drawn in its own colours. ↵ applies one everywhere (Ghostty, Neovim, tuios, iTerm2, the wallpaper) and reopens the portal in it |

| Keys | On | Action |
|---|---|---|
| Enter, or double-click | an app | Open it, or switch to it |
| | a tab | Jump to it (switches workspace if needed) |
| | a saved group | Reopen all of its tabs in a new window |
| | a tab in a group | Jump to it when it is open, else open it |
| ⌘G | a tab | **Add it to a group:** the likeliest group is pre-selected; pick another, or type a name to create a new one. The portal stays open, so you can file several tabs in a row |
| | a tab in a group | Move it to another group |
| ⌘S | a tab | Save its whole section (as currently filtered) as a group: type a name, then Enter to save or ⌘Enter to save and close those tabs. An existing group's name adds to that group |
| ⌘N | a group, or a tab in one | Rename it |
| ⌘O | a group, or a tab in one | Reopen the whole group |
| ⌘Q ⌘W ⌘E ⌘R | | Jump to recent tab 1 / 2 / 3 / 4 |
| ⌘⌫ | a tab / a group / a tab in one | Close the tab / delete the group / remove the tab from it (with an empty search field; the portal stays open) |
| → / ← | a group, or a tab in one (⌘3) | Show / hide the group's tabs |
| ↑ ↓, Tab | | Move the selection; ⌘↓ / ⌘↑ jump to the next / previous section |
| Esc | | Back out of naming or choosing; else switch to navigation mode (below) |

**Navigation mode.** The portal opens ready to type. **Esc** switches to vim-style
keys, keeping the search and its results; **/** (or **i**) goes back to typing, and
**Esc** again (or **q**) closes the portal. Clicking into the search field also
goes back to typing.

| Key | Action |
|---|---|
| j / k | Down / up |
| J / K | Next / previous section |
| g / G | First / last row |
| h / l | Hide / show a group's tabs (⌘3); in the tab views, previous / next section |
| Space | Hide or show the selected group's tabs |
| Enter, o | Open (as Enter above) |
| O | Reopen the whole group |
| x | Cut the tab (again: uncut) and step to the next row, so `x x x` collects a run |
| y | Copy the tab (and its address to the clipboard) |
| p / P | Paste what was cut or copied: below / above the selected saved tab, at the end / top of the selected group. On an open tab, pick the group (or type a new name) |
| dd (or ⌫) | Close the tab / remove it from its group / delete the group |
| r | Rename a group or a tab in one |
| a (or m) | Add a tab to a group / move a tab to another group |
| s | Save the section as a group |
| 1 2 3 4 | Categories / Workspaces / Saved groups / Files |
| Esc | Drop what was cut or copied; with nothing cut, close the portal |

**Cut and paste.** Cutting marks a tab (✂ cut) and nothing happens until you paste:
then a cut open tab is saved into the group and closed, a cut saved tab leaves its
old group (within one group, that reorders it), and a copied one (y) stays where it
was. Cut tabs can be collected across views and searches before pasting. Pages
already in the group are not added twice. Add, rename and the paste chooser return
to navigation mode when they started there.

**Files (⌘4).** A file browser inside the portal, modelled on yazi: the folder's
contents (folders first, natural order) on the left, a preview of the selection on
the right — the start of a text file, a Quick Look thumbnail for images, PDFs and
documents, or a folder's contents. It reopens in the folder you left it in.
Typing searches: matches in this folder, folders you often visit (from `zoxide`,
which the portal also feeds), files below this folder (`fd`, skipping `Library`,
`node_modules` and dot-folders) and, for three letters or more, Spotlight across
your home folder. While typing: Enter opens (a folder: goes into it), ← / → go up
and in when the field is empty, ⌘↑ / ⌘↓ up and in, ⌘O shows it in Finder, ⌘N
renames, ⌘⌫ moves it to the Trash. Esc switches to navigation mode:

| Key | Action |
|---|---|
| j / k, g / G | Down / up, first / last |
| h (or -) / l | Up to the parent folder (landing on the folder you came from) / into a folder, or open a file in its app |
| Enter, o | Open, as l |
| x / y | Cut / copy (again: unmark), then the next row; y also puts the files on the clipboard for ⌘V in Finder, Mail, Slack |
| p | Paste here: cut files move, copied ones are copied; a taken name becomes `name_1.ext` |
| dd (or ⌫, D) | Move to the Trash |
| u | Put the last trashed item back |
| r | Rename (the name without its extension is preselected) |
| a | New file; end the name with `/` for a folder (`notes/2026/` makes both) |
| . | Show / hide hidden files |
| ~ | Home folder |
| c | Copy the path |
| O | Show in Finder |
| z, / | Search |
| Esc | Drop what was cut or copied; with nothing marked, close the portal |

On first use in `Documents`, `Desktop` or `Downloads` macOS may ask whether
AeroSpace (which starts the portal) may access that folder.

**Group files.** Each group is a plain text file in `~/.config/island-mac/tab-groups/`
(`# name:`, `# area:` and `# saved:` lines, then `<title> TAB <url>` per tab), so groups
can be edited by hand, synced or written by other tools. Deleted groups go to
`~/.local/state/island-mac/tab-groups-trash/`. To change the categories, edit
`tab-categories.conf`: one `Category = pattern, pattern` line each, first match
wins (see the comments in the file).

**Link hub.** The saved groups can be mirrored into a Link hub: a Claude artifact
with a small database, which you open from any system. The portal leads. Each group
is one area of the hub (its `# area:` line is the area's id, so a rename keeps the
area) and each saved tab is one link.

| You do | The sync does |
|--------|---------------|
| Add, rename, move or remove a group or a tab in the portal | The same in the hub |
| Add a link or an area in the hub | Pulls it into the portal's groups, once |
| Remove or rename a link in the hub | Puts the portal's version back — remove it in the portal |
| Set a link's note or pin, an area's status note or position, in the hub | Keeps them |
| Put a `# hub: off` line into a group file | Leaves that group on this Mac |

Only a Claude session can write to an artifact's database, so the sync is the
Claude Code command **`/hub-sync`**: it dumps the hub, runs `island-portal-hub plan`
(which pulls hub-only links and writes the changes as batches) and sends the batches.
Put the artifact's id into `~/.config/island-mac/hub.conf` as `slug = <id>`.
`island-portal-hub status` lists the groups with their area ids and tab counts.

**Look.** Omarchy-style: the active theme's background, a 2 pt accent border like
Omarchy's active window, JetBrains Mono everywhere and the rail and footer on the theme's panel
colour; each saved group gets a colour of its own. It follows every theme switch
(`island`, `island-theme-set` or ⌘6). For frosted glass instead (tinted with the
theme and lit by glows in its colours), set `ISLAND_PORTAL_STYLE=glass` in the
environment AeroSpace starts it with.

**Mouse.** Everything the keys do can be clicked. The rail on the left switches views
(hover for the name and shortcut). A click selects a row, and on a saved group opens or
closes it; a double-click opens. Hovering a row swaps its details for its actions: on a
tab go to it, add it to a group and close it; on a group open all, rename and delete;
on a saved tab open, move, rename and remove; on a file open, show in Finder, rename
and trash. In Files the folder path above the list is clickable, with buttons for up,
new, hidden files and Finder. The footer shows the mode (SEARCH, NORMAL, ADD, RENAME…)
and the keys for the selection as key caps with an icon; hover one for what it does.

**How it works.** Bound in `config/aerospace/aerospace.toml` to `island-portal`
(`island-chrome-tabs` is its old name and still works). The popup is
`island-picker`, compiled from `native/island-picker.swift` by `island-picker-build`
(needs the Xcode Command Line Tools); without it the script falls back to the
text-only `choose` (`brew "choose-gui"`), tabs only. Apps are listed by the picker
itself, so they show at once, even when Chrome is not running. Tabs are read and
switched through Chrome's AppleScript interface, which has no access to Chrome's
own tab groups, so the portal's groups are separate from Chrome's. Favicons are
read from Chrome's local database — nothing is fetched. On first use macOS asks
once whether AeroSpace may control Google Chrome — allow it. The Spotlight move is
the "Show Spotlight search" shortcut in System Settings → Keyboard → Keyboard
Shortcuts → Spotlight; set it back there to undo.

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
