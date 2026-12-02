pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property var hiddenConfig: ({
        hiddenIds: [
            "foot-server", "footclient",
            "assistant", "designer", "linguist", "qdbusviewer",
            "libfm-pref-apps", "pcmanfm-desktop-pref", "lxshortcut",
            "cups", "rofi", "rofi-theme-selector",
            "gtk3-demo", "gtk4-demo", "gtk3-widget-factory", "gtk4-widget-factory",
            "gtk3-icon-browser", "gtk4-icon-browser",
            "org.gtk.Demo4", "org.gtk.IconBrowser4", "org.gtk.WidgetFactory4",
            "xdg-desktop-portal-gtk",
            "avahi-discover", "bssh", "bvnc", "qv4l2", "qvidcap"
        ],
        hiddenNamePrefixes: ["qt ", "gtk"]
    })
    property string _hiddenConfigKey: JSON.stringify({
        ids: hiddenConfig.hiddenIds,
        prefixes: hiddenConfig.hiddenNamePrefixes
    })

    // Non-notifying JS dictionary for O(1) icon path lookups; bumped via iconCacheEpoch on theme change.
    property var _iconCache: ({})
    property int iconCacheEpoch: 0
    property int _warmIdx: 0

    FileView {
        id: hiddenAppsFile
        path: Quickshell.shellPath("hidden-apps.json")
        watchChanges: true
        preload: true
        onFileChanged: reload()
        onLoaded: root.parseHiddenConfig(text())
    }

    Timer {
        id: hiddenConfigRetryTimer
        interval: 60
        repeat: false
        onTriggered: hiddenAppsFile.reload()
    }

    Timer {
        id: warmDelayTimer
        interval: 2500
        repeat: false
        onTriggered: {
            root._warmIdx = 0;
            if ((root.visibleApps || []).length > 0)
                warmSliceTimer.start();
        }
    }

    Timer {
        id: warmSliceTimer
        interval: 25
        repeat: true
        onTriggered: {
            const list = root.visibleApps || [];
            const end = Math.min(list.length, root._warmIdx + 12);
            for (let i = root._warmIdx; i < end; i++) {
                const ic = list[i].iconName;
                if (ic && ic.length > 0)
                    root.resolveIcon(ic);
            }
            root._warmIdx = end;
            if (root._warmIdx >= list.length)
                warmSliceTimer.stop();
        }
    }

    Connections {
        target: ShellState
        function onIconThemeChanged() {
            root._iconCache = ({});
            root.iconCacheEpoch += 1;
            root._warmIdx = 0;
            warmDelayTimer.restart();
        }
    }

    function scheduleWarmup(): void {
        warmSliceTimer.stop();
        warmDelayTimer.restart();
    }

    function parseHiddenConfig(raw: string): void {
        if (!raw || raw.trim().length === 0)
            return;
        try {
            const parsed = JSON.parse(raw);
            const rawIds = Array.isArray(parsed.hiddenIds) ? parsed.hiddenIds : root.hiddenConfig.hiddenIds;
            const rawPrefixes = Array.isArray(parsed.hiddenNamePrefixes) ? parsed.hiddenNamePrefixes : root.hiddenConfig.hiddenNamePrefixes;
            const ids = [];
            for (let i = 0; i < rawIds.length; i++)
                ids.push(String(rawIds[i] || "").replace(/\.desktop$/i, "").toLowerCase());
            const prefixes = [];
            for (let i = 0; i < rawPrefixes.length; i++)
                prefixes.push(String(rawPrefixes[i] || "").toLowerCase());
            const nextKey = JSON.stringify({ ids: ids, prefixes: prefixes });
            if (nextKey === root._hiddenConfigKey)
                return;
            root._hiddenConfigKey = nextKey;
            root.hiddenConfig = { hiddenIds: rawIds, hiddenNamePrefixes: rawPrefixes };
        } catch (err) {
            hiddenConfigRetryTimer.restart();
        }
    }

    function isAppHidden(app: var): bool {
        if (!app || app.noDisplay)
            return true;

        const idLower = (app.id || "").replace(/\.desktop$/i, "").toLowerCase();
        const nameLower = (app.name || "").trim().toLowerCase();
        const cfg = root.hiddenConfig;

        if (cfg && Array.isArray(cfg.hiddenIds)) {
            for (let i = 0; i < cfg.hiddenIds.length; i++) {
                const hid = String(cfg.hiddenIds[i] || "").replace(/\.desktop$/i, "").toLowerCase();
                if (hid.length > 0 && idLower === hid)
                    return true;
            }
        }

        if (cfg && Array.isArray(cfg.hiddenNamePrefixes)) {
            for (let i = 0; i < cfg.hiddenNamePrefixes.length; i++) {
                const prefix = String(cfg.hiddenNamePrefixes[i] || "").toLowerCase();
                if (prefix.length > 0 && (nameLower.startsWith(prefix) || idLower.startsWith(prefix)))
                    return true;
            }
        }

        const cats = app.categories;
        if (cats && cats.length > 0) {
            let hasQt = false;
            let hasQtTool = false;
            for (let k = 0; k < cats.length; k++) {
                const c = cats[k];
                if (c === "X-LXDE-Settings")
                    return true;
                if (c === "Qt")
                    hasQt = true;
                else if (c === "Documentation" || c === "Debugger" || c === "GUIDesigner" || c === "Translation")
                    hasQtTool = true;
            }
            if (hasQt && hasQtTool)
                return true;
        }

        return false;
    }

    readonly property var visibleApps: {
        const all = DesktopEntries.applications.values;
        if (!all)
            return [];
        const items = [];
        const seenNames = {};
        for (let i = 0; i < all.length; i++) {
            const app = all[i];
            if (root.isAppHidden(app))
                continue;
            const nNorm = (app.name || "").trim().toLowerCase().replace(/\s+/g, " ");
            if (nNorm.length > 0 && seenNames[nNorm])
                continue;
            if (nNorm.length > 0)
                seenNames[nNorm] = true;
            const kwText = app.keywords ? app.keywords.join(" ") : "";
            items.push({
                entry: app,
                idL: String(app.id || "").replace(/\.desktop$/i, "").toLowerCase(),
                nameL: (app.name || "").toLowerCase(),
                genericL: (app.genericName || "").toLowerCase(),
                commentL: (app.comment || "").toLowerCase(),
                kwL: kwText.toLowerCase(),
                iconName: String(app.icon || ""),
                startupClassL: String(app.startupClass || "").toLowerCase()
            });
        }
        items.sort((a, b) => a.nameL.localeCompare(b.nameL));
        return items;
    }

    function resolveIcon(iconName: string): string {
        const _epoch = root.iconCacheEpoch;
        const key = String(iconName || "").trim();
        if (key.length === 0)
            return "";
        const cache = root._iconCache;
        if (Object.prototype.hasOwnProperty.call(cache, key))
            return cache[key];
        const resolved = Quickshell.iconPath(key, true) || "";
        cache[key] = resolved;
        return resolved;
    }

    function resolveClientIcon(appId: string): string {
        const _epoch = root.iconCacheEpoch;
        const clean = String(appId || "").trim();
        if (clean.length === 0)
            return "";
        const low = clean.replace(/\.desktop$/i, "").toLowerCase();
        const apps = root.visibleApps || [];
        for (let i = 0; i < apps.length; i++) {
            const a = apps[i];
            if (a.idL === low || a.startupClassL === low || a.nameL === low) {
                const resolved = root.resolveIcon(a.iconName);
                if (resolved.length > 0)
                    return resolved;
            }
        }
        return root.resolveIcon(clean);
    }
}
