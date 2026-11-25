-- The Map services (rlm_minimap, rlm_map_destinations, rlm_chests) and the art
-- live beside this file, so the module folder is self-contained.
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
local browsing, category, selected
local entries = {}
local last_message = "Uses Dragonwilds' native map in-game. Open the world map once if its widget has not loaded yet."

local function destination_view()
    local rows = { { title = category and "<  Categories" or "<  Map Settings", value = "destination_back", compact = true } }
    if category then
        rows[#rows + 1] = { title = "Refresh Destinations", value = "category:" .. category.id, compact = true }
        for index, entry in ipairs(entries) do
            rows[#rows + 1] = {
                title = ("%d. %s  •  %.0fm"):format(index, entry.label, entry.distance),
                value = "destination:" .. index, compact = true,
                color = selected == entry and "#DAB96A" or nil,
            }
        end
    else
        for _, item in ipairs(destinations.categories) do
            rows[#rows + 1] = { title = item.label, value = "category:" .. item.id, compact = true }
        end
    end
    return { status = category and category.label or "Nearby Destinations", detail = last_message, rows = rows }
end

local function select_destination(value)
    if value == "destination_back" then
        if not category then browsing = false; return end
        category, selected, entries = nil, nil, {}
        map.show_destinations()
        last_message = "Choose a category to show numbered markers on the world map."
        return
    end
    local index = tonumber(value:match("^destination:(%d+)$"))
    if index then
        selected = entries[index]
        if selected then
            local point = selected.location
            last_message = ("%s  •  X %.0f  Y %.0f  Z %.0f"):format(selected.label, point.X, point.Y, point.Z)
        end
        return
    end
    local id = value:match("^category:(%a+)$")
    for _, item in ipairs(destinations.categories) do
        if item.id == id then
            local scan_dist = math.max(map.range(), 1000)
            local results, err, total = destinations.scan(id, scan_dist, map.shows_emptied())
            category, selected, entries = item, nil, results or {}
            map.show_destinations(entries, item.color)
            if #entries > 0 then
                last_message = ("%d of %d within %dm. Open M for markers.")
                    :format(#entries, total, scan_dist)
            else
                last_message = err or ("No loaded destinations within %dm."):format(scan_dist)
            end
            return
        end
    end
end

function M.activate()
    if browsing then return destination_view() end
    local rows = {
        { title = "NEARBY DESTINATIONS", value = "destinations", compact = true },
        {
            title = ("WORLD MAP OVERLAY  •  %s"):format(map.shows_world_map_overlay() and "ON" or "OFF"),
            value = "world_map_overlay",
            detail = "Show chest and lore icons on the full-screen world map ('M').",
            color = map.shows_world_map_overlay() and "#4FA36C" or "#A09078", compact = true,
        },
        {
            title = ("LORE OVERLAY  •  %s"):format(map.shows_lore() and "ON" or "OFF"),
            value = "lore",
            detail = "Show glowing ancient tome markers for nearby lore items on the minimap.",
            color = map.shows_lore() and "#4FA36C" or "#A09078", compact = true,
        },
        {
            title = ("MINIMAP  •  %s"):format(map.is_enabled() and "ON" or "OFF"),
            value = "toggle", detail = "Show the native map on the HUD.",
            color = map.is_enabled() and "#4FA36C" or "#A09078", compact = true,
        },
        {
            title = ("OSRS HUD STYLE  •  %s"):format(map.is_osrs_hud() and "ON" or "OFF"),
            value = "osrs_hud", detail = "Old School RuneScape minimap layout with Health, Prayer, Stamina and Special Attack orbs.",
            color = map.is_osrs_hud() and "#4FA36C" or "#A09078", compact = true,
        },
        {
            title = ("POSITION  •  %s"):format(map.position_name()),
            value = "position", detail = "Cycle screen location: TOP-RIGHT, BOTTOM-RIGHT, BOTTOM-LEFT, TOP-LEFT.",
            compact = true,
        },
        {
            title = ("ROTATE WITH CAMERA  •  %s"):format(map.rotates() and "ON" or "OFF"),
            value = "rotate", detail = "Turn the map with the camera, or keep north at the top.",
            color = map.rotates() and "#4FA36C" or "#A09078", compact = true,
        },
        {
            title = ("CHEST OVERLAY  •  %s"):format(map.shows_chests() and "ON" or "OFF"),
            value = "chests", detail = "Unopened and opened chest icons on the minimap.",
            color = map.shows_chests() and "#4FA36C" or "#A09078", compact = true,
        },
        {
            title = ("SHOW EMPTIED  •  %s"):format(map.shows_emptied() and "ON" or "OFF"),
            value = "emptied", detail = "Include or hide emptied chest markers.",
            color = map.shows_emptied() and "#4FA36C" or "#A09078", compact = true,
        },
    }
    for _, range in ipairs(map.range_options()) do
        rows[#rows + 1] = {
            title = ("RANGE  •  %dM%s"):format(range, map.range() == range and "  •  SELECTED" or ""),
            value = "range:" .. tostring(range), detail = "Set the minimap and overlay radius.",
            color = map.range() == range and "#4FA36C" or "#A09078", compact = true,
        }
    end
    for _, size in ipairs(map.size_options()) do
        rows[#rows + 1] = {
            title = ("SIZE  •  %d%s"):format(size, map.size() == size and "  •  SELECTED" or ""),
            value = "size:" .. tostring(size), detail = "Set the minimap diameter in HUD units.",
            color = map.size() == size and "#4FA36C" or "#A09078", compact = true,
        }
    end
    rows[#rows + 1] = {
        title = "REBUILD MINIMAP", value = "refresh",
        detail = "Recreate the native map and refresh chest markers.", compact = true,
    }
    return { status = map.status(), detail = last_message .. " • Map " .. map.VERSION, rows = rows }
end

function M.select_row(_, value)
    value = tostring(value or "")
    if value == "destinations" then
        browsing = true
        last_message = "Choose a category to show numbered markers on the world map."
        return true
    end
    if browsing then select_destination(value); return true end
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

function M.stop() map.release(lease); return true end
return M
