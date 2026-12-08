#include "plugin_ws_compat.h"
/*
 * WS-PluginManager — Wireshark Plugin Manager
 *
 * Copyright (C) 2026 Walter Hofstetter
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include "plugin_scanner.h"
#include <wsutil/filesystem.h>
#include <wsutil/plugins.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <string.h>
#include <stdlib.h>

#define MANAGER_PREFIX "ws_pluginmgr"

#ifdef _WIN32
static const char * const NATIVE_EXTS[] = { ".dll", NULL };
#elif defined(__APPLE__)
static const char * const NATIVE_EXTS[] = { ".dylib", ".so", NULL };
#else
static const char * const NATIVE_EXTS[] = { ".so", NULL };
#endif

/* ------------------------------------------------------------------ */

static gboolean has_native_ext(const char *name)
{
    for (int i = 0; NATIVE_EXTS[i]; i++)
        if (g_str_has_suffix(name, NATIVE_EXTS[i])) return TRUE;
    return FALSE;
}

static char *strip_native_ext(const char *name)
{
    for (int i = 0; NATIVE_EXTS[i]; i++) {
        if (g_str_has_suffix(name, NATIVE_EXTS[i])) {
            gsize keep = strlen(name) - strlen(NATIVE_EXTS[i]);
            return g_strndup(name, keep);
        }
    }
    return g_strdup(name);
}

/* ------------------------------------------------------------------ */

void plugin_entry_free(plugin_entry_t *entry)
{
    if (!entry) return;
    g_free(entry->display_name);
    g_free(entry->filename);
    g_free(entry->dirpath);
    g_free(entry->version);
    g_free(entry->type_flags);
    g_free(entry->load_note);
    g_free(entry);
}

void plugin_scanner_free_all(GPtrArray *plugins)
{
    if (plugins) g_ptr_array_free(plugins, TRUE);
}

const char *plugin_scanner_get_user_dir(void)
{
    return plugin_get_plugins_pers_dir();
}

/* ------------------------------------------------------------------ */

/* ------------------------------------------------------------------ */
/* Lua version extraction                                               */
/* ------------------------------------------------------------------ */

#define LUA_VERSION_SCAN_LINES 80

/*
 * Scan the first LUA_VERSION_SCAN_LINES lines of a Lua file for version info.
 *
 * Recognised patterns (tried in order, first match wins):
 *   version = "1.2.3"     (set_plugin_info style, single or double quotes)
 *   -- Version: 1.2.3     (comment header style, case-insensitive "Version:")
 *
 * Returns a newly allocated string or NULL.
 */
static char *lua_extract_version(const char *filepath)
{
    FILE *f = g_fopen(filepath, "r");
    if (!f) return NULL;

    char line[512];
    char *found = NULL;
    int n = 0;

    while (n++ < LUA_VERSION_SCAN_LINES && fgets(line, sizeof(line), f) && !found) {

        /* Pattern A: version = "x.y.z" or version = 'x.y.z' */
        const char *p = strstr(line, "version");
        if (p) {
            const char *q = p + 7;
            while (*q == ' ' || *q == '\t') q++;
            if (*q == '=') {
                q++;
                while (*q == ' ' || *q == '\t') q++;
                if (*q == '"' || *q == '\'') {
                    char delim = *q++;
                    const char *e = strchr(q, delim);
                    if (e && (e - q) >= 3 && (e - q) <= 20 && g_ascii_isdigit(*q))
                        found = g_strndup(q, (gsize)(e - q));
                }
            }
        }

        /* Pattern B: -- Version: x.y.z  (comment header) */
        if (!found) {
            const char *vp = strstr(line, "Version:");
            if (!vp) vp = strstr(line, "VERSION:");
            if (vp) {
                vp += 8;
                while (*vp == ' ' || *vp == '\t') vp++;
                if (g_ascii_isdigit(*vp)) {
                    const char *e = vp;
                    while (*e && !g_ascii_isspace(*e)) e++;
                    if ((e - vp) >= 3 && (e - vp) <= 20)
                        found = g_strndup(vp, (gsize)(e - vp));
                }
            }
        }
    }

    fclose(f);
    return found;
}

/* ------------------------------------------------------------------ */

static plugin_entry_t *parse_plugin_file(const char *fname,
                                          const char *dirpath,
                                          plugin_dir_e dir_type)
{
    gboolean enabled = TRUE;
    plugin_lang_e lang;
    char *work = g_strdup(fname);

    if (g_str_has_suffix(work, ".disabled")) {
        enabled = FALSE;
        work[strlen(work) - strlen(".disabled")] = '\0';
    }

    if (g_str_has_suffix(work, ".lua")) {
        lang = PLUGIN_LANG_LUA;
    } else if (has_native_ext(work)) {
        lang = PLUGIN_LANG_C;
    } else {
        g_free(work);
        return NULL;
    }

    if (g_str_has_prefix(work, MANAGER_PREFIX)) {
        g_free(work);
        return NULL;
    }

    plugin_entry_t *e = g_new0(plugin_entry_t, 1);
    e->filename = g_strdup(work);
    e->dirpath  = g_strdup(dirpath);
    e->lang     = lang;
    e->dir      = dir_type;
    e->enabled  = enabled;

    if (lang == PLUGIN_LANG_LUA) {
        /* Extract version from the source file.
         * fname still contains the real on-disk name (including .disabled),
         * so g_build_filename(dirpath, fname) is the actual readable path. */
        char *lua_path = g_build_filename(dirpath, fname, NULL);
        e->version = lua_extract_version(lua_path);
        g_free(lua_path);

        char *dot = strrchr(work, '.');
        if (dot) *dot = '\0';
        e->display_name = g_strdup(work);
    } else {
        e->display_name = strip_native_ext(work);
    }

    g_free(work);
    return e;
}

/* ------------------------------------------------------------------ */

/*
 * Recursively scan a directory up to `depth` additional levels.
 * depth=0 : scan only the files directly in dirpath
 * depth=2 : handles <base>/<version>/<type>/<plugin>.so
 *
 * Directories are visited but NOT added to `seen` so that the same
 * version subdir can be reached from both the versioned and unversioned
 * API paths without skipping plugins.  Only file full-paths go into
 * `seen` to avoid listing the same binary twice.
 */
static void scan_dir_recursive(const char *dirpath, plugin_dir_e dir_type,
                                GPtrArray *result, GHashTable *seen, int depth)
{
    if (!dirpath || depth < 0) return;

    GDir *dir = g_dir_open(dirpath, 0, NULL);
    if (!dir) return;

    const char *fname;
    while ((fname = g_dir_read_name(dir)) != NULL) {
        char *fullpath = g_build_filename(dirpath, fname, NULL);

        if (g_file_test(fullpath, G_FILE_TEST_IS_DIR)) {
            if (depth > 0)
                scan_dir_recursive(fullpath, dir_type, result, seen, depth - 1);
            g_free(fullpath);
        } else {
            if (!g_hash_table_contains(seen, fullpath)) {
                g_hash_table_add(seen, fullpath); /* takes ownership */
                plugin_entry_t *entry = parse_plugin_file(fname, dirpath, dir_type);
                if (entry) g_ptr_array_add(result, entry);
            } else {
                g_free(fullpath);
            }
        }
    }
    g_dir_close(dir);
}

/* ------------------------------------------------------------------ */

typedef struct { GPtrArray *plugins; } desc_ctx_t;

/* WS_PLUGIN_DESC_* bitmask flags were introduced in Wireshark 4.4.
 * Earlier versions pass a pre-built human-readable type string instead. */
#ifdef WS_PLUGIN_DESC_DISSECTOR

static void desc_cb(const char *name, const char *version,
                    uint32_t flags, const char *filepath, void *ud)
{
    (void)name;
    desc_ctx_t *ctx = (desc_ctx_t *)ud;
    char *base = g_path_get_basename(filepath);

    for (guint i = 0; i < ctx->plugins->len; i++) {
        plugin_entry_t *e = g_ptr_array_index(ctx->plugins, i);
        if (e->lang != PLUGIN_LANG_C) continue;
        if (strcmp(e->filename, base) != 0) continue;

        if (!e->version && version && *version)
            e->version = g_strdup(version);

        if (!e->type_flags) {
            GString *s = g_string_new(NULL);
#define AFLAG(bit, label) \
    if (flags & (bit)) { if (s->len) g_string_append(s, ", "); g_string_append(s, label); }
            AFLAG(WS_PLUGIN_DESC_DISSECTOR,    "dissector")
            AFLAG(WS_PLUGIN_DESC_TAP_LISTENER, "tap")
            AFLAG(WS_PLUGIN_DESC_FILE_TYPE,    "filetype")
            AFLAG(WS_PLUGIN_DESC_CODEC,        "codec")
            AFLAG(WS_PLUGIN_DESC_DFILTER,      "dfilter")
            AFLAG(WS_PLUGIN_DESC_EPAN,         "epan")
#ifdef WS_PLUGIN_DESC_UI
            AFLAG(WS_PLUGIN_DESC_UI,           "ui")   /* Wireshark 5.x UI plugins */
#endif
#undef AFLAG
            e->type_flags = g_string_free(s, FALSE);
        }
    }
    g_free(base);
}

#else /* WS < 4.4: callback delivers a pre-built type string, no bitmask */

static void desc_cb(const char *name, const char *version,
                    const char *types, const char *filepath, void *ud)
{
    (void)name;
    desc_ctx_t *ctx = (desc_ctx_t *)ud;
    char *base = g_path_get_basename(filepath);

    for (guint i = 0; i < ctx->plugins->len; i++) {
        plugin_entry_t *e = g_ptr_array_index(ctx->plugins, i);
        if (e->lang != PLUGIN_LANG_C) continue;
        if (strcmp(e->filename, base) != 0) continue;

        if (!e->version && version && *version)
            e->version = g_strdup(version);

        if (!e->type_flags && types && *types)
            e->type_flags = g_strdup(types);
    }
    g_free(base);
}

#endif /* WS_PLUGIN_DESC_DISSECTOR */

/* ------------------------------------------------------------------ */
/* Load status: does the running Wireshark load a file from where it   */
/* sits?  Mirrors wsutil/plugins.c (binary) and init_wslua.c (Lua).     */
/* ------------------------------------------------------------------ */

/* Extension Wireshark's binary loader accepts (wsutil/plugins.c uses
 * G_MODULE_SUFFIX: "dll" on Windows, "so" elsewhere, macOS included). */
#ifdef _WIN32
#  define WS_MODULE_EXT ".dll"
#else
#  define WS_MODULE_EXT ".so"
#endif

typedef struct {
    const char *pers;        /* ~/.local/lib/wireshark/plugins (Lua + binary base) */
    const char *pers_ver;    /* <pers>/<path id>                                  */
    const char *sys;         /* global plugin dir of the running build             */
    const char *sys_ver;     /* <sys>/<path id>                                    */
    char       *old_dir;     /* ~/.config/wireshark/plugins (Lua only), or NULL    */
    char       *path_id;     /* "5.0", "4.6" or "4-6" (macOS app bundle)           */
} scan_roots_t;

/* TRUE when path is root itself or lies below it. */
static gboolean path_is_under(const char *path, const char *root)
{
    if (!path || !root || !*root) return FALSE;
    size_t n = strlen(root);
    while (n > 1 && G_IS_DIR_SEPARATOR(root[n - 1])) n--;
    if (strncmp(path, root, n) != 0) return FALSE;
    return path[n] == '\0' || G_IS_DIR_SEPARATOR(path[n]);
}

static gboolean path_equal(const char *a, const char *b)
{
    return path_is_under(a, b) && path_is_under(b, a);
}

/* "4.6", "4-6", "5.0" ... */
static gboolean is_version_dir_name(const char *name)
{
    const char *p = name;
    if (!g_ascii_isdigit(*p)) return FALSE;
    while (g_ascii_isdigit(*p)) p++;
    if (*p != '.' && *p != '-') return FALSE;
    p++;
    if (!g_ascii_isdigit(*p)) return FALSE;
    while (g_ascii_isdigit(*p)) p++;
    return *p == '\0';
}

/* Same major/minor, whatever the separator ("4-6" vs "4.6"). */
static gboolean same_version_numbers(const char *a, const char *b)
{
    char *x = g_strdup(a), *y = g_strdup(b);
    g_strdelimit(x, "-", '.');
    g_strdelimit(y, "-", '.');
    gboolean eq = (strcmp(x, y) == 0);
    g_free(x); g_free(y);
    return eq;
}

static const char * const BINARY_TYPE_DIRS[] = {
    "epan", "wiretap", "codecs",
#if PLUGIN_WS_AT_LEAST(5, 0)
    "ui",
#endif
    NULL
};

static gboolean is_binary_type_dir(const char *name)
{
    for (int i = 0; BINARY_TYPE_DIRS[i]; i++)
        if (strcmp(name, BINARY_TYPE_DIRS[i]) == 0) return TRUE;
    return FALSE;
}

static void classify_binary(plugin_entry_t *e, const scan_roots_t *r)
{
    char *type   = g_path_get_basename(e->dirpath);
    char *parent = g_path_get_dirname(e->dirpath);
    char *vd     = g_path_get_basename(parent);
    gboolean in_ver = path_equal(parent, r->sys_ver) || path_equal(parent, r->pers_ver);

    if (!g_str_has_suffix(e->filename, WS_MODULE_EXT)) {
        e->load_note = g_strdup("not loaded: Wireshark only loads *" WS_MODULE_EXT " plugins");
    } else if (!path_is_under(e->dirpath, r->sys) && !path_is_under(e->dirpath, r->pers)) {
        e->load_note = g_strdup("not loaded: Wireshark does not read binary plugins from this folder");
    } else if (in_ver && is_binary_type_dir(type)) {
        e->loadable = TRUE;
    } else if (in_ver && strcmp(type, "ui") == 0) {
        e->load_note = g_strdup("not loaded: ui/ plugins need Wireshark 5.0 or newer");
    } else if (is_version_dir_name(vd) &&
               (is_binary_type_dir(type) || strcmp(type, "ui") == 0)) {
        if (same_version_numbers(vd, r->path_id))
            e->load_note = g_strdup_printf(
                "not loaded: this Wireshark reads %s/, not %s/", r->path_id, vd);
        else
            e->load_note = g_strdup_printf(
                "not loaded: folder for Wireshark %s, this is %s", vd, r->path_id);
    } else {
        GString *s = g_string_new("not loaded: binary plugins belong in ");
        g_string_append_printf(s, "%s/{", r->path_id);
        for (int i = 0; BINARY_TYPE_DIRS[i]; i++)
            g_string_append_printf(s, "%s%s", i ? "," : "", BINARY_TYPE_DIRS[i]);
        g_string_append(s, "}/");
        e->load_note = g_string_free(s, FALSE);
    }

    g_free(vd);
    g_free(parent);
    g_free(type);
}

static void classify_lua(plugin_entry_t *e, const scan_roots_t *r)
{
    if (e->filename[0] == '.') {
        e->load_note = g_strdup("not loaded: Wireshark skips files whose name starts with '.'");
    } else if (path_is_under(e->dirpath, r->pers) ||
               path_is_under(e->dirpath, r->sys)  ||
               (r->old_dir && path_is_under(e->dirpath, r->old_dir))) {
        e->loadable = TRUE;
    } else {
        e->load_note = g_strdup("not loaded: Wireshark does not read Lua plugins from this folder");
    }
}

/*
 * Wireshark's Lua loader walks each folder depth-first: sub-folders (sorted)
 * before files (sorted).  Returns <0 when `a` is loaded before `b`; both are
 * paths relative to the same root.
 */
static int lua_load_order(const char *a, const char *b)
{
    char **pa = g_strsplit_set(a, "/\\", -1);
    char **pb = g_strsplit_set(b, "/\\", -1);
    int i = 0, rc = 0;
    while (pa[i] && pb[i] && strcmp(pa[i], pb[i]) == 0) i++;
    if (pa[i] && pb[i]) {
        gboolean a_file = (pa[i + 1] == NULL), b_file = (pb[i + 1] == NULL);
        if (a_file != b_file) rc = a_file ? 1 : -1;   /* directories first */
        else                  rc = strcmp(pa[i], pb[i]);
    }
    g_strfreev(pa);
    g_strfreev(pb);
    return rc;
}

/* Position of a personal Lua file in Wireshark's load order: which personal
 * root (0 = ~/.local/lib, 1 = ~/.config) and the path relative to it. */
static int lua_user_root(const plugin_entry_t *e, const scan_roots_t *r, const char **rel)
{
    const char *roots[2] = { r->pers, r->old_dir };
    for (int k = 0; k < 2; k++) {
        if (roots[k] && path_is_under(e->dirpath, roots[k])) {
            size_t n = strlen(roots[k]);
            const char *p = e->dirpath + n;
            while (G_IS_DIR_SEPARATOR(*p)) p++;
            *rel = p;
            return k;
        }
    }
    return -1;
}

/*
 * Wireshark loads a personal Lua file name only once, and a binary file name
 * only once per type (the global folder wins).  Flag the copies it skips.
 */
static void flag_shadowed(GPtrArray *plugins, const scan_roots_t *r)
{
    for (guint i = 0; i < plugins->len; i++) {
        plugin_entry_t *e = g_ptr_array_index(plugins, i);
        if (!e->loadable) continue;

        for (guint j = 0; j < plugins->len; j++) {
            plugin_entry_t *o = g_ptr_array_index(plugins, j);
            if (o == e || !o->enabled || !o->loadable) continue;
            if (o->lang != e->lang || strcmp(o->filename, e->filename) != 0) continue;

            gboolean o_first = FALSE;
            if (e->lang == PLUGIN_LANG_C) {
                char *te = g_path_get_basename(e->dirpath);
                char *to = g_path_get_basename(o->dirpath);
                o_first = (strcmp(te, to) == 0 &&
                           path_is_under(e->dirpath, r->pers_ver) &&
                           path_is_under(o->dirpath, r->sys_ver) &&
                           !path_equal(r->pers_ver, r->sys_ver));
                g_free(te); g_free(to);
            } else {
                const char *re = NULL, *ro = NULL;
                int ke = lua_user_root(e, r, &re);
                int ko = lua_user_root(o, r, &ro);
                if (ke < 0 || ko < 0) continue;     /* global Lua is not de-duplicated */
                if (ko != ke) {
                    o_first = (ko < ke);
                } else {
                    char *fe = g_build_filename(re, e->filename, NULL);
                    char *fo = g_build_filename(ro, o->filename, NULL);
                    o_first = (lua_load_order(fo, fe) < 0);
                    g_free(fe); g_free(fo);
                }
            }

            if (o_first) {
                e->loadable = FALSE;
                g_free(e->load_note);
                e->load_note = g_strdup_printf(
                    "not loaded: same file name already loaded from %s", o->dirpath);
                break;
            }
        }
    }
}

/* ------------------------------------------------------------------ */

GPtrArray *plugin_scanner_scan(void)
{
    GPtrArray *result = g_ptr_array_new_with_free_func(
                            (GDestroyNotify)plugin_entry_free);
    GHashTable *seen = g_hash_table_new_full(g_str_hash, g_str_equal,
                                             g_free, NULL);

    scan_roots_t roots = { 0 };
    roots.pers     = plugin_get_plugins_pers_dir();
    roots.pers_ver = plugin_get_plugins_pers_dir_with_version();
    roots.sys      = plugin_get_plugins_dir();
    roots.sys_ver  = plugin_get_plugins_dir_with_version();
    {
        const char *ver_dir = roots.sys_ver ? roots.sys_ver : roots.pers_ver;
        roots.path_id = ver_dir ? g_path_get_basename(ver_dir) : g_strdup("?");
    }

    /* Wireshark still loads Lua plugins from the pre-3.x personal folder
     * (~/.config/wireshark/plugins, or $XDG_CONFIG_HOME) for backward
     * compatibility.  On Windows it is the same folder as roots.pers. */
    roots.old_dir = plugin_get_persconffile_path("plugins", FALSE);
    if (roots.old_dir && path_equal(roots.old_dir, roots.pers)) {
        g_free(roots.old_dir);
        roots.old_dir = NULL;
    }

    /* Scan personal plugin dirs recursively (depth=4) to pick up:
     *   <base>/foo.lua                - Lua at root
     *   <base>/dir/.../foo.lua        - Lua in (nested) subdirs
     *   <base>/<version>/epan/foo.so  - 4.x binary plugin (4.6/ or 4-6/)
     *   <base>/<version>/ui/foo.so    - 5.x UI plugin
     *
     * Scanning the base (not the versioned variant) also lists plugins
     * for other Wireshark versions; their load_note says so.
     */
    scan_dir_recursive(roots.pers, PLUGIN_DIR_USER, result, seen, 4);
    if (roots.old_dir)
        scan_dir_recursive(roots.old_dir, PLUGIN_DIR_USER, result, seen, 4);

#ifdef __APPLE__
    /*
     * Some macOS installers drop plugins into Application Support, which no
     * Wireshark version reads.  List them (marked "not loaded") so users can
     * find and remove them.
     */
    {
        char *mac_path = g_build_filename(g_get_home_dir(),
                                           "Library", "Application Support",
                                           "Wireshark", "plugins", NULL);
        scan_dir_recursive(mac_path, PLUGIN_DIR_USER, result, seen, 4);
        g_free(mac_path);
    }
#endif

    /* Global plugin dir of the running build.  This follows the build that
     * is running, e.g. ~/.local/opt/wireshark-5.0/lib/wireshark/plugins for
     * a source build installed into the home folder, or $WIRESHARK_PLUGIN_DIR.
     * It is user-writable there, but it is still the installation's folder. */
    scan_dir_recursive(roots.sys, PLUGIN_DIR_SYSTEM, result, seen, 4);

    g_hash_table_destroy(seen);

    for (guint i = 0; i < result->len; i++) {
        plugin_entry_t *e = g_ptr_array_index(result, i);
        if (e->lang == PLUGIN_LANG_LUA) classify_lua(e, &roots);
        else                            classify_binary(e, &roots);
    }
    flag_shadowed(result, &roots);

    g_free(roots.old_dir);
    g_free(roots.path_id);

    desc_ctx_t ctx = { result };
    plugins_get_descriptions(desc_cb, &ctx);

    return result;
}
