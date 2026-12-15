# Storage

An Omarchy bar widget that shows **total remaining SSD/HDD storage** using 1024-based units (e.g. `187.8GB`) with a theme-aware drive icon and an interactive drive details card.

![Storage plugin preview](preview.png)

## Features

- **Compact bar chip** — shows only total remaining SSD/HDD storage (`187.8GB`) on horizontal bars, and ultra-compact `188G` on narrow vertical bars. Full breakdown lives in the tooltip and details card.
- **Native Omarchy theming** — every color dynamically follows your active Omarchy theme (`colors.toml` and `shell.toml`): adaptive `barForeground` on opaque/glassy/transparent bars, `accent` / `warning` / `urgent` usage tiers, `muted` secondary text, and native control/popup chrome.
- **Interactive details card** — lists all real local filesystems (including Btrfs, ext4, XFS, ZFS, and removable drives under `/run/media`), shows filesystem type and usage meters, scrolls smoothly for many mounts, and opens any drive in your file manager on click.
- **Safe & lightweight** — runs `df -l` locally with a timeout guard, skips network and virtual filesystems, collapses duplicate subvolume/bind mounts, sanitizes all dynamic text, and pauses background scans while the session is locked.

## Install

Requires Omarchy 4.5+ and `df` from GNU coreutils. No network access, background daemons, or elevated privileges.

```sh
omarchy plugin add https://github.com/Abaidullah9/omarchy-storage-plugin.git --enable
omarchy bar put io.github.abaidullah9.storage --section right
```

If you edit the plugin locally, saving a file under `~/.config/omarchy/plugins/io.github.abaidullah9.storage` reloads it automatically. To force a reload:

```sh
omarchy-shell shell reloadPlugins
```

## Usage

- **Left click** — toggle the drive details card.
- **Right click** — rescan immediately.
- **Click any drive row** — open that mount in your file manager (`xdg-open`).
- **Card buttons / keyboard** — Refresh (`R`), Open primary drive (`O`), scroll (`Up`/`Down` or `J`/`K`), Close (`Esc`).

The widget scans on startup and then every 60 seconds by default. The bar label and logo turn urgent when usage reaches the configured threshold (90% by default) or when zero space remains.

## Configuration

All settings are optional and configurable via Omarchy Bar Settings or CLI:

| Key | Type | Default | Description |
|---|---|---|---|
| `refreshIntervalSec` | integer (`15`–`600`) | `60` | Seconds between background `df` scans |
| `warningThreshold` | integer (`50`–`99`) | `90` | Usage percentage that triggers urgent styling |
| `unitSystem` | `"binary"` \| `"decimal"` | `"binary"` | 1024-based `GB` units (Windows/binary default) or 1000-based `GB` units (SI decimal) |
| `barScope` | `"total"` \| `"primary"` | `"total"` | Sum remaining space across all internal SSD/HDD drives (`total`, excluding `/boot` and removable USB media) or show only `primaryMount` (`primary`) |
| `primaryMount` | string | `"/"` | Preferred mount path used for `primary` mode and the card's Open button |

Example:

```sh
omarchy bar set io.github.abaidullah9.storage refreshIntervalSec 60 --json
omarchy bar set io.github.abaidullah9.storage unitSystem decimal --json
```

## IPC

```sh
omarchy-shell io.github.abaidullah9.storage open
omarchy-shell io.github.abaidullah9.storage close
omarchy-shell io.github.abaidullah9.storage toggle
omarchy-shell io.github.abaidullah9.storage refresh
```

## Validate and test

```sh
PLUGIN_DIR=~/.config/omarchy/plugins/io.github.abaidullah9.storage
omarchy plugin validate "$PLUGIN_DIR"
node "$PLUGIN_DIR/tests/test_storage_model.mjs"
omarchy agent look plugin "$PLUGIN_DIR"
```

## Removal

```sh
omarchy plugin remove io.github.abaidullah9.storage --yes
```

This removes the plugin directory and its bar entry. If a layout entry remains, delete `io.github.abaidullah9.storage` from `~/.config/omarchy/shell.json`.

## License

MIT. See [LICENSE](LICENSE).
