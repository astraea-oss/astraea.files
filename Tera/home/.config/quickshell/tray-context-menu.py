#!/usr/bin/env python3
"""Click a tray item that has no menu of its own.

XEmbed icons (Wine/Proton apps) reach the tray through xembedsniproxy. Their
StatusNotifierItem carries no menu; Activate and ContextMenu forward a left or
right click to the app, which may then map its own menu as an ordinary
XWayland window (the Game Center does on either click). Hyprland's
tray_menus.lua is told to expect it first, so the menu opens at the cursor
and closes once focus moves elsewhere.

Usage: tray-context-menu.py <StatusNotifierItem Id> [menu|activate]
"""
import json
import subprocess
import sys
import time


def run(*args):
    return subprocess.run(args, capture_output=True, text=True).stdout


def busctl_property(service, path, interface, prop):
    out = run("busctl", "--user", "--json=short", "get-property", service, path, interface, prop)
    try:
        return json.loads(out)["data"]
    except (ValueError, KeyError):
        return None


def find_item(sni_id):
    items = busctl_property("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                            "org.kde.StatusNotifierWatcher", "RegisteredStatusNotifierItems") or []
    for entry in items:
        service, _, path = entry.partition("/")
        path = "/" + path if path else "/StatusNotifierItem"
        if busctl_property(service, path, "org.kde.StatusNotifierItem", "Id") == sni_id:
            return service, path
    return None


def main():
    if len(sys.argv) not in (2, 3) or (len(sys.argv) == 3 and sys.argv[2] not in ("menu", "activate")):
        sys.exit(__doc__)
    method = "Activate" if sys.argv[2:] == ["activate"] else "ContextMenu"
    # Read first: the lookup takes long enough for the pointer to move away.
    pos = json.loads(run("hyprctl", "cursorpos", "-j") or "{}")
    found = find_item(sys.argv[1])
    if not found:
        sys.exit("tray-context-menu: no tray item with id " + sys.argv[1])
    service, path = found
    run("hyprctl", "dispatch", "TrayMenus.expect")
    x, y = str(int(pos.get("x", 0))), str(int(pos.get("y", 0)))

    def click(name):
        run("busctl", "--user", "call", service, path, "org.kde.StatusNotifierItem", name, "ii", x, y)

    # xembedsniproxy (whose Ids are X window numbers) moves the icon under the
    # pointer and clicks at once, but Wine still believes the icon is at its
    # old position and drops that click. A middle click, which tray apps
    # rarely use, goes first so that Wine learns the new position from it.
    if sys.argv[1].isdigit():
        click("SecondaryActivate")
        time.sleep(0.1)
    click(method)


if __name__ == "__main__":
    main()
