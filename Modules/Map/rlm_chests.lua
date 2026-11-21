-- Read-only chest finder shared by the Map minimap and Nearby Destinations.
-- It only reads loaded replicated chest actors; it never changes world or
-- inventory state, and it keeps no settings or hooks of its own.

local engine = require("rlm_engine")

local M = {}
M.VERSION = "1.0.0"
local chest_cache, chest_cache_at = {}, -math.huge
local CHEST_CACHE_SECONDS = 5.0
local CHEST_CLASSES = {
    "WorldChest", "BP_WorldChest_C", "DungeonChest",
    "BP_WorldChest_Buried_C", "BuriedChest", "BP_DR_BuriedChest_C",
    "DiggableChest", "ADiggableChest", "AMultiTypeDiggableChest",
}

local function valid(object) return engine.is_valid(object) end

local function object_key(object)
    local name = engine.full_name(object)
    return name ~= "" and name or tostring(object)
end

local function number_value(value)
    if tonumber(value) then return tonumber(value) end
    if type(value) == "userdata" then
        local ok, inner = pcall(function() return value:get() end)
        if ok and inner ~= value then return number_value(inner) end
    end
    local text = tostring(value or ""):lower()
    if text:find("unopened", 1, true) then return 0 end
    if text:find("emptied", 1, true) or text:find("empty", 1, true) then return 2 end
    if text:find("opened", 1, true) or text:find("open", 1, true) then return 1 end
    return nil
end

local function chest_state(actor)
    local value = engine.call(actor, "GetChestState")
    local state = number_value(value)
    if state ~= nil then return math.max(0, math.min(2, math.floor(state))) end
    pcall(function() value = actor.ChestState end)
    state = number_value(value)
    return state ~= nil and math.max(0, math.min(2, math.floor(state))) or 0
end

local function is_buried_chest(actor)
    if not valid(actor) then return false end

    -- 1. Check direct reflected IsA for diggable / buried / spectral chest classes
    for _, class_path in ipairs({
        "/Script/Dominion.DiggableChest",
        "/Script/Dominion.MultiTypeDiggableChest",
        "/Script/Dominion.SpectralChest",
        "/Script/Dominion.DiggableQuestEntryPoint",
    }) do
        local ok, is_a = pcall(function() return actor:IsA(class_path) end)
        if ok and is_a == true then return true end
    end

    -- 2. Gather all name and class strings across all reflection paths
    local name_sources = {}
    pcall(function()
        local n = actor:GetName()
        if n and n ~= "" then name_sources[#name_sources + 1] = tostring(n) end
    end)
    pcall(function()
        local fn = actor:GetFName():ToString()
        if fn and fn ~= "" then name_sources[#name_sources + 1] = tostring(fn) end
    end)
    pcall(function()
        local full = actor:GetFullName()
        if full and full ~= "" then name_sources[#name_sources + 1] = tostring(full) end
    end)
    pcall(function()
        local cls = actor:GetClass()
        if valid(cls) then
            pcall(function()
                local cn = cls:GetName()
                if cn and cn ~= "" then name_sources[#name_sources + 1] = tostring(cn) end
            end)
            pcall(function()
                local cfn = cls:GetFName():ToString()
                if cfn and cfn ~= "" then name_sources[#name_sources + 1] = tostring(cfn) end
            end)
            pcall(function()
                local cfull = cls:GetFullName()
                if cfull and cfull ~= "" then name_sources[#name_sources + 1] = tostring(cfull) end
            end)
        end
    end)
    pcall(function()
        local s = tostring(actor)
        if s and s ~= "" then name_sources[#name_sources + 1] = s end
    end)

    -- Check if any gathered name contains buried or digging keywords
    for _, str in ipairs(name_sources) do
        local lower = str:lower()
        if lower:find("buried", 1, true)
            or lower:find("diggable", 1, true)
            or lower:find("dig_spot", 1, true)
            or lower:find("digspot", 1, true)
            or lower:find("digsite", 1, true)
            or lower:find("_dig_", 1, true)
            or lower:find("mound", 1, true)
            or lower:find("coffin", 1, true)
            or lower:find("spade", 1, true)
            or lower:find("shovel", 1, true)
            or lower:find("spectral", 1, true) then
            return true
        end
    end

    -- 3. Check specific function signatures present on ADiggableChest
    local dig_functions = {
        "GetDiggingProgress",
        "IsEmptySpot",
        "OnDiggableChestDiggingCompleted",
        "BP_UpdateVisuals",
        "BP_ShouldPlayerFeetLocationsBlockDigging",
    }
    for _, fn_name in ipairs(dig_functions) do
        local ok, val = pcall(function() return actor[fn_name] end)
        if ok and val ~= nil then
            return true
        end
    end

    -- 4. Check dig charges and buried boolean fields
    local charge_fields = { "DigChargesRequired", "DigChargesApplied" }
    for _, f in ipairs(charge_fields) do
        local ok, val = pcall(function() return actor[f] end)
        if ok and tonumber(val) ~= nil and tonumber(val) > 0 then
            return true
        end
    end

    local bool_fields = { "bIsBuried", "IsBuried", "bBuried", "bRequiresDigging", "bIsDiggable" }
    for _, f in ipairs(bool_fields) do
        local ok, val = pcall(function() return actor[f] end)
        if ok and type(val) == "boolean" and val == true then
            return true
        end
    end

    return false
end

local function actor_distance_meters(pawn, actor)
    local distance = tonumber(engine.call(pawn, "GetDistanceTo", actor))
    if not distance or distance < 0 then return nil end
    return distance / 100
end

local function location(object)
    local value = engine.call(object, "K2_GetActorLocation")
        or engine.call(object, "GetActorLocation")
    if not value then return nil end
    local ok, x, y, z = pcall(function()
        return number_value(value.X), number_value(value.Y), number_value(value.Z)
    end)
    if not ok or not x or not y then return nil end
    return { X = x, Y = y, Z = z or 0 }
end

local function find_chests(force)
    local now = engine.real_time_seconds()
    if not force and now - chest_cache_at < CHEST_CACHE_SECONDS then
        local live = {}
        for _, actor in ipairs(chest_cache) do
            if valid(actor) then live[#live + 1] = actor end
        end
        chest_cache = live
        return chest_cache
    end
    local result, seen = {}, {}
    if type(FindAllOf) ~= "function" then return nil, "FindAllOf is unavailable" end
    for _, class_name in ipairs(CHEST_CLASSES) do
        local ok, list = pcall(FindAllOf, class_name)
        if ok and list then
            local count = 0
            pcall(function() count = #list end)
            if count == 0 then pcall(function() count = list:Num() end) end
            for index = 1, math.min(tonumber(count) or 0, 1000) do
                local actor = nil
                pcall(function() actor = list[index] end)
                local key = valid(actor) and object_key(actor) or nil
                if key and not seen[key] then
                    seen[key] = true
                    result[#result + 1] = actor
                end
            end
        end
    end
    chest_cache, chest_cache_at = result, now
    return chest_cache
end

function M.chest_targets(max_range, include_emptied, force)
    local pawn = engine.local_pawn()
    if not pawn then return nil, "local player is unavailable" end
    local chests, scan_error = find_chests(force == true)
    if not chests then return nil, scan_error end
    local range = math.max(25, math.min(1500, tonumber(max_range) or 100))
    local targets = {}
    for _, actor in ipairs(chests) do
        local distance, state = actor_distance_meters(pawn, actor), chest_state(actor)
        local actor_location = location(actor)
        if actor_location and distance and distance <= range
            and (state ~= 2 or include_emptied == true) then
            targets[#targets + 1] = {
                actor = actor, state = state, distance = distance,
                location = actor_location,
                is_buried = is_buried_chest(actor),
            }
        end
    end
    table.sort(targets, function(left, right) return left.distance < right.distance end)
    return targets
end

function M.is_buried_chest(actor)
    return is_buried_chest(actor)
end

return M
