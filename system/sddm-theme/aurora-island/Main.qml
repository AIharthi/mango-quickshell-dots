import QtQuick 2.15
import QtQuick.Layouts 1.15
import SddmComponents 2.0 as SddmComp

Rectangle {
    id: root
    width: 1920
    height: 1080
    color: root.colSurfaceLowest

    // --- Bundled Fonts (with system fallback) ---
    FontLoader { id: plexReg; source: "fonts/IBMPlexSans-Regular.ttf" }
    FontLoader { id: plexMed; source: "fonts/IBMPlexSans-Medium.ttf" }
    FontLoader { id: plexSemi; source: "fonts/IBMPlexSans-SemiBold.ttf" }
    FontLoader { id: plexBold; source: "fonts/IBMPlexSans-Bold.ttf" }
    FontLoader { id: plexMonoBold; source: "fonts/IBMPlexMono-Bold.ttf" }
    FontLoader { id: jbReg; source: "fonts/JetBrainsMono-Regular.ttf" }
    FontLoader { id: jbBold; source: "fonts/JetBrainsMono-Bold.ttf" }
    FontLoader { id: nfIcons; source: "fonts/SymbolsNerdFont-Regular.ttf" }

    readonly property string uiFont: (typeof config !== "undefined" && config && config.font && String(config.font).length > 0)
        ? String(config.font)
        : ((plexReg.status === FontLoader.Ready) ? plexReg.name : "IBM Plex Sans")
    readonly property string monoFont: (typeof config !== "undefined" && config && config.monoFont && String(config.monoFont).length > 0)
        ? String(config.monoFont)
        : ((plexMonoBold.status === FontLoader.Ready) ? plexMonoBold.name : ((jbBold.status === FontLoader.Ready) ? jbBold.name : "IBM Plex Mono"))
    readonly property string iconFont: (nfIcons.status === FontLoader.Ready)
        ? nfIcons.name
        : String((config && config.iconFont) ? config.iconFont : "Symbols Nerd Font")

    // --- Theme Tokens synced from Quickshell / Matugen ---
    function cfgStr(key, fallback) {
        if (typeof config !== "undefined" && config && config[key] !== undefined && String(config[key]).length > 0)
            return String(config[key]);
        return fallback;
    }

    function cfgBool(key, fallback) {
        if (typeof config !== "undefined" && config && config[key] !== undefined) {
            var v = String(config[key]).trim().toLowerCase();
            if (v === "true" || v === "1" || v === "yes")
                return true;
            if (v === "false" || v === "0" || v === "no")
                return false;
        }
        return fallback;
    }

    function cfgNum(key, fallback, minV, maxV) {
        if (typeof config !== "undefined" && config && config[key] !== undefined) {
            var n = parseFloat(String(config[key]));
            if (!isNaN(n))
                return Math.max(minV, Math.min(maxV, n));
        }
        return fallback;
    }

    function withAlpha(hexStr, alpha) {
        var s = String(hexStr || "").trim();
        if (s.charAt(0) === "#")
            s = s.slice(1);
        if (s.length !== 6)
            return Qt.rgba(0.12, 0.12, 0.18, alpha);
        var r = parseInt(s.slice(0, 2), 16) / 255.0;
        var g = parseInt(s.slice(2, 4), 16) / 255.0;
        var b = parseInt(s.slice(4, 6), 16) / 255.0;
        return Qt.rgba(r, g, b, alpha);
    }

    readonly property bool isDark: cfgBool("isDark", true)
    readonly property bool clock24h: cfgBool("clock24h", true)
    readonly property bool reducedMotion: cfgBool("reducedMotion", false)
    readonly property int cardRadius: (function() { var r = parseInt(cfgStr("radius", "28"), 10); return isNaN(r) ? 28 : Math.max(0, Math.min(36, r)); })()
    readonly property string layoutMode: (function() {
        var v = cfgStr("layout", "island").toLowerCase();
        return (v === "split" || v === "minimal") ? v : "island";
    })()
    readonly property string bgMode: (function() {
        var v = cfgStr("bgMode", "wallpaper").toLowerCase();
        return (v === "solid" || v === "none" || v === "custom") ? (v === "none" ? "solid" : v) : "wallpaper";
    })()
    readonly property real scrimOpacity: cfgNum("scrimOpacity", 0.42, 0.0, 0.95)
    readonly property real cardOpacity: cfgNum("cardOpacity", 0.92, 0.30, 1.0)
    readonly property bool showClock: cfgBool("showClock", true)
    readonly property bool showDate: cfgBool("showDate", true)
    readonly property bool showGreeting: cfgBool("showGreeting", true)
    readonly property string customGreeting: cfgStr("customGreeting", "")
    readonly property string bgSource: bgMode === "solid" ? "" : cfgStr("background", "")

    readonly property color colPrimary: cfgStr("primary", "#cba6f7")
    readonly property color colOnPrimary: cfgStr("onPrimary", "#11111b")
    readonly property color colSecondary: cfgStr("secondary", "#89b4fa")
    readonly property color colSurface: cfgStr("surface", "#1e1e2e")
    readonly property color colSurfaceLowest: cfgStr("surfaceLowest", "#11111b")
    readonly property string rawCardHex: cfgStr("cardBg", "#313244")
    readonly property color colPanelBg: root.isDark
        ? withAlpha(cfgStr("surface", "#1e1e2e"), root.cardOpacity)
        : withAlpha(cfgStr("surface", "#f4f4f8"), Math.max(root.cardOpacity, 0.86))
    readonly property color colInputBg: root.isDark ? withAlpha(rawCardHex, 0.56) : withAlpha(rawCardHex, 0.72)
    readonly property color colChipBg: root.isDark ? withAlpha(rawCardHex, 0.38) : withAlpha(rawCardHex, 0.52)
    readonly property color colFg: cfgStr("fgSurface", "#cdd6f4")
    readonly property color colFgMuted: cfgStr("fgSurfaceVariant", "#a6adc8")
    readonly property color colError: cfgStr("error", "#f38ba8")
    readonly property color colOnError: cfgStr("onError", "#11111b")
    readonly property color colErrorTint: withAlpha(cfgStr("error", "#f38ba8"), root.isDark ? 0.22 : 0.16)
    readonly property color colWarning: cfgStr("warning", "#f9e2af")

    // --- State ---
    property bool _revealed: false
    property bool _unlocking: false
    property bool authenticating: false
    property bool showPassword: false
    property bool editingUser: false
    property string errorText: ""
    property string confirmPowerAction: ""
    property int userIndex: (typeof userModel !== "undefined" && userModel && userModel.lastIndex >= 0) ? userModel.lastIndex : 0
    property int sessionIndex: (typeof sessionModel !== "undefined" && sessionModel && sessionModel.lastIndex >= 0) ? sessionModel.lastIndex : 0
    property string activeUser: {
        if (typeof userModel !== "undefined" && userModel && userModel.count > 0) {
            var u = userModel.data(userModel.index(root.userIndex, 0), Qt.UserRole + 1);
            if (u && String(u).length > 0)
                return String(u);
            if (userModel.lastUser && String(userModel.lastUser).length > 0)
                return String(userModel.lastUser);
        }
        return "aurora";
    }

    function sessionName(idx) {
        if (typeof sessionModel === "undefined" || !sessionModel || sessionModel.count <= 0)
            return "Aurora Shell";
        var cur = sessionModel.data(sessionModel.index(idx, 0), Qt.UserRole + 4);
        return cur ? String(cur) : "Aurora Shell";
    }

    function currentKbLabel() {
        if (typeof keyboard === "undefined" || !keyboard || !keyboard.layouts || keyboard.layouts.length === 0)
            return "";
        var lay = keyboard.layouts[keyboard.currentLayout];
        if (!lay)
            return "";
        var s = String(lay.shortName || lay.longName || "");
        return s.slice(0, 3).toUpperCase();
    }

    function greetingText(dt) {
        if (root.customGreeting.length > 0)
            return root.customGreeting;
        var hr = dt ? dt.getHours() : (new Date()).getHours();
        var prefix = hr < 12 ? "Good Morning" : (hr < 18 ? "Good Afternoon" : "Good Evening");
        var usr = root.editingUser && userInput.text.length > 0 ? userInput.text : root.activeUser;
        return prefix + ", " + usr;
    }

    function formatClock(dt) {
        var fmt = root.clock24h ? "HH:mm" : "hh:mm AP";
        return Qt.formatDateTime(dt, fmt);
    }

    function formatDateStr(dt) {
        return Qt.formatDateTime(dt, "ddd d MMM yyyy");
    }

    function submitLogin() {
        if (root.authenticating || root._unlocking)
            return;
        var usr = root.editingUser ? userInput.text.trim() : root.activeUser;
        if (!usr || usr.length === 0) {
            root.errorText = "Enter a username";
            if (!root.reducedMotion)
                shakeAnim.restart();
            return;
        }
        if (!pwdInput.text || pwdInput.text.length === 0) {
            root.errorText = "Enter your password";
            if (!root.reducedMotion)
                shakeAnim.restart();
            pwdInput.forceActiveFocus();
            return;
        }
        root.errorText = "";
        root.authenticating = true;
        sddm.login(usr, pwdInput.text, root.sessionIndex);
    }

    Timer {
        id: revealTimer
        interval: 40
        repeat: false
        onTriggered: root._revealed = true
    }

    Timer {
        id: powerConfirmTimer
        interval: 4000
        repeat: false
        onTriggered: root.confirmPowerAction = ""
    }

    Timer {
        id: clockTimer
        interval: 1000
        repeat: true
        running: true
        onTriggered: {
            var now = new Date();
            var cStr = root.formatClock(now);
            var dStr = root.formatDateStr(now);
            var gStr = root.greetingText(now);
            clockTxt.text = cStr;
            dateTxt.text = dStr;
            greetTxt.text = gStr;
            splitClockTxt.text = cStr;
            splitDateTxt.text = dStr;
            splitGreetTxt.text = gStr;
        }
    }

    Connections {
        target: sddm
        function onLoginFailed() {
            root.authenticating = false;
            pwdInput.text = "";
            root.errorText = "Incorrect password. Try again.";
            if (!root.reducedMotion)
                shakeAnim.restart();
            pwdInput.forceActiveFocus();
        }
        function onLoginSucceeded() {
            root.authenticating = false;
            root.errorText = "";
            root._unlocking = true;
        }
    }

    Component.onCompleted: {
        var now = new Date();
        var cStr = root.formatClock(now);
        var dStr = root.formatDateStr(now);
        var gStr = root.greetingText(now);
        clockTxt.text = cStr;
        dateTxt.text = dStr;
        greetTxt.text = gStr;
        splitClockTxt.text = cStr;
        splitDateTxt.text = dStr;
        splitGreetTxt.text = gStr;
        if (root.reducedMotion)
            root._revealed = true;
        else
            revealTimer.restart();
        pwdInput.forceActiveFocus();
    }

    // Flat Wallpaper Image (no blur, no zoom distortion)
    Image {
        id: bgImg
        anchors.fill: parent
        visible: root.bgSource.length > 0 && status === Image.Ready
        source: root.bgSource
        fillMode: Image.PreserveAspectCrop
        smooth: true
        asynchronous: true
        opacity: (root._revealed && !root._unlocking) ? 1.0 : 0.0

        Behavior on opacity {
            enabled: !root.reducedMotion
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }
    }

    // Flat Scrim Overlay (applied only over wallpaper so solid mode stays pure flat color)
    Rectangle {
        anchors.fill: parent
        visible: bgImg.visible && root.scrimOpacity > 0.001
        opacity: (root._revealed && !root._unlocking) ? 1.0 : 0.0
        color: root.isDark
            ? Qt.rgba(0.02, 0.02, 0.04, root.scrimOpacity)
            : Qt.rgba(0.95, 0.95, 0.98, Math.min(0.95, root.scrimOpacity))

        Behavior on opacity {
            enabled: !root.reducedMotion
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
    }

    // Left-Aligned Hero Clock & Date (Split layout mode)
    ColumnLayout {
        id: splitHero
        visible: root.layoutMode === "split"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Math.max(56, root.width * 0.08)
        width: Math.max(240, root.width * 0.42)
        spacing: 6
        opacity: (root._revealed && !root._unlocking) ? 1.0 : 0.0

        Behavior on opacity {
            enabled: !root.reducedMotion
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }

        Text {
            id: splitGreetTxt
            visible: root.showGreeting
            text: root.greetingText(new Date())
            font.family: root.uiFont
            font.pixelSize: 15
            font.weight: Font.Medium
            color: root.colPrimary
            Layout.fillWidth: true
            elide: Text.ElideRight
        }

        Text {
            id: splitClockTxt
            visible: root.showClock
            text: root.formatClock(new Date())
            font.family: root.monoFont
            font.pixelSize: Math.min(88, Math.max(52, Math.round(root.width * 0.052)))
            font.weight: Font.Bold
            color: root.colFg
        }

        Text {
            id: splitDateTxt
            visible: root.showDate
            text: root.formatDateStr(new Date())
            font.family: root.uiFont
            font.pixelSize: 17
            font.weight: Font.Normal
            color: root.colFgMuted
        }
    }

    // Clean Flat Borderless Login Container (boxless in minimal mode)
    Rectangle {
        id: mainCard
        anchors.centerIn: root.layoutMode === "split" ? undefined : parent
        anchors.right: root.layoutMode === "split" ? parent.right : undefined
        anchors.rightMargin: root.layoutMode === "split" ? Math.max(56, root.width * 0.08) : 0
        anchors.verticalCenter: root.layoutMode === "split" ? parent.verticalCenter : undefined
        width: root.layoutMode === "minimal"
            ? Math.min(360, Math.max(280, root.width - 48))
            : Math.min(410, Math.max(300, root.width - 48))
        implicitHeight: cardCol.implicitHeight + (root.layoutMode === "minimal" ? 16 : 48)
        radius: root.layoutMode === "minimal" ? 0 : root.cardRadius
        color: root.layoutMode === "minimal" ? "transparent" : root.colPanelBg
        opacity: (root._revealed && !root._unlocking) ? 1.0 : 0.0

        Behavior on opacity {
            enabled: !root.reducedMotion
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        ColumnLayout {
            id: cardCol
            anchors.fill: parent
            anchors.margins: root.layoutMode === "minimal" ? 8 : 24
            spacing: 12

            // Greeting + Clock + Date (inside panel for island & minimal modes)
            ColumnLayout {
                Layout.fillWidth: true
                visible: root.layoutMode !== "split" && (root.showGreeting || root.showClock || root.showDate)
                spacing: 2

                Text {
                    id: greetTxt
                    visible: root.showGreeting
                    Layout.alignment: Qt.AlignHCenter
                    text: root.greetingText(new Date())
                    font.family: root.uiFont
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: root.colFgMuted
                }

                Text {
                    id: clockTxt
                    visible: root.showClock
                    Layout.alignment: Qt.AlignHCenter
                    text: root.formatClock(new Date())
                    font.family: root.monoFont
                    font.pixelSize: root.layoutMode === "minimal" ? 42 : 48
                    font.weight: Font.Bold
                    color: root.colFg
                }

                Text {
                    id: dateTxt
                    visible: root.showDate
                    Layout.alignment: Qt.AlignHCenter
                    text: root.formatDateStr(new Date())
                    font.family: root.uiFont
                    font.pixelSize: 12
                    font.weight: Font.Normal
                    color: root.colFgMuted
                }
            }

            // Minimal Flat Pill Strip (User, Session, Keyboard, Caps)
            Flow {
                Layout.alignment: Qt.AlignHCenter
                spacing: 6

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: usrRow.implicitWidth + 16
                    radius: 13
                    color: usrMouse.containsMouse ? root.withAlpha(cfgStr("primary", "#cba6f7"), 0.20) : root.colChipBg

                    RowLayout {
                        id: usrRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: "󰀄"
                            font.family: root.iconFont
                            font.pixelSize: 12
                            color: root.colPrimary
                        }
                        Text {
                            text: root.activeUser
                            font.family: root.uiFont
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: root.colFg
                        }
                    }

                    MouseArea {
                        id: usrMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (typeof userModel !== "undefined" && userModel && userModel.count > 1) {
                                root.userIndex = (root.userIndex + 1) % userModel.count;
                            } else {
                                root.editingUser = !root.editingUser;
                                if (root.editingUser)
                                    userInput.forceActiveFocus();
                                else
                                    pwdInput.forceActiveFocus();
                            }
                        }
                    }
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: sessRow.implicitWidth + 16
                    radius: 13
                    color: sessMouse.containsMouse ? root.withAlpha(cfgStr("secondary", "#89b4fa"), 0.20) : root.colChipBg

                    RowLayout {
                        id: sessRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: "󰍹"
                            font.family: root.iconFont
                            font.pixelSize: 11
                            color: root.colSecondary
                        }
                        Text {
                            text: root.sessionName(root.sessionIndex)
                            font.family: root.uiFont
                            font.pixelSize: 10
                            font.weight: Font.Medium
                            color: root.colFg
                        }
                    }

                    MouseArea {
                        id: sessMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (typeof sessionModel !== "undefined" && sessionModel && sessionModel.count > 1)
                                root.sessionIndex = (root.sessionIndex + 1) % sessionModel.count;
                        }
                    }
                }

                Rectangle {
                    visible: root.currentKbLabel().length > 0
                    implicitHeight: 26
                    implicitWidth: kbRow.implicitWidth + 14
                    radius: 13
                    color: kbMouse.containsMouse ? root.withAlpha(cfgStr("primary", "#cba6f7"), 0.20) : root.colChipBg

                    RowLayout {
                        id: kbRow
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            text: "󰌌"
                            font.family: root.iconFont
                            font.pixelSize: 11
                            color: root.colSecondary
                        }
                        Text {
                            text: root.currentKbLabel()
                            font.family: root.monoFont
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: root.colFg
                        }
                    }

                    MouseArea {
                        id: kbMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (typeof keyboard !== "undefined" && keyboard && keyboard.layouts && keyboard.layouts.length > 1)
                                keyboard.currentLayout = (keyboard.currentLayout + 1) % keyboard.layouts.length;
                        }
                    }
                }

                Rectangle {
                    visible: typeof keyboard !== "undefined" && keyboard && keyboard.capsLock
                    implicitHeight: 26
                    implicitWidth: capsLbl.implicitWidth + 14
                    radius: 13
                    color: root.withAlpha(cfgStr("warning", "#f9e2af"), 0.20)

                    Text {
                        id: capsLbl
                        anchors.centerIn: parent
                        text: "Caps"
                        font.family: root.monoFont
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        color: root.colWarning
                    }
                }
            }

            // Optional Editable Username Input
            Rectangle {
                visible: root.editingUser
                Layout.fillWidth: true
                implicitHeight: 40
                radius: 12
                color: root.colInputBg

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8

                    Text {
                        text: "󰀄"
                        font.family: root.iconFont
                        font.pixelSize: 14
                        color: root.colPrimary
                    }

                    TextInput {
                        id: userInput
                        Layout.fillWidth: true
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.activeUser
                        color: root.colFg
                        selectionColor: root.colPrimary
                        selectedTextColor: root.colOnPrimary
                        font.family: root.uiFont
                        font.pixelSize: 12
                        clip: true

                        KeyNavigation.tab: pwdInput
                        Keys.onReturnPressed: pwdInput.forceActiveFocus()
                        Keys.onEnterPressed: pwdInput.forceActiveFocus()
                    }
                }
            }

            // Flat Borderless Password Box
            Rectangle {
                id: pwdBox
                Layout.fillWidth: true
                implicitHeight: 44
                radius: 14
                color: root.errorText.length > 0 ? root.colErrorTint : root.colInputBg

                Behavior on color {
                    enabled: !root.reducedMotion
                    ColorAnimation { duration: 150 }
                }

                transform: Translate {
                    id: pwdShake
                    x: 0
                }

                SequentialAnimation {
                    id: shakeAnim
                    NumberAnimation { target: pwdShake; property: "x"; to: -10; duration: root.reducedMotion ? 0 : 40; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdShake; property: "x"; to: 10;  duration: root.reducedMotion ? 0 : 40; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdShake; property: "x"; to: -6;  duration: root.reducedMotion ? 0 : 40; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdShake; property: "x"; to: 0;   duration: root.reducedMotion ? 0 : 40; easing.type: Easing.InOutQuad }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 8
                    spacing: 8

                    Text {
                        id: lockGlyph
                        text: root.authenticating ? "󰦖" : "󰌾"
                        font.family: root.iconFont
                        font.pixelSize: 15
                        color: root.errorText.length > 0
                            ? root.colError
                            : (pwdInput.activeFocus ? root.colPrimary : root.colFgMuted)

                        RotationAnimation on rotation {
                            from: 0
                            to: 360
                            duration: 900
                            loops: Animation.Infinite
                            running: root.authenticating && !root.reducedMotion
                            onRunningChanged: {
                                if (!running)
                                    lockGlyph.rotation = 0;
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pwdInput.text.length === 0
                            text: root.authenticating ? "Signing in..." : "Password"
                            font.family: root.uiFont
                            font.pixelSize: 12
                            color: root.colFgMuted
                        }

                        TextInput {
                            id: pwdInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: root.showPassword ? TextInput.Normal : TextInput.Password
                            enabled: !root.authenticating && !root._unlocking
                            color: root.colFg
                            selectionColor: root.colPrimary
                            selectedTextColor: root.colOnPrimary
                            font.family: root.uiFont
                            font.pixelSize: 13
                            clip: true

                            onTextEdited: {
                                if (root.errorText.length > 0)
                                    root.errorText = "";
                            }
                            Keys.onReturnPressed: root.submitLogin()
                            Keys.onEnterPressed: root.submitLogin()
                            Keys.onEscapePressed: {
                                text = "";
                                root.errorText = "";
                            }
                        }
                    }

                    // Show/Hide Password Toggle
                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: 9
                        color: eyeMouse.containsMouse ? root.withAlpha(cfgStr("primary", "#cba6f7"), 0.16) : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: root.showPassword ? "󰈉" : "󰈈"
                            font.family: root.iconFont
                            font.pixelSize: 13
                            color: root.showPassword ? root.colPrimary : root.colFgMuted
                        }

                        MouseArea {
                            id: eyeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.showPassword = !root.showPassword;
                                pwdInput.forceActiveFocus();
                            }
                        }
                    }

                    // Submit Button
                    Rectangle {
                        implicitWidth: 30
                        implicitHeight: 30
                        radius: 10
                        color: submitMouse.containsMouse ? root.colPrimary : root.colChipBg
                        scale: submitMouse.pressed ? 0.94 : 1.0

                        Behavior on scale {
                            enabled: !root.reducedMotion
                            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "󰌍"
                            font.family: root.iconFont
                            font.pixelSize: 14
                            color: submitMouse.containsMouse ? root.colOnPrimary : root.colPrimary
                        }

                        MouseArea {
                            id: submitMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.submitLogin()
                        }
                    }
                }
            }

            // Error Feedback
            Text {
                Layout.alignment: Qt.AlignHCenter
                visible: root.errorText.length > 0
                text: root.errorText
                font.family: root.uiFont
                font.pixelSize: 11
                font.weight: Font.Medium
                color: root.colError
            }
        }
    }

    // Bottom-Right Minimal Flat Power Buttons (borderless)
    RowLayout {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 24
        spacing: 8
        opacity: (root._revealed && !root._unlocking) ? 1.0 : 0.0

        Behavior on opacity {
            enabled: !root.reducedMotion
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        Rectangle {
            visible: typeof sddm === "undefined" || sddm.canSuspend
            implicitHeight: 32
            implicitWidth: suspRow.implicitWidth + 18
            radius: 16
            color: suspMouse.containsMouse ? root.withAlpha(cfgStr("primary", "#cba6f7"), 0.22) : root.colPanelBg
            scale: suspMouse.pressed ? 0.94 : 1.0

            Behavior on scale { enabled: !root.reducedMotion; NumberAnimation { duration: 90 } }

            RowLayout {
                id: suspRow
                anchors.centerIn: parent
                spacing: 6

                Text {
                    text: "󰒲"
                    font.family: root.iconFont
                    font.pixelSize: 13
                    color: root.colSecondary
                }
                Text {
                    text: "Suspend"
                    font.family: root.uiFont
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    color: root.colFg
                }
            }

            MouseArea {
                id: suspMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: sddm.suspend()
            }
        }

        Rectangle {
            id: sddmRebootBtn
            visible: typeof sddm === "undefined" || sddm.canReboot
            readonly property bool isPending: root.confirmPowerAction === "reboot"
            implicitHeight: 32
            implicitWidth: rebRow.implicitWidth + 18
            radius: 16
            color: sddmRebootBtn.isPending
                ? root.colWarning
                : (rebMouse.containsMouse ? root.withAlpha(cfgStr("warning", "#f9e2af"), 0.24) : root.colPanelBg)
            scale: rebMouse.pressed ? 0.94 : 1.0

            Behavior on scale { enabled: !root.reducedMotion; NumberAnimation { duration: 90 } }

            RowLayout {
                id: rebRow
                anchors.centerIn: parent
                spacing: 6

                Text {
                    text: "󰜉"
                    font.family: root.iconFont
                    font.pixelSize: 13
                    color: sddmRebootBtn.isPending ? root.colOnPrimary : root.colWarning
                }
                Text {
                    text: sddmRebootBtn.isPending ? "Confirm Reboot?" : "Reboot"
                    font.family: root.uiFont
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    color: sddmRebootBtn.isPending ? root.colOnPrimary : root.colFg
                }
            }

            MouseArea {
                id: rebMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.confirmPowerAction !== "reboot") {
                        root.confirmPowerAction = "reboot";
                        powerConfirmTimer.restart();
                    } else {
                        sddm.reboot();
                    }
                }
            }
        }

        Rectangle {
            id: sddmPowerBtn
            visible: typeof sddm === "undefined" || sddm.canPowerOff
            readonly property bool isPending: root.confirmPowerAction === "poweroff"
            implicitHeight: 32
            implicitWidth: pwrRow.implicitWidth + 18
            radius: 16
            color: sddmPowerBtn.isPending
                ? root.colError
                : (pwrMouse.containsMouse ? root.withAlpha(cfgStr("error", "#f38ba8"), 0.24) : root.colPanelBg)
            scale: pwrMouse.pressed ? 0.94 : 1.0

            Behavior on scale { enabled: !root.reducedMotion; NumberAnimation { duration: 90 } }

            RowLayout {
                id: pwrRow
                anchors.centerIn: parent
                spacing: 6

                Text {
                    text: "󰐥"
                    font.family: root.iconFont
                    font.pixelSize: 13
                    color: sddmPowerBtn.isPending ? root.colOnError : root.colError
                }
                Text {
                    text: sddmPowerBtn.isPending ? "Confirm Poweroff?" : "Poweroff"
                    font.family: root.uiFont
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    color: sddmPowerBtn.isPending ? root.colOnError : root.colFg
                }
            }

            MouseArea {
                id: pwrMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.confirmPowerAction !== "poweroff") {
                        root.confirmPowerAction = "poweroff";
                        powerConfirmTimer.restart();
                    } else {
                        sddm.powerOff();
                    }
                }
            }
        }
    }
}
