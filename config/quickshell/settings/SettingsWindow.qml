pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../m3"

PanelWindow {
    id: root

    property bool isOpen: false
    property string activePage: "appearance"
    property bool _entered: false
    property bool _closing: false
    property bool _pageMountReady: false
    readonly property bool shown: root.isOpen && root._entered

    signal pageSelected(string page)
    signal closeRequested()
    signal openStoreRequested()

    property string searchQuery: ""
    property int searchSelectedIndex: 0
    property bool resetMenuOpen: false
    property bool confirmFactoryReset: false
    property var pageHistory: []
    property var lastInGroup: ({})
    property string pendingSubTab: ""

    readonly property int sidebarW: 226

    readonly property string activeBarPageId: Theme.isSimple
        ? "shell"
        : (ShellState.barUiStyle === "menubar"
            ? "sequoia"
            : (ShellState.barUiStyle === "split" ? "split" : "island"))

    readonly property string activeBarShortName: Theme.isSimple
        ? "Simple"
        : (ShellState.barUiStyle === "menubar"
            ? "Sequoia"
            : (ShellState.barUiStyle === "split" ? "Split" : "Island"))

    Timer {
        id: drawerConfirmTimer
        interval: 4000
        repeat: false
        onTriggered: root.confirmFactoryReset = false
    }

    Timer {
        id: hideWinTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.isOpen) {
                root._closing = false;
                root._entered = false;
            }
        }
    }

    Component.onCompleted: {
        if (Theme.reducedMotion) {
            root._entered = root.isOpen;
            root._pageMountReady = true;
            if (root.isOpen)
                settingsFocusScope.forceActiveFocus();
        } else {
            Qt.callLater(() => {
                if (root.isOpen) {
                    root._entered = true;
                    settingsFocusScope.forceActiveFocus();
                }
                root._pageMountReady = true;
            });
        }
    }

    onIsOpenChanged: {
        if (isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            root._pageMountReady = true;
            if (Theme.reducedMotion) {
                root._entered = true;
                settingsFocusScope.forceActiveFocus();
            } else {
                Qt.callLater(() => {
                    if (root.isOpen) {
                        root._entered = true;
                        settingsFocusScope.forceActiveFocus();
                    }
                });
            }
        } else {
            searchQuery = "";
            resetMenuOpen = false;
            confirmFactoryReset = false;
            if (!Theme.reducedMotion) {
                root._closing = true;
                hideWinTimer.restart();
            } else {
                root._closing = false;
                root._entered = false;
            }
        }
    }

    function navigateTo(pageId: string): void {
        root.navigateToTab(pageId, "");
    }

    function navigateToTab(pageId: string, subTab: string): void {
        if (!pageId)
            return;
        const cleanSub = String(subTab || "");
        if (pageId === root.resolvedPage) {
            if (cleanSub.length > 0 && pageLoader.item && ("activeTab" in pageLoader.item)) {
                pageLoader.item.activeTab = cleanSub;
                scrollFlick.contentY = 0;
            }
            return;
        }
        const nextHist = root.pageHistory.concat([root.resolvedPage]).slice(-25);
        root.pageHistory = nextHist;
        const map = Object.assign({}, root.lastInGroup);
        map[root.groupIdForPage(pageId)] = pageId;
        root.lastInGroup = map;
        root.pendingSubTab = cleanSub;
        root.pageSelected(pageId);
    }

    function goBack(): void {
        if (root.pageHistory.length > 0) {
            const copy = root.pageHistory.slice();
            const prev = copy.pop();
            root.pageHistory = copy;
            root.pendingSubTab = "";
            root.pageSelected(prev);
        } else if (root.resolvedPage !== "appearance") {
            root.pendingSubTab = "";
            root.pageSelected("appearance");
        }
    }

    readonly property var navItems: {
        const items = [
            { id: "appearance",    section: "Look & Shell",    label: "Appearance",       icon: "󰏘", source: "AppearancePage.qml",   sub: "Surfaces, fonts, cursor, accessibility, and MangoWC motion" },
            { id: "themes",        section: "Look & Shell",    label: "Themes & Colors",  icon: "󰌁", source: "ThemesPage.qml",       sub: "Vibes, presets, Matugen extraction, wallpapers, and window borders" },
            { id: "sequoia",       section: "Look & Shell",    label: "Sequoia Bar",      icon: "󰘔", source: "SequoiaPage.qml",      sub: "macOS top menu bar, Control Center popover, and Spotlight" },
            { id: "split",         section: "Look & Shell",    label: "Split Islands",    icon: "󰕰", source: "SplitPage.qml",        sub: "3 stationary floating pods, per-pod Sequoia hubs, and modules" },
            { id: "island",        section: "Look & Shell",    label: "Dynamic Island",   icon: "󰀵", source: "IslandPage.qml",       sub: "Floating pill, morphing pods, expanded hub, and pill widgets" },
            { id: "shell",         section: "Look & Shell",    label: "Switcher & Simple",icon: "󰕮", source: "ShellPage.qml",        sub: "Switch your active top bar architecture or configure Simple edge bar" },
            { id: "showcase",      section: "Look & Shell",    label: "Dock & Widgets",   icon: "󱂬", source: "ShowcasePage.qml",     sub: "Floating app dock, desktop widgets, audio spectrum, and synced lyrics" },
            { id: "windows",       section: "Workspace",       label: "Windows & Tiling", icon: "󰖲", source: "WindowsPage.qml",      sub: "Tiling layouts, gaps, Picture-in-Picture, workspace names, and rules" },
            { id: "shortcuts",     section: "Workspace",       label: "Shortcuts",        icon: "󰌌", source: "ShortcutsPage.qml",    sub: "Browse, edit, and add MangoWC keybindings and mousebinds" },
            { id: "notifications", section: "Workspace",       label: "Notifications",    icon: "󰂚", source: "NotificationsPage.qml",sub: "Do Not Disturb, alert timeouts, and notification history" },
            { id: "filescapture",  section: "Workspace",       label: "Files & Capture",  icon: "󰉋", source: "FilesCapturePage.qml", sub: "Dynamic File Manager styling, screenshots, recording, weather, and slideshow" }
        ];
        if (DeviceCaps.hasWlrRandr)
            items.push({ id: "displays",  section: "Hardware", label: "Displays",         icon: "󰍹", source: "DisplayPage.qml",   sub: "Resolution, refresh rate, arrangement, VRR, brightness, and night light" });
        if (DeviceCaps.hasAudio)
            items.push({ id: "audio",     section: "Hardware", label: "Audio",            icon: "󰋋", source: "AudioPage.qml",     sub: "Output/mic volume, 150% boost, card profiles, and per-app mixer" });
        items.push({     id: "input",     section: "Hardware", label: "Input & Touchpad", icon: "󰌌", source: "InputPage.qml",     sub: "Keyboard repeat/layout, mouse accel, touchpad, and MSI I2C fix" });
        if (DeviceCaps.hasNetwork || DeviceCaps.hasWifi)
            items.push({ id: "network",   section: "Hardware", label: "Network",          icon: "󰤨", source: "NetworkPage.qml",   sub: "Ethernet Wi-Fi share, interfaces, IP/DNS presets, and Wi-Fi" });
        if (DeviceCaps.hasBluetooth)
            items.push({ id: "bluetooth", section: "Hardware", label: "Bluetooth",        icon: "󰂯", source: "BluetoothPage.qml", sub: "Adapter power and paired Bluetooth devices" });
        items.push({     id: "phonelink", section: "Hardware", label: "Phone & Link",     icon: "󰄜", source: "PhoneLinkPage.qml", sub: "Android Quick Share over Wi-Fi and bidirectional Wi-Fi audio bridge" });
        items.push({     id: "apps",      section: "Apps & Terminal", label: "Apps & Startup", icon: "󰀻", source: "AppsPage.qml", sub: "Default browsers/editors, launcher visibility, startup commands, and env" });
        items.push({     id: "terminals", section: "Apps & Terminal", label: "Terminal & Zsh", icon: "󰆍", source: "TerminalPage.qml", sub: "Aurora Zsh prompt/plugins/tools studio and Foot terminal" });
        items.push({     id: "privacy",   section: "System",   label: "Privacy & Lock",   icon: "󰌾", source: "PrivacyPage.qml",   sub: "Clipboard, recent history, sensors, idle lock, and SDDM sync" });
        items.push({     id: "sddm",      section: "System",   label: "Login & SDDM",     icon: "󰍂", source: "SddmPage.qml",      sub: "Switch SDDM themes, customize Aurora Island greeter, preview, and auto-login" });
        items.push({     id: "monitor",   section: "System",   label: "Monitor",          icon: "󰍛", source: "MonitorPage.qml",   sub: "Thermal sensors, process manager, and OpenRC / systemd services" });
        items.push({     id: "system",    section: "System",   label: "System & Power",   icon: "󰋼", source: "SystemPage.qml",    sub: "Power daemon, clock, config updater, distro updates, Doctor, and backup" });
        items.push({     id: "store",     section: "System",   label: "App Store",        icon: "󰏖", source: "StorePage.qml",     sub: "Arch, AUR, Fedora DNF, and Flatpak software catalog" });
        items.push({     id: "debloat",   section: "System",   label: "Debloater",        icon: "󰃢", source: "DebloatPage.qml",   sub: "Remove preinstalled bloatware, services, orphans, and package caches" });
        return items;
    }

    readonly property var sidebarSections: {
        const defs = [
            {
                id: "look",
                label: "Look & Shell",
                entries: [
                    { groupId: "appearance", label: "Appearance",         icon: "󰏘", pages: ["appearance"], defaultActive: false },
                    { groupId: "themes",     label: "Themes & Wallpaper", icon: "󰌁", pages: ["themes"],     defaultActive: false },
                    { groupId: "bars",       label: "Top Bar",            icon: "󰕰", pages: ["shell", "sequoia", "split", "island"], defaultActive: true },
                    { groupId: "showcase",   label: "Dock & Widgets",     icon: "󱂬", pages: ["showcase"],   defaultActive: false }
                ]
            },
            {
                id: "workspace",
                label: "Workspace",
                entries: [
                    { groupId: "windows",       label: "Windows & Tiling", icon: "󰖲", pages: ["windows"],       defaultActive: false },
                    { groupId: "shortcuts",     label: "Shortcuts",        icon: "󰌌", pages: ["shortcuts"],     defaultActive: false },
                    { groupId: "notifications", label: "Notifications",    icon: "󰂚", pages: ["notifications"], defaultActive: false },
                    { groupId: "filescapture",  label: "Files & Capture",  icon: "󰉋", pages: ["filescapture"],  defaultActive: false }
                ]
            },
            {
                id: "hardware",
                label: "Hardware",
                entries: [
                    { groupId: "displays",  label: "Displays",         icon: "󰍹", pages: ["displays"],  defaultActive: false },
                    { groupId: "audio",     label: "Audio",            icon: "󰋋", pages: ["audio"],     defaultActive: false },
                    { groupId: "input",     label: "Input & Touchpad", icon: "󰌌", pages: ["input"],     defaultActive: false },
                    { groupId: "network",   label: "Network",          icon: "󰤨", pages: ["network"],   defaultActive: false },
                    { groupId: "bluetooth", label: "Bluetooth",        icon: "󰂯", pages: ["bluetooth"], defaultActive: false },
                    { groupId: "phonelink", label: "Phone & Link",     icon: "󰄜", pages: ["phonelink"], defaultActive: false }
                ]
            },
            {
                id: "apps_term",
                label: "Apps & Terminal",
                entries: [
                    { groupId: "apps",      label: "Apps & Startup", icon: "󰀻", pages: ["apps"],      defaultActive: false },
                    { groupId: "terminals", label: "Terminal & Zsh", icon: "󰆍", pages: ["terminals"], defaultActive: false }
                ]
            },
            {
                id: "system",
                label: "System",
                entries: [
                    { groupId: "privacy", label: "Privacy & Login",    icon: "󰌾", pages: ["privacy", "sddm"],  defaultActive: false },
                    { groupId: "monitor", label: "Monitor",            icon: "󰍛", pages: ["monitor"],          defaultActive: false },
                    { groupId: "system",  label: "System & Power",     icon: "󰋼", pages: ["system"],           defaultActive: false },
                    { groupId: "tools",   label: "Software & Cleanup", icon: "󰏖", pages: ["store", "debloat"], defaultActive: false }
                ]
            }
        ];

        const byId = {};
        for (let i = 0; i < root.navItems.length; i++)
            byId[root.navItems[i].id] = root.navItems[i];

        const out = [];
        for (let s = 0; s < defs.length; s++) {
            const secEntries = [];
            const rawEntries = defs[s].entries;
            for (let e = 0; e < rawEntries.length; e++) {
                const sub = [];
                for (let p = 0; p < rawEntries[e].pages.length; p++) {
                    const it = byId[rawEntries[e].pages[p]];
                    if (it)
                        sub.push(it);
                }
                if (sub.length > 0) {
                    secEntries.push({
                        groupId: rawEntries[e].groupId,
                        label: rawEntries[e].label,
                        icon: rawEntries[e].icon,
                        defaultActive: rawEntries[e].defaultActive,
                        items: sub
                    });
                }
            }
            if (secEntries.length > 0)
                out.push({ id: defs[s].id, label: defs[s].label, entries: secEntries });
        }
        return out;
    }

    readonly property var railGroups: {
        const out = [];
        for (let s = 0; s < root.sidebarSections.length; s++) {
            const ents = root.sidebarSections[s].entries;
            for (let e = 0; e < ents.length; e++)
                out.push({ id: ents[e].groupId, label: ents[e].label, icon: ents[e].icon, sectionLabel: root.sidebarSections[s].label, items: ents[e].items });
        }
        return out;
    }

    function groupIdForPage(pid: string): string {
        for (let g = 0; g < root.railGroups.length; g++) {
            const items = root.railGroups[g].items;
            for (let i = 0; i < items.length; i++) {
                if (items[i].id === pid)
                    return root.railGroups[g].id;
            }
        }
        return root.railGroups.length > 0 ? root.railGroups[0].id : "appearance";
    }

    function displayLabelForPage(pid: string): string {
        for (let i = 0; i < root.navItems.length; i++) {
            if (root.navItems[i].id === pid)
                return root.navItems[i].label;
        }
        return pid;
    }

    readonly property var searchIndex: [
        { label: "One-Click Aesthetic Vibes",         pageId: "themes",       subTab: "presets",   keywords: "vibe aurora glass minimal square oled stealth neon cyber cozy paper" },
        { label: "16 Curated Theme Presets",          pageId: "themes",       subTab: "presets",   keywords: "preset catppuccin tokyo night gruvbox nord rose pine dracula everforest kanagawa solarized one dark" },
        { label: "Seed Accent Color Generator",       pageId: "themes",       subTab: "presets",   keywords: "seed accent hex rgb material you color generator" },
        { label: "Wallpaper Studio & Matugen",        pageId: "themes",       subTab: "wallpaper", keywords: "wallpaper random solid dominant source color matugen extraction lightness prefer contrast tonal expressive" },
        { label: "Live Palette & Window Borders",     pageId: "themes",       subTab: "custom",    keywords: "custom theme palette slot focus color border shadow dim strength mango theme" },
        { label: "Shell Modes & Surface Finish",      pageId: "appearance",   subTab: "surface",   keywords: "mode simple blur surface style glass frosted oled flat tinted panel opacity roundness border glow" },
        { label: "Fonts, Typography & Cursor",        pageId: "appearance",   subTab: "fonts",     keywords: "font typography family size jetbrains ibm plex cursor pointer size theme auto hide" },
        { label: "Accessibility, Motion & RAM Cache", pageId: "appearance",   subTab: "motion",    keywords: "reduced motion animations high contrast borders a11y animation speed snappy fps warm cache performance" },
        { label: "MangoWC Effects & Wall Transitions",pageId: "appearance",   subTab: "motion",    keywords: "window open close tag slide blur shadow wallpaper transition grow wipe fade wave awww swww" },
        { label: "GTK, Icon Theme & Font Rendering",  pageId: "appearance",   subTab: "gtk",       keywords: "gtk icon theme hinting antialiasing rgba cursor blink text scale" },
        { label: "Active Top Bar Switcher & Simple",  pageId: "shell",        subTab: "",          keywords: "bar ui style switcher simple edge bar apple split menubar classic" },
        { label: "Sequoia Bar & Control Center",      pageId: "sequoia",      subTab: "",          keywords: "sequoia menubar macos top bar control center spotlight popover floating modules" },
        { label: "Split Islands & Per-Pod Hubs",      pageId: "split",        subTab: "",          keywords: "split islands 3 pods floating spaces hub media focus timer control center" },
        { label: "Dynamic Island & Pill",             pageId: "island",       subTab: "",          keywords: "island hover delay collapse media spin equalizer osd pill height notch morphing bento" },
        { label: "Floating Dock & Desktop Widgets",   pageId: "showcase",     subTab: "",          keywords: "dock floating autohide intellihide magnify pin widgets vinyl weather tasks audio spectrum cava lyrics" },
        { label: "Picture-in-Picture (PiP)",          pageId: "windows",      subTab: "pip",       keywords: "pip picture in picture video youtube float sticky global corner" },
        { label: "Tiling Layouts, Gaps & Hotarea",    pageId: "windows",      subTab: "layouts",   keywords: "tiling scroller master gaps snap floating focus warp monocle hotarea tearing overview" },
        { label: "Workspace Names & Window Rules",    pageId: "windows",      subTab: "rules",     keywords: "workspace tag names rename tag_rule window_rule layout floating rule app_id" },
        { label: "Shortcuts & Custom Keybinds",       pageId: "shortcuts",    subTab: "",          keywords: "shortcut keybind hotkeys super mod mousebind custom bind snippets vault" },
        { label: "Do Not Disturb & Notifications",    pageId: "notifications",subTab: "",          keywords: "notification dnd do not disturb critical sound history clear test alerts" },
        { label: "Dynamic File Manager (Rust)",       pageId: "filescapture", subTab: "files",     keywords: "file manager files rust explorer miller columns dual pane grid preview" },
        { label: "Screenshots & Capture Pipeline",    pageId: "filescapture", subTab: "capture",   keywords: "capture studio screenshot recording gallery grim slurp clipboard delay" },
        { label: "Weather & Wallpaper Slideshow",     pageId: "filescapture", subTab: "extras",    keywords: "weather wttr city celsius fahrenheit bar slideshow rotate wallpaper" },
        { label: "Displays, Resolution & Night Light",pageId: "displays",     subTab: "",          keywords: "display monitor screen resolution hz refresh scale rotate vrr brightness ddcutil night light" },
        { label: "Audio Output, Mic & Per-App Mixer", pageId: "audio",        subTab: "",          keywords: "audio sound volume mute speaker headphone microphone sink 150% boost profile mixer" },
        { label: "Keyboard, Mouse & Touchpad",        pageId: "input",        subTab: "",          keywords: "keyboard layout repeat mouse left handed touchpad msi i2c fix" },
        { label: "Ethernet Wi-Fi Share & Network",    pageId: "network",      subTab: "",          keywords: "network ethernet ip gateway dns nmcli wifi ssid share bridge dhcp" },
        { label: "Bluetooth Devices",                 pageId: "bluetooth",    subTab: "",          keywords: "bluetooth pair connect audio device" },
        { label: "Android Quick Share (Wi-Fi Files)", pageId: "phonelink",    subTab: "quickshare",keywords: "android quick share quicksend nearby share wifi file transfer send receive" },
        { label: "Wi-Fi Audio Bridge (Android)",      pageId: "phonelink",    subTab: "audio",     keywords: "wifi audio android virtual mic speaker bridge stream output input apk" },
        { label: "Default Apps, Startup & Env Vars",  pageId: "apps",         subTab: "",          keywords: "default browser terminal editor hidden apps launcher startup exec_once env" },
        { label: "Aurora Zsh, Default Shell & Plugins", pageId: "terminals",    subTab: "zsh",       keywords: "zsh oh-my starship prompt autosuggestions syntax highlighting fzf zoxide eza bat yazi aliases default shell bash chsh login shell" },
        { label: "Foot Terminal Settings",           pageId: "terminals",    subTab: "foot",      keywords: "terminal foot opacity alpha padding cursor blink scrollback" },
        { label: "Privacy, Clipboard, Lock & SDDM",   pageId: "privacy",      subTab: "",          keywords: "privacy clipboard clear recent files camera mic lock idle sddm greeter" },
        { label: "SDDM Login Themes, Preview & Auto-Login", pageId: "sddm",  subTab: "",          keywords: "sddm login greeter theme switch aurora island split minimal autologin numlock cursor preview" },
        { label: "Thermal Sensors, Processes & Init", pageId: "monitor",      subTab: "",          keywords: "temp temperature cpu gpu process pid kill openrc systemd services" },
        { label: "Power Modes, Sleep Timer & Clock Format",pageId: "system", subTab: "power",     keywords: "power daemon profile saver balanced performance governor epp aurora-powerd sleep timer shutdown poweroff suspend clock 24h seconds date keep awake" },
        { label: "Aurora Config Updater & Distro Pkgs",pageId: "system",      subTab: "updates",   keywords: "update updater config dotfiles git pull sync distro arch pacman gentoo emerge fedora dnf nixos nix flake flatpak" },
        { label: "System Health Doctor & Backup",     pageId: "system",       subTab: "doctor",    keywords: "doctor health diagnostics reset restore factory backup export local.conf" },
        { label: "Hardware Summary & Disk Storage",   pageId: "system",       subTab: "hardware",  keywords: "hardware cpu gpu ram disk storage capabilities user account" },
        { label: "Aurora App Store",                  pageId: "store",        subTab: "",          keywords: "store app software pacman aur paru yay fedora dnf nixos nix flake flatpak flathub install updates" },
        { label: "CachyOS & Fedora Debloater",        pageId: "debloat",      subTab: "",          keywords: "debloat bloatware cachyos fedora arch remove abrt octopi orphans cache cleanup" }
    ]

    readonly property var searchMatches: {
        const q = (root.searchQuery || "").trim().toLowerCase();
        if (q.length === 0)
            return [];
        const availableIds = {};
        for (let i = 0; i < root.navItems.length; i++)
            availableIds[root.navItems[i].id] = true;
        const hits = [];
        const seenKeys = {};
        for (let i = 0; i < root.searchIndex.length; i++) {
            const entry = root.searchIndex[i];
            if (!availableIds[entry.pageId])
                continue;
            const hay = (entry.label + " " + entry.keywords + " " + entry.pageId + " " + (entry.subTab || "")).toLowerCase();
            if (hay.indexOf(q) !== -1) {
                hits.push(entry);
                seenKeys[entry.pageId + ":" + (entry.subTab || "")] = true;
            }
        }
        for (let j = 0; j < root.navItems.length; j++) {
            const nav = root.navItems[j];
            if (seenKeys[nav.id + ":"])
                continue;
            const hay = (nav.label + " " + nav.sub + " " + nav.section + " " + nav.id).toLowerCase();
            if (hay.indexOf(q) !== -1)
                hits.push({ label: nav.label, pageId: nav.id, subTab: "", keywords: nav.sub });
        }
        return hits;
    }

    onSearchMatchesChanged: root.searchSelectedIndex = 0

    readonly property int currentNavIndex: {
        for (let i = 0; i < navItems.length; i++) {
            if (navItems[i].id === root.activePage)
                return i;
        }
        return 0;
    }

    readonly property var currentNavItem: navItems[currentNavIndex]
    readonly property string resolvedPage: currentNavItem.id
    readonly property string pageSource: currentNavItem.source
    readonly property string activeGroupId: groupIdForPage(resolvedPage)
    readonly property var currentGroup: {
        for (let i = 0; i < railGroups.length; i++) {
            if (railGroups[i].id === activeGroupId)
                return railGroups[i];
        }
        return railGroups[0];
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    visible: root.isOpen || root._closing
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    mask: Region {
        item: root.isOpen ? settingsFocusScope : emptyMask
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-settings"
    WlrLayershell.keyboardFocus: root.isOpen
        ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.None

    FocusScope {
        id: settingsFocusScope
        anchors.fill: parent
        focus: root.isOpen

        Keys.onPressed: event => {
            if ((event.modifiers & Qt.ControlModifier) !== 0 && (event.key === Qt.Key_K || event.key === Qt.Key_F)) {
                searchInput.forceActiveFocus();
                searchInput.selectAll();
                event.accepted = true;
                return;
            }
            if ((event.modifiers & Qt.AltModifier) !== 0) {
                if (event.key === Qt.Key_Left) {
                    root.goBack();
                    event.accepted = true;
                    return;
                }
                const sIdx = event.key - Qt.Key_1;
                if (sIdx >= 0 && sIdx < root.sidebarSections.length) {
                    const sec = root.sidebarSections[sIdx];
                    if (sec && sec.entries.length > 0) {
                        const first = sec.entries[0];
                        const fallbackId = first.defaultActive ? root.activeBarPageId : first.items[0].id;
                        const targetId = root.lastInGroup[first.groupId] || fallbackId;
                        root.navigateTo(targetId);
                        event.accepted = true;
                        return;
                    }
                }
            }
        }

        Keys.onEscapePressed: {
            if (root.resetMenuOpen)
                root.resetMenuOpen = false;
            else if (root.searchQuery.length > 0)
                root.searchQuery = "";
            else
                root.closeRequested();
        }

        // Dimmed scrim backdrop (click outside to close)
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, Theme.isSimple ? 0.56 : 0.44)
            opacity: root.shown ? 1.0 : 0.0

            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
            }

            MouseArea {
                anchors.fill: parent
                enabled: root.isOpen
                onClicked: root.closeRequested()
            }
        }

        // Centered M3 Expressive Settings Dialog
        Rectangle {
            id: dialog
            readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
            layer.enabled: dialog._animating
            layer.smooth: true
            anchors.centerIn: parent
            width: Math.min(parent.width - 40, 1140)
            height: Math.min(parent.height - 40, 740)
            radius: Theme.r(30)
            color: Theme.m3PanelBg
            clip: true
            border.width: 1
            border.color: Theme.m3Line

            opacity: root.shown ? 1.0 : 0.0
            scale: root.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: root.shown ? Theme.animNormal : Theme.animFast; easing.type: root.shown ? Easing.OutCubic : Easing.InCubic }
            }
            Behavior on scale {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: root.shown ? Theme.animNormal : Theme.animFast; easing.type: root.shown ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 }
            }

            // Eat clicks inside dialog and dismiss transient popovers
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.BackButton
                onClicked: mouse => {
                    if (mouse.button === Qt.BackButton)
                        root.goBack();
                    else
                        root.resetMenuOpen = false;
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: dialog.radius
                visible: Theme.showGlassSheen
                z: 0
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(1, 1, 1, 0.22) }
                    GradientStop { position: 0.42; color: "transparent" }
                }
            }

            Rectangle {
                visible: Theme.showNeonAccentBar
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.topMargin: 2
                width: Math.max(72, Math.round(dialog.width * 0.28))
                height: 2
                radius: 1
                color: Theme.m3Primary
                opacity: 0.85
                z: 5
            }

            // ================= Left Categorized M3 Sidebar =================
            Item {
                id: sidebarArea
                x: 0
                y: 0
                width: root.sidebarW
                height: parent.height
                z: 10

                // Brand Header
                RowLayout {
                    id: brandRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 14
                    anchors.rightMargin: 12
                    anchors.topMargin: 14
                    spacing: 10

                    Item {
                        id: emblemBtn
                        implicitWidth: 36
                        implicitHeight: 36
                        scale: emblemMouse.pressed ? 0.92 : (emblemMouse.containsMouse ? 1.06 : 1.0)
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.m3Springy } }

                        M3Blob {
                            anchors.fill: parent
                            kind: ShellState.m3Shape
                            color: Theme.m3PrimaryContainer
                            RotationAnimator on rotation {
                                from: 0
                                to: 360
                                duration: 42000
                                loops: Animation.Infinite
                                running: root.shown && !dialog._animating && !Theme.reducedMotion
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "󰒓"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(17)
                            color: Theme.m3OnPrimaryContainer
                        }

                        MouseArea {
                            id: emblemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.navigateTo("appearance")
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Text {
                            text: "Aurora Settings"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }

                        Text {
                            text: {
                                for (let i = 0; i < Theme.availableModes.length; i++) {
                                    if (Theme.availableModes[i].id === Theme.shellMode)
                                        return Theme.availableModes[i].label + " · " + root.activeBarShortName;
                                }
                                return root.activeBarShortName;
                            }
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.weight: Font.Medium
                            color: Theme.m3InkDim
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }
                }

                // Inline Search Box (Ctrl+K)
                Rectangle {
                    id: searchBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: brandRow.bottom
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    anchors.topMargin: 12
                    height: 36
                    radius: Theme.r(18)
                    color: searchInput.activeFocus ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                    border.width: searchInput.activeFocus ? 1.5 : 1
                    border.color: searchInput.activeFocus ? Theme.m3Primary : Theme.m3Line
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                    Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰍉"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(14)
                        color: searchInput.activeFocus ? Theme.m3Primary : Theme.m3InkDim
                    }

                    Item {
                        anchors.left: parent.left
                        anchors.leftMargin: 34
                        anchors.right: clearSearchBtn.visible ? clearSearchBtn.left : (ctrlKHint.visible ? ctrlKHint.left : parent.right)
                        anchors.rightMargin: 6
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Search..."
                            visible: searchInput.text.length === 0
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.m3InkDim
                        }

                        TextInput {
                            id: searchInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            text: root.searchQuery
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.m3Ink
                            selectionColor: Theme.m3Primary
                            selectedTextColor: Theme.m3OnPrimary
                            clip: true
                            selectByMouse: true
                            onTextEdited: root.searchQuery = text
                            Keys.onUpPressed: {
                                if (root.searchMatches.length > 0)
                                    root.searchSelectedIndex = (root.searchSelectedIndex - 1 + root.searchMatches.length) % root.searchMatches.length;
                            }
                            Keys.onDownPressed: {
                                if (root.searchMatches.length > 0)
                                    root.searchSelectedIndex = (root.searchSelectedIndex + 1) % root.searchMatches.length;
                            }
                            Keys.onEscapePressed: event => {
                                if (text.length > 0) {
                                    root.searchQuery = "";
                                    event.accepted = true;
                                } else {
                                    root.closeRequested();
                                    event.accepted = true;
                                }
                            }
                            Keys.onReturnPressed: {
                                if (root.searchMatches.length > 0) {
                                    const idx = Math.max(0, Math.min(root.searchMatches.length - 1, root.searchSelectedIndex));
                                    const hit = root.searchMatches[idx];
                                    root.navigateToTab(hit.pageId, hit.subTab || "");
                                    root.searchQuery = "";
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: ctrlKHint
                        visible: !searchInput.activeFocus && root.searchQuery.length === 0
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        implicitHeight: 18
                        implicitWidth: ctrlKLbl.implicitWidth + 8
                        radius: Theme.r(5)
                        color: Theme.m3SurfaceC
                        border.width: 1
                        border.color: Theme.m3Line

                        Text {
                            id: ctrlKLbl
                            anchors.centerIn: parent
                            text: "^K"
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(9)
                            color: Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        id: clearSearchBtn
                        visible: root.searchQuery.length > 0
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 22
                        radius: Theme.r(11)
                        color: clearSearchMouse.containsMouse ? Theme.m3SurfaceC : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "󰅖"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(10)
                            color: Theme.m3InkDim
                        }

                        MouseArea {
                            id: clearSearchMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.searchQuery = ""
                        }
                    }
                }

                // Scrollable Categorized Navigation List
                Flickable {
                    id: navFlick
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: searchBox.bottom
                    anchors.topMargin: 10
                    anchors.bottom: railResetBtn.top
                    anchors.bottomMargin: 8
                    contentWidth: width
                    contentHeight: navListCol.implicitHeight + 6
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: navListCol
                        width: navFlick.width - 22
                        x: 12
                        spacing: 8

                        Repeater {
                            model: root.sidebarSections

                            delegate: Column {
                                id: secBox
                                required property var modelData
                                width: navListCol.width
                                spacing: 3

                                Text {
                                    leftPadding: 10
                                    topPadding: 2
                                    bottomPadding: 2
                                    text: secBox.modelData.label.toUpperCase()
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1.0
                                    color: Theme.m3InkDim
                                }

                                Repeater {
                                    model: secBox.modelData.entries

                                    delegate: Rectangle {
                                        id: navRow
                                        required property var modelData
                                        readonly property bool on: root.activeGroupId === navRow.modelData.groupId

                                        width: secBox.width
                                        height: 36
                                        radius: Theme.r(navMouse.pressed ? 11 : (navRow.on ? 15 : 13))
                                        color: navRow.on
                                            ? Theme.m3SecondaryContainer
                                            : (navMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                                        border.width: navRow.on ? 1 : 0
                                        border.color: Theme.withAlpha(Theme.m3Primary, 0.35)
                                        scale: navMouse.pressed ? 0.97 : 1.0

                                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 8
                                            spacing: 9

                                            Text {
                                                text: navRow.modelData.icon
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(15)
                                                color: navRow.on ? Theme.m3Primary : (navMouse.containsMouse ? Theme.m3Ink : Theme.m3InkDim)
                                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                text: navRow.modelData.label
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(11)
                                                font.weight: navRow.on ? Font.Bold : Font.Medium
                                                color: navRow.on ? Theme.m3OnSecondaryContainer : Theme.m3Ink
                                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                                            }

                                            Rectangle {
                                                visible: navRow.modelData.groupId === "bars"
                                                implicitHeight: 18
                                                implicitWidth: barBadgeTxt.implicitWidth + 10
                                                radius: Theme.r(9)
                                                color: navRow.on ? Theme.m3Primary : Theme.m3SurfaceHigh

                                                Text {
                                                    id: barBadgeTxt
                                                    anchors.centerIn: parent
                                                    text: root.activeBarShortName
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(8)
                                                    font.weight: Font.Bold
                                                    color: navRow.on ? Theme.m3OnPrimary : Theme.m3InkDim
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: navMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const fallbackId = navRow.modelData.defaultActive ? root.activeBarPageId : navRow.modelData.items[0].id;
                                                const targetId = root.lastInGroup[navRow.modelData.groupId] || fallbackId;
                                                root.navigateTo(targetId);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Sidebar Footer Reset Trigger
                Rectangle {
                    id: railResetBtn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    anchors.bottomMargin: 14
                    height: 36
                    radius: Theme.r(railRstMouse.pressed ? 11 : 18)
                    color: root.resetMenuOpen
                        ? Theme.m3ErrorContainer
                        : (railRstMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                    border.width: 1
                    border.color: root.resetMenuOpen ? Theme.m3Error : Theme.m3Line
                    scale: railRstMouse.pressed ? 0.97 : 1.0
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 7

                        Text {
                            text: "󰑐"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(14)
                            color: root.resetMenuOpen ? Theme.m3OnErrorContainer : Theme.warning
                        }

                        Text {
                            text: "Reset Settings"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: root.resetMenuOpen ? Theme.m3OnErrorContainer : Theme.m3Ink
                        }
                    }

                    MouseArea {
                        id: railRstMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.resetMenuOpen = !root.resetMenuOpen;
                            if (!root.resetMenuOpen)
                                root.confirmFactoryReset = false;
                        }
                    }
                }
            }

            // Floating Search Results Dropdown
            Rectangle {
                id: searchHitsPopup
                readonly property bool hitsShown: root.searchQuery.trim().length > 0
                opacity: hitsShown ? 1.0 : 0.0
                visible: opacity > 0.01
                scale: hitsShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)
                transformOrigin: Item.TopLeft
                x: 12
                y: 112
                z: 60
                width: 390
                height: Math.min(410, Math.max(64, searchHitsCol.implicitHeight + 20))
                radius: Theme.r(24)
                color: Theme.m3PanelBg
                border.width: 1
                border.color: Theme.m3Line
                clip: true

                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: searchHitsPopup.hitsShown ? Easing.OutCubic : Easing.InCubic } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: searchHitsPopup.hitsShown ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 10
                    contentWidth: width
                    contentHeight: searchHitsCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: searchHitsCol
                        width: parent.width
                        spacing: 5

                        Text {
                            visible: root.searchMatches.length === 0
                            Layout.fillWidth: true
                            Layout.margins: 8
                            text: "No matching setting"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.m3InkDim
                        }

                        Repeater {
                            model: root.searchMatches

                            delegate: Rectangle {
                                id: hitBtn
                                required property var modelData
                                required property int index
                                readonly property bool selectedHit: root.searchSelectedIndex === hitBtn.index
                                Layout.fillWidth: true
                                implicitHeight: 44
                                radius: Theme.r(16)
                                color: (hitMouse.containsMouse || hitBtn.selectedHit) ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                                border.width: hitBtn.selectedHit ? 1 : 0
                                border.color: Theme.m3Primary

                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    anchors.topMargin: 6
                                    anchors.bottomMargin: 6
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: hitBtn.modelData.label
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: Font.Bold
                                        color: Theme.m3Ink
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: "in " + root.displayLabelForPage(hitBtn.modelData.pageId)
                                            + ((hitBtn.modelData.subTab && hitBtn.modelData.subTab.length > 0) ? (" › " + hitBtn.modelData.subTab) : "")
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(9)
                                        color: Theme.m3Primary
                                    }
                                }

                                MouseArea {
                                    id: hitMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.navigateToTab(hitBtn.modelData.pageId, hitBtn.modelData.subTab || "");
                                        root.searchQuery = "";
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Floating Reset Menu Popover
            Rectangle {
                id: resetMenuPopup
                opacity: root.resetMenuOpen ? 1.0 : 0.0
                visible: opacity > 0.01
                scale: root.resetMenuOpen ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)
                transformOrigin: Item.BottomLeft
                x: 12
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 60
                z: 65
                width: 242
                implicitHeight: rstMenuCol.implicitHeight + 20
                radius: Theme.r(22)
                color: Theme.m3PanelBg
                border.width: 1
                border.color: Theme.m3Line

                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.resetMenuOpen ? Easing.OutCubic : Easing.InCubic } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.resetMenuOpen ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    id: rstMenuCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    Text {
                        Layout.leftMargin: 6
                        text: "Reset Settings"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        color: Theme.m3Ink
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 32
                        radius: Theme.r(16)
                        color: sbRstAppMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: "Appearance & Theme"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: Theme.warning
                        }

                        MouseArea {
                            id: sbRstAppMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ShellState.resetAppearance();
                                root.resetMenuOpen = false;
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 32
                        radius: Theme.r(16)
                        color: sbRstBarMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: "Bar & Shell"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: Theme.m3Primary
                        }

                        MouseArea {
                            id: sbRstBarMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ShellState.resetBar();
                                root.resetMenuOpen = false;
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 32
                        radius: Theme.r(16)
                        color: root.confirmFactoryReset
                            ? Theme.m3Error
                            : (sbRstAllMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC)
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: root.confirmFactoryReset ? "Confirm Factory Reset?" : "Factory Reset All"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: root.confirmFactoryReset ? Theme.m3OnError : (sbRstAllMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3Error)
                        }

                        MouseArea {
                            id: sbRstAllMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!root.confirmFactoryReset) {
                                    root.confirmFactoryReset = true;
                                    drawerConfirmTimer.restart();
                                    return;
                                }
                                root.confirmFactoryReset = false;
                                drawerConfirmTimer.stop();
                                ShellState.resetAllSettings();
                                root.resetMenuOpen = false;
                            }
                        }
                    }
                }
            }

            // ================= Right Content Pane Beside Sidebar =================
            Rectangle {
                id: pane
                x: root.sidebarW + 4
                y: 14
                width: parent.width - x - 14
                height: parent.height - 28
                radius: Theme.r(26)
                color: Theme.m3PaneBg
                border.width: 1
                border.color: Theme.m3Line
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // Page Header (Back, Breadcrumb, Title, Group Sub-Tabs when Multi-Page, Close)
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: paneHdrCol.implicitHeight + 22
                        color: "transparent"

                        ColumnLayout {
                            id: paneHdrCol
                            anchors.fill: parent
                            anchors.leftMargin: 20
                            anchors.rightMargin: 18
                            anchors.topMargin: 14
                            anchors.bottomMargin: 8
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                // Circular Back Button
                                Rectangle {
                                    id: backBtn
                                    implicitWidth: 38
                                    implicitHeight: 38
                                    radius: Theme.r(bkm.pressed ? 12 : 19)
                                    color: bkm.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                                    opacity: (root.pageHistory.length === 0 && root.resolvedPage === "appearance") ? 0.35 : 1.0
                                    scale: bkm.pressed ? 0.92 : 1.0
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰁍"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(16)
                                        color: Theme.m3Ink
                                    }

                                    MouseArea {
                                        id: bkm
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.goBack()
                                    }
                                }

                                // Breadcrumb + Bold Page Title + Description
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    RowLayout {
                                        spacing: 6

                                        Text {
                                            text: (root.currentGroup && root.currentGroup.sectionLabel)
                                                ? root.currentGroup.sectionLabel.toUpperCase()
                                                : "SETTINGS"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Bold
                                            font.letterSpacing: 1.0
                                            color: Theme.m3InkDim
                                        }

                                        Text {
                                            text: "\u203a"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(10)
                                            font.weight: Font.Bold
                                            color: Theme.m3InkDim
                                        }

                                        Text {
                                            text: root.currentGroup ? root.currentGroup.label.toUpperCase() : ""
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Bold
                                            font.letterSpacing: 1.0
                                            color: Theme.m3Primary
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: root.currentNavItem.label
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(21)
                                        font.weight: Font.Bold
                                        color: Theme.m3Ink
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: root.currentNavItem.sub
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        color: Theme.m3InkDim
                                    }
                                }

                                // Circular Close Button
                                Rectangle {
                                    id: headerCloseBtn
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: Theme.r(closeBtnMouse.pressed ? 12 : 18)
                                    color: closeBtnMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceHigh
                                    scale: closeBtnMouse.pressed ? 0.92 : 1.0
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰅖"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(14)
                                        color: closeBtnMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3Ink
                                    }

                                    MouseArea {
                                        id: closeBtnMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.closeRequested()
                                    }
                                }
                            }

                            // Group Sub-Page Tabs (shown only when a sidebar group contains multiple pages: Top Bar / Software & Cleanup)
                            Flickable {
                                visible: root.currentGroup && root.currentGroup.items.length > 1
                                Layout.fillWidth: true
                                implicitHeight: 34
                                contentWidth: subTabRow.implicitWidth
                                contentHeight: 34
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds

                                Row {
                                    id: subTabRow
                                    spacing: 6

                                    Repeater {
                                        model: root.currentGroup ? root.currentGroup.items : []

                                        delegate: Rectangle {
                                            id: subTabPill
                                            required property var modelData
                                            readonly property bool isSel: root.resolvedPage === subTabPill.modelData.id
                                            readonly property bool isLiveBar: root.activeGroupId === "bars" && root.activeBarPageId === subTabPill.modelData.id

                                            height: 32
                                            width: subTabInner.implicitWidth + 24
                                            radius: Theme.r(subTabPill.isSel ? 12 : 16)
                                            color: subTabPill.isSel
                                                ? Theme.m3Primary
                                                : (subTabMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                            border.width: 1
                                            border.color: subTabPill.isSel ? Theme.m3Primary : Theme.m3Line
                                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
                                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }

                                            Row {
                                                id: subTabInner
                                                anchors.centerIn: parent
                                                spacing: 6

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: subTabPill.modelData.icon
                                                    font.family: Theme.iconFont
                                                    font.pixelSize: Theme.fs(12)
                                                    color: subTabPill.isSel ? Theme.m3OnPrimary : Theme.m3InkDim
                                                }

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: subTabPill.modelData.label
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(11)
                                                    font.weight: subTabPill.isSel ? Font.Bold : Font.Medium
                                                    color: subTabPill.isSel ? Theme.m3OnPrimary : Theme.m3Ink
                                                }

                                                Rectangle {
                                                    visible: subTabPill.isLiveBar
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 6
                                                    height: 6
                                                    radius: 3
                                                    color: subTabPill.isSel ? Theme.m3OnPrimary : Theme.success
                                                }
                                            }

                                            MouseArea {
                                                id: subTabMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.navigateTo(subTabPill.modelData.id)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20
                        color: Theme.m3Line
                    }

                    // Scrollable Page Container with Animated Page Entry
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20
                        Layout.topMargin: 12
                        Layout.bottomMargin: 14

                        Flickable {
                            id: scrollFlick
                            anchors.fill: parent
                            clip: true
                            contentWidth: width
                            contentHeight: pageLoader.implicitHeight
                            boundsBehavior: Flickable.StopAtBounds

                            Loader {
                                id: pageLoader
                                width: scrollFlick.width
                                asynchronous: true
                                active: root._pageMountReady
                                source: root.pageSource

                                ParallelAnimation {
                                    id: pageEnterAnim
                                    NumberAnimation {
                                        target: pageLoader
                                        property: "opacity"
                                        from: 0.0
                                        to: 1.0
                                        duration: Theme.animFast
                                        easing.type: Easing.OutCubic
                                    }
                                    NumberAnimation {
                                        target: pageLoader
                                        property: "y"
                                        from: 8
                                        to: 0
                                        duration: Theme.animFast
                                        easing.type: Easing.OutCubic
                                    }
                                }

                                onLoaded: {
                                    if (root.pendingSubTab.length > 0 && item && ("activeTab" in item)) {
                                        item.activeTab = root.pendingSubTab;
                                    }
                                    root.pendingSubTab = "";
                                    scrollFlick.contentY = 0;
                                    if (!Theme.reducedMotion)
                                        pageEnterAnim.restart();
                                    else {
                                        pageLoader.opacity = 1.0;
                                        pageLoader.y = 0;
                                    }
                                }
                            }

                            Connections {
                                target: pageLoader.item
                                ignoreUnknownSignals: true
                                function onOpenPageRequested(page) {
                                    root.navigateTo(page);
                                }
                                function onOpenStoreRequested() {
                                    root.closeRequested();
                                    root.openStoreRequested();
                                }
                                function onActiveTabChanged() {
                                    scrollFlick.contentY = 0;
                                }
                            }
                        }

                        // Lightweight M3 Skeleton Placeholder while page Loader finishes async compile
                        ColumnLayout {
                            id: skelCol
                            anchors.fill: parent
                            visible: pageLoader.status === Loader.Loading
                            spacing: 12

                            Repeater {
                                model: [92, 168, 128]
                                delegate: Rectangle {
                                    id: skelCard
                                    required property int modelData
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: skelCard.modelData
                                    radius: Theme.r(22)
                                    color: Theme.m3SurfaceC
                                    border.width: 1
                                    border.color: Theme.m3Line

                                    SequentialAnimation on opacity {
                                        loops: Animation.Infinite
                                        running: skelCol.visible && !Theme.reducedMotion
                                        NumberAnimation { from: 0.55; to: 0.90; duration: 550; easing.type: Easing.InOutQuad }
                                        NumberAnimation { from: 0.90; to: 0.55; duration: 550; easing.type: Easing.InOutQuad }
                                    }
                                }
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }
                }
            }
        }
    }
}
