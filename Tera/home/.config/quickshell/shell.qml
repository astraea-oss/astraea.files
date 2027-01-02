//@ pragma UseQApplication

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import QtCore
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import Quickshell.Services.Notifications
import Quickshell.Widgets

ShellRoot {
    id: root

    // Survives shell reloads (not a full Quickshell restart).
    // KEEP THIS THE FIRST OBJECT IN ShellRoot. Quickshell 0.3.2 matches
    // ShellRoot's direct children to the previous generation by position, not
    // reloadableId, and never looks inside non-reloadable wrappers. Any object
    // added or removed above this one resets it: arrival times are lost and a
    // new bridge epoch re-posts every notification to the other machines.
    PersistentProperties {
        id: notificationState
        reloadableId: "emberNotificationState"
        property bool dnd: false
        // JSON text: JS objects in a var do not carry across a reload.
        property string times: "{}"
        property string epoch: ""
        property string offlineClosures: "[]"
        // Arrival time (ms) up to which notifications count as seen.
        property string seenMs: ""
    }

    // Ember desktop shell for the primary display.
    property bool controlOpen: false // retained only for compatibility during testing
    property bool audioOpen: false
    property bool networkOpen: false
    property bool bluetoothOpen: false
    property bool notificationsOpen: false
    // A pinned notification centre survives outside clicks and other panels,
    // It overlays the leftmost column rather than reserving space, so column
    // widths never depend on whether it is pinned.
    property bool notificationsPinned: false
    // Per-device; never synchronised. Persisted so a shell reload keeps it.
    property alias dnd: notificationState.dnd
    property bool mediaOpen: false
    property bool calendarOpen: false
    property bool trayOverflowOpen: false
    // Right-click menu of the Night Light button (pause lengths).
    property bool nightLightMenuOpen: false
    // While on, a plain click on any tray icon moves it in or out of the popout.
    property bool trayEditing: false
    onTrayOverflowOpenChanged: if (!trayOverflowOpen) trayEditing = false
    property bool launcherOpen: false
    property string launcherQuery: ""
    property int launcherIndex: 0
    property string volume: "--"
    property string ethernetState: "disconnected"
    property string ethernetConnection: "Ethernet"
    property string bluetooth: "Bluetooth"
    property bool bluetoothScanning: false
    property bool audioMuted: false
    property string inputVolume: "--"
    property bool inputMuted: false
    property var bluetoothDevices: []
    property var audioOutputs: []
    property var audioInputs: []
    property string lanInterface: "--"
    property string lanAddress: "--"
    property string gateway: "--"
    property string vpnState: "Disconnected"
    property string vpnRegion: "--"
    property string vpnAddress: "--"
    // PIA's actual tunnel device: wgpia0 (WireGuard) or tun0/tunN (OpenVPN).
    // Lets the panel catch the "app says Connected but there is no tunnel" state.
    property string vpnInterface: "--"
    // DNS health check through the tunnel: "ok <ms>ms" / "fail <status>" /
    // timeout / notunnel / "--" (disconnected).
    property string vpnDns: "--"
    // External IP as seen from inside the VPN (piactl get vpnip).
    property string vpnEgress: "--"
    property string pingLatency: "--"
    // Tailscale, filled by tailscalePoll. tsState is the daemon's BackendState
    // (Running, Stopped, NeedsLogin, Starting) or "Off" when tailscaled is down.
    property string tsState: "Off"
    property string tsAddress: "--"
    property string tsHost: ""
    property string tsAuthUrl: ""
    property bool tsDns: false
    property string tsOperator: ""
    property bool tsPrefsKnown: false
    property var tsPeers: []
    readonly property bool tsRunning: tsState === "Running"
    readonly property string userName: Quickshell.env("USER") || ""
    readonly property int barWidth: 40
    readonly property int panelGap: 16
    readonly property int notificationPanelWidth: 360
    readonly property int hyprGap: 4 // mirrors general.gaps_out in hyprland.lua
    // Side panels open beside the pinned notification centre, which no longer
    // reserves space and would otherwise cover them.
    readonly property int panelLeft: panelGap + (notificationsPinned && notificationsOpen ? hyprGap + notificationPanelWidth : 0)
    property var now: new Date()
    property string nowPlaying: "Nothing playing"
    property string notifications: ""
    // Arrival times in ms, keyed by notification id; reloads keep the original time.
    readonly property var notificationTimes: JSON.parse(notificationState.times)
    readonly property var notificationHistory: notificationServer.trackedNotifications.values.filter(n => !n.transient)
    // Dismissals wait a few seconds so they can be undone; until then the
    // entries are only hidden. Consecutive dismissals join one undo batch.
    property var pendingDismissIds: []
    readonly property var visibleNotificationHistory: notificationHistory.filter(n => pendingDismissIds.indexOf(n.id) < 0)
    readonly property real notificationsSeenMs: Number(notificationState.seenMs) || 0
    readonly property int notificationPopupDuration: 6250
    readonly property int notificationPopupFade: 1000
    property bool notificationSoundEnabled: true
    readonly property real notificationSoundVolume: 0.25
    readonly property string notificationSoundFile: "/usr/share/sounds/freedesktop/stereo/message.oga"
    onDndChanged: if (dnd) notificationPopups.clear()
    onNotificationsOpenChanged: if (notificationsOpen) notificationPopups.clear(); else notificationsPinned = false
    property string focusedTitle: "Desktop"
    property bool focusTitleVisible: false
    property string lastFocusedWindowAddress: ""
    readonly property int focusTitleDuration: 2500
    property int activeWorkspace: 1
    property var workspaceIds: {
        let ids = [1, 2, 3, 4];
        let existing = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        for (let i = 0; i < existing.length; i++) {
            let id = existing[i].id;
            if (id > 4 && !ids.includes(id)) ids.push(id);
        }
        if (activeWorkspace > 4 && !ids.includes(activeWorkspace)) ids.push(activeWorkspace);
        return ids.sort((a, b) => a - b);
    }
    readonly property int volumePercent: Number(root.volume.replace("%", "")) || 0
    property var launcherApps: {
        let query = launcherQuery.trim().toLowerCase();
        let apps = DesktopEntries.applications.values;
        if (!query) {
            let recent = launcherHistory.ids || [];
            return [...apps].sort((a, b) => {
                let ai = recent.indexOf(a.id);
                let bi = recent.indexOf(b.id);
                if (ai < 0) ai = 9999;
                if (bi < 0) bi = 9999;
                return ai !== bi ? ai - bi : a.name.localeCompare(b.name);
            });
        }
        return apps.filter(app => (app.name + " " + app.genericName + " " + app.comment + " " + app.keywords.join(" ")).toLowerCase().includes(query))
                   .sort((a, b) => a.name.localeCompare(b.name));
    }
    readonly property var launcherTop: launcherApps.slice(0, 5)
    readonly property var launcherRest: launcherApps.slice(5)
    readonly property int launcherTopCount: launcherTop.length

    readonly property color ink: "#0e0207"
    readonly property color surface: "#18040a"
    readonly property color surfaceRaised: "#280711"
    readonly property color rose: "#f3c7d7"
    readonly property color muted: "#8f5365"
    readonly property color statusText: "#c58a9d"
    readonly property color ember: "#d81f53"
    readonly property color hot: "#ff3f9e"
    readonly property color amber: "#ffca45"
    readonly property color outline: "#6d1735"
    readonly property string uiFont: "JetBrains Mono"
    readonly property string iconFont: "Symbols Nerd Font"

    // Short control commands share a managed runner so their completion can
    // refresh status. Persistent GUI applications must be detached: reusing a
    // Process terminates its existing child before executing the next command.
    function run(command) { actionRunner.exec(["sh", "-c", command]); }
    function launch(command) { Quickshell.execDetached(["sh", "-c", command]); }
    function copyToClipboard(value) { if (value && value !== "--") clipboardRunner.exec(["wl-copy", value]); }
    // Tailscale changes need root unless this user is the tailscale operator;
    // fall back to a polkit prompt so the panel works either way.
    function tsRun(args) { root.run("tailscale " + args + " || pkexec tailscale " + args); }
    // `up` can block until a browser login finishes, so it runs detached and
    // the login link appears in the panel via tailscalePoll.
    function tsUp() {
        root.launch("systemctl is-active -q tailscaled || systemctl start tailscaled || exit 1; tailscale up || pkexec tailscale up");
        tailscaleRefresh.restart();
    }
    function tsDetail() {
        if (tsState === "Off") return "Service stopped · switch on to start";
        if (tsState === "NeedsLogin") return "Needs login · open the link below";
        if (tsState === "Running") return (tsHost || "Connected") + " · " + tsPeers.filter(p => p.online).length + "/" + tsPeers.length + " devices online";
        return tsState;
    }
    function shortAudioName(name) {
        if (name.includes("Speaker")) return "Laptop speakers";
        if (name.includes("Digital Microphone")) return "Digital microphone";
        if (name.includes("Stereo Microphone")) return "Stereo microphone";
        let hdmi = name.match(/HDMI \/ DisplayPort ([0-9]+)/);
        if (hdmi) return "HDMI / DisplayPort " + hdmi[1];
        return name;
    }
    function daysInMonth(date) { return new Date(date.getFullYear(), date.getMonth() + 1, 0).getDate(); }
    function firstWeekday(date) { return (new Date(date.getFullYear(), date.getMonth(), 1).getDay() + 6) % 7; }
    function volumeIcon() { return audioMuted || volumePercent === 0 ? "󰖁" : volumePercent < 34 ? "󰕿" : volumePercent < 67 ? "󰖀" : "󰕾" }
    function ethernetIcon() { return ethernetState === "connected" ? "󰈀" : "󰈂" }
    function notificationTimestamp(timestamp) {
        if (!timestamp) return "";
        let received = new Date(timestamp);
        let today = new Date(root.now.getFullYear(), root.now.getMonth(), root.now.getDate());
        let receivedDay = new Date(received.getFullYear(), received.getMonth(), received.getDate());
        let dayOffset = Math.round((today.getTime() - receivedDay.getTime()) / 86400000);
        let time = Qt.formatDateTime(received, "HH:mm");
        if (dayOffset === 0) return "Today " + time;
        if (dayOffset === 1) return "Yesterday " + time;
        return Qt.formatDateTime(received, received.getFullYear() === root.now.getFullYear() ? "d MMM HH:mm" : "d MMM yyyy HH:mm");
    }
    function removeNotificationPopup(notificationId) {
        for (let i = notificationPopups.count - 1; i >= 0; i--) {
            if (notificationPopups.get(i).notificationId === notificationId)
                notificationPopups.remove(i);
        }
    }
    // Keep a notification in the centre. Pass an arrival time only for a fresh
    // arrival (or a canonical shared time); a reloaded entry passes none so it
    // keeps its recorded time instead of taking the reload time.
    function queueDismiss(list) {
        if (!list.length) return;
        root.pendingDismissIds = root.pendingDismissIds.concat(list.map(n => n.id));
        dismissCommit.restart();
    }
    function commitDismiss() {
        dismissCommit.stop();
        const ids = new Set(root.pendingDismissIds);
        root.pendingDismissIds = [];
        for (const n of [...notificationServer.trackedNotifications.values])
            if (ids.has(n.id)) n.dismiss();
    }
    function undoDismiss() {
        dismissCommit.stop();
        root.pendingDismissIds = [];
    }
    function notificationAppName(n) {
        const raw = n.appName || "Notification";
        try {
            const entry = DesktopEntries.heuristicLookup(raw);
            if (entry && entry.name) return entry.name;
        } catch (e) {}
        return raw.charAt(0).toUpperCase() + raw.slice(1);
    }
    // Name of the machine a notification came from ("Tera", "Lua"), or "" for
    // phone notifications. Kept here rather than in EdgeNotificationBridge.qml:
    // edge-receiver-linux owns that file and reinstalls it (reloading the shell)
    // whenever the installed copy differs from its bundled one.
    function notificationSourceName(n) {
        if (!n || !n.hints) return "";
        const key = edgeNotificationBridge.copyKey(n);
        if (n.hints["x-edge-kvm-phone"] || (key && typeof key.instance === "string" && key.instance.startsWith("phone/"))) return "";
        const origin = key ? key.origin : edgeNotificationBridge.localIdentity;
        return edgeNotificationBridge.sourceNames[origin] || "";
    }
    function sameNotificationSource(a, b) {
        return a.appName === b.appName && root.notificationSourceName(a) === root.notificationSourceName(b);
    }
    function isPhoneNotification(n) {
        if (!n || !n.hints) return false;
        const key = edgeNotificationBridge.copyKey(n);
        return !!n.hints["x-edge-kvm-phone"] || !!(key && typeof key.instance === "string" && key.instance.startsWith("phone/"));
    }
    // App name without the " (Phone model)" suffix that phone copies carry.
    function notificationBaseAppName(n) {
        const raw = (n && n.appName) || "Notification";
        return root.isPhoneNotification(n) ? raw.replace(/\s*\([^()]*\)\s*$/, "") || raw : raw;
    }
    // Where a copy came from, for labels: the machine name, or "Phone".
    function notificationSourceLabel(n) {
        return root.isPhoneNotification(n) ? "Phone" : root.notificationSourceName(n);
    }
    function notificationTime(n) {
        return root.notificationTimes[n.id] || Number(n.hints["x-edge-kvm-posted-ms"]) || 0;
    }
    // Same app seen from any source: "discord" on a desktop and
    // "Discord (Phone model)" from the phone share one key.
    function notificationAppKey(n) {
        return root.notificationBaseAppName(n).toLowerCase().replace(/[^a-z0-9]/g, "") || "notification";
    }
    // Lowercase text with markup, punctuation and bidi marks reduced to
    // single spaces, so differently formatted copies compare equal.
    function notificationPlainText(s) {
        return (s || "").replace(/<[^>]*>/g, " ").replace(/&[a-z#0-9]+;/gi, " ").toLowerCase()
            .replace(/[\s!-\/:-@\[-`{-~\u00a0-\u00bf\u2000-\u206f\u3000-\u303f]+/g, " ").trim();
    }
    readonly property int notificationDuplicateWindowMs: 180000
    // More entries than this from one app collapse into a group row.
    readonly property int notificationGroupThreshold: 20
    // a and b are {title, body, all} from notificationPlainText. True when they
    // look like one message posted by several sources (phone, laptop, desktop),
    // even though each client formats sender and channel differently.
    function notificationTextsMatch(a, b) {
        if (a.title === b.title && a.body === b.body) return a.all.length > 0;
        if (!a.body || !b.body) return false;
        const shortest = Math.min(a.body.length, b.body.length);
        if (shortest >= 12) return a.body === b.body || a.all.indexOf(b.body) >= 0 || b.all.indexOf(a.body) >= 0;
        // Short bodies ("lol") need the sender to line up as well.
        return a.body === b.body && a.title.length > 0 && b.title.length > 0
            && (a.all.indexOf(b.title) >= 0 || b.all.indexOf(a.title) >= 0);
    }
    function notificationFingerprint(n) {
        const title = root.notificationPlainText(n.summary);
        const body = root.notificationPlainText(n.body);
        return { title: title, body: body, all: title + " " + body };
    }
    // A popup-worthy arrival that repeats one already in the centre.
    function isRecentDuplicate(notification) {
        const key = root.notificationAppKey(notification);
        const print = root.notificationFingerprint(notification);
        const time = root.notificationTime(notification) || Date.now();
        for (const o of root.visibleNotificationHistory) {
            if (o.id === notification.id || root.notificationAppKey(o) !== key) continue;
            if (Math.abs(root.notificationTime(o) - time) > root.notificationDuplicateWindowMs) continue;
            if (root.notificationTextsMatch(print, root.notificationFingerprint(o))) return true;
        }
        return false;
    }
    // History folded for display. Copies of one message merge into the
    // earliest ("entries", keyed by id); apps with many entries become
    // "groups", keyed by app key. "order" lists both newest first.
    readonly property var notificationClusters: {
        const byApp = {};
        for (const n of root.visibleNotificationHistory) {
            const key = root.notificationAppKey(n);
            (byApp[key] = byApp[key] || []).push({ n: n, time: root.notificationTime(n), print: root.notificationFingerprint(n) });
        }
        const entries = {}, groups = {}, order = [];
        for (const key in byApp) {
            const items = byApp[key].sort((a, b) => a.time - b.time);
            const primaries = [];
            for (const item of items) {
                let home = null;
                for (let i = primaries.length - 1; i >= 0; i--) {
                    const p = primaries[i];
                    if (item.time - p.time > root.notificationDuplicateWindowMs) break;
                    if (root.notificationTextsMatch(p.print, item.print)) { home = p; break; }
                }
                if (home) home.copies.push(item.n);
                else primaries.push({ n: item.n, time: item.time, print: item.print, copies: [item.n] });
            }
            const grouped = primaries.length > root.notificationGroupThreshold;
            const members = [];
            for (const p of primaries) {
                const sources = [];
                for (const c of p.copies) {
                    const label = root.notificationSourceLabel(c);
                    if (label && sources.indexOf(label) < 0) sources.push(label);
                }
                entries[p.n.id] = { n: p.n, copies: p.copies, sources: sources, time: p.time, group: grouped ? key : "" };
                if (grouped) members.push(p.n.id);
                else order.push({ time: p.time, entry: p.n.id });
            }
            if (grouped) {
                const newest = primaries[primaries.length - 1];
                let sources = [], copies = [];
                for (const id of members) {
                    copies = copies.concat(entries[id].copies);
                    for (const s of entries[id].sources) if (sources.indexOf(s) < 0) sources.push(s);
                }
                groups[key] = { key: key, newest: newest.n, members: members.reverse(), copies: copies, sources: sources };
                order.push({ time: newest.time, group: key });
            }
        }
        order.sort((a, b) => b.time - a.time);
        return { entries: entries, groups: groups, order: order };
    }
    // Groups the user opened, keyed by app key.
    property var expandedNotificationGroups: ({})
    function toggleNotificationGroup(key) {
        let next = Object.assign({}, root.expandedNotificationGroups);
        if (next[key]) delete next[key]; else next[key] = true;
        root.expandedNotificationGroups = next;
    }
    // Rows for the centre's ListView. Every field derives from "key", so
    // ScriptModel can match rows by key and keep delegates (and scroll) stable.
    readonly property var notificationRows: {
        const rows = [];
        for (const o of root.notificationClusters.order) {
            if (o.entry !== undefined) { rows.push({ key: "n:" + o.entry, kind: "entry", id: o.entry, nested: false }); continue; }
            rows.push({ key: "g:" + o.group, kind: "group", group: o.group });
            if (!root.expandedNotificationGroups[o.group]) continue;
            for (const id of root.notificationClusters.groups[o.group].members)
                rows.push({ key: "gn:" + id, kind: "entry", id: id, nested: true });
        }
        return rows;
    }
    readonly property int notificationCount: Object.keys(notificationClusters.entries).length
    // Body markup per the notification spec, plus clickable bare URLs.
    function notificationBodyMarkup(body) {
        let text = (body || "").replace(/\r?\n/g, "<br>");
        if (!/<a\s/i.test(text)) text = text.replace(/(https?:\/\/[^\s<>"]+)/g, '<a href="$1">$1</a>');
        return text;
    }
    // Icon for a notification card: the attached image, then the app icon if
    // it actually exists, then the icon of the app's desktop entry. Returns ""
    // when nothing resolves so the card can show a fallback glyph instead of
    // Quickshell's missing-icon checkerboard.
    function notificationIconSource(n) {
        if (n.image) return n.image;
        const icon = n.appIcon || "";
        if (icon.startsWith("/")) return "file://" + icon;
        if (icon.startsWith("file:") || icon.startsWith("image:")) return icon;
        if (icon) {
            const path = Quickshell.iconPath(icon, true);
            if (path) return path;
        }
        let entry = null;
        try {
            if (n.desktopEntry) entry = DesktopEntries.byId(n.desktopEntry);
            if (!entry && n.appName) entry = DesktopEntries.heuristicLookup(n.appName);
        } catch (e) {}
        if (entry && entry.icon) {
            const path = Quickshell.iconPath(entry.icon, true);
            if (path) return path;
        }
        return "";
    }
    function invokeDefaultAction(n) {
        for (let i = 0; i < n.actions.length; i++)
            if (n.actions[i].identifier === "default") { n.actions[i].invoke(); return true; }
        return false;
    }
    function hasDefaultAction(n) {
        for (let i = 0; i < n.actions.length; i++)
            if (n.actions[i].identifier === "default") return true;
        return false;
    }
    function retainNotification(notification, timestamp) {
        if (timestamp !== undefined) {
            let times = Object.assign({}, root.notificationTimes);
            times[notification.id] = timestamp;
            notificationState.times = JSON.stringify(times);
        }
        notification.tracked = true;
    }
    // Expire, rather than dismiss, transients that no longer have a popup.
    function releaseTransients() {
        let shown = new Set();
        for (let i = 0; i < notificationPopups.count; i++) shown.add(notificationPopups.get(i).notificationId);
        for (const notification of [...notificationServer.trackedNotifications.values])
            if (notification.transient && !shown.has(notification.id)) notification.expire();
    }
    function showNotificationPopup(notification) {
        removeNotificationPopup(notification.id);
        if (root.notificationsOpen || root.dnd) return;
        // One popup per app: a burst replaces the app's current popup and
        // counts up instead of flooding the stack.
        const appKey = root.notificationAppKey(notification);
        let burst = 1;
        for (let i = notificationPopups.count - 1; i >= 0; i--) {
            const p = notificationPopups.get(i);
            if (p.appKey !== appKey) continue;
            burst += p.burst;
            notificationPopups.remove(i);
        }
        // Copy display text so expiring a popup never dismisses its history entry.
        while (notificationPopups.count >= 4) notificationPopups.remove(0);
        notificationPopups.append({
            notificationId: notification.id,
            appKey: appKey,
            burst: burst,
            appLabel: (notification.appName || "Notification") + (burst > 1 ? "  ·  " + burst + " new" : ""),
            headline: notification.summary || "",
            message: (notification.body || "").replace(/<br\s*\/?\s*>/gi, "\n")
                .replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
                .replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, "&")
        });
    }
    function closePanels() { controlOpen = false; audioOpen = false; networkOpen = false; bluetoothOpen = false; notificationsOpen = notificationsPinned; mediaOpen = false; calendarOpen = false; trayOverflowOpen = false; nightLightMenuOpen = false }
    // Anything an outside click should close. A pinned notification centre
    // stays; closePanels() leaves it open too.
    readonly property bool dismissableOpen: controlOpen || audioOpen || networkOpen || bluetoothOpen || mediaOpen
        || calendarOpen || trayOverflowOpen || nightLightMenuOpen || (notificationsOpen && !notificationsPinned)
    function dismissAll() {
        closePanels();
        launcherOpen = false;
        launcherQuery = "";
    }
    function toggle(panelName) {
        let next = !root[panelName];
        dismissAll();
        root[panelName] = next;
    }
    function launchApp(app) {
        let recent = launcherHistory.ids || [];
        launcherHistory.ids = [app.id].concat(recent.filter(id => id !== app.id)).slice(0, 18);
        // T3 Code must use its wrapper for its Wayland/Ozone flags. Use the
        // same shell + UWSM path that works from the terminal; desktop-entry
        // IDs vary between its normal and URL-handler entries.
        let appIdentity = (app.id + " " + app.name).toLowerCase();
        if (appIdentity.includes("t3code") || appIdentity.includes("t3 code"))
            root.launch("env -u ELECTRON_RUN_AS_NODE uwsm app -- /usr/bin/t3code");
        else
            app.execute();
        root.launcherOpen = false;
        root.launcherQuery = "";
    }

    // Tray icons moved into the overflow popout, keyed by StatusNotifier id.
    // Middle-click an icon (in the bar or the popout) to move it across.
    Settings {
        id: trayPrefs
        location: "file:///home/tera/.config/quickshell/tray.ini"
        category: "ember-tray"
        // JSON list of ids; a var list does not survive the ini round trip.
        property string hiddenJson: "[]"
    }
    readonly property var trayHiddenIds: {
        try { let v = JSON.parse(trayPrefs.hiddenJson); return Array.isArray(v) ? v : []; }
        catch (e) { return []; }
    }
    readonly property var trayItems: SystemTray.items.values
    readonly property var trayShown: trayItems.filter(i => trayHiddenIds.indexOf(i.id) < 0)
    readonly property var trayHidden: trayItems.filter(i => trayHiddenIds.indexOf(i.id) >= 0)
    function toggleTrayHidden(id) {
        let hidden = trayHiddenIds.slice();
        let at = hidden.indexOf(id);
        if (at >= 0) hidden.splice(at, 1); else hidden.push(id);
        trayPrefs.hiddenJson = JSON.stringify(hidden);
    }

    Settings {
        id: launcherHistory
        location: "file:///home/tera/.config/quickshell/launcher-history.ini"
        category: "ember-launcher"
        property var ids: []
    }

    Process {
        id: actionRunner
        onRunningChanged: if (!running) statusRefresh.restart()
    }
    Process { id: clipboardRunner }
    Process {
        id: notificationChime
        command: ["pw-play", "--media-role", "Notification", "--volume",
            String(root.notificationSoundVolume), root.notificationSoundFile]
    }

    Process {
        id: statusPoll
        command: ["sh", "-c", "printf '%s\\n%s\\n%s\\n%s' \"$(wpctl get-volume @DEFAULT_AUDIO_SINK@ | awk '{printf \"%d%%\", $2 * 100}')\" \"$(bluetoothctl show 2>/dev/null | awk -F': ' '/Powered:/ {print $2; exit}')\" \"$(playerctl metadata --format '{{artist}} — {{title}}' 2>/dev/null | head -1)\" \"$(hyprctl activewindow -j 2>/dev/null | sed -n 's/.*\\\"title\\\": \\\"\\([^\\\"]*\\\)\\\".*/\\1/p')\"" ]
        stdout: StdioCollector { id: statusOutput; onStreamFinished: {
            let lines = text.trim().split("\n");
            root.volume = lines[0] || "--";
            root.bluetooth = lines[1] === "yes" ? "Bluetooth on" : "Bluetooth off";
            root.nowPlaying = lines[2] || "Nothing playing";
            root.focusedTitle = lines[3] || "Desktop";
        }}
        running: true
    }
    Process {
        id: quickStatePoll
        command: ["sh", "-c", "wpctl get-volume @DEFAULT_AUDIO_SINK@ | grep -q '\\[MUTED\\]' && echo yes || echo no" ]
        stdout: StdioCollector { onStreamFinished: {
            root.audioMuted = text.trim() === "yes";
        }}
        running: true
    }
    Process {
        id: inputStatePoll
        command: ["sh", "-c", "printf '%s\\n%s' \"$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ | awk '{printf \"%d%%\", $2 * 100}')\" \"$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ | grep -q '\\[MUTED\\]' && echo yes || echo no)\"" ]
        stdout: StdioCollector { onStreamFinished: {
            let lines = text.trim().split("\n");
            root.inputVolume = lines[0] || "--";
            root.inputMuted = lines[1] === "yes";
        }}
        running: true
    }
    Process {
        id: bluetoothDevicePoll
        command: ["sh", "-c", "bluetoothctl devices 2>/dev/null | while read -r kind address name; do info=$(bluetoothctl info \"$address\" 2>/dev/null); connected=$(printf '%s\\n' \"$info\" | awk -F': ' '/Connected:/ {print $2; exit}'); paired=$(printf '%s\\n' \"$info\" | awk -F': ' '/Paired:/ {print $2; exit}'); printf '%s|%s|%s|%s\\n' \"$name\" \"$address\" \"$connected\" \"$paired\"; done" ]
        stdout: StdioCollector { onStreamFinished: {
            let lines = text.trim() ? text.trim().split("\n") : [];
            let devices = [];
            for (let i = 0; i < lines.length; i++) {
                let fields = lines[i].split("|");
                // Skip nameless broadcasters (bluetoothctl names them after their address).
                if (fields.length >= 4 && fields[3] !== "yes" && fields[0].replace(/-/g, ":") === fields[1]) continue;
                if (fields.length >= 4) devices.push({ name: fields[0], address: fields[1], connected: fields[2] === "yes", paired: fields[3] === "yes" });
            }
            root.bluetoothDevices = devices;
        }}
        running: true
    }
    // Pairing runs in one long-lived interactive bluetoothctl session so its
    // agent stays registered through pairing, trust, connect and bonding.
    // (One-shot `bluetoothctl pair` exits early and the bond never stuck.)
    property string btPairAddress: ""
    property string btPairName: ""
    property string btPairPasskey: ""
    property string btPairStatus: ""
    property string btPairStage: ""
    function bluetoothPair(address, name) {
        if (bluetoothPairRunner.running) return;
        btPairAddress = address; btPairName = name; btPairPasskey = ""; btPairStage = "pair";
        btPairStatus = "Pairing… keep the device in pairing mode";
        bluetoothPairRunner.running = true;
        bluetoothPairTimeout.restart();
    }
    function btPairSend(text) { bluetoothPairRunner.write(text + "\n"); }
    function btPairFinish(status) {
        btPairStatus = status; btPairPasskey = ""; btPairStage = "";
        bluetoothPairTimeout.stop();
        if (bluetoothPairRunner.running) btPairSend("quit");
        bluetoothPairKill.restart();
    }
    Process {
        id: bluetoothPairRunner
        command: ["bluetoothctl"]
        stdinEnabled: true
        onStarted: { root.btPairSend("default-agent"); root.btPairSend("pair " + root.btPairAddress); }
        stdout: SplitParser { onRead: data => {
            let parts = data.replace(/\x1b\[[0-9;]*[A-Za-z]/g, "").replace(/[\x01\x02\b]/g, "").split("\r");
            let line = parts[parts.length - 1].replace(/^\s*\[[^\]]*\]>\s*/, "").trim();
            if (!line) return;
            let key = line.match(/passkey:?\s*(\d{4,6})/i) || line.match(/PIN code:?\s*(\d{4,6})/i);
            if (key) {
                root.btPairPasskey = key[1];
                root.btPairStatus = /confirm/i.test(line) ? "Confirm this code matches the device" : "Type the code on " + root.btPairName + ", then press Enter";
            }
            // The pairing was started from this panel, so accept the agent's yes/no prompts.
            if (/\(yes\/no\)/.test(line)) root.btPairSend("yes");
            if (/Failed to pair/.test(line)) root.btPairFinish(line.replace(/.*Failed to pair:\s*(org\.bluez\.Error\.)?/, "Pairing failed: "));
            else if (/Pairing successful/.test(line) && root.btPairStage === "pair") {
                root.btPairStage = "connect"; root.btPairPasskey = ""; root.btPairStatus = "Paired · connecting…";
                root.btPairSend("trust " + root.btPairAddress); root.btPairSend("connect " + root.btPairAddress);
            }
            else if (root.btPairStage === "connect" && /Connection successful|Failed to connect/.test(line)) {
                root.btPairStage = "verify"; root.btPairSend("info " + root.btPairAddress);
            }
            else if (root.btPairStage === "verify" && /^Bonded:/.test(line))
                root.btPairFinish(/yes/.test(line) ? "Connected · ready to use" : "Paired but not bonded · try again");
        } }
        onRunningChanged: if (!running) {
            if (root.btPairStage !== "") { root.btPairStage = ""; root.btPairPasskey = ""; root.btPairStatus = "Pairing stopped unexpectedly"; }
            bluetoothPairTimeout.stop();
            if (!bluetoothDevicePoll.running) bluetoothDevicePoll.running = true;
        }
    }
    Timer { id: bluetoothPairTimeout; interval: 90000; onTriggered: root.btPairFinish("Pairing timed out") }
    // Fallback if bluetoothctl ignores "quit".
    Timer { id: bluetoothPairKill; interval: 3000; onTriggered: if (bluetoothPairRunner.running) bluetoothPairRunner.signal(15) }
    Process {
        id: bluetoothScanRunner
        command: ["bluetoothctl", "--timeout", "8", "scan", "on"]
        onRunningChanged: {
            root.bluetoothScanning = running;
            if (!running && !bluetoothDevicePoll.running) bluetoothDevicePoll.running = true;
        }
    }
    Process {
        id: audioDevicePoll
        command: ["sh", "-c", "wpctl status 2>/dev/null | awk '/├─ Sinks:/ {section=\"output\"; next} /├─ Sources:/ {section=\"input\"; next} /├─ Filters:/ {section=\"\"} section && match($0, /([* ]?) *([0-9]+)\\. (.*) \\[vol:/, a) { name=a[3]; sub(/ \\[vol:.*/, \"\", name); printf \"%s|%s|%s|%s\\n\", section, a[2], ($0 ~ /\\*/ ? \"yes\" : \"no\"), name }'" ]
        stdout: StdioCollector { onStreamFinished: {
            let outputs = [], inputs = [];
            let lines = text.trim() ? text.trim().split("\n") : [];
            for (let i = 0; i < lines.length; i++) {
                let fields = lines[i].split("|");
                if (fields.length >= 4) {
                    let entry = { id: fields[1], active: fields[2] === "yes", name: fields.slice(3).join("|") };
                    if (fields[0] === "output") outputs.push(entry); else if (fields[0] === "input") inputs.push(entry);
                }
            }
            root.audioOutputs = outputs;
            root.audioInputs = inputs;
        }}
        running: true
    }
    Process {
        id: networkDetailsPoll
        // Line order matters (indexes parsed below): lan, name, state, ip, gw,
        // vpnstate, region, vpnaddr, latency, vpndev, dnsstate, egress ip.
        // vpndev is PIA's tunnel device, whichever protocol it used:
        // wgpia0 = WireGuard, tun0/tunN = OpenVPN. Don't hardcode one.
        command: ["sh", "-c", "lan=$(ip route show default 2>/dev/null | awk '/default/ {for(i=1;i<=NF;i++) if($i==\"dev\") {print $(i+1); exit}}'); lanname=$(landom=$(nmcli -t -f DHCP4 device show \"$lan\" 2>/dev/null | awk -F' = ' '$1 ~ /:domain_name$/ {print $2; exit}'); lanspeed=$(cat /sys/class/net/$lan/speed 2>/dev/null); [ \"$lanspeed\" = \"1000\" ] && lanspeed=\"1 GbE\"; [ -n \"$lanspeed\" ] && [ \"$lanspeed\" != \"1 GbE\" ] && lanspeed=\"$lanspeed Mb/s\"; echo \"${landom:-Ethernet}${lanspeed:+ · $lanspeed}\"); lanstate=$(nmcli -t -f DEVICE,STATE device status 2>/dev/null | awk -F: -v dev=\"$lan\" '$1==dev {print $2; exit}'); lanip=$(ip -4 -o addr show dev \"$lan\" scope global 2>/dev/null | awk '{print $4; exit}'); gw=$(ip route show default 2>/dev/null | awk '/default/ {print $3; exit}'); vpnstate=$(piactl get connectionstate 2>/dev/null || echo Disconnected); vpnregion=$(piactl get region 2>/dev/null || echo --); vpndev=$(ip -o -4 addr show scope global 2>/dev/null | awk '$2==\"wgpia0\" || $2 ~ /^tun[0-9]+$/ {print $2; exit}'); if [ -n \"$vpndev\" ]; then vpnaddr=$(ip -4 -o addr show dev \"$vpndev\" scope global 2>/dev/null | awk '{print $4; exit}'); else vpnaddr=; fi; latency=$(ping -n -c 1 -W 1 1.1.1.1 2>/dev/null | awk '/time=/ {match($0, /time=[0-9.]+/); value=substr($0, RSTART, RLENGTH); sub(\"time=\", \"\", value); print value \" ms\"; exit}'); dnsstate='--'; if [ \"$vpnstate\" = \"Connected\" ]; then if [ -n \"$vpnaddr\" ]; then dout=$(dig +time=2 +tries=1 github.com @10.0.0.241 2>/dev/null); dnsst=$(printf '%s\\n' \"$dout\" | awk '/status:/ {print $4; exit}' | tr -d ','); dnsms=$(printf '%s\\n' \"$dout\" | awk '/Query time:/ {print $4; exit}'); if printf '%s\\n' \"$dout\" | grep -q 'ANSWER SECTION'; then dnsstate=\"ok ${dnsms}ms\"; elif [ -n \"$dnsms\" ]; then dnsstate=\"fail ${dnsst:-error}\"; else dnsstate=timeout; fi; else dnsstate=notunnel; fi; fi; vpnext=$(piactl get vpnip 2>/dev/null || echo --); printf '%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n' \"$lan\" \"$lanname\" \"$lanstate\" \"$lanip\" \"$gw\" \"$vpnstate\" \"$vpnregion\" \"$vpnaddr\" \"$latency\" \"$vpndev\" \"$dnsstate\" \"$vpnext\"" ]
        stdout: StdioCollector { onStreamFinished: {
            let lines = text.trim().split("\n");
            root.lanInterface = lines[0] || "--";
            root.ethernetConnection = lines[1] || "Ethernet";
            root.ethernetState = lines[2] || "disconnected";
            root.lanAddress = lines[3] || "--";
            root.gateway = lines[4] || "--";
            root.vpnState = lines[5] || "Disconnected";
            root.vpnRegion = lines[6] || "--";
            root.vpnAddress = lines[7] || "--";
            root.pingLatency = lines[8] || "--";
            root.vpnInterface = lines[9] || "--";
            root.vpnDns = lines[10] || "--";
            root.vpnEgress = (lines[11] && lines[11] !== "Unknown") ? lines[11] : "--";
        }}
        running: true
    }
    Process {
        id: tailscalePoll
        // Three lines: service state, prefs JSON, status JSON (either JSON may be empty).
        command: ["sh", "-c", `systemctl is-active tailscaled 2>/dev/null | head -1
tailscale debug prefs 2>/dev/null | jq -c '{dns: .CorpDNS, operator: (.OperatorUser // "")}' 2>/dev/null || echo
tailscale status --json 2>/dev/null | jq -c '{state: .BackendState, auth: (.AuthURL // ""), host: (.Self.HostName // ""), ip: ((.Self.TailscaleIPs // [])[0] // ""), peers: ([(.Peer // {})[] | {name: .HostName, ip: ((.TailscaleIPs // [])[0] // ""), online: (.Online // false), os: (.OS // "")}] | sort_by([(.online | not), (.name | ascii_downcase)]))}' 2>/dev/null || echo`]
        stdout: StdioCollector { onStreamFinished: {
            let lines = text.split("\n");
            let service = (lines[0] || "").trim();
            let prefs = null, status = null;
            try { prefs = lines[1] ? JSON.parse(lines[1]) : null } catch (e) {}
            try { status = lines[2] ? JSON.parse(lines[2]) : null } catch (e) {}
            root.tsPrefsKnown = prefs !== null;
            root.tsDns = prefs ? prefs.dns === true : false;
            root.tsOperator = prefs ? prefs.operator : "";
            if (service !== "active" || !status) {
                root.tsState = "Off"; root.tsAddress = "--"; root.tsHost = ""; root.tsAuthUrl = ""; root.tsPeers = [];
                return;
            }
            root.tsState = status.state || "Off";
            root.tsAddress = status.ip || "--";
            root.tsHost = status.host;
            root.tsAuthUrl = status.auth;
            root.tsPeers = status.peers;
        }}
        running: true
    }
    Timer {
        id: tailscaleRefresh
        interval: 1500; repeat: false
        onTriggered: if (!tailscalePoll.running) tailscalePoll.running = true
    }
    // Poll fast while the panel is open (to catch logins), slowly otherwise.
    Timer {
        interval: root.networkOpen ? 3000 : 15000; running: true; repeat: true
        onTriggered: if (!tailscalePoll.running) tailscalePoll.running = true
    }
    Process {
        id: workspacePoll
        command: ["sh", "-c", "hyprctl activeworkspace -j 2>/dev/null | sed -n 's/.*\\\"id\\\": *\\([0-9]*\\).*/\\1/p'" ]
        stdout: StdioCollector { onStreamFinished: { let n = Number(text.trim()); if (n > 0) root.activeWorkspace = n } }
        running: true
    }
    Timer {
        interval: 1000; running: true; repeat: true
        onTriggered: root.now = new Date()
    }
    Timer {
        interval: 3000; running: true; repeat: true
        onTriggered: {
            if (!statusPoll.running) statusPoll.running = true;
            if (!quickStatePoll.running) quickStatePoll.running = true;
            if (!inputStatePoll.running) inputStatePoll.running = true;
            if (!bluetoothDevicePoll.running) bluetoothDevicePoll.running = true;
            if (!audioDevicePoll.running) audioDevicePoll.running = true;
        }
    }
    Timer {
        id: statusRefresh
        interval: 750; repeat: false
        onTriggered: {
            if (!statusPoll.running) statusPoll.running = true;
            if (!quickStatePoll.running) quickStatePoll.running = true;
            if (!inputStatePoll.running) inputStatePoll.running = true;
            if (!bluetoothDevicePoll.running) bluetoothDevicePoll.running = true;
            if (!audioDevicePoll.running) audioDevicePoll.running = true;
            if (!networkDetailsPoll.running) networkDetailsPoll.running = true;
            if (!tailscalePoll.running) tailscalePoll.running = true;
        }
    }
    Timer {
        interval: 12000; running: true; repeat: true
        onTriggered: if (!networkDetailsPoll.running) networkDetailsPoll.running = true
    }
    Connections {
        target: Hyprland
        function onFocusedWorkspaceChanged() { if (Hyprland.focusedWorkspace) root.activeWorkspace = Hyprland.focusedWorkspace.id }
        function onActiveToplevelChanged() {
            root.focusedTitle = Hyprland.activeToplevel ? Hyprland.activeToplevel.title : "Desktop";
            let address = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : "desktop";
            if (address === root.lastFocusedWindowAddress) return;
            root.lastFocusedWindowAddress = address;
            root.focusTitleVisible = true;
            focusTitleTimer.restart();
        }
    }
    Timer {
        id: focusTitleTimer
        interval: root.focusTitleDuration
        onTriggered: root.focusTitleVisible = false
    }
    IpcHandler {
        target: "ember"
        function toggleNotifications(): void { root.toggle("notificationsOpen"); }
        function notificationTimes(): string { return notificationState.times; }
        function notificationEpoch(): string { return notificationState.epoch; }
        // Repair a recorded arrival time (ms since epoch) for one notification id.
        function setNotificationTime(id: int, ms: real): void {
            let times = Object.assign({}, root.notificationTimes);
            times[id] = ms;
            notificationState.times = JSON.stringify(times);
        }
        function toggleLauncher(): void {
            root.closePanels();
            root.launcherOpen = !root.launcherOpen;
            root.launcherQuery = "";
            root.launcherIndex = 0;
        }
        function toggleNetwork(): void { root.toggle("networkOpen"); }
        function closePanels(): void { root.closePanels(); }
    }
    ListModel { id: notificationPopups; onCountChanged: Qt.callLater(root.releaseTransients) }

    Timer { id: dismissCommit; interval: 5000; onTriggered: root.commitDismiss() }
    // Everything that arrived before the centre has been open for a moment counts as seen.
    Timer {
        interval: 1500; repeat: true; running: root.notificationsOpen
        onTriggered: notificationState.seenMs = String(Date.now())
    }
    Component.onCompleted: if (notificationState.seenMs === "") notificationState.seenMs = String(Date.now())


    NotificationServer {
        id: notificationServer
        persistenceSupported: true
        actionsSupported: true
        bodyMarkupSupported: true
        // dismiss() is reserved for explicit user closure (Clear and the
        // per-entry button); presentation choices such as DND must never call it.
        onNotification: notification => {
            // Deferred for every path, including reload: transients restored
            // without a popup must still expire once restoration finishes.
            Qt.callLater(root.releaseTransients);
            // Reloaded history keeps its arrival time and must not replay popups or chimes.
            if (notification.lastGeneration) {
                root.retainNotification(notification);
                return;
            }
            // Transients stay out of history but are tracked while their popup
            // shows: Quickshell reports an untracked notification as dismissed.
            if (notification.transient) notification.tracked = true;
            else root.retainNotification(notification, Number(notification.hints["x-edge-kvm-posted-ms"]) || Date.now());
            // DND only suppresses presentation, including critical urgency for now.
            if (root.dnd || notification.hints["x-edge-kvm-replay"]) return;
            // The same message already arrived from another source (phone,
            // another machine): it merges into that entry silently.
            if (!notification.transient && root.isRecentDuplicate(notification)) return;
            root.showNotificationPopup(notification);
            if (root.notificationSoundEnabled && !notification.hints["suppress-sound"] && !notificationChime.running)
                notificationChime.running = true;
        }
    }

    EdgeNotificationBridge {
        id: edgeNotificationBridge
        server: notificationServer
        state: notificationState
        timestamps: root.notificationTimes
        socketPath: "/home/tera/.local/state/edge-kvm/notifications/bridge.sock"
        onEntryClosed: id => {
            root.removeNotificationPopup(id);
            if (root.notificationTimes[id] === undefined) return;
            let times = Object.assign({}, root.notificationTimes);
            delete times[id];
            notificationState.times = JSON.stringify(times);
        }
    }

    component EmberButton: Rectangle {
        id: button
        property string glyph: ""
        property string label: ""
        property color glyphColor: root.rose
        property color labelColor: root.rose
        property int iconSize: 16
        property bool chrome: true
        property bool compact: false
        property bool active: false
        readonly property bool hovered: mouse.containsMouse
        signal pressed()
        width: button.label.length > 0 ? content.implicitWidth + (button.compact ? 6 : 14) : (button.compact ? 18 : 24); height: 24; radius: 0
        color: button.chrome && (mouse.containsMouse || button.active) ? root.surfaceRaised : "transparent"
        border.color: button.chrome && (mouse.containsMouse || button.active) ? root.outline : "transparent"
        RowLayout { id: content; anchors.centerIn: parent; spacing: button.compact ? 2 : 6
            Text { visible: button.glyph.length > 0; text: button.glyph; color: button.glyphColor; font.family: root.iconFont; font.pixelSize: button.iconSize }
            Text { visible: button.label.length > 0; text: button.label; color: button.labelColor; font.family: root.uiFont; font.pixelSize: 12 }
        }
        MouseArea { id: mouse; anchors.fill: parent; hoverEnabled: true; onClicked: button.pressed() }
    }

    component EmberToggle: Rectangle {
        id: toggle
        property string label: ""
        property string detail: ""
        property bool checked: false
        signal toggled(bool value)
        width: parent ? parent.width : implicitWidth; height: 34
        Layout.fillWidth: true; Layout.preferredHeight: 34; Layout.maximumHeight: 34; implicitHeight: 34; radius: 4
        color: toggle.checked ? "#2b0c18" : root.surfaceRaised
        border.color: toggle.checked ? root.outline : "#401020"
        RowLayout { anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 9; spacing: 8
            ColumnLayout { Layout.fillWidth: true; spacing: 1
                Text { text: toggle.label; color: root.rose; font.family: root.uiFont; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                Text { visible: toggle.detail.length > 0; text: toggle.detail; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
            }
            Rectangle { width: 30; height: 16; radius: 8; color: toggle.checked ? root.hot : "#4a2531"
                Rectangle { width: 12; height: 12; radius: 6; anchors.verticalCenter: parent.verticalCenter; x: toggle.checked ? 16 : 2; color: root.rose
                    Behavior on x { NumberAnimation { duration: 120 } }
                }
            }
        }
        MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: toggle.toggled(!toggle.checked) }
    }

    component EmberChoice: Rectangle {
        id: choice
        property string label: ""
        property string detail: ""
        property bool selected: false
        signal chosen()
        width: parent ? parent.width : implicitWidth; height: 32
        Layout.fillWidth: true; Layout.preferredHeight: 32; Layout.maximumHeight: 32; implicitHeight: 32; radius: 4
        color: choice.selected ? "#2b0c18" : root.surfaceRaised
        border.color: choice.selected ? root.hot : "#401020"
        RowLayout { anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 8
            ColumnLayout { Layout.fillWidth: true; spacing: 1
                Text { text: choice.label; color: root.rose; font.family: root.uiFont; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                Text { text: choice.detail; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
            }
            Text { text: choice.selected ? "󰄬" : "󰄱"; color: choice.selected ? root.hot : root.muted; font.family: root.iconFont; font.pixelSize: 15 }
        }
        MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: choice.chosen() }
    }

    component LauncherEntry: Rectangle {
        id: entry
        property var app
        property int entryIndex: 0
        width: launcherCard.width - 20; height: 40; radius: 2
        color: root.launcherIndex === entry.entryIndex ? root.surfaceRaised : (entryMouse.containsMouse ? "#210c0610" : "transparent")
        RowLayout { anchors.fill: parent; anchors.leftMargin: 7; anchors.rightMargin: 7; spacing: 8
            IconImage { source: Quickshell.iconPath(entry.app.icon); width: 22; height: 22 }
            ColumnLayout { Layout.fillWidth: true; spacing: 1
                Text { text: entry.app.name; color: root.rose; font.family: root.uiFont; font.pixelSize: 13; elide: Text.ElideRight; Layout.fillWidth: true }
                Text { text: entry.app.genericName || entry.app.comment; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
            }
        }
        MouseArea { id: entryMouse; anchors.fill: parent; hoverEnabled: true; onClicked: root.launchApp(entry.app) }
    }

    PanelWindow {
        id: bar
        screen: Quickshell.screens.find(s => s.name === "DP-1")
        anchors { top: true; bottom: true; left: true }
        exclusiveZone: root.barWidth
        implicitWidth: root.barWidth
        color: root.ink
        Rectangle {
            anchors.fill: parent; radius: 0; color: root.ink
            // Empty parts of the bar count as an outside click.
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.dismissAll() }
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: root.outline }
            Column {
                anchors { top: parent.top; horizontalCenter: parent.horizontalCenter; topMargin: 8 }
                spacing: 1
                Repeater { model: root.workspaceIds
                    delegate: Rectangle {
                        required property int modelData
                        width: root.barWidth; height: 34; radius: 0
                        color: root.activeWorkspace === modelData ? "#7a0c23" : (workspaceMouse.containsMouse ? root.surfaceRaised : "transparent")
                        Text { anchors.centerIn: parent; text: modelData; color: root.rose; font.family: root.uiFont; font.pixelSize: 11 }
                        Rectangle { visible: root.activeWorkspace === modelData; anchors { top: parent.top; bottom: parent.bottom; right: parent.right } width: 2; color: root.hot }
                        MouseArea { id: workspaceMouse; anchors.fill: parent; hoverEnabled: true; onClicked: { root.dismissAll(); root.run("hyprctl dispatch 'hl.dsp.focus({ workspace = " + modelData + " })'"); } }
                    }
                }
            }
            Rectangle {
                anchors.centerIn: parent; width: root.barWidth; height: 48; color: clockMouse.containsMouse ? root.surfaceRaised : "transparent"
                Column {
                    anchors.centerIn: parent; spacing: -1
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: Qt.formatDateTime(root.now, "HH"); color: root.amber; font.family: root.uiFont; font.bold: true; font.pixelSize: 12 }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: Qt.formatDateTime(root.now, "mm"); color: root.rose; font.family: root.uiFont; font.pixelSize: 11 }
                }
                MouseArea { id: clockMouse; anchors.fill: parent; hoverEnabled: true; onClicked: root.toggle("calendarOpen") }
            }
            Column {
                anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: 6 }
                spacing: 1
                Repeater { model: root.trayShown
                    delegate: EmberTrayIcon { required property int index; item: root.trayShown[index]; width: root.barWidth; shell: root; menuWindow: bar
                        // Middle-click and edit mode move icons, so keep the popout open.
                        onPressed: mouse => { if (!root.trayEditing && mouse.button !== Qt.MiddleButton) root.dismissAll(); }
                    }
                }
                EmberButton {
                    id: nightLight
                    width: root.barWidth
                    height: 28
                    // Only shown while hyprsunset's schedule is filtering or
                    // paused; the script reads the times from hyprsunset.conf.
                    visible: stateText === "scheduled" || stateText === "paused"
                    chrome: false
                    compact: true
                    iconSize: 16
                    glyph: stateText === "paused" ? "󰏤" : "󰖙"
                    glyphColor: stateText === "scheduled" ? root.amber : root.muted

                    property string stateText: ""
                    // While paused: when the filter comes back, in ms since the epoch.
                    property real resumeAtMs: 0
                    property bool actionFailed: false
                    property bool showHint: false
                    readonly property string resumeText: {
                        if (!resumeAtMs) return "";
                        const at = new Date(resumeAtMs);
                        const day = at.toDateString() === root.now.toDateString() ? "" : " tomorrow";
                        return Qt.formatDateTime(at, "HH:mm") + day;
                    }
                    readonly property string hint: {
                        if (actionFailed) return "Could not change Night Light";
                        if (stateText === "paused") return "Paused Until " + Qt.formatDateTime(new Date(resumeAtMs), "HH:mm");
                        if (stateText === "scheduled") return "Pause for 1 Hour";
                        return "Night Light unavailable";
                    }

                    Accessible.role: Accessible.Button
                    Accessible.name: hint
                    Accessible.onPressAction: togglePause()
                    onPressed: togglePause()
                    onHoveredChanged: {
                        if (hovered) hintDelay.restart();
                        else {
                            hintDelay.stop();
                            showHint = false;
                        }
                    }

                    function togglePause() {
                        root.dismissAll();
                        change(["toggle"]);
                    }

                    // From the right-click menu: pause for this many hours, or
                    // resume with 0.
                    function pauseFor(hours) {
                        root.nightLightMenuOpen = false;
                        change(hours > 0 ? ["pause", String(hours * 3600)] : ["resume"]);
                    }

                    function change(args) {
                        if (nightLightCommand.running || stateText === "" || stateText === "unavailable") return;
                        actionFailed = false;
                        runAction(...args);
                    }

                    function runAction(...args) {
                        if (!nightLightCommand.running)
                            nightLightCommand.exec(["sh", Quickshell.shellPath("hyprsunset-pause.sh"), ...args]);
                    }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton
                        onClicked: {
                            nightLight.showHint = false;
                            root.toggle("nightLightMenuOpen");
                        }
                    }

                    Process {
                        id: nightLightCommand
                        stdout: StdioCollector {
                            onStreamFinished: {
                                // "<state>", or "paused <resume time in Unix seconds>".
                                const parts = text.trim().split(/\s+/);
                                if (parts[0] === "") return;
                                nightLight.stateText = parts[0];
                                nightLight.resumeAtMs = parts[0] === "paused" ? Number(parts[1]) * 1000 || 0 : 0;
                            }
                        }
                        onExited: (exitCode, exitStatus) => {
                            if (exitCode !== 0 || exitStatus !== 0) nightLight.actionFailed = true;
                        }
                    }
                    Timer {
                        interval: 10000
                        running: true
                        repeat: true
                        triggeredOnStart: true
                        onTriggered: nightLight.runAction("status")
                    }
                    Timer {
                        id: hintDelay
                        interval: 400
                        onTriggered: if (!root.nightLightMenuOpen) nightLight.showHint = true
                    }
                    PopupWindow {
                        anchor.item: nightLight
                        anchor.edges: Edges.Right | Edges.Bottom
                        anchor.gravity: Edges.Right | Edges.Top
                        anchor.margins.right: -4
                        visible: root.nightLightMenuOpen && nightLight.visible
                        implicitWidth: nightLightMenu.implicitWidth + 16
                        implicitHeight: nightLightMenu.implicitHeight + 16
                        color: root.surface
                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.color: root.outline
                            Column {
                                id: nightLightMenu
                                anchors { left: parent.left; top: parent.top; margins: 8 }
                                spacing: 4
                                Text {
                                    text: nightLight.stateText === "paused"
                                        ? "Paused" + (nightLight.resumeText ? " until " + nightLight.resumeText : "")
                                        : "Night Light on"
                                    color: root.muted
                                    font.family: root.uiFont
                                    font.pixelSize: 10
                                    bottomPadding: 2
                                }
                                Repeater {
                                    model: [1, 4, 12]
                                    delegate: EmberButton {
                                        required property int modelData
                                        width: 140
                                        glyph: "󰏤"
                                        iconSize: 12
                                        label: "Pause " + modelData + (modelData === 1 ? " hour" : " hours")
                                        onPressed: nightLight.pauseFor(modelData)
                                    }
                                }
                                EmberButton {
                                    visible: nightLight.stateText === "paused"
                                    width: 140
                                    glyph: "󰖙"
                                    glyphColor: root.amber
                                    iconSize: 12
                                    label: "Resume now"
                                    onPressed: nightLight.pauseFor(0)
                                }
                            }
                        }
                    }
                    PopupWindow {
                        anchor.item: nightLight
                        anchor.edges: Edges.Right
                        anchor.gravity: Edges.Right
                        anchor.margins.right: 4
                        mask: Region {}
                        visible: nightLight.showHint
                        implicitWidth: nightLightHint.implicitWidth + 18
                        implicitHeight: nightLightHint.implicitHeight + 12
                        color: root.surfaceRaised
                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.color: root.outline
                            Text {
                                id: nightLightHint
                                anchors.centerIn: parent
                                text: nightLight.hint
                                color: root.rose
                                font.family: root.uiFont
                                font.pixelSize: 12
                            }
                        }
                    }
                }
                EmberButton {
                    id: trayOverflowButton
                    width: root.barWidth
                    height: 22
                    chrome: false
                    compact: true
                    iconSize: 14
                    glyph: root.trayOverflowOpen ? "󰅁" : "󰅂"
                    glyphColor: root.trayOverflowOpen ? root.rose : root.muted
                    active: root.trayOverflowOpen
                    onPressed: root.toggle("trayOverflowOpen")

                    PopupWindow {
                        id: trayOverflow
                        anchor.item: trayOverflowButton
                        anchor.edges: Edges.Right | Edges.Bottom
                        anchor.gravity: Edges.Right | Edges.Top
                        anchor.margins.right: -4
                        visible: root.trayOverflowOpen
                        implicitWidth: Math.max(trayGrid.visible ? trayGrid.implicitWidth : 0, trayOverflowHint.visible ? trayOverflowHint.implicitWidth : 0, trayEditButton.width) + 16
                        implicitHeight: trayOverflowColumn.implicitHeight + 16
                        color: root.surface
                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.color: root.outline
                            Column {
                                id: trayOverflowColumn
                                anchors { left: parent.left; top: parent.top; margins: 8 }
                                spacing: 6
                                Grid {
                                    id: trayGrid
                                    visible: root.trayHidden.length > 0
                                    columns: Math.min(4, Math.max(1, root.trayHidden.length))
                                    spacing: 0
                                    Repeater { model: root.trayHidden
                                        delegate: EmberTrayIcon { required property int index; item: root.trayHidden[index]; width: 32; height: 30; shell: root; menuWindow: trayOverflow }
                                    }
                                }
                                Text {
                                    id: trayOverflowHint
                                    text: root.trayEditing
                                        ? "Click icons here or in\nthe bar to move them"
                                        : (root.trayHidden.length > 0 ? "" : "No hidden icons")
                                    visible: text.length > 0
                                    color: root.trayEditing ? root.rose : root.muted
                                    font.family: root.uiFont
                                    font.pixelSize: 10
                                }
                                EmberButton {
                                    id: trayEditButton
                                    glyph: root.trayEditing ? "󰄬" : "󰏫"
                                    label: root.trayEditing ? "Done" : "Edit"
                                    iconSize: 12
                                    compact: true
                                    active: root.trayEditing
                                    onPressed: root.trayEditing = !root.trayEditing
                                }
                            }
                        }
                    }
                }
                Item { width: root.barWidth; height: 7
                    Rectangle { width: 20; height: 1; color: root.outline; anchors.centerIn: parent }
                }
                EmberButton { width: root.barWidth; height: 32; glyph: root.ethernetIcon(); glyphColor: root.ethernetState === "connected" ? root.rose : root.muted; iconSize: 15; chrome: false; compact: true; onPressed: root.toggle("networkOpen") }
                EmberButton { width: root.barWidth; height: 32; glyph: "󰂯"; glyphColor: root.bluetooth === "Bluetooth on" ? root.rose : root.muted; iconSize: 14; chrome: false; compact: true; onPressed: root.toggle("bluetoothOpen") }
                EmberButton { width: root.barWidth; height: 32; glyph: root.volumeIcon(); glyphColor: root.rose; iconSize: 14; chrome: false; compact: true; onPressed: root.toggle("audioOpen") }
                EmberButton {
                    id: bellButton
                    readonly property int count: root.notificationCount
                    width: root.barWidth; height: 34
                    glyph: root.dnd ? "󰂛" : "󰂚"; glyphColor: root.muted; iconSize: 18
                    chrome: false; compact: true
                    onPressed: root.toggle("notificationsOpen")
                    // Count badge on the bell's top-right corner.
                    Rectangle {
                        visible: bellButton.count > 0
                        x: Math.min(parent.width - width - 2, parent.width / 2 + 2)
                        y: 4
                        height: 13
                        width: Math.max(height, bellBadgeText.implicitWidth + 6)
                        radius: height / 2
                        color: root.hot
                        Text {
                            id: bellBadgeText
                            anchors.centerIn: parent
                            text: bellButton.count > 99 ? "99+" : bellButton.count
                            color: root.ink
                            font.family: root.uiFont
                            font.bold: true
                            font.pixelSize: 9
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: focusTitleOverlay
        // Keep the click-through surface mapped. Mapping/unmapping a layer
        // makes Hyprland refocus the window under the cursor, even on another
        // monitor; fade only the text so fullscreen apps retain focus.
        visible: true
        screen: bar.screen
        anchors { top: true; left: true }
        margins { left: root.barWidth + 4; top: 4 }
        implicitWidth: Math.min(900, screen ? screen.width - root.barWidth - 14 : 900)
        implicitHeight: 44
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        focusable: false
        mask: Region {}
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.namespace: "ember-focused-window"

        Column {
            id: focusTitleText
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
            opacity: root.focusTitleVisible ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: root.focusTitleVisible ? 150 : 300 } }
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: root.ink
                shadowOpacity: 1
                shadowBlur: 0.35
                shadowVerticalOffset: 1
                blurMax: 6
            }
            Text {
                width: parent.width
                text: Hyprland.activeToplevel ? Hyprland.activeToplevel.title || "Untitled window" : "Desktop"
                textFormat: Text.PlainText
                style: Text.Outline
                styleColor: root.ink
                color: root.rose
                font.family: root.uiFont
                font.pixelSize: 18
                font.bold: true
                wrapMode: Text.NoWrap
                maximumLineCount: 1
                elide: Text.ElideRight
            }
        }
    }

    PanelWindow {
        id: notificationOverlay
        visible: true
        screen: bar.screen
        anchors { bottom: true; left: true }
        margins { left: root.barWidth + root.panelGap; bottom: 20 }
        implicitWidth: Math.min(620, screen ? screen.width - root.barWidth - root.panelGap - 20 : 620)
        // Resizing a mapped layer also triggers compositor refocusing. Keep
        // its transparent bounds fixed while the notification stack changes.
        implicitHeight: Math.min(800, screen ? screen.height - 40 : 800)
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        focusable: false
        // An empty input region makes even the text itself click-through.
        mask: Region {}
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.namespace: "ember-notification-popups"

        Column {
            id: popupStack
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
            spacing: 24
            Repeater {
                model: notificationPopups
                delegate: Item {
                    id: popup
                    required property int notificationId
                    required property string appLabel
                    required property string headline
                    required property string message
                    width: popupStack.width
                    implicitHeight: popupText.implicitHeight
                    opacity: 0

                    Column {
                        id: popupText
                        width: parent.width
                        spacing: 6
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            shadowEnabled: true
                            shadowColor: root.ink
                            shadowOpacity: 1
                            shadowBlur: 0.35
                            shadowVerticalOffset: 1
                            blurMax: 6
                        }
                        Text {
                            width: parent.width
                            text: popup.appLabel.toUpperCase()
                            textFormat: Text.PlainText
                            style: Text.Outline
                            styleColor: root.ink
                            color: root.hot
                            font.family: root.uiFont
                            font.pixelSize: 14
                            font.bold: true
                            font.letterSpacing: 1
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            visible: text.length > 0
                            text: popup.headline
                            textFormat: Text.PlainText
                            style: Text.Outline
                            styleColor: root.ink
                            color: root.rose
                            font.family: root.uiFont
                            font.pixelSize: 21
                            font.bold: true
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            visible: text.length > 0
                            text: popup.message
                            textFormat: Text.PlainText
                            style: Text.Outline
                            styleColor: root.ink
                            color: root.statusText
                            font.family: root.uiFont
                            font.pixelSize: 20
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }
                    }
                    SequentialAnimation {
                        running: true
                        NumberAnimation { target: popup; property: "opacity"; from: 0; to: 1; duration: 180 }
                        PauseAnimation { duration: root.notificationPopupDuration }
                        NumberAnimation { target: popup; property: "opacity"; to: 0; duration: root.notificationPopupFade }
                        ScriptAction { script: root.removeNotificationPopup(popup.notificationId) }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: launcher
        visible: root.launcherOpen
        screen: bar.screen
        anchors { top: true; bottom: true; left: true; right: true }
        exclusiveZone: 0
        focusable: true
        color: "transparent"
        MouseArea { anchors.fill: parent; onClicked: { root.launcherOpen = false; root.launcherQuery = "" } }
        Rectangle {
            id: launcherCard
            // The card keeps the size/placement of the compact (search + top
            // entries) card, centered on screen; overflow results extend
            // downward from it and scroll, stopping short of the screen edge.
            // Card height and list height derive from one shared listHeight so
            // the layout never has leftover space to smear into gaps.
            readonly property int baseHeight: 58 + launcherTopCount * 40
            readonly property int topY: Math.max(0, (launcher.screen.height - baseHeight) / 2)
            readonly property int listHeight: launcherRest.length === 0 ? 0
                : Math.min(launcherRest.length * 40, Math.max(0, launcher.screen.height - 48 - topY - baseHeight - 23))
            width: 460
            height: baseHeight + (listHeight > 0 ? 23 + listHeight : 0)
            anchors.horizontalCenter: parent.horizontalCenter
            y: topY
            radius: 5
            // Padding and the divider must not fall through to the closing click.
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
            color: "#f00e0207"
            border.color: root.outline
            border.width: 1
            ColumnLayout { anchors.fill: parent; anchors.margins: 10; spacing: 4
                TextInput {
                    id: launcherInput
                    Layout.fillWidth: true; Layout.preferredHeight: 32
                    focus: root.launcherOpen
                    color: root.rose; font.family: root.uiFont; font.pixelSize: 16
                    clip: true
                    text: root.launcherQuery
                    onTextChanged: { root.launcherQuery = text; root.launcherIndex = 0; launcherList.positionViewAtBeginning() }
                    Keys.onEscapePressed: { root.launcherOpen = false; root.launcherQuery = "" }
                    Keys.onDownPressed: launcherList.reveal(root.launcherIndex = Math.min(root.launcherApps.length - 1, root.launcherIndex + 1))
                    Keys.onUpPressed: launcherList.reveal(root.launcherIndex = Math.max(0, root.launcherIndex - 1))
                    Keys.onReturnPressed: { if (root.launcherApps.length > 0) root.launchApp(root.launcherApps[root.launcherIndex]) }
                    Text { visible: !launcherInput.text; anchors.verticalCenter: parent.verticalCenter; text: "Search applications…"; color: root.muted; font.family: root.uiFont; font.pixelSize: 16 }
                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.hot }
                }
                Repeater { model: root.launcherTop
                    delegate: LauncherEntry { app: modelData; entryIndex: index }
                }
                Item { visible: launcherRest.length > 0; Layout.fillWidth: true; Layout.preferredHeight: 17; Layout.maximumHeight: 17
                    Rectangle { width: 24; height: 1; color: root.outline; anchors.centerIn: parent }
                }
                ListView {
                    id: launcherList
                    Layout.fillWidth: true
                    Layout.preferredHeight: launcherCard.listHeight
                    Layout.maximumHeight: launcherCard.listHeight
                    Layout.alignment: Qt.AlignTop
                    model: root.launcherRest
                    clip: true; spacing: 0
                    boundsBehavior: Flickable.StopAtBounds
                    snapMode: ListView.SnapToItem
                    // Scroll only as far as needed to show a keyboard selection; hover never scrolls.
                    function reveal(i) { if (i >= root.launcherTopCount) positionViewAtIndex(i - root.launcherTopCount, ListView.Contain) }
                    delegate: LauncherEntry { app: modelData; entryIndex: index + root.launcherTopCount }
                }
            }
        }
    }

    PanelWindow {
        WlrLayershell.layer: WlrLayer.Overlay
        visible: root.controlOpen; screen: bar.screen; anchors { top: true; left: true }
        margins { left: root.panelLeft } exclusiveZone: 0; focusable: false; implicitWidth: 360; implicitHeight: 400; color: "transparent"
        Rectangle { anchors.fill: parent; radius: 8; color: "#f018040a"; border.color: root.outline; border.width: 1
            ColumnLayout { anchors.fill: parent; anchors.margins: 18; spacing: 14
                Text { text: "CONTROL CENTRE"; color: root.hot; font.family: root.uiFont; font.bold: true; font.pixelSize: 13 }
                Text { text: Qt.formatDateTime(root.now, "dddd, d MMMM"); color: root.rose; font.family: root.uiFont; font.pixelSize: 20 }
                Rectangle { Layout.fillWidth: true; height: 1; color: root.outline }
                Text { text: "󰕾  " + root.volume; color: root.rose; font.family: root.iconFont; font.pixelSize: 17 }
                RowLayout { Layout.fillWidth: true; EmberButton { glyph: "−"; onPressed: root.run("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-") } EmberButton { glyph: "󰕾"; label: "Audio settings"; Layout.fillWidth: true; onPressed: root.launch("pavucontrol") } EmberButton { glyph: "+"; onPressed: root.run("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+") } }
                Rectangle { Layout.fillWidth: true; height: 1; color: root.outline }
                Text { text: root.ethernetIcon() + "  " + root.ethernetConnection; color: root.rose; font.family: root.iconFont; font.pixelSize: 17 }
                EmberButton { glyph: "󰈀"; label: "Wired network settings"; Layout.fillWidth: true; onPressed: root.launch("nm-connection-editor 2>/dev/null || kitty -e nmtui") }
                EmberButton { glyph: "󰂯"; label: root.bluetooth; Layout.fillWidth: true; onPressed: root.launch("blueman-manager") }
                Rectangle { Layout.fillWidth: true; height: 1; color: root.outline }
                Item { Layout.fillHeight: true }
                EmberButton { glyph: root.dnd ? "󰂛" : "󰂚"; label: root.dnd ? "Do not disturb: on" : "Do not disturb: off"; active: root.dnd; Layout.fillWidth: true; onPressed: root.dnd = !root.dnd }
            }
        }
    }

    // One transparent catcher per screen closes whatever is open on an outside
    // click. Top layer: panels sit above it on the Overlay layer, and the
    // bar's popouts are popups, which Hyprland puts above every layer. It
    // respects the bar's exclusive zone, so the bar stays clickable. Separate
    // from the panels so pinning never resizes one; Hyprland's layer animation
    // would stretch its background across the screen.
    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            // The launcher is full-screen and handles clicks on its own screen.
            visible: root.dismissableOpen || (root.launcherOpen && modelData !== bar.screen)
            anchors { top: true; bottom: true; left: true; right: true }
            exclusiveZone: 0; focusable: false; color: "transparent"
            WlrLayershell.namespace: "ember-click-catcher"
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.dismissAll() }
        }
    }

    PanelWindow {
        // Fixed-width panel; pinned or not, it floats over the leftmost tiled
        // column without reserving space. On the Overlay layer so it always
        // stacks above the click catcher (Top layer).
        WlrLayershell.layer: WlrLayer.Overlay
        visible: root.notificationsOpen; screen: bar.screen; anchors { top: true; bottom: true; left: true }
        implicitWidth: root.hyprGap + root.notificationPanelWidth
        exclusiveZone: 0; focusable: false; color: "transparent"
        Rectangle { anchors { top: parent.top; bottom: parent.bottom; left: parent.left; leftMargin: root.hyprGap } width: root.notificationPanelWidth; z: 1; radius: 4; color: "#f00e0207"; border.width: 0
            ColumnLayout { anchors.fill: parent; anchors.margins: 14; spacing: 10
                RowLayout { Layout.fillWidth: true; spacing: 4
                    Text { text: "NOTIFICATIONS"; color: root.hot; font.bold: true; font.family: root.uiFont; font.pixelSize: 13; Layout.fillWidth: true }
                    EmberButton { glyph: root.dnd ? "󰂛" : "󰂚"; glyphColor: root.dnd ? root.hot : root.rose; active: root.dnd; onPressed: root.dnd = !root.dnd }
                    EmberButton { glyph: root.notificationsPinned ? "󰐃" : "󰐄"; glyphColor: root.notificationsPinned ? root.hot : root.rose; active: root.notificationsPinned; onPressed: root.notificationsPinned = !root.notificationsPinned }
                    EmberButton { glyph: "󰎟"; label: "Clear"; onPressed: root.queueDismiss(root.visibleNotificationHistory) }
                }
                Rectangle { Layout.fillWidth: true; height: 1; color: root.outline }
                ListView {
                    id: notificationList
                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 7
                    // Newest first, with duplicate copies merged and busy apps grouped
                    // (see notificationRows). ScriptModel matches rows by key, so
                    // dismissing one entry removes just that row instead of resetting
                    // the view (and scroll position) to the top.
                    model: ScriptModel { objectProp: "key"; values: root.notificationRows }
                    delegate: Item {
                        id: notificationRow
                        // A row from root.notificationRows: an entry or a group header.
                        required property var modelData
                        property bool expanded: false
                        readonly property bool isGroup: modelData.kind === "group"
                        readonly property bool nested: !!modelData.nested
                        readonly property var group: isGroup ? root.notificationClusters.groups[modelData.group] || null : null
                        readonly property var entry: isGroup ? null : root.notificationClusters.entries[modelData.id] || null
                        // The notification the card shows; a group shows its newest.
                        readonly property var n: entry ? entry.n : group ? group.newest : null
                        // What the entry card binds to; a blank stand-in while a row is
                        // being removed keeps its bindings from reading a missing object.
                        readonly property var card: n || ({ id: -1, appName: "", summary: "", body: "", actions: [], hints: ({}) })
                        // Every notification a dismiss on this row closes, copies included.
                        readonly property var copies: entry ? entry.copies : group ? group.copies : []
                        readonly property bool critical: isGroup ? copies.some(c => c.urgency === NotificationUrgency.Critical) : !!n && n.urgency === NotificationUrgency.Critical
                        readonly property bool unread: copies.some(c => (root.notificationTimes[c.id] || 0) > root.notificationsSeenMs)
                        readonly property var sources: entry ? entry.sources : group ? group.sources : []
                        // Merged copies list every source; a single copy keeps the old
                        // rule of naming only other machines.
                        readonly property string source: sources.length > 1 ? sources.join(" · ") : isGroup ? sources.join("") : root.notificationSourceName(n)
                        width: notificationList.width
                        implicitHeight: n ? (isGroup ? groupBody.implicitHeight : notificationBody.implicitHeight) + 20 : 0
                        // Group header: app, sources, count and the newest summary.
                        // Click toggles the group; right click dismisses all of it.
                        Rectangle {
                            id: groupCard
                            visible: notificationRow.isGroup && !!notificationRow.n
                            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: notificationDismissTile.left; rightMargin: 3 } radius: 4
                            readonly property bool open: notificationRow.isGroup && !!root.expandedNotificationGroups[notificationRow.modelData.group]
                            color: groupMouse.containsMouse ? "#2f0915" : root.surfaceRaised
                            border.color: notificationRow.critical || groupMouse.containsMouse || groupCard.open ? root.ember : "#5e0e22"
                            MouseArea {
                                id: groupMouse
                                anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton) root.queueDismiss(notificationRow.copies);
                                    else root.toggleNotificationGroup(notificationRow.modelData.group);
                                }
                            }
                            Rectangle { visible: notificationRow.critical; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: 3; radius: 2; color: root.ember }
                            Rectangle { visible: notificationRow.unread && !notificationRow.critical; anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: 10; bottomMargin: 10 } width: 2; radius: 1; color: root.hot }
                            RowLayout { id: groupBody; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 } spacing: 9
                                Item {
                                    readonly property string iconSource: notificationRow.isGroup && notificationRow.n ? root.notificationIconSource(notificationRow.n) : ""
                                    implicitWidth: 28; implicitHeight: 28
                                    IconImage { anchors.fill: parent; visible: parent.iconSource !== ""; source: parent.iconSource }
                                    Rectangle { anchors.fill: parent; visible: parent.iconSource === ""; radius: 4; color: "#3a0a1a"; border.color: root.outline
                                        Text { anchors.centerIn: parent; text: "󰂚"; color: root.ember; font.pixelSize: 16 }
                                    }
                                }
                                ColumnLayout { Layout.fillWidth: true; spacing: 3
                                    RowLayout { Layout.fillWidth: true; spacing: 6
                                        Text { text: notificationRow.isGroup && notificationRow.n ? root.notificationAppName({ appName: root.notificationBaseAppName(notificationRow.n) }) : ""; textFormat: Text.PlainText; color: root.rose; font.family: root.uiFont; font.bold: true; font.pixelSize: 12; elide: Text.ElideRight; Layout.maximumWidth: 180 }
                                        Text { text: notificationRow.source !== "" ? "· " + notificationRow.source : ""; textFormat: Text.PlainText; color: root.statusText; opacity: 0.7; font.family: root.uiFont; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
                                        Rectangle { color: notificationRow.unread ? root.hot : "#3a0a1a"; radius: height / 2; implicitWidth: Math.max(implicitHeight, groupCount.implicitWidth + 10); implicitHeight: groupCount.implicitHeight + 4
                                            Text { id: groupCount; anchors.centerIn: parent; text: notificationRow.group ? notificationRow.group.members.length : ""; color: notificationRow.unread ? root.ink : root.rose; font.family: root.uiFont; font.bold: true; font.pixelSize: 10 }
                                        }
                                        Text { text: groupCard.open ? "▴" : "▾"; color: groupMouse.containsMouse ? root.hot : root.statusText; font.pixelSize: 11 }
                                    }
                                    Text { text: notificationRow.isGroup && notificationRow.n ? notificationRow.n.summary || notificationRow.n.body : ""; textFormat: Text.PlainText; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true; elide: Text.ElideRight; maximumLineCount: 1 }
                                }
                            }
                        }
                        // Entries inside an open group sit indented under its header.
                        Rectangle { visible: notificationRow.nested; anchors { left: parent.left; leftMargin: 5; top: parent.top; bottom: parent.bottom } width: 2; radius: 1; color: root.outline }
                        Rectangle { id: notificationCard; visible: !notificationRow.isGroup && !!notificationRow.n; anchors { left: parent.left; leftMargin: notificationRow.nested ? 14 : 0; top: parent.top; bottom: parent.bottom; right: notificationDismissTile.left; rightMargin: 3 } radius: 4
                        color: cardMouse.containsMouse ? "#2f0915" : root.surfaceRaised
                        border.color: notificationRow.critical || cardMouse.containsMouse ? root.ember : "#5e0e22"
                        // Left click runs the app's default action; right click dismisses
                        // everything from the same app and machine (undoable).
                        MouseArea {
                            id: cardMouse
                            anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: root.hasDefaultAction(notificationRow.card) ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: mouse => {
                                const n = notificationRow.card;
                                if (mouse.button === Qt.RightButton) {
                                    let list = [];
                                    const entries = root.notificationClusters.entries;
                                    for (const id in entries)
                                        if (root.sameNotificationSource(entries[id].n, n)) list = list.concat(entries[id].copies);
                                    root.queueDismiss(list);
                                } else
                                    root.invokeDefaultAction(n);
                            }
                        }
                        Rectangle { visible: notificationRow.critical; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: 3; radius: 2; color: root.ember }
                        Rectangle { visible: notificationRow.unread && !notificationRow.critical; anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: 10; bottomMargin: 10 } width: 2; radius: 1; color: root.hot }
                        RowLayout { id: notificationBody; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 } spacing: 9
                            Item {
                                readonly property string iconSource: root.notificationIconSource(notificationRow.card)
                                implicitWidth: 28; implicitHeight: 28
                                IconImage { anchors.fill: parent; visible: parent.iconSource !== ""; source: parent.iconSource }
                                Rectangle { anchors.fill: parent; visible: parent.iconSource === ""; radius: 4; color: "#3a0a1a"; border.color: root.outline
                                    Text { anchors.centerIn: parent; text: "󰂚"; color: root.ember; font.pixelSize: 16 }
                                }
                            }
                            ColumnLayout { Layout.fillWidth: true; spacing: 3
                                RowLayout { Layout.fillWidth: true; spacing: 6
                                    Text { text: root.notificationAppName(notificationRow.card); textFormat: Text.PlainText; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; elide: Text.ElideRight; Layout.maximumWidth: implicitWidth; Layout.fillWidth: true }
                                    Text { visible: notificationRow.source !== ""; text: "· " + notificationRow.source; textFormat: Text.PlainText; color: root.statusText; opacity: 0.7; font.family: root.uiFont; font.pixelSize: 10 }
                                    Item { Layout.fillWidth: true }
                                    Rectangle { visible: notificationRow.critical; color: root.ember; radius: 2; implicitWidth: criticalLabel.implicitWidth + 10; implicitHeight: criticalLabel.implicitHeight + 2
                                        Text { id: criticalLabel; anchors.centerIn: parent; text: "CRITICAL"; color: "white"; font.family: root.uiFont; font.bold: true; font.pixelSize: 9 }
                                    }
                                    Text { text: root.notificationTimestamp(notificationRow.card && notificationRow.card.hints ? root.notificationTimes[notificationRow.card.id] || Number(notificationRow.card.hints["x-edge-kvm-posted-ms"]) || 0 : 0); color: root.statusText; font.family: root.uiFont; font.pixelSize: 9 }
                                }
                                Text { text: notificationRow.card.summary; textFormat: Text.PlainText; color: root.rose; font.family: root.uiFont; font.bold: true; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                Text {
                                    id: notificationBodyText
                                    visible: notificationRow.card.body.length > 0
                                    text: root.notificationBodyMarkup(notificationRow.card.body)
                                    textFormat: Text.StyledText; linkColor: root.hot
                                    color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    maximumLineCount: notificationRow.expanded ? 1000 : 4; elide: Text.ElideRight
                                    onLinkActivated: link => Qt.openUrlExternally(link)
                                    HoverHandler { cursorShape: notificationBodyText.hoveredLink ? Qt.PointingHandCursor : undefined }
                                }
                                Text {
                                    visible: notificationBodyText.truncated || notificationRow.expanded
                                    text: notificationRow.expanded ? "Show less ▴" : "Show more ▾"
                                    color: moreMouse.containsMouse ? root.hot : root.statusText; font.family: root.uiFont; font.pixelSize: 10
                                    MouseArea { id: moreMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: notificationRow.expanded = !notificationRow.expanded }
                                }
                                Flow {
                                    Layout.fillWidth: true; Layout.topMargin: 3; spacing: 5
                                    visible: actionRepeater.count > 0
                                    Repeater {
                                        id: actionRepeater
                                        model: [...notificationRow.card.actions].filter(a => a.identifier !== "default" && a.text)
                                        delegate: Rectangle {
                                            required property var modelData
                                            implicitWidth: actionText.implicitWidth + 16; implicitHeight: 20; radius: 2
                                            color: "#1c050c"; border.color: actionMouse.containsMouse ? root.hot : root.outline
                                            Text { id: actionText; anchors.centerIn: parent; text: parent.modelData.text; textFormat: Text.PlainText; color: actionMouse.containsMouse ? root.hot : root.rose; font.family: root.uiFont; font.pixelSize: 10 }
                                            MouseArea { id: actionMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: parent.modelData.invoke() }
                                        }
                                    }
                                }
                            }
                        }
                        }
                        // Full-height dismiss tile beside the card, split off by a small gap of
                        // panel background. Its fixed column lets repeated clicks on one spot
                        // keep dismissing the next card as it moves up.
                        Rectangle { id: notificationDismissTile; width: 30; anchors { top: parent.top; bottom: parent.bottom; right: parent.right } radius: 4
                            color: root.surfaceRaised; border.color: "#5e0e22"
                            EmberButton { glyph: "󰅖"; compact: true; anchors { fill: parent; margins: 1 } onPressed: root.queueDismiss(notificationRow.copies) }
                        }
                    }
                    Text { anchors.centerIn: parent; visible: notificationList.count === 0; text: "Nothing to see here"; color: root.muted; font.family: root.uiFont; font.pixelSize: 13 }
                }
                // Undo lives in its own row so it never covers the dismiss column.
                Rectangle {
                    Layout.fillWidth: true; implicitHeight: 34; radius: 4; clip: true
                    visible: root.pendingDismissIds.length > 0
                    color: "#3a0a1a"; border.color: root.ember
                    RowLayout { anchors { fill: parent; leftMargin: 10; rightMargin: 6 } spacing: 8
                        Text { text: "Dismissed " + root.pendingDismissIds.length; color: root.rose; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                        EmberButton { label: "Undo"; labelColor: root.hot; onPressed: root.undoDismiss() }
                    }
                    Rectangle {
                        id: undoProgress
                        anchors { left: parent.left; bottom: parent.bottom } height: 2; color: root.hot
                        width: parent.width
                        NumberAnimation on width { id: undoProgressAnim; from: undoProgress.parent.width; to: 0; duration: dismissCommit.interval; running: false }
                    }
                    Connections {
                        target: root
                        function onPendingDismissIdsChanged() { if (root.pendingDismissIds.length > 0) undoProgressAnim.restart(); }
                    }
                }
            }
        }
    }

    PanelWindow {
        WlrLayershell.layer: WlrLayer.Overlay
        visible: root.audioOpen; screen: bar.screen; anchors { top: true; bottom: true; left: true }
        margins { left: root.panelLeft } exclusiveZone: 0; focusable: false; implicitWidth: 360; color: "transparent"
        Rectangle { anchors.fill: parent; radius: 0; color: "#f00e0207"; border.color: "transparent"
            Flickable { anchors.fill: parent; anchors.margins: 14; clip: true; contentWidth: width; contentHeight: audioContent.height
                Column {
                    id: audioContent
                    width: parent.width
                    spacing: 7
                    Text { width: parent.width; height: 16; text: "AUDIO"; color: root.hot; font.family: root.uiFont; font.bold: true; font.pixelSize: 12 }
                    Text { width: parent.width; height: 20; text: root.audioMuted ? "Muted" : "Volume  " + root.volume; color: root.rose; font.family: root.uiFont; font.pixelSize: 15 }
                    Slider { width: parent.width; height: 18; from: 0; to: 100; value: root.volumePercent; onMoved: root.run("wpctl set-volume @DEFAULT_AUDIO_SINK@ " + Math.round(value) + "%") }
                    EmberToggle { label: "Mute output"; detail: root.audioMuted ? "Audio is muted" : "Audio is live"; checked: root.audioMuted; onToggled: function(value) { root.audioMuted = value; root.run("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle") } }
                    Rectangle { width: parent.width; height: 1; color: root.outline }
                    Text { width: parent.width; height: 20; text: root.inputMuted ? "Microphone muted" : "Microphone  " + root.inputVolume; color: root.rose; font.family: root.uiFont; font.pixelSize: 15 }
                    Slider { width: parent.width; height: 18; from: 0; to: 100; value: Number(root.inputVolume.replace("%", "")) || 0; onMoved: root.run("wpctl set-volume @DEFAULT_AUDIO_SOURCE@ " + Math.round(value) + "%") }
                    EmberToggle { label: "Mute microphone"; detail: root.inputMuted ? "Microphone is muted" : "Microphone is live"; checked: root.inputMuted; onToggled: function(value) { root.inputMuted = value; root.run("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle") } }
                    Rectangle { width: parent.width; height: 1; color: root.outline }
                    Text { width: parent.width; height: 14; text: "OUTPUT DEVICE"; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; font.bold: true }
                    Repeater { model: root.audioOutputs
                        delegate: EmberChoice {
                            required property var modelData
                            label: root.shortAudioName(modelData.name)
                            detail: modelData.active ? "Selected output" : "Select output"
                            selected: modelData.active
                            onChosen: root.run("wpctl set-default " + modelData.id)
                        }
                    }
                    Text { width: parent.width; height: 14; text: "MICROPHONE DEVICE"; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; font.bold: true }
                    Repeater { model: root.audioInputs
                        delegate: EmberChoice {
                            required property var modelData
                            label: root.shortAudioName(modelData.name)
                            detail: modelData.active ? "Selected microphone" : "Select microphone"
                            selected: modelData.active
                            onChosen: root.run("wpctl set-default " + modelData.id)
                        }
                    }
                }
            }
        }
    }

    // Click-away catcher for the network panel, same pattern as the
    // notification centre: a separate full-screen surface closes on an
    // outside click, while the panel itself is promoted to the Overlay layer
    // so its own controls stay above the catcher. Excludes the bar so tray
    // icons stay clickable while the panel is open.
    PanelWindow {
        visible: root.networkOpen; screen: bar.screen; anchors { top: true; left: true }
        WlrLayershell.layer: WlrLayer.Overlay
        margins { left: root.panelLeft } exclusiveZone: 0; focusable: false; implicitWidth: 360; implicitHeight: networkColumn.implicitHeight + 28; color: "transparent"
        Rectangle { anchors.fill: parent; radius: 0; color: "#f00e0207"; border.color: "transparent"
            ColumnLayout { id: networkColumn; anchors.fill: parent; anchors.margins: 14; spacing: 8
                RowLayout { Layout.fillWidth: true
                    Text { text: "NETWORK"; color: root.hot; font.family: root.uiFont; font.bold: true; font.pixelSize: 12; Layout.fillWidth: true }
                    // nm-connection-editor when installed; nmtui in a terminal until then.
                    EmberButton { glyph: "󰈀"; label: "Settings"; compact: true; onPressed: root.launch("nm-connection-editor 2>/dev/null || kitty -e nmtui") }
                }
                Text { text: root.ethernetState === "connected" ? root.ethernetConnection : "Ethernet disconnected"; color: root.rose; font.family: root.uiFont; font.pixelSize: 16 }
                Rectangle { Layout.fillWidth: true; height: 1; color: root.outline }
                RowLayout { Layout.fillWidth: true
                    Text { text: "ETHERNET  " + root.lanInterface; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { id: lanAddressText; text: root.lanAddress; color: lanAddressMouse.containsMouse ? root.hot : root.rose; font.family: root.uiFont; font.pixelSize: 11; font.underline: lanAddressMouse.containsMouse
                        MouseArea { id: lanAddressMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.copyToClipboard(root.lanAddress) }
                    }
                }
                RowLayout { Layout.fillWidth: true
                    Text { text: "Gateway"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { id: gatewayText; text: root.gateway; color: gatewayMouse.containsMouse ? root.hot : root.rose; font.family: root.uiFont; font.pixelSize: 11; font.underline: gatewayMouse.containsMouse
                        MouseArea { id: gatewayMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.copyToClipboard(root.gateway) }
                    }
                }
                EmberToggle { label: "Private Internet Access"
                    // Catch the failure mode where piactl says Connected but the
                    // tunnel device never came up (the app GUI lies about this too).
                    detail: root.vpnState === "Connected"
                        ? ((root.vpnInterface === "--" ? "⚠ no tunnel · " : "") + root.vpnRegion + (root.vpnInterface !== "--" ? " · " + root.vpnInterface : ""))
                        : root.vpnState
                    checked: root.vpnState === "Connected"; onToggled: root.run(root.vpnState === "Connected" ? "piactl disconnect" : "piactl connect") }
                RowLayout { Layout.fillWidth: true
                    Text { text: root.vpnInterface !== "--" ? "VPN address · " + root.vpnInterface : "VPN address"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { id: vpnAddressText; text: root.vpnAddress; color: (root.vpnState === "Connected" && root.vpnAddress === "--") ? root.amber : (vpnAddressMouse.containsMouse ? root.hot : root.rose); font.family: root.uiFont; font.pixelSize: 11; font.underline: vpnAddressMouse.containsMouse
                        MouseArea { id: vpnAddressMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.copyToClipboard(root.vpnAddress) }
                    }
                }
                RowLayout { Layout.fillWidth: true
                    Text { text: "DNS via VPN"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { text: root.vpnDns.indexOf("ok ") === 0 ? "OK · " + root.vpnDns.slice(3)
                        : root.vpnDns.indexOf("fail ") === 0 ? "FAIL · " + root.vpnDns.slice(5)
                        : root.vpnDns === "timeout" ? "FAIL · timeout"
                        : root.vpnDns === "notunnel" ? "FAIL · no tunnel"
                        : root.vpnDns
                        color: root.vpnDns.indexOf("ok ") === 0 ? root.rose : (root.vpnDns === "--" ? root.muted : root.amber)
                        font.family: root.uiFont; font.pixelSize: 11 }
                }
                RowLayout { Layout.fillWidth: true
                    Text { text: "VPN egress IP"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { id: vpnEgressText; text: root.vpnEgress; color: vpnEgressMouse.containsMouse ? root.hot : root.rose; font.family: root.uiFont; font.pixelSize: 11; font.underline: vpnEgressMouse.containsMouse
                        MouseArea { id: vpnEgressMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.copyToClipboard(root.vpnEgress) }
                    }
                }
                RowLayout { Layout.fillWidth: true
                    Text { text: "Latency  1.1.1.1"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { text: root.pingLatency; color: root.amber; font.family: root.uiFont; font.pixelSize: 11 }
                }
                Rectangle { Layout.fillWidth: true; height: 1; color: root.outline }
                RowLayout { Layout.fillWidth: true
                    Text { text: "TAILSCALE"; color: root.hot; font.family: root.uiFont; font.bold: true; font.pixelSize: 12; Layout.fillWidth: true }
                    EmberButton { glyph: "󰒓"; label: "Admin"; compact: true; onPressed: root.launch("xdg-open https://login.tailscale.com/admin/machines") }
                }
                EmberToggle { label: "Tailscale"; detail: root.tsDetail(); checked: root.tsRunning
                    onToggled: function(value) { if (value) root.tsUp(); else root.tsRun("down"); }
                }
                EmberButton { visible: root.tsAuthUrl.length > 0; glyph: "󰌆"; label: "Open login link"; Layout.fillWidth: true; onPressed: root.launch("xdg-open '" + root.tsAuthUrl + "'") }
                // MagicDNS rewrites resolv.conf and clashes with PIA's DNS; keep it off while PIA is on.
                EmberToggle { visible: root.tsState !== "Off"; label: "MagicDNS"
                    detail: root.tsDns ? (root.vpnState === "Connected" ? "On · may break DNS while PIA is connected" : "On · device names resolve") : "Off · use 100.x addresses"
                    checked: root.tsDns
                    onToggled: function(value) { root.tsRun("set --accept-dns=" + value); }
                }
                EmberButton { visible: root.tsState !== "Off" && root.tsPrefsKnown && root.tsOperator !== root.userName; glyph: "󰌾"; label: "Allow control without password"; Layout.fillWidth: true; onPressed: root.run("pkexec tailscale set --operator=" + root.userName) }
                RowLayout { visible: root.tsRunning; Layout.fillWidth: true
                    Text { text: "This device"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { text: root.tsAddress; color: tsAddressMouse.containsMouse ? root.hot : root.rose; font.family: root.uiFont; font.pixelSize: 11; font.underline: tsAddressMouse.containsMouse
                        MouseArea { id: tsAddressMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.copyToClipboard(root.tsAddress) }
                    }
                }
                Repeater { model: root.tsRunning ? root.tsPeers : []
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true; spacing: 6
                        Text { text: "●"; color: modelData.online ? root.hot : root.outline; font.pixelSize: 9 }
                        Text { text: modelData.name + (modelData.os ? "  " + modelData.os : ""); color: modelData.online ? root.rose : root.muted; font.family: root.uiFont; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
                        Text { text: modelData.ip; color: peerMouse.containsMouse ? root.hot : (modelData.online ? root.rose : root.muted); font.family: root.uiFont; font.pixelSize: 11; font.underline: peerMouse.containsMouse
                            MouseArea { id: peerMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.copyToClipboard(modelData.ip) }
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: bluetoothPanel
        WlrLayershell.layer: WlrLayer.Overlay
        visible: root.bluetoothOpen; screen: bar.screen; anchors { top: true; left: true }
        margins { left: root.panelLeft } exclusiveZone: 0; focusable: false; implicitWidth: 286; color: "transparent"
        // Grow with the device list; past the screen height, scroll instead.
        implicitHeight: Math.min(bluetoothColumn.implicitHeight + 28, bluetoothPanel.screen ? bluetoothPanel.screen.height - 40 : 800)
        Rectangle { anchors.fill: parent; radius: 0; color: "#f00e0207"; border.color: "transparent"
            Flickable { anchors.fill: parent; anchors.margins: 14; clip: true; contentWidth: width; contentHeight: bluetoothColumn.implicitHeight; boundsBehavior: Flickable.StopAtBounds
            ColumnLayout { id: bluetoothColumn; width: parent.width; spacing: 8
                Text { text: "BLUETOOTH"; color: root.hot; font.family: root.uiFont; font.bold: true; font.pixelSize: 12 }
                Text { text: root.bluetooth; color: root.rose; font.family: root.uiFont; font.pixelSize: 15 }
                EmberToggle { label: "Bluetooth radio"; detail: root.bluetooth === "Bluetooth on" ? "Ready to connect devices" : "Turn on to connect devices"; checked: root.bluetooth === "Bluetooth on"; onToggled: root.run(root.bluetooth === "Bluetooth on" ? "bluetoothctl power off" : "rfkill unblock bluetooth && bluetoothctl power on") }
                Text { text: "DEVICES"; color: root.muted; font.family: root.uiFont; font.pixelSize: 10; font.bold: true }
                Repeater { model: root.bluetoothDevices
                    delegate: EmberToggle {
                        required property var modelData
                        label: modelData.name
                        detail: modelData.connected ? "Connected · click to disconnect" : modelData.paired ? "Paired · click to connect" : "Nearby · click to pair"
                        checked: modelData.connected
                        onToggled: modelData.connected ? root.run("bluetoothctl disconnect " + modelData.address) : modelData.paired ? root.run("bluetoothctl connect " + modelData.address) : root.bluetoothPair(modelData.address, modelData.name)
                    }
                }
                Rectangle { visible: root.btPairStatus.length > 0; Layout.fillWidth: true; implicitHeight: pairInfo.implicitHeight + 16; color: "transparent"; border.color: root.outline
                    ColumnLayout { id: pairInfo; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 } spacing: 4
                        Text { text: root.btPairName.toUpperCase(); color: root.muted; font.family: root.uiFont; font.pixelSize: 10; font.bold: true }
                        Text { visible: root.btPairPasskey.length > 0; text: root.btPairPasskey; color: root.hot; font.family: root.uiFont; font.pixelSize: 26; font.bold: true; font.letterSpacing: 4 }
                        Text { text: root.btPairStatus + (bluetoothPairRunner.running ? "" : "  · click to dismiss"); color: root.rose; font.family: root.uiFont; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    }
                    MouseArea { anchors.fill: parent; enabled: !bluetoothPairRunner.running; onClicked: root.btPairStatus = "" }
                }
                Text { visible: root.bluetoothDevices.length === 0; text: root.bluetoothScanning ? "Looking for nearby devices…" : "No devices found"; color: root.muted; font.family: root.uiFont; font.pixelSize: 11 }
                EmberButton { glyph: "󰑐"; label: root.bluetoothScanning ? "Scanning…" : "Scan for devices"; Layout.fillWidth: true; enabled: !root.bluetoothScanning && root.bluetooth === "Bluetooth on"; onPressed: bluetoothScanRunner.running = true }
            }
            }
        }
    }

    PanelWindow {
        WlrLayershell.layer: WlrLayer.Overlay
        visible: root.calendarOpen; screen: bar.screen; anchors { top: true; left: true }
        margins { left: root.panelLeft } exclusiveZone: 0; focusable: false; implicitWidth: 260; implicitHeight: 160; color: "transparent"
        Rectangle { anchors.fill: parent; radius: 4; color: "#f00e0207"; border.color: "transparent"
            Column { anchors.fill: parent; anchors.margins: 12; spacing: 8
                Item { width: parent.width; height: 14
                    Row { anchors.centerIn: parent; spacing: 6
                        Text { text: Qt.formatDateTime(root.now, "MMMM").toUpperCase(); color: root.rose; font.family: root.uiFont; font.bold: true; font.pixelSize: 12 }
                        Text { text: Qt.formatDateTime(root.now, "yyyy"); color: root.muted; font.family: root.uiFont; font.bold: true; font.pixelSize: 12 }
                    }
                }
                Row { width: parent.width; height: 36; spacing: 9
                    Item { width: 56; height: parent.height }
                    Text { width: 38; height: parent.height; text: Qt.formatDateTime(root.now, "d"); color: root.rose; font.family: root.uiFont; font.pixelSize: 28; font.bold: true; horizontalAlignment: Text.AlignRight; verticalAlignment: Text.AlignVCenter }
                    Column { height: parent.height; spacing: 2
                        Text { text: Qt.formatDateTime(root.now, "dddd"); color: root.muted; font.family: root.uiFont; font.pixelSize: 14 }
                    }
                }
                Rectangle { width: parent.width; height: 1; color: root.outline }
                Row { width: 154; x: (parent.width - width) / 2; height: 10
                    Repeater { model: ["M", "T", "W", "T", "F", "S", "S"]
                        delegate: Text { required property string modelData; width: 22; text: modelData; color: root.muted; font.family: root.uiFont; font.pixelSize: 9; horizontalAlignment: Text.AlignHCenter }
                    }
                }
                Grid { width: 154; x: (parent.width - width) / 2; columns: 7; rowSpacing: 2
                    Repeater { model: 42
                        delegate: Item {
                            required property int index
                            readonly property int day: index - root.firstWeekday(root.now) + 1
                            visible: day > 0 && day <= root.daysInMonth(root.now)
                            width: 22; height: 7
                            Rectangle {
                                anchors.centerIn: parent; width: parent.day === root.now.getDate() ? 7 : 5; height: width; radius: width / 2
                                color: parent.day < root.now.getDate() ? "#9c5b6d" : (parent.day === root.now.getDate() ? root.hot : "#35101b")
                            }
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        WlrLayershell.layer: WlrLayer.Overlay
        visible: root.mediaOpen; screen: bar.screen; anchors { top: true; left: true }
        margins { left: root.panelLeft } exclusiveZone: 0; focusable: false; implicitWidth: 390; implicitHeight: 255; color: "transparent"
        Rectangle { anchors.fill: parent; radius: 8; color: "#f018040a"; border.color: root.outline
            ColumnLayout { anchors.fill: parent; anchors.margins: 18; spacing: 14
                Text { text: "NOW PLAYING"; color: root.hot; font.family: root.uiFont; font.bold: true; font.pixelSize: 13 }
                Text { text: root.nowPlaying; color: root.rose; font.family: root.uiFont; font.pixelSize: 17; wrapMode: Text.Wrap; Layout.fillWidth: true; maximumLineCount: 2; elide: Text.ElideRight }
                Text { text: root.nowPlaying === "Nothing playing" ? "Start any MPRIS-aware player to populate this card." : "Media controls use your active player."; color: root.muted; font.family: root.uiFont; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true }
                Item { Layout.fillHeight: true }
                RowLayout { Layout.alignment: Qt.AlignHCenter; spacing: 18
                    EmberButton { glyph: "󰒮"; onPressed: root.run("playerctl previous") }
                    EmberButton { glyph: "󰐊"; label: "Play / pause"; glyphColor: root.hot; onPressed: root.run("playerctl play-pause") }
                    EmberButton { glyph: "󰒭"; onPressed: root.run("playerctl next") }
                }
            }
        }
    }
}
