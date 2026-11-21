local engine = require("rlm_engine")
local chest_finder = require("rlm_chests")

local M = {}
local quest_objects = {
    BP_NPC_Quest_AdvertInnaBottle_C = "Advert Inna Bottle",
    BP_NPC_Quest_Letter_C = "Quest Letter",
    BP_NPC_Quest_UndeadTwigBundle_C = "Undead Twig Bundle",
    BP_NPC_FHGhostQuest_Sketchbook_C = "Sketchbook",
    BP_NPC_UmSMainQuest_TribeA_Task2_CaveMoonstone_C = "Cave Moonstone",
}
M.categories = {
    { id = "chests", label = "Chests", color = { R = 1, G = 0.55, B = 0.22, A = 1 } },
    { id = "buried_chests", label = "Buried Chests", color = { R = 0.85, G = 0.65, B = 0.35, A = 1 } },
    { id = "lore", label = "Lore", color = { R = 0.62, G = 0.83, B = 1, A = 1 } },
    { id = "quest", label = "Quest Items", color = { R = 0.92, G = 0.65, B = 1, A = 1 } },
    { id = "npc", label = "NPCs", color = { R = 0.55, G = 1, B = 0.61, A = 1 } },
}
M.limit = 12

local function location(actor)
    if not engine.is_valid(actor) then return nil end
    local vector = engine.call(actor, "K2_GetActorLocation") or engine.call(actor, "GetActorLocation")
    if not vector then return nil end
    local ok, x, y, z = pcall(function() return tonumber(vector.X), tonumber(vector.Y), tonumber(vector.Z) end)
    if ok and x and y and z and math.abs(x) < math.huge and math.abs(y) < math.huge
        and math.abs(z) < math.huge then
        return { X = x, Y = y, Z = z }
    end
end

local function readable_name(value)
    return (value:gsub("^BP_NPC_", ""):gsub("^BP_", ""):gsub("_C$", "")
        :gsub("(%l)(%u)", "%1 %2"):gsub("_", " "))
end

local function distance_meters(point, origin)
    return math.sqrt((point.X - origin.X)^2 + (point.Y - origin.Y)^2 + (point.Z - origin.Z)^2) / 100
end

function M.resolve(entry, range)
    local pawn = engine.local_pawn()
    local origin = location(pawn)
    if not origin then return nil, "local player is unavailable" end
    if entry.location then return entry.location end
    local path = entry.key and entry.key:match("^%S+ (.+)$")
    if path then
        local ok, actor = pcall(StaticFindObject, path)
        if ok and engine.is_valid(actor) and engine.call(actor, "IsHidden") ~= true then
            local point = location(actor)
            if point then return point end
        end
    end
    return nil, "Destination is no longer loaded. Refresh the list."
end

function M.scan(category_id, range, show_emptied, custom_limit)
    local pawn = engine.local_pawn()
    local origin = location(pawn)
    if not origin then return nil, "local player is unavailable" end
    local scan_range = math.max(tonumber(range) or 500, 100)
    local rows, seen = {}, {}
    local function add(actor, label, position, is_read)
        if not engine.is_valid(actor) then return end
        local key = engine.full_name(actor)
        if key == "" or seen[key] then return end
        local point = position or location(actor)
        if not point then return end
        local distance = distance_meters(point, origin)
        if distance > scan_range then return end
        seen[key] = true
        local class = key:match("^(%S+)")
        local actor_name = key:match("[%.:]([^%.:]+)$")
        if category_id == "npc" and quest_objects[class] then return end
        if category_id == "lore" then
            local name = actor_name and readable_name(actor_name:gsub("_%d+$", ""))
            local read_tag = is_read == true and "Read" or (is_read == false and "Unread" or nil)
            if read_tag then
                label = (name and name ~= "Lore Item") and string.format("%s (%s)", name, read_tag) or string.format("Lore (%s)", read_tag)
            else
                label = (name and name ~= "Lore Item") and name or "Lore"
            end
        end
        rows[#rows + 1] = {
            key = key,
            actor = actor,
            label = label or readable_name(class),
            location = point,
            distance = distance,
            is_read = is_read,
        }
    end

    if category_id == "chests" then
        local targets, err = chest_finder.chest_targets(scan_range, show_emptied, true)
        if not targets then return nil, err end
        for _, target in ipairs(targets) do
            local is_b = target.is_buried == true or chest_finder.is_buried_chest(target.actor) == true
            if not is_b then
                local state = ({ [0] = "Unopened Chest", [1] = "Opened Chest", [2] = "Emptied Chest" })[target.state]
                add(target.actor, state or "Chest", target.location)
            end
        end
    elseif category_id == "buried_chests" then
        local targets, err = chest_finder.chest_targets(scan_range, show_emptied, true)
        if not targets then return nil, err end
        for _, target in ipairs(targets) do
            local is_b = target.is_buried == true or chest_finder.is_buried_chest(target.actor) == true
            if is_b then
                local state = target.state == 0 and "Buried Chest (Unopened)" or "Buried Chest (Opened)"
                add(target.actor, state, target.location)
            end
        end
    else
        local minimap = package.loaded.rlm_minimap
        if not minimap then pcall(function() minimap = require("rlm_minimap") end) end
        local function scan_class(class, label, check_read)
            if type(FindAllOf) ~= "function" then return end
            local ok, list = pcall(FindAllOf, class)
            if ok and list then
                local count = 0
                pcall(function() count = #list end)
                if count == 0 then pcall(function() count = list:Num() end) end
                for index = 1, math.min(tonumber(count) or 0, 1000) do
                    local actor = nil
                    pcall(function() actor = list[index] end)
                    if engine.is_valid(actor) and engine.call(actor, "IsHidden") ~= true then
                        local is_read = nil
                        if check_read and minimap and type(minimap.is_lore_read) == "function" then
                            is_read = minimap.is_lore_read(actor)
                        end
                        add(actor, label, nil, is_read)
                    end
                end
            end
        end

        if category_id == "lore" then
            if minimap and type(minimap.find_lore_items) == "function" then
                local items = minimap.find_lore_items(scan_range)
                for _, it in ipairs(items or {}) do
                    add(it.actor, it.label or "Lore", it.location, it.is_read)
                end
            end
            if #rows == 0 then
                scan_class("BP_LoreItem_C", "Lore", true)
            end
        elseif category_id == "npc" then
            scan_class("BP_BaseInteractableNPC_C")
        elseif category_id == "quest" then
            for class, label in pairs(quest_objects) do
                scan_class(class, label)
            end
            scan_class("BP_QuestItem_C")
        end
    end
    table.sort(rows, function(a, b)
        if a.distance == b.distance then return a.key < b.key end
        return a.distance < b.distance
    end)
    local total = #rows
    local cap = custom_limit or M.limit
    for index = #rows, cap + 1, -1 do rows[index] = nil end
    return rows, nil, total
end

return M
