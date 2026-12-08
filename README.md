# WS-PluginManager

<p align="center">
  <img src="WS-PluginManager.png" alt="WS-PluginManager Logo" width="256">
</p>

[![Version](https://img.shields.io/badge/version-1.0.3-blue.svg)](CHANGELOG.md)
[![License: GPL v2](https://img.shields.io/badge/License-GPL%20v2-blue.svg)](LICENSE)
[![Wireshark](https://img.shields.io/badge/Wireshark-4.0.x%20%7C%204.2.x%20%7C%204.4.x%20%7C%204.6.x%20%7C%205.0.x-1679A7.svg)](https://www.wireshark.org/)
[![macOS](https://img.shields.io/badge/macOS-Universal%20Binary-000000.svg?logo=apple)](installer/macos-universal/)
[![Linux](https://img.shields.io/badge/Linux-x86__64-FCC624.svg?logo=linux&logoColor=black)](installer/linux-x86_64/)
[![Windows](https://img.shields.io/badge/Windows-x86__64-0078D6.svg?logo=windows&logoColor=white)](installer/windows-x86_64/)

**A native Wireshark plugin for managing all your other Wireshark plugins** — enable, disable, and organize plugins into named profiles without ever touching the file system manually. macOS Universal Binary (Intel + Apple Silicon), Linux x86_64 (all supported WS versions), and Windows x86_64.

---

## Why?

Every Wireshark plugin you install registers itself, occupies memory, and may interfere with dissectors loaded by other plugins. Over time, a collection of useful plugins slows startup and adds clutter to menus — even when most of them are irrelevant to what you are doing right now.

**Load only what you need for the task at hand.**

WS-PluginManager works by renaming unused plugin files with a `.disabled` suffix. No uninstalling, no copying files around — the plugin stays on disk, just dormant. One checkbox re-enables it.

**Work in profiles.** Save the current enabled/disabled state under a name — *Network Troubleshooting*, *Security Analytics*, *Wi-Fi Monitoring*, *Malware Triage* — and switch between them instantly. Each profile captures exactly which plugins are active, so you always load Wireshark with the right tool set for the job.

---

## Screenshot

![WS-PluginManager](WS-PluginManager-screen.png)

*Plugin list with metadata columns, search bar, profile switcher, and enable/disable checkboxes.*

---

## Features

| Feature | Description |
|---|---|
| **Plugin list** | All installed plugins — Name, Language (C / Lua), Type (dissector · tap · filetype · codec · ui), Version, Status, and Directory |
| **Load status** | Shows whether the running Wireshark actually loads each file — *Active*, *Disabled*, or *Not loaded* with the reason (other version's folder, wrong folder name or type, duplicate name, folder Wireshark never reads) |
| **Enable / disable** | Toggle a checkbox: the file is renamed `foo.so` ↔ `foo.so.disabled` — non-destructive, no uninstall |
| **Lua instant reload** | Lua plugins are re-registered immediately; no Wireshark restart needed |
| **C plugin banner** | Toggling a compiled plugin shows a restart reminder; changes take effect after restart |
| **Profiles** | Save, load, and delete named profiles — each profile stores the full enabled/disabled state of every plugin |
| **Search / filter** | Type to filter the list by name, language, type, or status in real time |
| **Open User Dir** | Opens your personal plugin folder in the system file manager |
| **Delete** | Permanently remove a plugin file — with confirmation |
| **Cross-platform** | macOS Universal Binary (Intel + Apple Silicon), Linux x86_64 |

---

## Download & Install

### macOS

```bash
cd installer/macos-universal
chmod +x install.sh
./install.sh
```

Finds every Wireshark on the Mac (`Wireshark*.app` in `/Applications` and `~/Applications`, Homebrew, builds in `~/.local/opt`), asks which one to use when there are several, shows any existing WS-PluginManager installation, and lets you choose between the personal plugin directory (recommended — survives Wireshark updates) or the application bundle.

### Linux

```bash
cd installer/linux-x86_64
chmod +x install.sh
./install.sh
```

Finds every Wireshark installation (PATH, `~/.local/opt/*/bin`, `/opt/*/bin`, launchers in `~/.local/bin`, then the package manager), asks which one to use when there are several, and selects the matching binary automatically (WS 4.0.x through 5.0.x). For a build in a custom folder, pass it explicitly: `./install.sh --wireshark ~/wireshark-build/bin/tshark`.

### Windows

```
cd installer\windows-x86_64
install.bat
```

Or open Command Prompt, `cd /d` to the `installer\windows-x86_64` folder, and run `install.bat`. Detects your Wireshark version, checks for the VC++ 2022 runtime, and offers install and uninstall. Requires Wireshark 4.6.x or 5.0.x.

### Manual install

| Platform | Wireshark 4.x | Wireshark 5.0 |
|---|---|---|
| **macOS** | `ws_pluginmgr.so` → `~/.local/lib/wireshark/plugins/<version>/epan/` | `ws_pluginmgr-ws50.so` → `.../5-0/ui/` |
| **Linux** | `ws_pluginmgr-ws4N.so` → `~/.local/lib/wireshark/plugins/<version>/epan/` | `ws_pluginmgr-ws50.so` → `.../5.0/ui/` |
| **Windows** | `ws_pluginmgr.dll` → `%APPDATA%\Wireshark\plugins\<version>\epan\` | `ws_pluginmgr-ws50.dll` → `...\5.0\ui\` |

Rename the file to `ws_pluginmgr.so` / `ws_pluginmgr.dll` in the destination. `<version>` matches your Wireshark install, for example `4-6` (macOS) or `4.6` (Linux, Windows).

Wireshark 5.0 loads menu plugins as **UI plugins** from `<version>/ui`. Remove any old copy from `<version>/epan`; the installers offer to do this.

After installation, restart Wireshark and open **Tools → Plugin Manager → Manage Plugins…**

---

## Supported Platforms

| Wireshark Version | macOS Universal | Windows x86_64 | Linux x86_64 |
|---|---|---|---|
| **5.0.x** | ✓ | ✓ | ✓ |
| **4.6.x** | ✓ | ✓ | ✓ |
| **4.4.x** | — | — | ✓ |
| **4.2.x** | — | — | ✓ |
| **4.0.x** | — | — | ✓ |

> macOS and Windows binaries are built against Wireshark 4.6.x and 5.0.x. Linux binaries are built separately for each supported minor version.

---

## License

GNU General Public License v2 — see [LICENSE](LICENSE).

## Acknowledgments

- **Wireshark development team** — for the plugin API and ext_menubar interface that makes this possible
- **AI-Assisted** — yes (Claude by Anthropic) — used for cross-platform compatibility, build system automation, and documentation

---

**Built with ❤️ for the network analysis community**
