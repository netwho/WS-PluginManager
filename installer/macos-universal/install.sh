#!/bin/bash
# =============================================================================
# WS-PluginManager Installer for macOS (Universal Binary)
# =============================================================================
#
# Supports:
#   - Installing v.1.0.3 (current release)
#   - Detecting an already-installed version
#   - Upgrading and uninstalling
#
# The universal binary works on both Intel (x86_64) and Apple Silicon (arm64).
# Requires Wireshark 4.6.x or 5.0.x (one binary per series).
#
# Plugin directory:
#   Personal:   ~/.local/lib/wireshark/plugins/<version>/<type>/
#   App bundle: /Applications/Wireshark.app/Contents/PlugIns/wireshark/<version>/<type>/
#   <type> is "epan" on Wireshark 4.x and "ui" on Wireshark 5.x (UI plugin).
#   <version> is always "<major>-<minor>" (e.g. 4-6, 5-0) on macOS, for the
#   app and for source / Homebrew builds alike.
#
# Wireshark search: Wireshark*.app in /Applications and ~/Applications,
# tshark in PATH, /opt/homebrew/bin, /usr/local/bin, builds in
# ~/.local/opt/*/bin and /opt/*/bin, launchers in ~/.local/bin.  With more
# than one Wireshark version it asks which to use.
#
# Usage:
#   chmod +x install.sh && ./install.sh
#   ./install.sh --wireshark <Wireshark.app | tshark | launcher | install prefix>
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
CURRENT_VERSION="1.0.3"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
BOLD='\033[1m'
NC='\033[0m'

printf "\n"
printf "${BLUE}╔══════════════════════════════════════════════════╗${NC}\n"
printf "${BLUE}║   WS-PluginManager Installer for macOS           ║${NC}\n"
printf "${BLUE}║   Universal Binary (Intel + Apple Silicon)       ║${NC}\n"
printf "${BLUE}║   v.1.0.3  —  Wireshark 4.6.x / 5.0.x          ║${NC}\n"
printf "${BLUE}╚══════════════════════════════════════════════════╝${NC}\n"
printf "\n"

# --- Detect Wireshark ---
realpath_of() { readlink -f "$1" 2>/dev/null || python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1" 2>/dev/null || printf "%s" "$1"; }
run_t() { if command -v timeout >/dev/null 2>&1; then timeout 20 "$@"; else "$@"; fi; }
app_version_of() {
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Contents/Info.plist" 2>/dev/null \
        | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true
}
bin_version_of() {
    run_t "$1" --version 2>/dev/null </dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true
}
# Global plugin base folder (no version subfolder) of a tshark / wireshark binary
bin_global_plugins_of() {
    local b="$1" ts g p
    for ts in "$b" "$(dirname "$b")/tshark"; do
        case "$(basename "$ts")" in tshark*) ;; *) continue ;; esac
        [ -x "$ts" ] || continue
        g=$(run_t "$ts" -G folders 2>/dev/null </dev/null | awk -F'\t' '/^Global Lua Plugins:/ { print $2; exit }' || true)
        if [ -n "$g" ]; then printf "%s" "$g"; return 0; fi
    done
    p=$(dirname "$(dirname "$(realpath_of "$b")")")
    if [ -d "$p/lib/wireshark/plugins" ]; then printf "%s" "$p/lib/wireshark/plugins"; fi
    return 0
}

# Candidates: "app:<path>" or "bin:<path>"
WS_CAND=()
add_app() { if [ -d "$1" ] && [ -f "$1/Contents/Info.plist" ]; then WS_CAND+=("app:$1"); fi; return 0; }
add_bin() { if [ -f "$1" ] && [ -x "$1" ]; then WS_CAND+=("bin:$1"); fi; return 0; }
if [ -n "$WS_ARG" ]; then
    case "$WS_ARG" in
        *.app|*.app/) add_app "${WS_ARG%/}" ;;
        *) if [ -d "$WS_ARG" ]; then
               for n in tshark wireshark; do add_bin "$WS_ARG/bin/$n"; add_bin "$WS_ARG/$n"; done
               for a in "$WS_ARG"/*.app "$WS_ARG"/run/*.app; do add_app "$a"; done
           else
               add_bin "$WS_ARG"
           fi ;;
    esac
    if [ ${#WS_CAND[@]} -eq 0 ]; then
        printf "${RED}No Wireshark.app, tshark or wireshark found at %s.${NC}\n" "$WS_ARG"; exit 1
    fi
else
    for a in /Applications/Wireshark*.app "$HOME"/Applications/Wireshark*.app; do add_app "$a"; done
    IFS=: read -ra PATH_DIRS <<< "$PATH"
    for d in "${PATH_DIRS[@]}" /opt/homebrew/bin /usr/local/bin "$HOME"/.local/opt/*/bin /opt/*/bin; do
        for n in tshark wireshark; do add_bin "$d/$n"; done
    done
    for f in "$HOME"/.local/bin/tshark* "$HOME"/.local/bin/wireshark*; do add_bin "$f"; done
fi

# One entry per major.minor; remember every installation's global plugin folder.
WS_VER=(); WS_SRC=(); WS_APPS=(); EXTRA_ROOTS=(); SEEN_C="|"
printf "  Searching for Wireshark:\n"
for c in "${WS_CAND[@]}"; do
    kind="${c%%:*}"; path="${c#*:}"
    r=$(realpath_of "$path")
    # tshark inside an app bundle we already listed
    case "$r" in *.app/Contents/MacOS/*) app="${r%%.app/Contents/MacOS/*}.app" ;; *) app="" ;; esac
    case "$SEEN_C" in *"|$r|"*) continue ;; esac
    if [ -n "$app" ]; then case "$SEEN_C" in *"|$app|"*) continue ;; esac; fi
    SEEN_C="$SEEN_C$r|"
    if [ "$kind" = "app" ]; then
        v=$(app_version_of "$path")
        g="$path/Contents/PlugIns/wireshark"
    else
        v=$(bin_version_of "$path")
        g=$(bin_global_plugins_of "$path")
    fi
    if [ -z "$v" ]; then
        printf "    ${YELLOW}[found]${NC}   %s  (could not read version)\n" "$path"
        continue
    fi
    printf "    ${GREEN}[FOUND]${NC}   %s  →  version %s\n" "$path" "$v"
    if [ -n "$g" ]; then EXTRA_ROOTS+=("$g"); fi
    dup=false
    for i in "${!WS_VER[@]}"; do
        if [ "${WS_VER[$i]%.*}" = "${v%.*}" ]; then
            dup=true
            # prefer an app bundle for the "install into the app" option
            if [ "$kind" = "app" ] && [ -z "${WS_APPS[$i]}" ]; then WS_APPS[$i]="$path"; fi
        fi
    done
    if [ "$dup" = false ]; then
        WS_VER+=("$v"); WS_SRC+=("$path")
        if [ "$kind" = "app" ]; then WS_APPS+=("$path"); else WS_APPS+=(""); fi
    fi
done
[ ${#WS_CAND[@]} -gt 0 ] || printf "    ${GRAY}[not found]${NC} no Wireshark.app or tshark found\n"

WS_VERSION=""; WIRESHARK_APP=""
if [ ${#WS_VER[@]} -eq 1 ]; then
    WS_VERSION="${WS_VER[0]}"; WIRESHARK_APP="${WS_APPS[0]}"
elif [ ${#WS_VER[@]} -gt 1 ]; then
    printf "\n  Several Wireshark versions found. Install WS-PluginManager for:\n"
    for i in "${!WS_VER[@]}"; do
        printf "    %d) Wireshark %s  (%s)\n" "$((i + 1))" "${WS_VER[$i]}" "${WS_SRC[$i]}"
    done
    printf "  Choice [1]: "
    read -r PICK || PICK=""
    PICK=${PICK:-1}
    if ! printf "%s" "$PICK" | grep -qE '^[0-9]+$' || [ "$PICK" -lt 1 ] || [ "$PICK" -gt ${#WS_VER[@]} ]; then
        printf "${RED}Invalid choice.${NC}\n"; exit 1
    fi
    WS_VERSION="${WS_VER[$((PICK - 1))]}"; WIRESHARK_APP="${WS_APPS[$((PICK - 1))]}"
fi

if [ -z "$WS_VERSION" ]; then
    printf "${YELLOW}Warning: Could not detect Wireshark version.${NC}\n"
    printf "Enter Wireshark major.minor version (e.g., 4.6): "
    read -r WS_VERSION_INPUT
    WS_VERSION="${WS_VERSION_INPUT}.0"
fi

WS_MAJOR=$(printf "%s" "$WS_VERSION" | cut -d. -f1)
WS_MINOR=$(printf "%s" "$WS_VERSION" | cut -d. -f2)
printf "${GREEN}✓${NC} Wireshark version: ${CYAN}%s${NC}\n" "$WS_VERSION"

# Wireshark 5.x loads menu plugins as UI plugins from <version>/ui; 4.x from <version>/epan.
if [ "$WS_MAJOR" -ge 5 ] 2>/dev/null; then
    PLUGIN_KIND="ui";   OTHER_KIND="epan"; BIN_NAME="ws_pluginmgr-ws50.so"
else
    PLUGIN_KIND="epan"; OTHER_KIND="ui";   BIN_NAME="ws_pluginmgr.so"
fi

if [ "$WS_MAJOR.$WS_MINOR" != "4.6" ] && [ "$WS_MAJOR.$WS_MINOR" != "5.0" ]; then
    printf "\n${YELLOW}Warning: The binaries are built against Wireshark 4.6.x and 5.0.x.${NC}\n"
    printf "  Your version: ${YELLOW}%s${NC} — the plugin may fail to load.\n" "$WS_VERSION"
    printf "  Install anyway? [y/N]: "
    read -r FORCE
    if [ "$FORCE" != "y" ] && [ "$FORCE" != "Y" ]; then
        printf "Installation cancelled.\n"; exit 1
    fi
fi

# --- Determine plugin directory ---
# Every macOS build (app bundle, Homebrew, source build) names the version
# folder "<major>-<minor>"; a "4.6" folder is never loaded on macOS.
PLUGIN_PATH_ID="${WS_MAJOR}-${WS_MINOR}"

PERSONAL_PLUGIN_DIR="$HOME/.local/lib/wireshark/plugins/$PLUGIN_PATH_ID/$PLUGIN_KIND"
SYSTEM_PLUGIN_DIR=""
[ -n "$WIRESHARK_APP" ] && \
    SYSTEM_PLUGIN_DIR="$WIRESHARK_APP/Contents/PlugIns/wireshark/$PLUGIN_PATH_ID/$PLUGIN_KIND"
# A copy in the other type folder (e.g. epan left over after upgrading to WS 5) never loads correctly.
STRAY_COPY="$HOME/.local/lib/wireshark/plugins/$PLUGIN_PATH_ID/$OTHER_KIND/$PLUGIN_NAME"

# Plugin base folders that may hold a copy: personal, Homebrew, and every
# Wireshark found above (app bundles, ~/.local/opt builds, ...).  The legacy
# "Application Support" folder is listed so uninstall can clean it up.
PLUGIN_ROOTS=(
    "$HOME/.local/lib/wireshark/plugins"
    "$HOME/Library/Application Support/Wireshark/plugins"
    /opt/homebrew/lib/wireshark/plugins
    /usr/local/lib/wireshark/plugins
    "${EXTRA_ROOTS[@]}"
)

# --- Detect currently installed version ---
printf "\n  Checking for existing WS-PluginManager installation:\n"
INSTALLED_VERSION=""
INSTALLED_PATH=""
SEARCH_DIRS=("$PERSONAL_PLUGIN_DIR"); SEEN_D="|$PERSONAL_PLUGIN_DIR|"
for root in "${PLUGIN_ROOTS[@]}"; do
    d="$root/$PLUGIN_PATH_ID/$PLUGIN_KIND"
    case "$SEEN_D" in *"|$d|"*) continue ;; esac
    SEEN_D="$SEEN_D$d|"; SEARCH_DIRS+=("$d")
done
for dir in "${SEARCH_DIRS[@]}"; do
    [ -n "$dir" ] || continue
    if [ -f "$dir/$PLUGIN_NAME" ]; then
        INSTALLED_VERSION=$(strings "$dir/$PLUGIN_NAME" 2>/dev/null \
            | grep -oE 'ws_pluginmgr [0-9]+\.[0-9]+\.[0-9]+' | head -1 \
            | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || true)
        [ -z "$INSTALLED_VERSION" ] && INSTALLED_VERSION="unknown"
        INSTALLED_PATH="$dir/$PLUGIN_NAME"
        printf "    ${GREEN}[FOUND]${NC}   v.%s\n" "$INSTALLED_VERSION"
        printf "              %s\n" "$INSTALLED_PATH"
        break
    else
        printf "    ${GRAY}[none]${NC}    %s\n" "$dir/$PLUGIN_NAME"
    fi
done

if [ -z "$INSTALLED_PATH" ]; then
    printf "    No existing installation found.\n"
fi

# --- Main menu ---
printf "\n"
printf "What would you like to do?\n\n"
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
        # Every copy, for every Wireshark version, in every known plugin folder
        TARGETS=(); SEEN_T="|"
        for root in "${PLUGIN_ROOTS[@]}"; do
            for t in "$root"/*/epan/"$PLUGIN_NAME"* "$root"/*/ui/"$PLUGIN_NAME"*; do
                case "$t" in *"/$PLUGIN_NAME"|*"/$PLUGIN_NAME.disabled") ;; *) continue ;; esac
                [ -f "$t" ] || continue
                case "$SEEN_T" in *"|$t|"*) continue ;; esac
                SEEN_T="$SEEN_T$t|"; TARGETS+=("$t")
            done
        done
        if [ ${#TARGETS[@]} -eq 0 ]; then
            printf "\n${YELLOW}WS-PluginManager is not currently installed.${NC}\n\n"
            exit 0
        fi
        printf "\n"
        for t in "${TARGETS[@]}"; do printf "Remove: ${CYAN}%s${NC}\n" "$t"; done
        printf "Confirm uninstall? [y/N]: "
        read -r CONFIRM
        if [ "$CONFIRM" = "y" ] || [ "$CONFIRM" = "Y" ]; then
            for t in "${TARGETS[@]}"; do
                if [ -w "$(dirname "$t")" ]; then rm -f "$t"; else sudo rm -f "$t"; fi
                if [ -e "$t" ]; then printf "  ${YELLOW}Could not remove %s${NC}\n" "$t"; fi
            done
            printf "\n${GREEN}✓ WS-PluginManager uninstalled. Restart Wireshark.${NC}\n\n"
        else
            printf "Uninstall cancelled.\n"
        fi
        exit 0
        ;;
    q|Q) printf "Bye.\n"; exit 0 ;;
    i|I|"") ;;
    *) printf "Invalid choice. Exiting.\n"; exit 1 ;;
esac

# --- Binary check ---
PLUGIN_FILE="$SCRIPT_DIR/v.${CURRENT_VERSION}/$BIN_NAME"
if [ ! -f "$PLUGIN_FILE" ]; then
    printf "${RED}Error: Binary not found: %s${NC}\n" "$PLUGIN_FILE"
    exit 1
fi

printf "\n${GREEN}✓${NC} Binary: %s\n" "$PLUGIN_FILE"
printf "  Architecture: "
file "$PLUGIN_FILE" | grep -o "universal binary.*" || file "$PLUGIN_FILE" | grep -o "Mach-O.*"

# --- Choose install location ---
printf "\n"
printf "Where would you like to install?\n\n"
printf "  ${GREEN}1${NC}) Personal directory (recommended — survives Wireshark updates)\n"
printf "     %s\n" "$PERSONAL_PLUGIN_DIR"
if [ -n "$SYSTEM_PLUGIN_DIR" ]; then
    printf "\n  ${YELLOW}2${NC}) Application bundle (wiped on Wireshark updates)\n"
    printf "     %s\n" "$SYSTEM_PLUGIN_DIR"
fi
printf "\nChoice [1]: "
read -r LOC_CHOICE
LOC_CHOICE=${LOC_CHOICE:-1}

if [ "$LOC_CHOICE" = "2" ] && [ -n "$SYSTEM_PLUGIN_DIR" ]; then
    INSTALL_DIR="$SYSTEM_PLUGIN_DIR"
    NEED_SUDO=true
else
    INSTALL_DIR="$PERSONAL_PLUGIN_DIR"
    NEED_SUDO=false
fi

# --- Install ---
printf "\n${BLUE}Installing to: %s${NC}\n" "$INSTALL_DIR"
if [ "$NEED_SUDO" = true ]; then
    sudo mkdir -p "$INSTALL_DIR"
    sudo cp "$PLUGIN_FILE" "$INSTALL_DIR/$PLUGIN_NAME"
    sudo chmod 644 "$INSTALL_DIR/$PLUGIN_NAME"
else
    mkdir -p "$INSTALL_DIR"
    cp "$PLUGIN_FILE" "$INSTALL_DIR/$PLUGIN_NAME"
    chmod 644 "$INSTALL_DIR/$PLUGIN_NAME"
fi

# --- Remove a copy in the wrong type folder ---
if [ -f "$STRAY_COPY" ]; then
    printf "\n${YELLOW}Found a copy in the wrong folder for Wireshark %s:${NC}\n  %s\n" "$WS_MAJOR.$WS_MINOR" "$STRAY_COPY"
    printf "Remove it? [Y/n]: "
    read -r RM_STRAY
    if [ "$RM_STRAY" != "n" ] && [ "$RM_STRAY" != "N" ]; then
        rm -f "$STRAY_COPY" && printf "  ${GREEN}✓${NC} Removed\n"
    fi
fi

# --- Done ---
if [ -f "$INSTALL_DIR/$PLUGIN_NAME" ]; then
    printf "\n"
    printf "${GREEN}╔══════════════════════════════════════════════════╗${NC}\n"
    printf "${GREEN}║      Installation successful!                    ║${NC}\n"
    printf "${GREEN}╚══════════════════════════════════════════════════╝${NC}\n"
    printf "\n"
    printf "  Installed:  WS-PluginManager ${CYAN}v.%s${NC}\n" "$CURRENT_VERSION"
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
