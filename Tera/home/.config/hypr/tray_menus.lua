-- Open and dismiss the menus of Wine/Proton tray icons.
--
-- Those icons reach the Quickshell tray through xembedsniproxy and carry no
-- menu of their own. Right-clicking one runs quickshell/tray-context-menu.py,
-- which calls expect() (`hyprctl dispatch TrayMenus.expect`) and then asks
-- the app to draw its menu at the pointer. The app maps that menu as an
-- ordinary XWayland toplevel at the position it was given, but often with
-- the same class and title as its main window, so window rules such as the
-- Game Center's float+centre would catch it too.
--
-- setup() adds a rule that cancels centring for Wine windows. It is off
-- except for a few seconds after expect(), so the menu maps where the app
-- put it, under the pointer, with nothing moved after the fact.
--
-- The first menu-sized XWayland window to open in that time is taken to be
-- the menu and focused. Wine never sees clicks outside its menu, so the menu is closed as
-- soon as focus moves to another window; picking an entry or pressing Escape
-- closes it as usual.

local M = {}

local EXPECT_MS = 3000
-- A left click may open an app's main window rather than a menu; anything
-- larger than this is left alone rather than closed on focus loss.
local MENU_MAX_SIZE = 600

-- Cancels centring for Wine windows while a tray menu is expected.
local keep_position = nil
local expect_count = 0
-- os.time() until which a newly opened XWayland window counts as the menu.
local expected_until = 0
-- The window taken as the menu during the current expectation. Wine
-- sometimes unmaps the menu and maps it again straight after showing it.
local expected_address = nil
-- Address of the menu currently open, if any.
local menu = nil

-- Call after the other window rules: a later rule overrides `center`.
function M.setup()
    keep_position = hl.window_rule({
        name = "tray-menu-keep-position",
        enabled = false,
        match = { class = "^steam_app_\\d+$", xwayland = true },
        center = false,
    })
end

-- Whether a tray menu is currently expected (the rule is on).
function M.expecting()
    return keep_position ~= nil and keep_position:is_enabled()
end

local function stop_expecting()
    if keep_position then
        keep_position:set_enabled(false)
    end
end

function M.expect()
    expected_until = os.time() + math.ceil(EXPECT_MS / 1000)
    expected_address = nil
    if keep_position then
        keep_position:set_enabled(true)
    end
    -- A finished oneshot timer cannot be re-armed, so start one per click;
    -- only the latest click's timer ends the expectation.
    expect_count = expect_count + 1
    local this = expect_count
    hl.timer(function()
        if this == expect_count then
            stop_expecting()
        end
    end, { timeout = EXPECT_MS, type = "oneshot" })
end

-- Focus without moving the pointer: with cursor.no_warps off, a focus
-- dispatch would pull the pointer to the centre of the menu.
local function focus_without_warp(window)
    local previous = hl.get_config("cursor.no_warps")
    hl.config({ cursor = { no_warps = true } })
    hl.exec_scheduled_prop_refresh_immediately()
    hl.dispatch(hl.dsp.focus({ window = window }))
    hl.config({ cursor = { no_warps = previous and true or false } })
    hl.exec_scheduled_prop_refresh_immediately()
end

function M.handle_open(window)
    if not window or not window.xwayland or os.time() > expected_until then
        return
    end
    if expected_address and window.address ~= expected_address then
        return
    end
    if window.size.x > MENU_MAX_SIZE or window.size.y > MENU_MAX_SIZE then
        expected_until = 0
        stop_expecting()
        return
    end
    expected_address = window.address
    menu = window.address
    focus_without_warp(window)
end

function M.handle_active(window)
    if not menu or (window and window.address == menu) then
        return
    end
    local open = hl.get_window("address:" .. menu)
    menu = nil
    if open and open.mapped and not open.hidden then
        hl.dispatch(hl.dsp.window.close({ window = open }))
    end
end

function M.handle_close(window)
    if menu and window and window.address == menu then
        menu = nil
    end
end

return M
