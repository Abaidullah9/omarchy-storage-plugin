# Storage

A small Omarchy bar widget that shows **free / total** disk space at the top right of the bar. Left click opens a card with every real drive, used space, and a usage bar; right click refreshes immediately. The card also has refresh and open-drive buttons, and accepts `R` (refresh), `O` (open drive), and `Esc` (close). The label and logo turn urgent when a drive is 90% full or more.

The logo is a single monochrome asset tinted to the shell's foreground color, so it matches light, dark, and transparent bars. On a vertical bar, the chip switches to a compact layout that shows only free space; the tooltip and card still show the full numbers.

## Install

Requires Omarchy 4.5 / 4.6+ and `df` from coreutils. No network access, no services, and no elevated privileges.

```sh
omarchy plugin add https://github.com/Abaidullah9/omarchy-storage-plugin.git --enable
omarchy bar put io.github.abaidullah9.storage --section right
```

If you already have the plugin folder locally, saving a file under it reloads it. To force a reload:

```sh
omarchy-shell shell reloadPlugins
```

## Usage

- **Left click** — open the drive details card.
- **Right click** — refresh disk information now.
- **Card buttons** — refresh, or open the primary drive in your file manager.
- **Keyboard** — `R` refresh, `O` open drive, `Esc` close.

The widget scans on startup and then every 60 seconds by default.

## Configuration

Change how often `df` runs (15–600 seconds, default 60):

```sh
omarchy bar set io.github.abaidullah9.storage refreshIntervalSec 60 --json
```

## IPC

```sh
omarchy-shell io.github.abaidullah9.storage open
omarchy-shell io.github.abaidullah9.storage close
omarchy-shell io.github.abaidullah9.storage toggle
omarchy-shell io.github.abaidullah9.storage refresh
```

## Validate and preview

```sh
PLUGIN_DIR=~/.config/omarchy/plugins/io.github.abaidullah9.storage
omarchy plugin validate "$PLUGIN_DIR"
/usr/lib/qt6/bin/qmllint -I "$OMARCHY_PATH/shell" "$PLUGIN_DIR"/*.qml
omarchy agent look plugin "$PLUGIN_DIR"
```

## Removal

```sh
omarchy plugin remove io.github.abaidullah9.storage --yes
```

This removes the plugin directory. The bar entry is removed with it; if an entry remains, delete it from `~/.config/omarchy/shell.json`.

## How it works

Runs `df -B1 --output=source,size,used,avail,pcent,target`, keeps real block devices, collapses duplicate mounts to one entry per filesystem (preferring `/`), and formats the byte counts locally. All displayed text is plain text. No network access, no credentials, and no background processes between scans.

## License

MIT. See [LICENSE](LICENSE).
