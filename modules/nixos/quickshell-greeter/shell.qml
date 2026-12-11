//@ pragma Env QS_NO_RELOAD_POPUP=1
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import Quickshell.Wayland

ShellRoot {
    id: root

    // Visual palette matching the existing beacoworks sidebar theme
    readonly property string fontFamily: "DejaVu Sans Mono"
    readonly property color panelBg: Qt.rgba(5 / 255, 23 / 255, 39 / 255, 0.90)
    readonly property color panelBorder: Qt.rgba(72 / 255, 190 / 255, 214 / 255, 0.45)
    readonly property color fieldBg: "#0b293d"
    readonly property color fieldBgActive: "#10394e"
    readonly property color fieldBorder: "#24526a"
    readonly property color fieldBorderActive: "#62d3e7"
    readonly property color textPrimary: "#e0f3f8"
    readonly property color textMuted: "#a9cbd8"
    readonly property color textSubtle: "#9cbfce"
    readonly property color accentCyan: "#83dceb"
    readonly property color clockColor: "#e8f9fc"
    readonly property color buttonBg: "#75cada"
    readonly property color buttonBgHover: "#9ce2eb"
    readonly property color buttonText: "#071d2c"
    readonly property color errorColor: "#ff8a80"

    // Runtime configuration loaded from BEACOWORKS_GREETER_RUNTIME
    property string background: ""
    property real panelFraction: 0.342
    property bool showWelcome: false
    property string defaultSession: "Hyprland"
    property var envVars: []
    property string cachePath: ""
    property var users: []
    property var sessions: []
    property var cacheData: ({})

    // Selection state
    property int selectedUserIndex: 0
    property int selectedSessionIndex: 0
    readonly property string selectedUser: (selectedUserIndex >= 0 && selectedUserIndex < users.length)
        ? users[selectedUserIndex]
        : ""
    readonly property var currentSession: (selectedSessionIndex >= 0 && selectedSessionIndex < sessions.length)
        ? sessions[selectedSessionIndex]
        : null

    // PAM / Greetd authentication state
    property bool awaitingInput: false
    property bool echoResponse: false
    property bool showPassword: false
    property string promptLabel: "Password:"
    property string infoMessage: ""
    property string errorMessage: ""
    property bool previewMode: !Greetd.available

    signal focusInputRequested()
    signal clearInputRequested()

    SystemClock {
        id: systemClock
        precision: SystemClock.Seconds
    }

    FileView {
        id: runtimeFile
        path: Quickshell.env("BEACOWORKS_GREETER_RUNTIME") || ""
        blockLoading: true
        printErrors: true
    }

    FileView {
        id: cacheFile
        path: root.cachePath
        blockWrites: true
        atomicWrites: true
        printErrors: false
    }

    Timer {
        id: restartTimer
        interval: 500
        repeat: false
        onTriggered: root.startAuthNow()
    }

    Connections {
        target: Greetd

        function onAuthMessage(message, isError, responseRequired, echoResponse) {
            const text = (message || "").trim();
            if (responseRequired) {
                root.awaitingInput = true;
                root.echoResponse = echoResponse;
                if (text.length > 0) {
                    root.promptLabel = text.endsWith(":") ? text : (text + ":");
                } else {
                    root.promptLabel = "Password:";
                }
                root.infoMessage = "";
                root.focusInputRequested();
            } else if (isError) {
                root.awaitingInput = false;
                root.errorMessage = text.length > 0 ? text : "Authentication error";
            } else {
                root.awaitingInput = false;
                root.infoMessage = text;
            }
        }

        function onAuthFailure(message) {
            root.awaitingInput = false;
            root.infoMessage = "";
            const text = (message || "").trim();
            if (text.length === 0 || text.indexOf("pam_authenticate") !== -1) {
                root.errorMessage = "Authentication failed";
            } else {
                root.errorMessage = text;
            }
            root.clearInputRequested();
            restartTimer.interval = 600;
            restartTimer.restart();
        }

        function onReadyToLaunch() {
            root.awaitingInput = false;
            root.errorMessage = "";
            root.infoMessage = "Starting session...";
            root.saveCache();

            const session = root.currentSession;
            if (!session || !session.cmd || session.cmd.length === 0) {
                root.errorMessage = "No valid session configured";
                return;
            }
            Greetd.launch(session.cmd, root.envVars);
        }

        function onError(message) {
            const text = (message || "").trim();
            // Quickshell cancels on auth_error even after greetd already closed the session.
            if (text.toLowerCase().indexOf("no session to cancel") !== -1) {
                return;
            }
            root.awaitingInput = false;
            root.infoMessage = "";
            root.errorMessage = text.length > 0 ? text : "Greetd error";
        }
    }

    function loadRuntime() {
        const raw = runtimeFile.text();
        if (!raw) {
            root.errorMessage = "Failed to load greeter runtime configuration";
            return;
        }
        try {
            const data = JSON.parse(raw);
            const cfg = data.config || {};
            root.background = cfg.background || "";
            if (cfg.panelFraction > 0 && cfg.panelFraction < 1) {
                root.panelFraction = cfg.panelFraction;
            }
            root.showWelcome = !!cfg.showWelcome;
            root.defaultSession = cfg.defaultSession || "Hyprland";
            root.envVars = Array.isArray(cfg.envVars) ? cfg.envVars : [];
            root.cachePath = cfg.cachePath || "";
            root.users = Array.isArray(data.users) ? data.users : [];
            root.sessions = Array.isArray(data.sessions) ? data.sessions : [];
            root.cacheData = (data.cache && typeof data.cache === "object") ? data.cache : {};

            let userIdx = 0;
            if (root.cacheData.user) {
                const idx = root.users.indexOf(root.cacheData.user);
                if (idx >= 0) userIdx = idx;
            }
            root.selectedUserIndex = userIdx;
            root.selectCachedSessionForUser(root.selectedUser);
        } catch (e) {
            root.errorMessage = "Invalid runtime configuration: " + e;
        }
    }

    function selectCachedSessionForUser(user) {
        if (root.sessions.length === 0) {
            root.selectedSessionIndex = -1;
            return;
        }
        const savedMap = (root.cacheData && root.cacheData.sessions) ? root.cacheData.sessions : {};
        const saved = user ? savedMap[user] : null;
        if (saved) {
            for (let i = 0; i < root.sessions.length; i++) {
                if (root.sessions[i].id === saved || root.sessions[i].exec === saved || root.sessions[i].name === saved) {
                    root.selectedSessionIndex = i;
                    return;
                }
            }
        }
        for (let i = 0; i < root.sessions.length; i++) {
            if (root.sessions[i].name === root.defaultSession) {
                root.selectedSessionIndex = i;
                return;
            }
        }
        root.selectedSessionIndex = 0;
    }

    function saveCache() {
        if (!root.cachePath || !root.selectedUser || !root.currentSession) {
            return;
        }
        const nextCache = {
            user: root.selectedUser,
            sessions: Object.assign({}, (root.cacheData && root.cacheData.sessions) ? root.cacheData.sessions : {})
        };
        nextCache.sessions[root.selectedUser] = root.currentSession.id;
        root.cacheData = nextCache;
        cacheFile.setText(JSON.stringify(nextCache, null, 2));
    }

    function startAuthNow() {
        if (!Greetd.available) {
            root.awaitingInput = true;
            root.infoMessage = "Preview mode (GREETD_SOCK not set)";
            root.focusInputRequested();
            return;
        }
        if (!root.selectedUser) {
            root.errorMessage = "No login user found";
            return;
        }
        root.awaitingInput = false;
        root.promptLabel = "Password:";
        Greetd.createSession(root.selectedUser);
    }

    function restartAuth(clearError) {
        restartTimer.stop();
        root.awaitingInput = false;
        if (clearError) {
            root.errorMessage = "";
        }
        root.infoMessage = Greetd.available ? "Initializing authentication..." : "Preview mode";
        root.clearInputRequested();

        if (!Greetd.available) {
            root.startAuthNow();
            return;
        }
        if (Greetd.state !== GreetdState.Inactive) {
            Greetd.cancelSession();
            // Wait for greetd cancel reply and fprintd device release before creating a new session.
            restartTimer.interval = 450;
            restartTimer.restart();
        } else {
            root.startAuthNow();
        }
    }

    function selectUser(index) {
        if (index < 0 || index >= root.users.length || index === root.selectedUserIndex) {
            return;
        }
        root.selectedUserIndex = index;
        root.selectCachedSessionForUser(root.selectedUser);
        root.restartAuth(true);
    }

    function selectSession(index) {
        if (index < 0 || index >= root.sessions.length) {
            return;
        }
        root.selectedSessionIndex = index;
        if (root.awaitingInput) {
            root.focusInputRequested();
        }
    }

    function submitInput(text) {
        if (!Greetd.available) {
            root.infoMessage = "Preview mode: submitted " + text.length + " chars for " + root.selectedUser;
            root.clearInputRequested();
            return;
        }
        if (Greetd.state === GreetdState.Authenticating && root.awaitingInput) {
            root.awaitingInput = false;
            root.errorMessage = "";
            root.infoMessage = "Verifying...";
            Greetd.respond(text);
            root.clearInputRequested();
            return;
        }
        if (Greetd.state === GreetdState.Inactive) {
            root.restartAuth(true);
        }
    }

    function runPowerAction(args) {
        if (Greetd.available && Greetd.state !== GreetdState.Inactive) {
            Greetd.cancelSession();
        }
        Quickshell.execDetached(args);
    }

    Component.onCompleted: {
        Quickshell.watchFiles = false;
        root.loadRuntime();
        root.startAuthNow();
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: screenWindow
            required property var modelData
            readonly property bool isPrimary: Quickshell.screens.length === 0 || modelData === Quickshell.screens[0]

            screen: modelData
            color: "#051727"
            exclusionMode: ExclusionMode.Ignore
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quickshell-greeter"
            WlrLayershell.keyboardFocus: isPrimary ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            // Fullscreen wallpaper aligned identically to CSS background-size: cover; background-position: center
            Image {
                anchors.fill: parent
                source: root.background ? ("file://" + root.background) : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: false
                smooth: true
            }

            // Left proportional sidebar on the primary screen
            Loader {
                anchors {
                    top: parent.top
                    bottom: parent.bottom
                    left: parent.left
                }
                width: Math.round(parent.width * root.panelFraction)
                active: screenWindow.isPrimary
                sourceComponent: sidebarComponent
            }
        }
    }

    Component {
        id: sidebarComponent

        Rectangle {
            id: sidebar
            color: root.panelBg

            property bool sessionMenuOpen: false
            property bool userMenuOpen: false

            function closeMenus() {
                sessionMenuOpen = false;
                userMenuOpen = false;
            }

            // 1px vertical divider positioned precisely at panelFraction
            Rectangle {
                width: 1
                anchors {
                    top: parent.top
                    bottom: parent.bottom
                    right: parent.right
                }
                color: root.panelBorder
            }

            // Dismiss open dropdowns when clicking empty sidebar background
            MouseArea {
                anchors.fill: parent
                onClicked: sidebar.closeMenus()
            }

            Connections {
                target: root
                function onFocusInputRequested() {
                    passwordInput.forceActiveFocus();
                }
                function onClearInputRequested() {
                    passwordInput.text = "";
                }
            }

            Component.onCompleted: {
                if (root.awaitingInput) {
                    passwordInput.forceActiveFocus();
                }
            }

            Keys.onReturnPressed: root.submitInput(passwordInput.text)
            Keys.onEnterPressed: root.submitInput(passwordInput.text)
            Keys.onEscapePressed: {
                if (sidebar.sessionMenuOpen || sidebar.userMenuOpen) {
                    sidebar.closeMenus();
                } else if (root.previewMode) {
                    Qt.quit();
                } else {
                    root.restartAuth(true);
                }
            }

            ColumnLayout {
                anchors {
                    fill: parent
                    leftMargin: 32
                    rightMargin: 32
                    topMargin: 28
                    bottomMargin: 24
                }
                spacing: 0

                Item { Layout.fillHeight: true }

                // Optional welcome label
                Text {
                    visible: root.showWelcome
                    Layout.fillWidth: true
                    Layout.bottomMargin: 8
                    text: "Welcome"
                    color: root.accentCyan
                    font.family: root.fontFamily
                    font.pixelSize: 30
                    horizontalAlignment: Text.AlignHCenter
                }

                // Clock
                Text {
                    Layout.fillWidth: true
                    text: Qt.formatDateTime(systemClock.date, "HH:mm")
                    color: root.clockColor
                    font.family: root.fontFamily
                    font.pixelSize: 52
                    horizontalAlignment: Text.AlignHCenter
                }

                // Date
                Text {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    Layout.bottomMargin: 28
                    text: Qt.formatDateTime(systemClock.date, "dddd, dd MMMM")
                    color: root.textSubtle
                    font.family: root.fontFamily
                    font.pixelSize: 15
                    horizontalAlignment: Text.AlignHCenter
                }

                // Session selector
                Text {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 6
                    text: "Session:"
                    color: root.textMuted
                    font.family: root.fontFamily
                    font.pixelSize: 14
                }

                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    Layout.bottomMargin: 14
                    z: sidebar.sessionMenuOpen ? 30 : 1

                    Rectangle {
                        id: sessionBox
                        anchors.fill: parent
                        color: (sessionMouse.containsMouse || sidebar.sessionMenuOpen) ? root.fieldBgActive : root.fieldBg
                        border.width: 1
                        border.color: (sessionMouse.containsMouse || sidebar.sessionMenuOpen) ? root.fieldBorderActive : root.fieldBorder

                        RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 12
                                rightMargin: 12
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.currentSession ? root.currentSession.name : "No sessions"
                                color: root.textPrimary
                                font.family: root.fontFamily
                                font.pixelSize: 14
                                elide: Text.ElideRight
                            }
                            Text {
                                text: sidebar.sessionMenuOpen ? "▴" : "▾"
                                color: root.textMuted
                                font.family: root.fontFamily
                                font.pixelSize: 13
                            }
                        }

                        MouseArea {
                            id: sessionMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const next = !sidebar.sessionMenuOpen;
                                sidebar.closeMenus();
                                sidebar.sessionMenuOpen = next;
                            }
                        }
                    }

                    Rectangle {
                        visible: sidebar.sessionMenuOpen && root.sessions.length > 0
                        anchors {
                            top: sessionBox.bottom
                            left: sessionBox.left
                            right: sessionBox.right
                            topMargin: -1
                        }
                        height: sessionColumn.implicitHeight + 2
                        color: root.fieldBg
                        border.width: 1
                        border.color: root.fieldBorderActive

                        Column {
                            id: sessionColumn
                            anchors {
                                left: parent.left
                                right: parent.right
                                top: parent.top
                                margins: 1
                            }

                            Repeater {
                                model: root.sessions
                                Rectangle {
                                    required property var modelData
                                    required property int index
                                    width: sessionColumn.width
                                    height: 36
                                    color: itemMouse.containsMouse
                                        ? root.fieldBgActive
                                        : (index === root.selectedSessionIndex ? Qt.rgba(117 / 255, 202 / 255, 218 / 255, 0.16) : "transparent")

                                    Text {
                                        anchors {
                                            verticalCenter: parent.verticalCenter
                                            left: parent.left
                                            right: parent.right
                                            leftMargin: 12
                                            rightMargin: 12
                                        }
                                        text: modelData.name
                                        color: index === root.selectedSessionIndex ? root.accentCyan : root.textPrimary
                                        font.family: root.fontFamily
                                        font.pixelSize: 14
                                        elide: Text.ElideRight
                                    }

                                    MouseArea {
                                        id: itemMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.selectSession(index);
                                            sidebar.closeMenus();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // User selector
                Text {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 6
                    text: "User:"
                    color: root.textMuted
                    font.family: root.fontFamily
                    font.pixelSize: 14
                }

                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    Layout.bottomMargin: 14
                    z: sidebar.userMenuOpen ? 20 : 1

                    Rectangle {
                        id: userBox
                        anchors.fill: parent
                        color: (userMouse.containsMouse || sidebar.userMenuOpen) ? root.fieldBgActive : root.fieldBg
                        border.width: 1
                        border.color: (userMouse.containsMouse || sidebar.userMenuOpen) ? root.fieldBorderActive : root.fieldBorder

                        RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 12
                                rightMargin: 12
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.selectedUser || "No users"
                                color: root.textPrimary
                                font.family: root.fontFamily
                                font.pixelSize: 14
                                elide: Text.ElideRight
                            }
                            Text {
                                visible: root.users.length > 1
                                text: sidebar.userMenuOpen ? "▴" : "▾"
                                color: root.textMuted
                                font.family: root.fontFamily
                                font.pixelSize: 13
                            }
                        }

                        MouseArea {
                            id: userMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: root.users.length > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (root.users.length <= 1) return;
                                const next = !sidebar.userMenuOpen;
                                sidebar.closeMenus();
                                sidebar.userMenuOpen = next;
                            }
                        }
                    }

                    Rectangle {
                        visible: sidebar.userMenuOpen && root.users.length > 1
                        anchors {
                            top: userBox.bottom
                            left: userBox.left
                            right: userBox.right
                            topMargin: -1
                        }
                        height: userColumn.implicitHeight + 2
                        color: root.fieldBg
                        border.width: 1
                        border.color: root.fieldBorderActive

                        Column {
                            id: userColumn
                            anchors {
                                left: parent.left
                                right: parent.right
                                top: parent.top
                                margins: 1
                            }

                            Repeater {
                                model: root.users
                                Rectangle {
                                    required property var modelData
                                    required property int index
                                    width: userColumn.width
                                    height: 36
                                    color: uMouse.containsMouse
                                        ? root.fieldBgActive
                                        : (index === root.selectedUserIndex ? Qt.rgba(117 / 255, 202 / 255, 218 / 255, 0.16) : "transparent")

                                    Text {
                                        anchors {
                                            verticalCenter: parent.verticalCenter
                                            left: parent.left
                                            right: parent.right
                                            leftMargin: 12
                                            rightMargin: 12
                                        }
                                        text: modelData
                                        color: index === root.selectedUserIndex ? root.accentCyan : root.textPrimary
                                        font.family: root.fontFamily
                                        font.pixelSize: 14
                                        elide: Text.ElideRight
                                    }

                                    MouseArea {
                                        id: uMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            sidebar.closeMenus();
                                            root.selectUser(index);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Dynamic PAM prompt & input box
                Text {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 6
                    text: root.promptLabel
                    color: root.textMuted
                    font.family: root.fontFamily
                    font.pixelSize: 14
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    Layout.bottomMargin: 10
                    color: passwordInput.activeFocus ? root.fieldBgActive : root.fieldBg
                    border.width: 1
                    border.color: passwordInput.activeFocus
                        ? root.fieldBorderActive
                        : (root.awaitingInput ? root.fieldBorder : Qt.rgba(36 / 255, 82 / 255, 106 / 255, 0.6))

                    TextInput {
                        id: passwordInput
                        anchors {
                            fill: parent
                            leftMargin: 12
                            rightMargin: 12
                        }
                        verticalAlignment: TextInput.AlignVCenter
                        color: root.textPrimary
                        selectionColor: root.buttonBg
                        selectedTextColor: root.buttonText
                        font.family: root.fontFamily
                        font.pixelSize: 14
                        clip: true
                        focus: true
                        readOnly: !root.awaitingInput
                        echoMode: (!root.echoResponse && !root.showPassword) ? TextInput.Password : TextInput.Normal

                        onTextEdited: {
                            if (root.errorMessage !== "") {
                                root.errorMessage = "";
                            }
                        }

                        Keys.onReturnPressed: root.submitInput(passwordInput.text)
                        Keys.onEnterPressed: root.submitInput(passwordInput.text)
                    }

                    Text {
                        anchors {
                            verticalCenter: parent.verticalCenter
                            left: parent.left
                            right: parent.right
                            leftMargin: 12
                            rightMargin: 12
                        }
                        visible: passwordInput.text.length === 0
                        text: root.awaitingInput
                            ? ""
                            : (Greetd.state === GreetdState.Authenticating
                                ? "Waiting for authentication..."
                                : "Press Enter to retry")
                        color: Qt.rgba(169 / 255, 203 / 255, 216 / 255, 0.55)
                        font.family: root.fontFamily
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: root.awaitingInput ? Qt.IBeamCursor : Qt.ArrowCursor
                        onClicked: {
                            sidebar.closeMenus();
                            passwordInput.forceActiveFocus();
                        }
                    }
                }

                // Show password checkbox
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 20
                    Layout.bottomMargin: 14
                    opacity: root.echoResponse ? 0.4 : 1.0

                    RowLayout {
                        anchors.fill: parent
                        spacing: 8

                        Rectangle {
                            width: 16
                            height: 16
                            color: root.showPassword ? root.buttonBg : root.fieldBg
                            border.width: 1
                            border.color: showPwMouse.containsMouse ? root.fieldBorderActive : root.fieldBorder

                            Text {
                                anchors.centerIn: parent
                                visible: root.showPassword
                                text: "x"
                                color: root.buttonText
                                font.family: root.fontFamily
                                font.pixelSize: 12
                                font.bold: true
                            }
                        }

                        Text {
                            text: "Show password"
                            color: root.textMuted
                            font.family: root.fontFamily
                            font.pixelSize: 13
                        }

                        Item { Layout.fillWidth: true }
                    }

                    MouseArea {
                        id: showPwMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.showPassword = !root.showPassword;
                            if (root.awaitingInput) {
                                passwordInput.forceActiveFocus();
                            }
                        }
                    }
                }

                // Live PAM info & error feedback area
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumHeight: 46
                    Layout.bottomMargin: 14
                    spacing: 4

                    Text {
                        visible: root.infoMessage.length > 0
                        Layout.fillWidth: true
                        text: root.infoMessage
                        color: root.accentCyan
                        font.family: root.fontFamily
                        font.pixelSize: 13
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Text {
                        visible: root.errorMessage.length > 0
                        Layout.fillWidth: true
                        text: root.errorMessage
                        color: root.errorColor
                        font.family: root.fontFamily
                        font.pixelSize: 13
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                    }
                }

                // Primary action button (Login when awaiting input, Restart/Retry otherwise)
                Rectangle {
                    id: loginBtn
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    color: loginMouse.containsMouse ? root.buttonBgHover : root.buttonBg
                    border.width: 1
                    border.color: loginMouse.containsMouse ? root.buttonBgHover : root.buttonBg
                    opacity: (Greetd.state === GreetdState.Launching || Greetd.state === GreetdState.Launched) ? 0.65 : 1.0

                    Text {
                        anchors.centerIn: parent
                        text: root.awaitingInput
                            ? "Login"
                            : (Greetd.state === GreetdState.Authenticating ? "Restart Auth" : "Retry")
                        color: root.buttonText
                        font.family: root.fontFamily
                        font.pixelSize: 14
                        font.bold: true
                    }

                    MouseArea {
                        id: loginMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            sidebar.closeMenus();
                            if (root.awaitingInput) {
                                root.submitInput(passwordInput.text);
                            } else {
                                root.restartAuth(true);
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                // Power buttons row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    Repeater {
                        model: [
                            { label: "Sleep", icon: "icons/sleep.svg", cmd: ["systemctl", "suspend"] },
                            { label: "Reboot", icon: "icons/reboot.svg", cmd: ["systemctl", "reboot"] },
                            { label: "Power Off", icon: "icons/poweroff.svg", cmd: ["systemctl", "poweroff"] }
                        ]

                        Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredHeight: 64
                            color: pwrMouse.containsMouse ? root.fieldBgActive : "transparent"
                            border.width: 1
                            border.color: pwrMouse.containsMouse ? root.fieldBorder : "transparent"

                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 6

                                Image {
                                    Layout.alignment: Qt.AlignHCenter
                                    source: Qt.resolvedUrl(modelData.icon)
                                    sourceSize.width: 28
                                    sourceSize.height: 28
                                    width: 28
                                    height: 28
                                    smooth: true
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: modelData.label
                                    color: root.textPrimary
                                    font.family: root.fontFamily
                                    font.pixelSize: 12
                                }
                            }

                            MouseArea {
                                id: pwrMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.runPowerAction(modelData.cmd)
                            }
                        }
                    }
                }
            }
        }
    }
}
