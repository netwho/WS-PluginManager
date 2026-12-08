# WS-PluginManager — Changelog

All notable changes to WS-PluginManager are documented here.

---

## v.1.0.3 — 2026-12-08

### Added
- **Status column.** Each plugin shows *Active*, *Disabled* or *Not loaded*. A tooltip gives the reason a file is not loaded: it sits in another Wireshark version's folder, the folder uses the wrong separator (`4-6` vs `4.6`), it is in `ui/` on Wireshark 4.x or in the wrong type folder, it is a `.dylib`, it is a hidden Lua file, Wireshark skips it as a duplicate name, or it is in a folder Wireshark never reads. The search box also matches the status.
- The plugin list includes `~/.config/wireshark/plugins` (or `$XDG_CONFIG_HOME`), which Wireshark 4.x and 5.x still read Lua plugins from. Lua plugins nested more than one folder deep are found too.
- Installers (Linux, macOS): find Wireshark builds outside PATH: `~/.local/opt/*/bin`, `/opt/*/bin`, launchers in `~/.local/bin`, and on macOS any `Wireshark*.app` in `/Applications` or `~/Applications` plus Homebrew. When several Wireshark versions are installed, the installer asks which one to use. New options `--wireshark <path>` and `--help`.

### Changed
- `~/Library/Application Support/Wireshark/plugins` (macOS) is still listed, but marked *Not loaded*: no Wireshark version reads that folder.
- Installers check every Wireshark plugin folder they find, including the global folder of a build in your home folder. Uninstall removes copies from all of them, `.disabled` copies included; the macOS installer lists them first and asks once.

### Fixed
- Linux installer: always installs to `<major>.<minor>` (e.g. `4.6/`). It could pick an existing `4-6` folder, which Wireshark on Linux never loads.
- macOS installer: always installs to `<major>-<minor>` (e.g. `4-6/`), the only folder name any macOS build of Wireshark loads.

---

## v.1.0.2 — 2026-12-07

### Added
- **Wireshark 5.0 support.** On 5.x the plugin builds and installs as a UI plugin (`plugins/<ver>/ui`), as Wireshark 5.0 requires for menu plugins. 4.x builds are unchanged.
- The plugin list shows the type `ui` for Wireshark 5.x UI plugins.

### Changed
- One source builds against Wireshark 4.0 through 5.0. `plugin_ws_compat.h` covers the 5.0 plugin folder API, which takes an application prefix.
- Installers (all platforms): pick the Wireshark 5.0 binary and the `ui` folder on 5.x, accept 4.6 and 5.0, and offer to remove a copy left in the wrong folder (`epan` on 5.x).

### Fixed
- macOS binaries now require macOS 14.4 or later, like Wireshark 4.6 / 5.0 itself. Earlier builds were stamped with the SDK version (macOS 26) and would not load on macOS 14 or 15.
- Windows: fixed an MSVC build error (C2894) with newer glib: `plugin_dialog.h` no longer wraps headers that include `glib.h` in `extern "C"`.
- Linux installer: the binary is now chosen by major and minor version. Before, Wireshark 5.0 would have been given the 4.0 build, and the plugin folder was matched on the minor version alone.

---

## v.1.0.1 — 2026-05-25

### Fixed
- **Dark mode banner** — restart / reload banners were unreadable on macOS dark theme (white text on a light-yellow background). Both banners now adapt to the OS theme with explicit palette-aware colour pairs, and re-apply automatically if the user switches Light ↔ Dark at runtime.

### Added
- **"Restart Now" button** on the C-plugin banner — spawns a fresh Wireshark instance and exits the current one cleanly. No need to manually quit and relaunch after toggling a compiled plugin.
- **"Later" button** on the C-plugin banner — dismisses the warning without restarting.
- **Lua reload banner** — a green info banner appears whenever a Lua plugin is toggled, confirming "changes are active immediately." Dismisses with OK. Adapts to dark/light theme alongside the C banner.

### Improved
- **Installer — existing-install detection** (all platforms): previously only checked the personal user directory. Now scans personal *and* all system directories, printing `[FOUND]` / `[none]` for each, matching the behaviour already present in the macOS installer.
- **Installer — context-aware menu** (all platforms): the install menu now shows the correct action based on what is found:
  - *No installation found* → `Install v.1.0.1`
  - *Same version already installed* → `Reinstall v.1.0.1`
  - *Older version found* → `Upgrade to v.1.0.1  (installed: v.X.X.X)`
- **Installer — `set -e` + grep crash fixed** (Linux / macOS): the `strings | grep | grep` pipeline for reading an embedded version string would silently exit the script when no match was found. Added `|| true` guard.

---

## v.1.0.0 — 2026-05-24

Initial public release. Feature-complete; future v.1.x.x releases will be bugfixes and compatibility updates only.

### Features
- **Plugin list** — name, language (C / Lua), type (dissector · tap · filetype · codec), version, directory
- **Enable / disable** — toggle a checkbox; file is renamed `foo.so` ↔ `foo.so.disabled`. Non-destructive and fully reversible.
- **Lua instant reload** — Lua plugins re-register immediately on toggle; no restart needed.
- **C plugin banner** — toggling a compiled plugin shows a restart reminder.
- **Profiles** — save, load, and delete named profiles; each stores the full enabled/disabled state of every plugin.
- **Search / filter** — real-time filter by name, language, or type.
- **Open User Dir** — opens the personal plugin folder in the system file manager.
- **Delete** — permanently remove a plugin file with confirmation.
- **Cross-platform** — macOS Universal Binary (Intel + Apple Silicon), Linux x86_64 (WS 4.0 / 4.2 / 4.4 / 4.6), Windows x86_64 (WS 4.6).
