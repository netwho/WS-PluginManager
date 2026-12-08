#!/bin/bash
# =============================================================================
# WS-PluginManager Installer for Linux (x86_64)
# =============================================================================
#
# Supports:
#   - Installing v.1.0.2 (current release)
#   - Auto-detecting Wireshark version (4.0.x, 4.2.x, 4.4.x, 4.6.x, 5.0.x)
#   - Detecting an already-installed version
#   - Upgrading and uninstalling
#
# Wireshark search: PATH, /usr/bin, /usr/local/bin, builds in ~/.local/opt/*/bin
# and /opt/*/bin, launchers in ~/.local/bin (tshark*, wireshark*), then the
# package manager.  With more than one Wireshark version it asks which to use.
#
# Binaries (next to this script):
#   v.1.0.2/ws_pluginmgr-ws40.so   Wireshark 4.0.x
#   v.1.0.2/ws_pluginmgr-ws42.so   Wireshark 4.2.x
#   v.1.0.2/ws_pluginmgr-ws44.so   Wireshark 4.4.x
#   v.1.0.2/ws_pluginmgr-ws46.so   Wireshark 4.6.x
#   v.1.0.2/ws_pluginmgr-ws50.so   Wireshark 5.0.x (UI plugin, installed to plugins/5.0/ui)
#
# Usage:
#   chmod +x install.sh && ./install.sh
#   ./install.sh --wireshark <tshark, wireshark or launcher | install prefix>
#       use that Wireshark only (e.g. a build in a custom folder)
# =============================================================================

set -e

WS_ARG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --wireshark)   WS_ARG="${2:-}"; shift 2 || shift ;;
        --wireshark=*) WS_ARG="${1#*=}"; shift ;;
        -h|--help)     awk 'NR > 4 && /^# =====/ { exit } NR > 4 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
        *) printf "Unknown option: %s  (see --help)\n" "$1"; exit 1 ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_NAME="ws_pluginmgr.so"
CURRENT_VERSION="1.0.2"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
NC='\033[0m'

printf "\n"
printf "${BLUE}╔══════════════════════════════════════════════════╗${NC}\n"
printf "${BLUE}║   WS-PluginManager Installer for Linux           ║${NC}\n"
printf "${BLUE}║   x86_64 (64-bit Intel/AMD)                      ║${NC}\n"
printf "${BLUE}║   Supports Wireshark 4.0.x / 4.2.x / 4.4.x / 4.6.x ║${NC}\n"
printf "${BLUE}╚══════════════════════════════════════════════════╝${NC}\n"
printf "\n"

# --- Architecture check ---
ARCH=$(uname -m)
if [ "$ARCH" != "x86_64" ]; then
    printf "${YELLOW}Warning: These binaries are built for x86_64 but you are running %s.${NC}\n" "$ARCH"
    printf "Continue anyway? [y/N]: "
    read -r CONTINUE
    if [ "$CONTINUE" != "y" ] && [ "$CONTINUE" != "Y" ]; then exit 1; fi
fi

# =============================================================================
# PREREQUISITES
# =============================================================================
printf "Checking prerequisites...\n\n"

# --- Verify installer binaries ---
printf "  Plugin binaries in this installer:\n"
BINARIES_OK=1
for ws in ws40 ws42 ws44 ws46 ws50; do
    f="$SCRIPT_DIR/v.${CURRENT_VERSION}/ws_pluginmgr-${ws}.so"
    if [ -f "$f" ]; then
        sz=$(ls -lh "$f" | awk '{print $5}')
        printf "    ${GREEN}[FOUND]${NC}   v.%s/ws_pluginmgr-%s.so  (%s)\n" "$CURRENT_VERSION" "$ws" "$sz"
    else
        printf "    ${GRAY}[missing]${NC} v.%s/ws_pluginmgr-%s.so\n" "$CURRENT_VERSION" "$ws"
        BINARIES_OK=0
    fi
done

INSTALL_ONLY_WARN=0
if [ "$BINARIES_OK" = "0" ]; then
    printf "\n${YELLOW}Warning: Some installer binaries are missing — uninstall still available.${NC}\n"
    INSTALL_ONLY_WARN=1
fi

# --- Detect Wireshark version ---
extract_dpkg_version() {
    sed 's/^[0-9]*://' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1
}

run_t() { if command -v timeout >/dev/null 2>&1; then timeout 20 "$@"; else "$@"; fi; }
ws_version_of() {
    run_t "$1" --version 2>/dev/null </dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true
}
# Plugin base folder (no version subfolder) of the installation a binary belongs to
ws_global_plugins_of() {
    local b="$1" ts g p
    for ts in "$b" "$(dirname "$b")/tshark"; do
        case "$(basename "$ts")" in tshark*) ;; *) continue ;; esac
        [ -x "$ts" ] || continue
        g=$(run_t "$ts" -G folders 2>/dev/null </dev/null | awk -F'\t' '/^Global Lua Plugins:/ { print $2; exit }' || true)
        if [ -n "$g" ]; then printf "%s" "$g"; return 0; fi
    done
    p=$(dirname "$(dirname "$(readlink -f "$b")")")
    for g in "$p/lib/wireshark/plugins" "$p/lib/x86_64-linux-gnu/wireshark/plugins" "$p/lib64/wireshark/plugins"; do
        if [ -d "$g" ]; then printf "%s" "$g"; return 0; fi
    done
    return 0
}

WS_CAND=()
add_cand() { if [ -f "$1" ] && [ -x "$1" ]; then WS_CAND+=("$1"); fi; return 0; }
if [ -n "$WS_ARG" ]; then
    if [ -d "$WS_ARG" ]; then
        for n in tshark wireshark; do add_cand "$WS_ARG/bin/$n"; add_cand "$WS_ARG/$n"; done
    else
        add_cand "$WS_ARG"
    fi
    if [ ${#WS_CAND[@]} -eq 0 ]; then
        printf "${RED}No tshark or wireshark found at %s.${NC}\n" "$WS_ARG"; exit 1
    fi
else
    IFS=: read -ra PATH_DIRS <<< "$PATH"
    for d in "${PATH_DIRS[@]}" /usr/bin /usr/local/bin "$HOME"/.local/opt/*/bin /opt/*/bin; do
        for n in tshark wireshark; do add_cand "$d/$n"; done
    done
    for f in "$HOME"/.local/bin/tshark* "$HOME"/.local/bin/wireshark*; do add_cand "$f"; done
fi

# One entry per major.minor (they share one plugin folder); remember every
# installation's own global plugin folder for the install / uninstall checks.
WS_VER=(); WS_BIN=(); EXTRA_ROOTS=(); SEEN_BIN="|"
printf "\n  Searching for Wireshark:\n"
for b in "${WS_CAND[@]}"; do
    r=$(readlink -f "$b")
    case "$SEEN_BIN" in *"|$r|"*) continue ;; esac
    SEEN_BIN="$SEEN_BIN$r|"
    v=$(ws_version_of "$b")
    if [ -z "$v" ]; then
        printf "    ${YELLOW}[found]${NC}   %s  (could not read version)\n" "$b"
        continue
    fi
    printf "    ${GREEN}[FOUND]${NC}   %s  →  version %s\n" "$b" "$v"
    g=$(ws_global_plugins_of "$b")
    if [ -n "$g" ]; then EXTRA_ROOTS+=("$g"); fi
    dup=false
    for i in "${!WS_VER[@]}"; do
        if [ "${WS_VER[$i]%.*}" = "${v%.*}" ]; then dup=true; fi
    done
    if [ "$dup" = false ]; then WS_VER+=("$v"); WS_BIN+=("$b"); fi
done
[ ${#WS_CAND[@]} -gt 0 ] || printf "    ${GRAY}[not found]${NC} no tshark / wireshark in PATH, ~/.local/opt, /opt or ~/.local/bin\n"

WS_VERSION=""
if [ ${#WS_VER[@]} -eq 1 ]; then
    WS_VERSION="${WS_VER[0]}"
elif [ ${#WS_VER[@]} -gt 1 ]; then
    printf "\n  Several Wireshark versions found. Install WS-PluginManager for:\n"
    for i in "${!WS_VER[@]}"; do
        printf "    %d) Wireshark %s  (%s)\n" "$((i + 1))" "${WS_VER[$i]}" "${WS_BIN[$i]}"
    done
    printf "  Choice [1]: "
    read -r PICK || PICK=""
    PICK=${PICK:-1}
    if ! printf "%s" "$PICK" | grep -qE '^[0-9]+$' || [ "$PICK" -lt 1 ] || [ "$PICK" -gt ${#WS_VER[@]} ]; then
        printf "${RED}Invalid choice.${NC}\n"; exit 1
    fi
    WS_VERSION="${WS_VER[$((PICK - 1))]}"
fi

if [ -z "$WS_VERSION" ] && command -v dpkg-query >/dev/null 2>&1; then
    for pkg in wireshark-common wireshark wireshark-qt libwireshark-data; do
        if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
            WS_VERSION=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null | extract_dpkg_version)
            if [ -n "$WS_VERSION" ]; then
                printf "    ${GREEN}[FOUND]${NC}   dpkg: %-26s  →  version %s\n" "$pkg" "$WS_VERSION"
                break
            fi
        fi
    done
fi

if [ -z "$WS_VERSION" ] && command -v rpm >/dev/null 2>&1; then
    for pkg in wireshark wireshark-qt wireshark-cli; do
        WS_VERSION=$(rpm -q "$pkg" 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
        if [ -n "$WS_VERSION" ]; then
            printf "    ${GREEN}[FOUND]${NC}   rpm: %-28s  →  version %s\n" "$pkg" "$WS_VERSION"
            break
        fi
    done
fi

if [ -z "$WS_VERSION" ] && command -v pacman >/dev/null 2>&1; then
    WS_VERSION=$(pacman -Q wireshark-qt 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
    [ -n "$WS_VERSION" ] && \
        printf "    ${GREEN}[FOUND]${NC}   pacman: wireshark-qt  →  version %s\n" "$WS_VERSION"
fi

if [ -z "$WS_VERSION" ]; then
    for lib in /usr/lib/x86_64-linux-gnu/libwireshark.so \
               /usr/lib64/libwireshark.so \
               /usr/lib/libwireshark.so; do
        [ -L "$lib" ] || [ -f "$lib" ] || continue
        SONAME=$(readlink -f "$lib" 2>/dev/null | grep -oE 'libwireshark\.so\.[0-9]+' | grep -oE '[0-9]+$')
        case "$SONAME" in
            16) WS_VERSION="4.0.0" ;; 17) WS_VERSION="4.2.0" ;;
            18) WS_VERSION="4.4.0" ;; 19) WS_VERSION="4.6.0" ;; 20) WS_VERSION="5.0.0" ;;
        esac
        if [ -n "$WS_VERSION" ]; then
            printf "    ${GREEN}[FOUND]${NC}   %s (soname .%s)  →  %s\n" "$lib" "$SONAME" "$WS_VERSION"
            break
        fi
    done
fi

if [ -z "$WS_VERSION" ]; then
    printf "\n  ${YELLOW}[WARN] Could not detect Wireshark version automatically.${NC}\n"
    printf "  Enter Wireshark major.minor version (e.g., 4.0, 4.2, 4.6, 5.0): "
    read -r WS_VERSION_INPUT
    WS_VERSION="${WS_VERSION_INPUT}.0"
fi

WS_MAJOR=$(printf "%s" "$WS_VERSION" | cut -d. -f1)
WS_MINOR=$(printf "%s" "$WS_VERSION" | cut -d. -f2)

# --- Select binary tag ---
case "$WS_MAJOR.$WS_MINOR" in
    4.0) WS_TAG="ws40"; WS_LABEL="Wireshark 4.0.x (built against 4.0.17)" ;;
    4.2) WS_TAG="ws42"; WS_LABEL="Wireshark 4.2.x (built against 4.2.14)" ;;
    4.4) WS_TAG="ws44"; WS_LABEL="Wireshark 4.4.x (built against 4.4.14)" ;;
    4.6) WS_TAG="ws46"; WS_LABEL="Wireshark 4.6.x (built against 4.6.5)"  ;;
    5.0) WS_TAG="ws50"; WS_LABEL="Wireshark 5.0.x (built against 5.0.0)"  ;;
    *)
        printf "\n${RED}Unsupported Wireshark version: %s.%s${NC}\n" "$WS_MAJOR" "$WS_MINOR"
        printf "Supported: 4.0.x, 4.2.x, 4.4.x, 4.6.x, 5.0.x\n\n"
        printf "Force-install a binary anyway?\n"
        printf "  1) 4.0.x binary\n  2) 4.2.x binary\n  3) 4.4.x binary\n  4) 4.6.x binary\n  5) 5.0.x binary\n  q) Quit\n"
        printf "Choice [q]: "
        read -r MC
        case "$MC" in
            1) WS_TAG="ws40"; WS_LABEL="Wireshark 4.0.x (FORCED)" ;;
            2) WS_TAG="ws42"; WS_LABEL="Wireshark 4.2.x (FORCED)" ;;
            3) WS_TAG="ws44"; WS_LABEL="Wireshark 4.4.x (FORCED)" ;;
            4) WS_TAG="ws46"; WS_LABEL="Wireshark 4.6.x (FORCED)" ;;
            5) WS_TAG="ws50"; WS_LABEL="Wireshark 5.0.x (FORCED)" ;;
            *) printf "Installation cancelled.\n"; exit 1 ;;
        esac
        printf "${YELLOW}Warning: Installing binary for a non-matching version.${NC}\n"
        ;;
esac

# Wireshark 5.x loads menu plugins as UI plugins from <version>/ui; 4.x from <version>/epan.
if [ "$WS_TAG" = "ws50" ]; then
    PLUGIN_KIND="ui";   OTHER_KIND="epan"; WS_MAJOR=5; WS_MINOR=0
else
    PLUGIN_KIND="epan"; OTHER_KIND="ui";   WS_MAJOR=4; WS_MINOR=${WS_TAG#ws4}
fi

# --- Determine plugin directory ---
# Wireshark on Linux always reads "<major>.<minor>" ("4-6" is only the macOS
# app bundle's name), so a folder named 4-6 would never be loaded here.
PLUGIN_PATH_ID="${WS_MAJOR}.${WS_MINOR}"

# Plugin base folders to check for existing copies: personal, distro and
# /usr/local prefixes, plus the global folder of every Wireshark found above
# (e.g. a build in ~/.local/opt/<name>/lib/wireshark/plugins).
PLUGIN_ROOTS=(
    "$HOME/.local/lib/wireshark/plugins"
    /usr/lib/x86_64-linux-gnu/wireshark/plugins
    /usr/lib64/wireshark/plugins
    /usr/lib/wireshark/plugins
    /usr/local/lib/wireshark/plugins
    /usr/local/lib/x86_64-linux-gnu/wireshark/plugins
    "${EXTRA_ROOTS[@]}"
)

INSTALL_DIR="$HOME/.local/lib/wireshark/plugins/$PLUGIN_PATH_ID/$PLUGIN_KIND"

# --- Detect currently installed ---
printf "\n  Checking for existing WS-PluginManager installation:\n"
INSTALLED_PATH=""
INSTALLED_VERSION=""
SEARCH_DIRS=("$INSTALL_DIR"); SEEN_D="|$INSTALL_DIR|"
for root in "${PLUGIN_ROOTS[@]}"; do
    d="$root/$PLUGIN_PATH_ID/$PLUGIN_KIND"
    case "$SEEN_D" in *"|$d|"*) continue ;; esac
    SEEN_D="$SEEN_D$d|"; SEARCH_DIRS+=("$d")
done
for search_dir in "${SEARCH_DIRS[@]}"; do
    [ -n "$search_dir" ] || continue
    if [ -f "$search_dir/$PLUGIN_NAME" ]; then
        INSTALLED_VERSION=$(strings "$search_dir/$PLUGIN_NAME" 2>/dev/null \
            | grep -oE 'ws_pluginmgr [0-9]+\.[0-9]+\.[0-9]+' | head -1 \
            | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || true)
        [ -z "$INSTALLED_VERSION" ] && INSTALLED_VERSION="unknown"
        INSTALLED_PATH="$search_dir/$PLUGIN_NAME"
        printf "    ${GREEN}[FOUND]${NC}   v.%s\n" "$INSTALLED_VERSION"
        printf "              %s\n" "$INSTALLED_PATH"
        break
    else
        printf "    ${GRAY}[none]${NC}    %s\n" "$search_dir/$PLUGIN_NAME"
    fi
done
if [ -z "$INSTALLED_PATH" ]; then
    printf "    No existing installation found.\n"
fi

# --- Qt6 check ---
QT6_OK=0
for libdir in /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib; do
    if [ -f "$libdir/libQt6Widgets.so.6" ] || [ -f "$libdir/libQt6Core.so.6" ]; then
        QT6_OK=1; break
    fi
done

# --- Prerequisites summary ---
SEP="-----------------------------------------------------------"
printf "\n%s\n" "$SEP"
printf "  Prerequisites Summary\n"
printf "%s\n" "$SEP"
printf "  Wireshark       : %s.%s  (plugin dir: %s)\n" "$WS_MAJOR" "$WS_MINOR" "$PLUGIN_PATH_ID"
printf "  Binary          : ws_pluginmgr-%s.so  (%s)\n" "$WS_TAG" "$WS_LABEL"
printf "  v.%s binaries: " "$CURRENT_VERSION"
if [ "$BINARIES_OK" = "1" ]; then printf "${GREEN}all present${NC}\n"; else printf "${YELLOW}some missing${NC}\n"; fi
printf "  Qt6 runtime     : "
if [ "$QT6_OK" = "1" ]; then printf "${GREEN}found${NC}\n"
else
    printf "${YELLOW}not found${NC}\n"
    printf "  ${YELLOW}Qt6 is required. Install with:${NC}\n"
    printf "    sudo apt-get install libqt6widgets6    # Debian/Ubuntu\n"
    printf "    sudo dnf install qt6-qtbase            # Fedora/RHEL\n"
    printf "    sudo pacman -S qt6-base                # Arch\n"
fi
printf "  Install dir     : %s\n" "$INSTALL_DIR"
printf "  Installed now   : "
if [ -n "$INSTALLED_VERSION" ]; then printf "${CYAN}v.%s${NC}\n" "$INSTALLED_VERSION"
else printf "${GRAY}none${NC}\n"; fi
printf "%s\n\n" "$SEP"

printf "Press Enter to continue, or Ctrl+C to abort: "
read -r _PAUSE

# --- Main menu ---
printf "\nWhat would you like to do?\n\n"
if [ -n "$INSTALLED_PATH" ]; then
    if [ "$INSTALLED_VERSION" = "$CURRENT_VERSION" ]; then
        printf "  ${GREEN}i${NC}) Reinstall v.%s\n" "$CURRENT_VERSION"
    else
        printf "  ${GREEN}i${NC}) Upgrade to v.%s  (installed: v.%s)\n" "$CURRENT_VERSION" "$INSTALLED_VERSION"
    fi
else
    printf "  ${GREEN}i${NC}) Install v.%s\n" "$CURRENT_VERSION"
fi
printf "  ${RED}u${NC}) Uninstall\n"
printf "  ${YELLOW}q${NC}) Quit\n\n"
printf "Choice [i]: "
read -r ACTION
ACTION=${ACTION:-i}

case "$ACTION" in
    u|U)
        # Uninstall: look in all likely dirs
        FOUND_ANY=0
        SEEN_T="|"
        for root in "${PLUGIN_ROOTS[@]}"; do
            for search_dir in "$root"/*/epan "$root"/*/ui; do
                for TARGET in "$search_dir/$PLUGIN_NAME" "$search_dir/$PLUGIN_NAME.disabled"; do
                    [ -f "$TARGET" ] || continue
                    case "$SEEN_T" in *"|$TARGET|"*) continue ;; esac
                    SEEN_T="$SEEN_T$TARGET|"
                    printf "  Remove: ${CYAN}%s${NC}\n" "$TARGET"
                    if rm -f "$TARGET" 2>/dev/null && [ ! -e "$TARGET" ]; then
                        printf "  ${GREEN}✓ Removed.${NC}\n"
                        FOUND_ANY=1
                    else
                        printf "  ${YELLOW}Could not remove (permissions?) — try: sudo rm %s${NC}\n" "$TARGET"
                    fi
                done
            done
        done
        if [ "$FOUND_ANY" = "0" ]; then
            printf "\n${YELLOW}WS-PluginManager is not currently installed.${NC}\n"
        else
            printf "\n${GREEN}✓ WS-PluginManager uninstalled. Restart Wireshark.${NC}\n"
        fi
        printf "\n"; exit 0
        ;;
    q|Q) printf "Bye.\n"; exit 0 ;;
    i|I|"")
        if [ "$INSTALL_ONLY_WARN" = "1" ]; then
            printf "\n${RED}Cannot install: binary for %s not found in this package.${NC}\n\n" "$WS_TAG"
            printf "  Download the full installer from the PacketCircle GitHub repository.\n\n"
            exit 1
        fi
        ;;
    *) printf "Invalid choice. Exiting.\n"; exit 1 ;;
esac

# --- Install ---
PLUGIN_FILE="$SCRIPT_DIR/v.${CURRENT_VERSION}/ws_pluginmgr-${WS_TAG}.so"
if [ ! -f "$PLUGIN_FILE" ]; then
    printf "\n${RED}Error: Binary not found: %s${NC}\n\n" "$PLUGIN_FILE"
    exit 1
fi

printf "\n${BLUE}Installing to: %s${NC}\n" "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
cp "$PLUGIN_FILE" "$INSTALL_DIR/$PLUGIN_NAME"
chmod 644 "$INSTALL_DIR/$PLUGIN_NAME"

STRAY="$HOME/.local/lib/wireshark/plugins/$PLUGIN_PATH_ID/$OTHER_KIND/$PLUGIN_NAME"
if [ -f "$STRAY" ]; then
    printf "\n${YELLOW}Found a copy in the wrong folder for Wireshark %s.%s:${NC}\n  %s\n" "$WS_MAJOR" "$WS_MINOR" "$STRAY"
    printf "Remove it? [Y/n]: "
    read -r RM_STRAY
    if [ "$RM_STRAY" != "n" ] && [ "$RM_STRAY" != "N" ]; then rm -f "$STRAY" && printf "  ${GREEN}✓${NC} Removed\n"; fi
fi

if [ -f "$INSTALL_DIR/$PLUGIN_NAME" ]; then
    printf "\n"
    printf "${GREEN}╔══════════════════════════════════════════════════╗${NC}\n"
    printf "${GREEN}║      Installation successful!                    ║${NC}\n"
    printf "${GREEN}╚══════════════════════════════════════════════════╝${NC}\n"
    printf "\n"
    printf "  Installed:  WS-PluginManager ${CYAN}v.%s${NC}  (%s)\n" "$CURRENT_VERSION" "$WS_LABEL"
    printf "  Location:   ${BLUE}%s/%s${NC}\n" "$INSTALL_DIR" "$PLUGIN_NAME"
    printf "\n"
    printf "  Next steps:\n"
    printf "  1. Restart Wireshark (if running)\n"
    printf "  2. Open Tools menu — Plugin Manager appears at the bottom\n"
    printf "  3. Click 'Manage Plugins…' to open the plugin browser\n"
    printf "\n"
    printf "  To uninstall, run this script again and choose 'u'.\n\n"
else
    printf "${RED}Error: Installation failed.${NC}\n"; exit 1
fi
