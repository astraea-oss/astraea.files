import QtQuick
import Quickshell
import Quickshell.Widgets

// One system tray icon. Used in the bar and in the tray overflow popout.
MouseArea {
    id: trayButton
    // The SystemTrayItem this icon shows.
    property var item
    // The ShellRoot, for colours and toggleTrayHidden().
    property var shell
    // Window the native menu is shown against (the bar or the popout).
    property var menuWindow
    width: 40; height: 28; hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    function openNativeMenu() {
        if (!item || !item.hasMenu || !menuWindow) return;
        let point = trayButton.mapToItem(null, trayButton.width, 0);
        item.display(menuWindow, point.x, point.y);
    }
    // Items bridged from XEmbed (Wine/Proton) have no menu, and the app may
    // answer either click with a menu window of its own. The helper warns
    // Hyprland first so that menu opens at the cursor instead of centred.
    function clickWithoutMenu(action) {
        Quickshell.execDetached(["python3", Quickshell.shellPath("tray-context-menu.py"), item.id, action]);
    }
    onClicked: function(mouse) {
        // Middle-click, or any left-click while the popout is in edit mode,
        // moves the icon between the bar and the popout. (Ctrl+click cannot
        // work: the bar never has keyboard focus, so it sees no modifiers.)
        if (mouse.button === Qt.MiddleButton || (mouse.button === Qt.LeftButton && shell.trayEditing)) {
            if (item) shell.toggleTrayHidden(item.id);
        } else if (mouse.button === Qt.LeftButton) {
            if (item.onlyMenu) trayButton.openNativeMenu();
            else if (!item.hasMenu) trayButton.clickWithoutMenu("activate");
            else item.activate();
        } else if (mouse.button === Qt.RightButton) {
            if (item && item.hasMenu) trayButton.openNativeMenu();
            else if (item) trayButton.clickWithoutMenu("menu");
        }
    }
    Rectangle {
        anchors.fill: parent; anchors.margins: trayButton.shell && trayButton.shell.trayEditing ? 2 : 0
        color: trayButton.containsMouse && trayButton.shell ? trayButton.shell.surfaceRaised : "transparent"
        border.color: trayButton.shell && trayButton.shell.trayEditing ? trayButton.shell.hot : "transparent"
    }
    IconImage { anchors.centerIn: parent; width: 16; height: 16; source: trayButton.item ? trayButton.item.icon : "" }
}
