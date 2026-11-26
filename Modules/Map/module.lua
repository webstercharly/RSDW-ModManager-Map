-- The Map services (rlm_minimap, rlm_map_destinations, rlm_chests) and art
-- live beside this file, so the public module folder is self-contained.
local module_dir = assert(((debug.getinfo(1, "S").source or ""):gsub("^@", "")):match("^(.*)[/\\][^/\\]+$"),
    "could not locate the installed Map module")
if not package.path:find(module_dir, 1, true) then
    package.path = module_dir .. "\\?.lua;" .. package.path
end

local RUNTIME_KEY = "__RSDW_PUBLIC_MAP_RUNTIME"

local function load_service()
    local log = require("rlm_log")
    local expected = "0.3.13"
    local path = module_dir .. "\\rlm_minimap.lua"
    local previous = rawget(_G, RUNTIME_KEY) or package.loaded.rlm_minimap
    if type(previous) == "table" and previous.VERSION == expected and previous.source_path == path then
        package.loaded.rlm_minimap = previous
        rawset(_G, RUNTIME_KEY, previous)
        return previous
    end

    local file = assert(io.open(path, "rb"))
    local body = file:read("*a")
    file:close()
    package.loaded.rlm_chests = nil
    local service = assert(load(body, "@" .. path, "t"))()
    assert(type(service) == "table" and service.VERSION == expected and type(service.claim) == "function",
        "installed Map service version mismatch, expected " .. expected)
    service.source_path = path
    if type(previous) == "table" and type(previous.stop) == "function" then previous.stop() end
    rawset(_G, RUNTIME_KEY, service)
    package.loaded.rlm_minimap = service
    log.info("Map runtime using service " .. service.VERSION .. " from " .. path)
    return service
end

local map = load_service()
local lease = map.claim()
local destinations = require("rlm_map_destinations")

local M = {}
local screen = "home"
local category, selected, destination_summary
local entries = {}
local last_message

local function link(title, value)
    return { title = title .. "  ›", value = value, compact = true, destination = true }
end

local function back(title, value)
    return { title = "‹  " .. title, value = value, compact = true }
end

local function view(title, rows, pin_rows)
    return {
        status = title,
        detail = last_message or "",
        rows = rows,
        poolRows = true,
        pinRows = pin_rows or 1,
        actionIds = {},
    }
end

local function clear_destination_browser()
    category, selected, destination_summary = nil, nil, nil
    entries = {}
    map.show_destinations()
end

local function destination_view()
    if selected then
        local point = selected.location
        local coordinates = ("X %.0f  •  Y %.0f  •  Z %.0f"):format(point.X, point.Y, point.Z)
        return {
            detail = ("%s  •  %.0f m away\n%s"):format(selected.label, selected.distance, coordinates),
            preview = {
                title = selected.label,
                description = ("%s  •  %.0f m away"):format(category.label, selected.distance),
                footnote = coordinates,
            },
            rows = { back(category.label, "destination_back") },
            poolRows = true,
            pinRows = 1,
            actionIds = {},
        }
    end

    if not category then
        local rows = { back("Map", "destination_back") }
        for _, item in ipairs(destinations.categories) do
            rows[#rows + 1] = link(item.label, "category:" .. item.id)
        end
        return view("Nearby Destinations", rows)
    end

    local rows = {
        back("Nearby Destinations", "destination_back"),
        { title = "Refresh destinations", value = "category:" .. category.id, compact = true, action = true },
    }
    for index, entry in ipairs(entries) do
        rows[#rows + 1] = {
            title = ("%d. %s  •  %.0f m"):format(index, entry.label, entry.distance),
            value = "destination:" .. index,
            compact = true,
        }
    end
    return view(category.label, rows, 2)
end

local function select_destination(value)
    if value == "destination_back" then
        if selected then
            selected, last_message = nil, destination_summary
        elseif category then
            clear_destination_browser()
            last_message = nil
        else
            screen, last_message = "home", nil
        end
        return
    end

    local index = tonumber(value:match("^destination:(%d+)$"))
    if index then
        selected = entries[index]
        if selected then last_message = nil end
        return
    end

    local id = value:match("^category:([%a_]+)$")
    for _, item in ipairs(destinations.categories) do
        if item.id == id then
            local scan_distance = math.max(map.range(), 1000)
            local results, err, total = destinations.scan(id, scan_distance, map.shows_emptied())
            category, selected, entries = item, nil, results or {}
            map.show_destinations(entries, item.color)
            if #entries > 0 then
                destination_summary = ("%d of %d within %d m. Open the world map for numbered markers.")
                    :format(#entries, total, scan_distance)
            else
                destination_summary = err or ("No loaded destinations within %d m."):format(scan_distance)
            end
            last_message = destination_summary
            return
        end
    end
end

local function setting(label, value, enabled, detail)
    return {
        title = ("%s  •  %s"):format(label, enabled and "On" or "Off"),
        value = value,
        detail = detail,
        compact = true,
        color = enabled and "#4FA36C" or nil,
    }
end

local function minimap_view()
    local page = view("Minimap Settings", {
        back("Map", "home"),
        setting("Minimap", "toggle", map.is_enabled(), "Show the native map on the HUD."),
        { title = "Position  •  " .. map.position_name(), value = "position", compact = true },
        setting("Rotate with Camera", "rotate", map.rotates(), "Turn the map with the camera."),
        setting("OSRS HUD Style", "osrs_hud", map.is_osrs_hud(), "Show the Old School RuneScape status orbs."),
        link("Range and Size", "dimensions"),
        { title = "Rebuild Minimap", value = "refresh", compact = true, action = true },
    })
    if page.detail == "" then page.detail = map.status() end
    return page
end

local function dimensions_view()
    local range, size = map.range(), map.size()
    local rows = {
        back("Minimap Settings", "minimap"),
        { heading = "Discovery range" },
    }
    for _, option in ipairs(map.range_options()) do
        rows[#rows + 1] = {
            title = ("%d m"):format(option),
            value = "range:" .. option,
            selected = range == option,
            compact = true,
        }
    end
    rows[#rows + 1] = { heading = "Minimap diameter" }
    for _, option in ipairs(map.size_options()) do
        rows[#rows + 1] = {
            title = ("%d HUD units"):format(option),
            value = "size:" .. option,
            selected = size == option,
            compact = true,
        }
    end
    return view("Range and Size", rows)
end

local function overlays_view()
    return view("Map Overlays", {
        back("Map", "home"),
        setting("World Map Overlay", "world_map_overlay", map.shows_world_map_overlay(),
            "Show enabled overlays on the world map."),
        setting("Chest Overlay", "chests", map.shows_chests(), "Show nearby chest markers."),
        setting("Show Emptied Chests", "emptied", map.shows_emptied(), "Include emptied chest markers."),
        setting("Lore Overlay", "lore", map.shows_lore(), "Show nearby lore tomes."),
    })
end

local PAGES = {
    { id = "nearby", label = "Nearby Destinations" },
    { id = "minimap", label = "Minimap Settings" },
    { id = "overlays", label = "Map Overlays" },
}
local SCREENS = { home = true, dimensions = true }
for _, entry in ipairs(PAGES) do SCREENS[entry.id] = true end

function M.open_settings()
    if screen == "nearby" then clear_destination_browser() end
    screen, last_message = "minimap", nil
end

function M.activate()
    if screen == "nearby" then return destination_view() end
    if screen == "minimap" then return minimap_view() end
    if screen == "dimensions" then return dimensions_view() end
    if screen == "overlays" then return overlays_view() end
    local rows = {}
    for _, entry in ipairs(PAGES) do rows[#rows + 1] = link(entry.label, entry.id) end
    return view("Map", rows, 0)
end

function M.select_row(_, value)
    value = tostring(value or "")
    if SCREENS[value] then
        if screen == "nearby" and value ~= "nearby" then clear_destination_browser() end
        screen, last_message = value, nil
        return true
    end
    if screen == "nearby" then
        select_destination(value)
        return true
    end

    local ok, message
    if value == "world_map_overlay" then ok, message = map.toggle_world_map_overlay()
    elseif value == "lore" then ok, message = map.toggle_lore()
    elseif value == "toggle" then ok, message = map.toggle()
    elseif value == "osrs_hud" then ok, message = map.toggle_osrs_hud()
    elseif value == "position" then ok, message = map.cycle_position()
    elseif value == "rotate" then ok, message = map.toggle_rotate()
    elseif value == "chests" then ok, message = map.toggle_chests()
    elseif value == "emptied" then ok, message = map.toggle_emptied()
    elseif value == "refresh" then ok, message = map.refresh()
    else
        local range = value:match("^range:(%d+)$")
        local size = value:match("^size:(%d+)$")
        if range then ok, message = map.set_range(tonumber(range))
        elseif size then ok, message = map.set_size(tonumber(size)) end
    end
    if ok == nil then return true end
    last_message = ok and tostring(message) or ("Action stopped: " .. tostring(message))
    return true
end

function M.stop()
    if type(map.show_destinations) == "function" then map.show_destinations() end
    map.release(lease)
    return true
end

return M
