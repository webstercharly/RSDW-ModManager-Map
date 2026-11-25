-- Standalone in-game minimap built from Dragonwilds' native map widget.
-- Third-party reference mods are not loaded or required by this service.

local async = require("rlm_async")
local engine = require("rlm_engine")
local log = require("rlm_log")
local store = require("rlm_store")

local chest_finder = require("rlm_chests")

-- Folder holding this file (the Map module); textures live in its art/ folder.
local SELF_DIR = ((debug.getinfo(1, "S").source or ""):gsub("^@", "")):match("^(.*)[/\\][^/\\]+$")

local M = {}
M.VERSION = "0.3.13"

local started, scheduled, generation = false, false, 0
local owners = {}
local destinations, destination_layer, destination_parent = nil, nil, nil
local destination_markers, next_destination_update = {}, 0
local class_cache = {}
local texture_cache = {}
local state = {
    stage = "OFF", error = nil, widget = nil, view = nil, pawn_key = nil,
    holder = nil, panel = nil, panel_slot = nil, mapbox = nil, chest_layer = nil, clip_box = nil,
    north_widget = nil, north_slot = nil, north_size = 24, ring_widget = nil,
    compass_needle = nil, orb_texts = nil, orb_discs = nil,
    surface_bg_found = false, last_bg_refresh = 0,
    tree = nil, markers = {}, shown = 0, targets = 0, projected = 0,
    projection = nil, built_at = 0,
    tracker = nil, backgrounds = 0, icons = 0, hud_root = "?",
    next_markers = 0, next_build = 0, next_native = 0,
    next_render = 0, map_ui_api = nil, world_map = nil,
    next_api_find = 0, next_world_map_find = 0,
    rb_schedule = { 1.0, 4.0, 10.0, 20.0, 40.0 }, rb_step = 0,
}

local RANGE_OPTIONS = { 50, 100, 200 }
local SIZE_OPTIONS = { 200, 250, 300 }
local POSITIONS = { "top-right", "bottom-right", "bottom-left", "top-left" }
local POSITION_NAMES = {
    ["top-right"] = "TOP-RIGHT",
    ["bottom-right"] = "BOTTOM-RIGHT",
    ["bottom-left"] = "BOTTOM-LEFT",
    ["top-left"] = "TOP-LEFT",
}
local TICK_SECONDS = 0.016
local MARKER_SECONDS = 0.50
local MAX_MARKERS = 64
local COLORS = {
    [0] = { R = 1.00, G = 0.45, B = 0.10, A = 1.0 },
    [1] = { R = 0.25, G = 0.80, B = 1.00, A = 1.0 },
    [2] = { R = 0.55, G = 0.55, B = 0.55, A = 0.90 },
}

local function valid(object) return engine.is_valid(object) end

local function numeric(value)
    local number = tonumber(value)
    if number then return number end
    if type(value) == "userdata" then
        local inner = nil
        pcall(function() inner = value:get() end)
        if inner ~= nil and inner ~= value then return numeric(inner) end
    end
    return nil
end

local function settings()
    local document = store.get("settings")
    if type(document) ~= "table" then return nil end
    document.map = type(document.map) == "table" and document.map or {}
    local value = document.map
    if value.enabled == nil then value.enabled = false end
    if value.rotate == nil then value.rotate = false end
    if value.showChests == nil then value.showChests = true end
    if value.showEmptied == nil then value.showEmptied = true end
    if value.showLore == nil then value.showLore = true end
    if value.worldMapOverlay == nil then value.worldMapOverlay = true end
    if value.osrsHUD == nil then value.osrsHUD = true end
    if value.position ~= "top-right" and value.position ~= "top-left"
        and value.position ~= "bottom-left" and value.position ~= "bottom-right" then
        value.position = "top-right"
    end
    value.range = math.max(50, math.min(200, tonumber(value.range) or 100))
    value.size = math.max(200, math.min(300, tonumber(value.size) or 250))
    return value
end

local function save_settings()
    local ok, save_error = store.save("settings")
    return ok, save_error
end

local function object_name(object)
    if not valid(object) then return "" end
    local value = nil
    pcall(function() value = object:GetFName():ToString() end)
    if value and tostring(value) ~= "" then return tostring(value) end
    return engine.full_name(object)
end

local function class_name(object)
    if not valid(object) then return "" end
    local class = engine.object_call(object, "GetClass")
    return class and object_name(class) or ""
end

local function construct(tree, class_name_value)
    local class = class_cache[class_name_value]
    if class == nil then
        pcall(function() class = StaticFindObject("/Script/UMG." .. class_name_value) end)
        if not valid(class) then class = false end
        class_cache[class_name_value] = class
    end
    if not class then return nil end
    local widget = nil
    pcall(function() widget = StaticConstructObject(class, tree) end)
    return valid(widget) and widget or nil
end

local function load_texture(name)
    local tex = texture_cache[name]
    if valid(tex) then return tex end
    local controller = engine.local_controller()
    if not valid(controller) then return nil end
    if not SELF_DIR then return nil end
    local path = SELF_DIR .. "\\art\\" .. name .. ".png"
    local f = io.open(path, "rb")
    if not f then return nil end
    f:close()
    local krl = nil
    pcall(function() krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end)
    if not valid(krl) then return nil end
    pcall(function() tex = krl:ImportFileAsTexture2D(controller, path) end)
    if valid(tex) then
        texture_cache[name] = tex
        log.info("loaded minimap art texture: " .. name)
        return tex
    end
    return nil
end

local function create_image(tree, tex, tint)
    local img = construct(tree, "Image")
    if not img then return nil end
    if tex then pcall(function() img:SetBrushFromTexture(tex, false) end) end
    if tint then pcall(function() img:SetColorAndOpacity(tint) end) end
    pcall(function() img:SetVisibility(3) end)
    return img
end

local function children(widget)
    local result = {}
    if not valid(widget) then return result end
    local tree_root = nil
    pcall(function() tree_root = widget.WidgetTree.RootWidget end)
    if valid(tree_root) and tree_root ~= widget then
        result[#result + 1] = tree_root
    end
    local count = 0
    pcall(function() count = widget:GetChildrenCount() end)
    for index = 0, math.min(tonumber(count) or 0, 128) - 1 do
        local child = nil
        pcall(function() child = widget:GetChildAt(index) end)
        if valid(child) then result[#result + 1] = child end
    end
    return result
end

local function find_host(root)
    local queue, seen = { root }, {}
    for _ = 1, 256 do
        local current = table.remove(queue, 1)
        if not current then break end
        local key = engine.full_name(current)
        if not seen[key] then
            seen[key] = true
            local kind = class_name(current)
            if kind == "CanvasPanel" or kind == "Overlay" then return current, kind end
            for _, child in ipairs(children(current)) do queue[#queue + 1] = child end
        end
    end
    return nil
end

local function live_widget(class_query)
    if type(FindAllOf) ~= "function" then return nil end
    local ok, list = pcall(FindAllOf, class_query)
    if not ok or not list then return nil end
    local count = 0
    pcall(function() count = #list end)
    if count == 0 then pcall(function() count = list:Num() end) end
    for index = math.min(tonumber(count) or 0, 128), 1, -1 do
        local object = nil
        pcall(function() object = list[index] end)
        if valid(object) and not engine.full_name(object):find("Default__", 1, true) then return object end
    end
    return nil
end

local function map_class()
    if valid(state.map_class) then return state.map_class end
    local live = live_widget("WBP_DominionMinimap_C")
    if live then state.map_class = engine.object_call(live, "GetClass") end
    return valid(state.map_class) and state.map_class or nil
end

local function stable_hud_root()
    if type(FindAllOf) ~= "function" then return nil end
    local ok, list = pcall(FindAllOf, "WBP_HUD_RootWidget_C")
    if not ok or not list then return nil end
    local candidates = {}
    pcall(function()
        for _, object in ipairs(list) do
            if valid(object) and not engine.full_name(object):find("Default__", 1, true) then
                candidates[#candidates + 1] = object
            end
        end
    end)
    for _, preferred in ipairs({ "HUDWidgetAlwaysOnTop", "HUDWidgetAlwaysActive" }) do
        for _, object in ipairs(candidates) do
            if engine.full_name(object):find(preferred, 1, true) then return object, preferred end
        end
    end
    for _, object in ipairs(candidates) do
        local name = engine.full_name(object)
        if not name:find("AlwaysDeactive", 1, true) and not name:find("Debug", 1, true) then
            return object, object_name(object)
        end
    end
    return candidates[1], candidates[1] and object_name(candidates[1]) or nil
end

local function hud_tree()
    local root, root_name = stable_hud_root()
    if not root then return nil, nil, "HUD root is unavailable" end
    state.hud_root = root_name or object_name(root)
    local tree, tree_root = nil, nil
    pcall(function() tree = root.WidgetTree end)
    if valid(tree) then pcall(function() tree_root = tree.RootWidget end) end
    if not valid(tree) or not valid(tree_root) then return nil, nil, "HUD widget tree is unavailable" end
    local host, host_kind = find_host(tree_root)
    if not host then return nil, nil, "HUD has no canvas or overlay host" end
    return tree, host, host_kind
end

local function add_canvas(parent, child, x, y, width, height, z)
    local slot = nil
    pcall(function() slot = parent:AddChildToCanvas(child) end)
    if not slot then return nil end
    pcall(function() slot:SetAutoSize(false) end)
    pcall(function() slot:SetPosition({ X = x, Y = y }) end)
    pcall(function() slot:SetSize({ X = width, Y = height }) end)
    if z then pcall(function() slot:SetZOrder(z) end) end
    return slot
end

local function attach_root(host, host_kind, canvas)
    local slot = nil
    if host_kind == "Overlay" then
        pcall(function() slot = host:AddChildToOverlay(canvas) end)
        if slot then
            pcall(function() slot:SetHorizontalAlignment(0) end)
            pcall(function() slot:SetVerticalAlignment(0) end)
        end
    else
        pcall(function() slot = host:AddChildToCanvas(canvas) end)
        if slot then
            pcall(function()
                slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
                slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
                slot:SetZOrder(870)
            end)
        end
    end
    return slot
end

local function viewport_size(controller)
    local width, height = 1920, 1080
    pcall(function()
        local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        local size, scale = layout:GetViewportSize(controller), layout:GetViewportScale(controller)
        width, height = size.X / scale, size.Y / scale
    end)
    return width, height
end

local function restore_pawn_map_view(pawn)
    if not valid(pawn) then pawn = engine.local_pawn() end
    if not valid(pawn) then return end
    local own = nil
    pcall(function() own = pawn.MapView end)
    if not valid(own) then return end

    local cur_x = nil
    pcall(function()
        local ex = {}
        own:GetViewExtent(ex, {})
        cur_x = numeric(ex.ViewExtentX) or numeric(ex.ExtentX) or numeric(ex.X) or numeric(ex[1])
    end)
    if not cur_x then
        pcall(function() cur_x = numeric(own.ViewExtentX) end)
    end

    -- Only repair pawn.MapView if it was severely corrupted by older mod versions
    -- (e.g. 300,000 units which broke the zoom stepping completely or 0/nil).
    -- NEVER clamp close-up zoom (10,000 - 35,000 units), which is the normal
    -- in-game zoom range when inspecting regional details on the world map.
    if cur_x and cur_x >= 250000 then
        pcall(function() own:SetViewExtent(65000, 65000) end)
        log.info(string.format("repaired corrupted pawn.MapView extent to 65000 (was %s)", tostring(cur_x)))
    end
end

local function make_view(pawn, range)
    restore_pawn_map_view(pawn)
    local extent_units = (range == 50 and 15000) or (range == 200 and 60000) or 30000

    local class = nil
    pcall(function() class = StaticFindObject("/Script/MinimapPlugin.MapViewComponent") end)
    if not valid(class) then return nil, "MapViewComponent class is unavailable" end
    local transform = {
        Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
        Translation = { X = 0, Y = 0, Z = 0 },
        Scale3D = { X = 1, Y = 1, Z = 1 },
    }
    local component = nil
    pcall(function() component = pawn:AddComponentByClass(class, false, transform, false) end)
    if not valid(component) then
        log.warn("could not add dedicated MapViewComponent to pawn")
        return nil, "could not create a dedicated map view"
    end
    pcall(function() component:SetAbsolute(false, true, false) end)
    pcall(function() component.RotationMode = 0 end)
    local own = nil
    pcall(function() own = pawn.MapView end)
    if valid(own) then
        local prof = nil
        pcall(function() prof = own:GetCollisionProfileName() end)
        if prof then pcall(function() component:SetCollisionProfileName(prof, true) end) end
        local bx = nil
        pcall(function() bx = own:GetUnscaledBoxExtent() end)
        if bx then pcall(function() component:SetBoxExtent({ X = bx.X, Y = bx.Y, Z = bx.Z }, true) end) end
        local ce = nil
        pcall(function() ce = own:GetCollisionEnabled() end)
        if ce ~= nil then pcall(function() component:SetCollisionEnabled(ce) end) end
    end
    pcall(function() component:SetViewExtent(extent_units, extent_units) end)
    state.view_is_dedicated = true
    log.info(string.format("minimap created dedicated MapViewComponent (%d units for %dm)", extent_units, range))
    return component
end

local function destroy_ui()
    local pawn = engine.local_pawn()
    if state.pawn_key and engine.full_name(pawn) == state.pawn_key then
        if valid(state.holder) then pcall(function() state.holder:SetVisibility(2) end) end
        restore_pawn_map_view(pawn)
        if valid(state.widget) then pcall(function() state.widget:CleanupListeners() end) end
        if valid(state.clip_box) then pcall(function() state.clip_box:RemoveFromParent() end) end
        if valid(state.panel) then pcall(function() state.panel:RemoveFromParent() end) end
        if valid(state.holder) then pcall(function() state.holder:RemoveFromParent() end) end
        if valid(state.view) and state.view_is_dedicated then
            pcall(function() state.view:DestroyComponent() end)
        end
    end
    state.widget, state.clip_box, state.view, state.holder, state.panel, state.panel_slot = nil, nil, nil, nil, nil, nil
    state.mapbox, state.chest_layer, state.tree, state.markers = nil, nil, nil, {}
    state.north_widget, state.north_slot = nil, nil
    state.compass_needle, state.orb_texts, state.orb_discs = nil, nil, nil
    state.ring_widget = nil
    state.surface_bg_found = false
    state.pawn_key, state.shown, state.targets, state.projected = nil, 0, 0, 0
    state.backgrounds, state.icons, state.projection = 0, 0, nil
    state.view_is_dedicated = false
    state.map_ui_api, state.world_map = nil, nil
    state.rb_step = 0
end

local function resize_map_widget(widget, size)
    if not valid(widget) then return end
    pcall(function() widget.InitialMapSize = { X = size, Y = size } end)
    local wslot = nil
    pcall(function() wslot = widget.Slot end)
    if valid(wslot) and class_name(wslot) == "CanvasPanelSlot" then
        pcall(function()
            wslot:SetPosition({ X = 0, Y = 0 })
            wslot:SetSize({ X = size, Y = size })
        end)
    end
end

local function fix_edges(widget)
    if not valid(widget) then return end
    local queue = { widget }
    for index = 1, 400 do
        local item = queue[index]
        if not item then break end
        local oname = object_name(item)
        local cname = class_name(item)
        if oname:find("Shadow", 1, true) or oname:find("Vignette", 1, true) or oname:find("Frame", 1, true)
            or cname:find("Shadow", 1, true) or cname:find("Vignette", 1, true) or cname:find("Frame", 1, true) then
            pcall(function() item:SetVisibility(1) end)
            pcall(function() item:SetRenderOpacity(0.0) end)
        end
        for _, child in ipairs(children(item)) do queue[#queue + 1] = child end
    end
    pcall(function()
        if valid(widget.Overlay_Fogs) then
            widget.Overlay_Fogs:SetVisibility(1)
            widget.Overlay_Fogs:SetRenderOpacity(0.0)
        end
    end)
    pcall(function() widget:SetFogRevealedRegions({ R = 1.0, G = 1.0, B = 1.0, A = 1.0 }) end)
    pcall(function() widget.FillColor = { R = 0, G = 0, B = 0, A = 0 } end)
    local rb = nil
    pcall(function() rb = widget.RetainerBox_Minimap end)
    if valid(rb) then
        local em = nil
        pcall(function() em = rb:GetEffectMaterial() end)
        if valid(em) and class_name(em) == "MaterialInstanceDynamic" then
            pcall(function()
                em.VectorParameterValues:ForEach(function(_, item)
                    local entry = item:get()
                    local name = entry.ParameterInfo.Name:ToString()
                    local val = entry.ParameterValue
                    local r = numeric(val and val.R)
                    local g = numeric(val and val.G)
                    local b = numeric(val and val.B)
                    if r and g and b and r > 0.9 and g > 0.9 and b > 0.9 then
                        em:SetVectorParameterValue(FName(name), { R = r, G = g, B = b, A = 0 })
                    end
                end)
            end)
        end
    end
end

local function each_array(array, callback)
    if array == nil or type(callback) ~= "function" then return 0 end
    local count = 0
    local function visit(entry)
        local value = entry
        if not valid(value) then pcall(function() value = entry:get() end) end
        if valid(value) and callback(value) then count = count + 1 end
    end
    if type(array) == "table" then
        for _, entry in ipairs(array) do visit(entry) end
    else
        pcall(function() array:ForEach(function(_, entry) visit(entry) end) end)
    end
    return count
end

local function connect_map_tracker()
    if not valid(state.widget) then return false end
    local function background_count()
        local count = 0
        pcall(function() count = tonumber(state.widget.Canvas_Backgrounds:GetChildrenCount()) or 0 end)
        return count
    end
    local existing = background_count()
    if existing == 0 then
        pcall(function() state.widget:SetupListeners() end)
        existing = background_count()
    end
    pcall(function() state.widget:SetupViewListener() end)
    local library, tracker, direct = nil, nil, nil
    local pawn = engine.local_pawn()
    pcall(function() library = StaticFindObject("/Script/MinimapPlugin.Default__MapFunctionLibrary") end)
    if valid(library) then
        tracker = engine.object_call(library, "GetMapTracker", pawn)
            or engine.object_call(library, "GetMapTracker", engine.local_controller())
        direct = engine.object_call(library, "GetFirstMapBackground", pawn)
            or engine.object_call(library, "GetFirstMapBackground", engine.local_controller())
    end
    state.tracker = tracker
    local backgrounds, icons = nil, nil
    pcall(function() backgrounds = tracker:GetMapBackgrounds() end)
    pcall(function() icons = tracker:GetMapIcons() end)
    state.backgrounds = existing
    if state.backgrounds == 0 then
        state.backgrounds = each_array(backgrounds, function(item)
            return pcall(function() state.widget:AddMapBackground(item) end)
        end)
    end
    if state.backgrounds == 0 and valid(direct) then
        if pcall(function() state.widget:AddMapBackground(direct) end) then state.backgrounds = 1 end
    end
    if state.backgrounds == 0 and type(FindAllOf) == "function" then
        local world = engine.full_name(engine.object_call(pawn, "GetWorld"))
        local ok, loaded = pcall(FindAllOf, "MapBackground")
        if ok and type(loaded) == "table" and world ~= "" then
            state.backgrounds = each_array(loaded, function(item)
                if engine.full_name(engine.object_call(item, "GetWorld")) ~= world then return false end
                return pcall(function() state.widget:AddMapBackground(item) end)
            end)
        end
    end
    local function icon_count()
        local count = 0
        pcall(function()
            local b = state.widget.Canvas_IconsBelowFog
            local a = state.widget.Canvas_IconsAboveFog
            if valid(b) then count = count + (tonumber(b:GetChildrenCount()) or 0) end
            if valid(a) then count = count + (tonumber(a:GetChildrenCount()) or 0) end
        end)
        return count
    end
    local existing_icons = icon_count()
    if existing_icons == 0 and valid(tracker) then
        state.icons = each_array(icons, function(item)
            return pcall(function() state.widget:AddMapIcon(item) end)
        end)
    else
        state.icons = existing_icons
    end
    log.info(("minimap native sources: tracker=%s, backgrounds=%d, icons=%d")
        :format(tostring(valid(tracker)), state.backgrounds, state.icons))
end

local function filter_backgrounds(widget)
    if not valid(widget) then return false end
    local canvas = nil
    pcall(function() canvas = widget.Canvas_Backgrounds end)
    if not valid(canvas) then return false end
    local count = 0
    pcall(function() count = canvas:GetChildrenCount() end)
    local surface_found = false
    for i = 0, count - 1 do
        local child = nil
        pcall(function() child = canvas:GetChildAt(i) end)
        if valid(child) then
            local res = nil
            local img = nil
            pcall(function() img = child.ImageBackground end)
            if valid(img) then
                pcall(function() res = img.Brush.ResourceObject end)
            end
            if not valid(res) then
                local q = { child }
                while #q > 0 do
                    local c = table.remove(q, 1)
                    if valid(c) then
                        if object_name(c) == "ImageBackground" then
                            pcall(function() res = c.Brush.ResourceObject end)
                            if valid(res) then break end
                        end
                        for _, sub in ipairs(children(c)) do q[#q + 1] = sub end
                    end
                end
            end

            local tex_name = ""
            if valid(res) and class_name(res) == "MaterialInstanceDynamic" then
                local tex = nil
                pcall(function() tex = res:K2_GetTextureParameterValue(FName("Texture")) end)
                if valid(tex) then tex_name = object_name(tex) end
            end

            local lower = tex_name:lower()
            if lower:find("underground", 1, true) or lower:find("cave", 1, true) or lower:find("dungeon", 1, true) then
                pcall(function() child:SetVisibility(1) end)
                pcall(function() child:SetRenderOpacity(0.0) end)
            elseif lower:find("landmass", 1, true) or lower:find("worldmap", 1, true) or lower == "" then
                surface_found = true
                pcall(function() child:SetVisibility(3) end)
                pcall(function() child:SetRenderOpacity(1.0) end)
            end
        end
    end
    return surface_found
end

local function ensure_sea_background(widget)
    if not valid(widget) then return end
    local sea = nil
    pcall(function() sea = widget.Image_OpaqueBackground end)
    if valid(sea) then
        pcall(function() sea:SetVisibility(3) end)
        pcall(function() sea:SetRenderOpacity(1.0) end)
    end
end

local function initialize_map_layout(widget)
    pcall(function() state.holder:ForceLayoutPrepass() end)
    local sized = pcall(function() widget:RetryMapSize() end)
    local broadcast = pcall(function() widget:BroadcastMapView() end)
    pcall(function() widget:ForceLayoutPrepass() end)
    log.info(("minimap layout calls: size=%s, view broadcast=%s"):format(tostring(sized), tostring(broadcast)))
end

local function clip_minimap(widget)
    if not valid(state.clip_box) or not valid(widget) then return end
    local grb = nil
    pcall(function() grb = widget.RetainerBox_Minimap end)
    if not valid(grb) then return end
    local mid = nil
    pcall(function() mid = grb:GetEffectMaterial() end)
    if not valid(mid) then return end
    local mat = nil
    pcall(function() mat = mid.Parent end)
    if not valid(mat) then mat = mid end
    local tp = nil
    pcall(function() tp = grb.TextureParameter end)
    local ok = pcall(function() state.clip_box:SetEffectMaterial(mat) end)
    if tp ~= nil then pcall(function() state.clip_box:SetTextureParameter(tp) end) end
    if ok then
        pcall(function() grb:SetRetainRendering(false) end)
        pcall(function() state.clip_box:SetRenderingPhase(0, 1) end)
        pcall(function() state.clip_box:RequestRender() end)
    end
end

local function mask_refresh()
    if not valid(state.clip_box) or not valid(state.widget) then return end
    pcall(function() state.clip_box:SetRetainRendering(false) end)
    pcall(function() state.clip_box:SetRetainRendering(true) end)
    clip_minimap(state.widget)
    pcall(function() state.clip_box:RequestRender() end)
end

local function hide_minimap_labels(widget)
    if not valid(widget) then return end
    local q = { widget }
    for index = 1, 150 do
        local curr = q[index]
        if not curr then break end
        local cn = class_name(curr)
        if cn == "WBP_Dominion_MinimapRegionLabel_Icon_C" then
            pcall(function()
                curr:SetRenderOpacity(0.0)
                curr:SetVisibility(1)
            end)
        elseif cn == "WBP_Dominion_MinimapInternal_Icon_C" then
            pcall(function()
                if valid(curr.IconLabel) then
                    curr.IconLabel:SetRenderOpacity(0.0)
                    curr.IconLabel:SetVisibility(1)
                end
                if valid(curr.TooltipLabel) then
                    curr.TooltipLabel:SetRenderOpacity(0.0)
                    curr.TooltipLabel:SetVisibility(1)
                end
            end)
        end
        for _, child in ipairs(children(curr)) do q[#q + 1] = child end
    end
end

local function deactivate_minimap_widget(widget)
    if not valid(widget) then return end
    pcall(function()
        if widget:IsActivated() then
            widget:DeactivateWidget()
        end
    end)
end

local function update_world_map_labels()
    local wm = live_widget("WBP_TopNav_Map_C")
    if not valid(wm) then return end
    local is_vis = false
    pcall(function() is_vis = wm:IsVisible() end)
    if not is_vis then return end

    local extent = 65000
    local pawn = engine.local_pawn()
    if valid(pawn) and valid(pawn.MapView) then
        local ex = {}
        pcall(function() pawn.MapView:GetViewExtent(ex, {}) end)
        extent = numeric(ex.ViewExtentX) or numeric(ex.ExtentX) or numeric(ex.X) or numeric(ex[1]) or 65000
    end

    local target_scale = 1.0
    if extent >= 50000 then
        target_scale = 0.40
    elseif extent >= 30000 then
        target_scale = 0.65
    end

    local q = { wm }
    for index = 1, 350 do
        local curr = q[index]
        if not curr then break end
        local cn = class_name(curr)
        if cn == "WBP_Dominion_MinimapRegionLabel_Icon_C" then
            pcall(function()
                curr:SetRenderScale({ X = target_scale, Y = target_scale })
                curr:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
            end)
        end
        for _, ch in ipairs(children(curr)) do q[#q + 1] = ch end
    end
end

local function is_big_map_open()
    local now = engine.real_time_seconds()
    if not valid(state.map_ui_api) then
        if now >= (state.next_api_find or 0) then
            state.next_api_find = now + 3.0
            pcall(function() state.map_ui_api = FindFirstOf("MapUIAPI") end)
        end
    end
    if valid(state.map_ui_api) then
        local showing = nil
        pcall(function() showing = state.map_ui_api:IsShowingMap() end)
        if showing == true then return true end
    end
    if not valid(state.world_map) then
        if now >= (state.next_world_map_find or 0) then
            state.next_world_map_find = now + 3.0
            state.world_map = live_widget("WBP_TopNav_Map_C")
        end
    end
    if valid(state.world_map) then
        local vis = nil
        pcall(function() vis = state.world_map:IsVisible() end)
        if vis == true then return true end
    end
    return false
end

local function initialize_native_map()
    if not valid(state.widget) or not valid(state.view) then return false end
    local D = settings() and settings().size or 250
    local map_size = math.floor(D * 0.92 + 0.5)
    resize_map_widget(state.widget, map_size)
    pcall(function() state.widget:SetMapView(state.view) end)
    pcall(function() state.widget.bIsCircular = true end)
    pcall(function() state.widget:ReinitShape() end)
    pcall(function() state.widget:RetryMapSize() end)
    local bg_count = 0
    pcall(function() bg_count = state.widget.Canvas_Backgrounds:GetChildrenCount() end)
    if bg_count == 0 then
        pcall(function() state.widget:InitFillBackground() end)
    end
    connect_map_tracker()
    if filter_backgrounds(state.widget) then state.surface_bg_found = true end
    ensure_sea_background(state.widget)
    fix_edges(state.widget)
    clip_minimap(state.widget)
    hide_minimap_labels(state.widget)
    deactivate_minimap_widget(state.widget)
    pcall(function() state.widget:SetVisibility(3) end)
    if valid(state.holder) then pcall(function() state.holder:SetVisibility(3) end) end
    if valid(state.clip_box) then
        pcall(function() state.clip_box:SetRenderingPhase(0, 1) end)
        pcall(function() state.clip_box:RequestRender() end)
    else
        local retainer = nil
        pcall(function() retainer = state.widget.RetainerBox_Minimap end)
        if valid(retainer) then
            pcall(function() retainer:SetRenderingPhase(0, 1) end)
            pcall(function() retainer:RequestRender() end)
        end
    end
    state.stage, state.next_native = "RUNNING", 0
    return true
end

local function request_render_minimap()
    if valid(state.clip_box) then
        pcall(function() state.clip_box:RequestRender() end)
    else
        local retainer = nil
        pcall(function() retainer = state.widget.RetainerBox_Minimap end)
        if valid(retainer) then
            pcall(function() retainer:RequestRender() end)
        end
    end
end

local function refresh_native_map()
    if not valid(state.widget) then return end
    request_render_minimap()
    local now = engine.real_time_seconds()
    local since = now - (state.built_at or now)
    if valid(state.clip_box) and (state.rb_step or 0) < #(state.rb_schedule or {}) then
        if since >= state.rb_schedule[(state.rb_step or 0) + 1] then
            state.rb_step = (state.rb_step or 0) + 1
            mask_refresh()
        end
    end
    if now >= state.next_native then
        state.next_native = now + 2.0
        deactivate_minimap_widget(state.widget)
        hide_minimap_labels(state.widget)
        if not state.surface_bg_found or (now - (state.last_bg_refresh or 0) > 4.0) then
            state.last_bg_refresh = now
            if filter_backgrounds(state.widget) then
                state.surface_bg_found = true
            end
            ensure_sea_background(state.widget)
        end
    end
end

local function create_text(tree, text, size, color, center_align)
    local widget = construct(tree, "TextBlock")
    if not widget then return nil end
    pcall(function() widget:SetText(FText(text)) end)
    pcall(function()
        local font = widget.Font
        font.Size = size
        widget:SetFont(font)
    end)
    pcall(function() widget:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end)
    pcall(function() widget:SetShadowOffset({ X = 1, Y = 1 }) end)
    pcall(function() widget:SetShadowColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.9 }) end)
    if center_align then
        pcall(function() widget:SetJustification(1) end)
    end
    pcall(function() widget:SetVisibility(3) end)
    return widget
end

local function read_player_stats()
    local pawn = engine.local_pawn()
    if not valid(pawn) then return nil end

    local hp, hp_max = 100, 100
    local health_comp = engine.field_object(pawn, { "HealthComponent", "BP_Components_Health" })
    if valid(health_comp) then
        local c = tonumber(engine.call(health_comp, "GetHealth"))
        local m = tonumber(engine.call(health_comp, "GetMaxHealth"))
        if c and m and m > 0 then
            hp, hp_max = math.max(0, math.floor(c + 0.5)), math.floor(m + 0.5)
        end
    end

    local prayer, prayer_max = 99, 99
    local shield_comp = engine.object_call(pawn, "GetVitalShieldComponent")
        or engine.field_object(pawn, { "BP_Components_VitalShield", "VitalShieldComponent" })
    if valid(shield_comp) then
        local sc = tonumber(engine.call(shield_comp, "GetCurrentVitalShield"))
        local sm = tonumber(engine.call(shield_comp, "GetMaxVitalShield"))
        if sc and sm and sm > 0 then
            prayer, prayer_max = math.max(0, math.floor(sc + 0.5)), math.floor(sm + 0.5)
        end
    end

    local stamina, stamina_max = 100, 100
    local stamina_comp = engine.field_object(pawn, { "BP_Components_Stamina", "StaminaComponent" })
    if valid(stamina_comp) then
        local s = tonumber(engine.call(stamina_comp, "GetStamina"))
        local sm = tonumber(engine.call(stamina_comp, "GetMaxStamina"))
        if s and sm and sm > 0 then
            stamina, stamina_max = math.max(0, math.min(100, math.floor((s / sm) * 100 + 0.5))), 100
        end
    end

    local spec, spec_max = 100, 100
    local spec_comp = engine.object_call(pawn, "GetSpecialChargeComponent")
        or engine.field_object(pawn, { "BP_Components_SpecialCharge", "SpecialChargeComponent" })
    if valid(spec_comp) then
        local sp = tonumber(engine.call(spec_comp, "GetSpecialCharge"))
        local spm = tonumber(engine.call(spec_comp, "GetMaxSpecialCharge"))
        if sp and spm and spm > 0 then
            if spm == 100 then
                spec = math.max(0, math.floor(sp + 0.5))
            else
                spec = math.max(0, math.min(100, math.floor((sp / spm) * 100 + 0.5)))
            end
        end
    end

    return {
        hp = hp, hp_max = hp_max,
        prayer = prayer, prayer_max = prayer_max,
        stamina = stamina, stamina_max = stamina_max,
        spec = spec, spec_max = spec_max,
    }
end

local function update_orbs()
    if not state.orb_texts then return end
    local stats = read_player_stats()
    if not stats then return end

    local green = { R = 0.0, G = 1.0, B = 0.0, A = 1.0 }
    local red = { R = 1.0, G = 0.2, B = 0.2, A = 1.0 }
    local dim = { R = 0.65, G = 0.65, B = 0.65, A = 1.0 }
    local orange = { R = 1.0, G = 0.55, B = 0.1, A = 1.0 }

    if state.orb_texts.hp and valid(state.orb_texts.hp) then
        pcall(function()
            state.orb_texts.hp:SetText(FText(tostring(stats.hp)))
            state.orb_texts.hp:SetColorAndOpacity({
                SpecifiedColor = stats.hp <= 25 and red or green, ColorUseRule = 0 })
        end)
    end

    if state.orb_texts.prayer and valid(state.orb_texts.prayer) then
        pcall(function()
            state.orb_texts.prayer:SetText(FText(tostring(stats.prayer)))
            state.orb_texts.prayer:SetColorAndOpacity({
                SpecifiedColor = stats.prayer <= 10 and dim or green, ColorUseRule = 0 })
        end)
    end

    if state.orb_texts.stamina and valid(state.orb_texts.stamina) then
        pcall(function()
            state.orb_texts.stamina:SetText(FText(tostring(stats.stamina)))
            state.orb_texts.stamina:SetColorAndOpacity({
                SpecifiedColor = stats.stamina <= 20 and orange or green, ColorUseRule = 0 })
        end)
    end

    if state.orb_texts.special and valid(state.orb_texts.special) then
        pcall(function()
            state.orb_texts.special:SetText(FText(tostring(stats.spec)))
            state.orb_texts.special:SetColorAndOpacity({
                SpecifiedColor = stats.spec < 25 and dim or green, ColorUseRule = 0 })
        end)
    end
end

local function build()
    local value, controller, pawn = settings(), engine.local_controller(), engine.local_pawn()
    if not value or not controller or not pawn then return false, "local player is unavailable" end
    local class = map_class()
    if not class then return false, "open the world map once so Dragonwilds loads its minimap widget" end
    local tree, host, host_kind = hud_tree()
    if not tree then return false, host_kind end
    local view, view_error = make_view(pawn, value.range)
    if not view then return false, view_error end
    local library = nil
    pcall(function() library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end)
    local widget = nil
    if valid(library) then pcall(function() widget = library:Create(controller, class, controller) end) end
    if not valid(widget) then
        if state.view_is_dedicated then pcall(function() view:DestroyComponent() end) end
        return false, "map widget creation failed"
    end

    for _, entry in ipairs({
        { "bIsCircular", true }, { "bEnableBoxSelect", false }, { "bDrawCamera", false },
        { "bAutoActivate", false }, { "bSupportsActivationFocus", false },
        { "IconScale", 0.8 }, { "AutoLocateMapView", 0 },
        { "FillColor", { R = 0, G = 0, B = 0, A = 0 } },
    }) do pcall(function() widget[entry[1]] = entry[2] end) end
    deactivate_minimap_widget(widget)

    pcall(function() widget:SetMapView(view) end)
    pcall(function() widget:ReinitShape() end)
    fix_edges(widget)

    local is_osrs = value.osrsHUD ~= false
    local D = value.size
    local panel_w = is_osrs and (D + 70) or D
    local panel_h = is_osrs and (D + 30) or D
    local map_x = is_osrs and 70 or 0
    local map_y = is_osrs and 12 or 0

    local holder = construct(tree, "CanvasPanel")
    if not holder or not attach_root(host, host_kind, holder) then
        if state.view_is_dedicated then pcall(function() view:DestroyComponent() end) end
        return false, "minimap HUD container could not be attached"
    end
    pcall(function() holder:SetVisibility(3) end)

    local panel = construct(tree, "CanvasPanel")
    local panel_slot = add_canvas(holder, panel, 0, 0, panel_w, panel_h, 1)
    if not panel_slot then
        pcall(function() holder:RemoveFromParent() end)
        pcall(function() view:DestroyComponent() end)
        return false, "minimap panel slot could not be placed"
    end
    pcall(function() panel:SetVisibility(3) end)

    -- 1. Dark circular backdrop disc (z=0)
    local disc_tex = load_texture("disc_dark")
    if disc_tex then
        local disc = create_image(tree, disc_tex)
        if disc then
            add_canvas(panel, disc, map_x + D * 0.05, map_y + D * 0.05, D * 0.90, D * 0.90, 0)
        end
    end

    -- 2. Map container canvas (z=1, size 92% of D so it fits neatly under the metallic ring bezel)
    local mapbox = construct(tree, "CanvasPanel")
    local map_size = math.floor(D * 0.92 + 0.5)
    resize_map_widget(widget, map_size)
    local map_inset = (D - map_size) * 0.5
    local mapbox_slot = add_canvas(panel, mapbox, map_x + map_inset, map_y + map_inset, map_size, map_size, 1)
    if not mapbox_slot then
        pcall(function() holder:RemoveFromParent() end)
        pcall(function() view:DestroyComponent() end)
        return false, "minimap mapbox could not be placed"
    end
    pcall(function() mapbox:SetVisibility(3) end)
    pcall(function() mapbox:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)

    -- 3. Retainer box with circle mask for the map widget
    local clip_box = construct(tree, "RetainerBox")
    local content_placed = false
    if clip_box then
        pcall(function() clip_box:SetContent(widget) end)
        local clip_slot = add_canvas(mapbox, clip_box, 0, 0, map_size, map_size, 0)
        if clip_slot then
            content_placed = true
            state.clip_box = clip_box
            pcall(function() clip_box:SetVisibility(3) end)
        end
    end
    if not content_placed then
        content_placed = add_canvas(mapbox, widget, 0, 0, map_size, map_size, 0) ~= nil
    end

    -- 4. Chest and POI markers layer inside Canvas_IconsAboveFog (z=100) or fallback inside mapbox (z=20)
    local canvas = engine.field_object(widget, { "Canvas_IconsAboveFog" })
    local chest_layer = nil
    if valid(canvas) then
        local map_tree = engine.field_object(widget, { "WidgetTree" }) or tree
        chest_layer = construct(map_tree, "CanvasPanel") or construct(tree, "CanvasPanel")
        if chest_layer then
            local slot = add_canvas(canvas, chest_layer, 0, 0, 0, 0, 100)
            if slot then
                pcall(function()
                    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
                    slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
                    chest_layer:SetVisibility(3)
                end)
            else
                chest_layer = nil
            end
        end
    end
    if not valid(chest_layer) then
        chest_layer = construct(tree, "CanvasPanel")
        if chest_layer then
            add_canvas(mapbox, chest_layer, 0, 0, map_size, map_size, 20)
            pcall(function() chest_layer:SetVisibility(3) end)
        end
    end

    if not content_placed or not chest_layer then
        pcall(function() holder:RemoveFromParent() end)
        pcall(function() view:DestroyComponent() end)
        return false, "minimap contents could not be placed"
    end

    -- 5. Metallic gold bezel ring framing the minimap disc (z=30, size D x D)
    local ring_tex = load_texture("minimap_ring")
    if ring_tex then
        local ring = create_image(tree, ring_tex)
        if ring then
            add_canvas(panel, ring, map_x, map_y, D, D, 30)
            state.ring_widget = ring
        end
    end

    local NS = math.floor(D * 0.12 + 0.5)
    local mcx = map_x + D * 0.5
    local mcy = map_y + D * 0.5
    local R = D * 0.5

    if is_osrs then
        -- 6. OSRS Compass Orb at top-left of the disc
        local compass_cx = mcx - R * 0.766
        local compass_cy = mcy - R * 0.643

        local c_disc_tex = load_texture("osrs_compass_disc")
        if c_disc_tex then
            local c_disc = create_image(tree, c_disc_tex)
            if c_disc then
                add_canvas(panel, c_disc, compass_cx - 22, compass_cy - 22, 44, 44, 35)
            end
        end

        local c_needle_tex = load_texture("osrs_compass_needle")
        if c_needle_tex then
            local c_needle = create_image(tree, c_needle_tex)
            if c_needle then
                add_canvas(panel, c_needle, compass_cx - 14, compass_cy - 14, 28, 28, 36)
                pcall(function() c_needle:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
                state.compass_needle = c_needle
            end
        end

        -- 7. 4 Status Orbs cascading down the left side: Health, Prayer, Stamina, Special Attack
        state.orb_texts = {}
        state.orb_discs = {}
        local badge_tex = load_texture("osrs_badge")
        local bezel_tex = load_texture("osrs_bezel")

        local orbs = {
            { id = "hp", angle = 195, disc = "osrs_disc_health", icon = "osrs_heart", val = "100" },
            { id = "prayer", angle = 168, disc = "osrs_disc_prayer", icon = "osrs_prayer", val = "99" },
            { id = "stamina", angle = 140, disc = "osrs_disc_stamina", icon = "osrs_stamina", val = "100" },
            { id = "special", angle = 112, disc = "osrs_disc_special", icon = "osrs_special", val = "100" },
        }

        for _, o in ipairs(orbs) do
            local rad = math.rad(o.angle)
            local ocx = mcx + (R - 2) * math.cos(rad)
            local ocy = mcy + (R - 2) * math.sin(rad)

            -- Badge pill on the left: size 42x22, sits at ocx - 20 - 42 + 8
            local bx = ocx - 20 - 42 + 8
            local by = ocy - 11
            if badge_tex then
                local b_img = create_image(tree, badge_tex)
                if b_img then add_canvas(panel, b_img, bx, by, 42, 22, 31) end
            end
            local txt = create_text(tree, o.val, 12, { R = 0.0, G = 1.0, B = 0.0, A = 1.0 }, true)
            if txt then
                add_canvas(panel, txt, bx + 4, by + 2, 30, 18, 32)
                state.orb_texts[o.id] = txt
            end

            -- Circular fill disc: size 30x30, z=33
            local d_tex = load_texture(o.disc)
            if d_tex then
                local d_img = create_image(tree, d_tex)
                if d_img then
                    add_canvas(panel, d_img, ocx - 15, ocy - 15, 30, 30, 33)
                    state.orb_discs[o.id] = d_img
                end
            end

            -- Icon: size 18x18, z=34
            local ic_tex = load_texture(o.icon)
            if ic_tex then
                local ic_img = create_image(tree, ic_tex)
                if ic_img then add_canvas(panel, ic_img, ocx - 9, ocy - 9, 18, 18, 34) end
            end

            -- Stone bezel: size 40x40, z=35
            if bezel_tex then
                local bz_img = create_image(tree, bezel_tex)
                if bz_img then add_canvas(panel, bz_img, ocx - 20, ocy - 20, 40, 40, 35) end
            end
        end
    else
        -- Fallback: minimal single north indicator on bezel ring
        local north_tex = load_texture("minimap_north")
        local north_widget = nil
        if north_tex then north_widget = create_image(tree, north_tex) end
        if not north_widget then
            north_widget = create_text(tree, "N", 14, { R = 0.95, G = 0.78, B = 0.32, A = 1.0 }, true)
            NS = 18
        end
        local north_slot = nil
        if north_widget then
            north_slot = add_canvas(panel, north_widget, (D - NS) * 0.5, -NS * 0.5, NS, NS, 40)
        end
        state.north_widget, state.north_slot = north_widget, north_slot
    end

    pcall(function() widget:SetVisibility(3) end)

    state.tree, state.widget, state.view = tree, widget, view
    state.holder, state.panel, state.panel_slot = holder, panel, panel_slot
    state.mapbox, state.chest_layer = mapbox, chest_layer
    state.north_size = NS
    state.pawn_key = engine.full_name(pawn)
    state.stage, state.error, state.next_markers = "INITIALIZING", nil, 0
    state.next_native, state.built_at = 0, engine.real_time_seconds()
    log.info("in-game minimap attached to " .. tostring(state.hud_root)
        .. "; waiting for native widget initialization")
    return true
end

local function view_coordinates(world, view, clamp)
    view = view or state.view
    if not valid(view) then return nil end
    local first, second = {}, {}
    local ok, a, b, c = pcall(function()
        return view:GetViewCoordinates({ X = world.X, Y = world.Y, Z = world.Z or 0 }, clamp ~= false, first, second)
    end)
    if not ok then return nil end
    local function number_field(value, key)
        local number = nil
        pcall(function() number = numeric(value[key]) end)
        return number
    end
    local u = number_field(first, "U") or number_field(second, "U")
        or number_field(first, "X") or number_field(second, "X")
    local v = number_field(first, "V") or number_field(second, "V")
        or number_field(first, "Y") or number_field(second, "Y")
    if u and v then return u, v end
    if tonumber(b) and tonumber(c) then return tonumber(b), tonumber(c) end
    if tonumber(a) and tonumber(b) then return tonumber(a), tonumber(b) end
    return nil
end

local function world_position(actor)
    local point = engine.call(actor, "K2_GetActorLocation") or engine.call(actor, "GetActorLocation")
    if not point then return nil end
    local ok, x, y, z = pcall(function() return numeric(point.X), numeric(point.Y), numeric(point.Z) end)
    if ok and x and y then return { X = x, Y = y, Z = z or 0 } end
end

local function chest_projection(origin, range)
    local u, v = view_coordinates(origin)
    local extent_units = (range == 50 and 15000) or (range == 200 and 60000) or 30000
    local sample = extent_units * 0.5
    local ux, vx = view_coordinates({ X = origin.X + sample, Y = origin.Y, Z = origin.Z })
    local uy, vy = view_coordinates({ X = origin.X, Y = origin.Y + sample, Z = origin.Z })
    if u and v and ux and vx and uy and vy then
        local x_length = (ux - u)^2 + (vx - v)^2
        local y_length = (uy - u)^2 + (vy - v)^2
        if x_length > 0.02 and x_length < 0.85 and y_length > 0.02 and y_length < 0.85 then
            return function(target)
                local x, y = view_coordinates(target)
                if x and y then return 0.5 + x - u, 0.5 + y - v end
            end, "native"
        end
    end
    return function(target)
        return 0.5 + (target.Y - origin.Y) / extent_units,
            0.5 - (target.X - origin.X) / extent_units
    end, "world"
end

local function soft_object_path(v)
    if v == nil then return nil end
    local ok_oid, oid = pcall(function() return v:GetObjectID() end)
    if ok_oid and oid ~= nil then
        local ok_an, an = pcall(function() return oid:GetAssetPathName() end)
        if ok_an and an ~= nil then
            local ok_str, s = pcall(function() return an:ToString() end)
            if ok_str and type(s) == "string" and s ~= "" and s ~= "None" then
                local ok_sub, sub = pcall(function() return oid:GetSubPathString() end)
                if ok_sub and sub ~= nil then
                    local ok_ss, ss = pcall(function() return sub:ToString() end)
                    if ok_ss and type(ss) == "string" and ss ~= "" then
                        return s .. ":" .. ss
                    end
                end
                return s
            end
        end
    end
    local ok_sop, sop = pcall(function() return v:ToSoftObjectPath():ToString() end)
    if ok_sop and type(sop) == "string" and sop ~= "" and sop ~= "None" then
        return sop
    end
    local ok_str, str = pcall(function() return v:ToString() end)
    if ok_str and type(str) == "string" and str ~= "" and str ~= "None" and not str:find("<") then
        return str
    end
    return nil
end

local function resolve_soft_asset(val)
    if not val then return nil end
    if valid(val) then return val end
    local path = soft_object_path(val)
    if path and path ~= "" and path ~= "None" then
        local obj = nil
        pcall(function() obj = StaticFindObject(path) end)
        if valid(obj) then return obj end
        local pkg = path:match("^([^%.]+)")
        local leaf = path:match("([^/%.]+)$")
        if pkg and leaf then
            pcall(function() obj = StaticFindObject(pkg .. "." .. leaf) end)
            if valid(obj) then return obj end
        end
    end
    local ok_get, got = pcall(function() return val:Get() end)
    if ok_get and valid(got) then return got end
    return nil
end

local read_lore_cache = {}

local function is_lore_read(actor, controller)
    if not valid(actor) then return false end
    local key = engine.full_name(actor)
    if key == "" then
        pcall(function() key = actor:GetName() end)
    end
    if key ~= "" and read_lore_cache[key] == true then return true end

    controller = controller or engine.local_controller()

    -- 1. Direct boolean flags
    local direct_bools = { "bHasBeenRead", "HasBeenRead", "bIsRead", "IsRead", "bRead", "bWasRead" }
    for _, name in ipairs(direct_bools) do
        local ok, val = pcall(function() return actor[name] end)
        if ok and type(val) == "boolean" and val == true then
            if key ~= "" then read_lore_cache[key] = true end
            return true
        end
    end

    -- 2. Journal unlock check via UJournalComponent and UJournalFunctionLibrary
    local entry_fields = { "JournalEntry", "Entry", "JournalEntryData", "JournalEntry_VelgarsWrath", "LoreEntry", "JournalData" }
    local JFL = nil
    pcall(function() JFL = StaticFindObject("/Script/Dominion.Default__JournalFunctionLibrary") end)
    local jc = nil
    if controller then
        pcall(function() jc = controller:GetJournalComponent() end)
    end

    for _, f in ipairs(entry_fields) do
        local ok, val = pcall(function() return actor[f] end)
        if ok and val ~= nil then
            local entry_obj = resolve_soft_asset(val)
            if valid(entry_obj) then
                if valid(jc) then
                    local ok_unl, unl = pcall(function() return jc:IsJournalEntryUnlocked(entry_obj) end)
                    if ok_unl and unl == true then
                        if key ~= "" then read_lore_cache[key] = true end
                        return true
                    end
                end
                if valid(JFL) and controller then
                    local ok_unl, unl = pcall(function() return JFL:IsJournalEntryUnlocked(entry_obj, controller) end)
                    if ok_unl and unl == true then
                        if key ~= "" then read_lore_cache[key] = true end
                        return true
                    end
                end
            end
        end
    end

    -- 3. Static mesh comparison on Book component
    local book_comp = nil
    pcall(function() book_comp = actor.Book or actor.StaticMeshComponent or actor.Mesh end)
    if valid(book_comp) then
        local cur_mesh = nil
        pcall(function() cur_mesh = book_comp:GetStaticMesh() end)
        if valid(cur_mesh) then
            local mesh_name = ""
            pcall(function() mesh_name = cur_mesh:GetName():lower() end)
            local mesh_path = ""
            pcall(function() mesh_path = cur_mesh:GetPathName():lower() end)

            -- If current mesh explicitly indicates read/open
            if mesh_name:find("read", 1, true) or mesh_name:find("open", 1, true) then
                if key ~= "" then read_lore_cache[key] = true end
                return true
            end

            -- Compare with ReadStaticMesh target asset
            local ok_rm, rm_val = pcall(function() return actor.ReadStaticMesh or actor.ReadMesh end)
            if ok_rm and rm_val ~= nil then
                local rm_path = soft_object_path(rm_val)
                if rm_path and rm_path ~= "" then
                    local rm_lower = rm_path:lower()
                    if mesh_path == rm_lower or mesh_path:find(rm_lower, 1, true) or rm_lower:find(mesh_name, 1, true) then
                        if key ~= "" then read_lore_cache[key] = true end
                        return true
                    end
                end
            end
        end
    end

    -- 4. Niagara interaction particle VFX state (NS_VFX_LoreInteraction)
    local ok_vfx, vfx = pcall(function() return actor.NS_VFX_LoreInteraction end)
    if ok_vfx and valid(vfx) then
        local ok_act, is_active = pcall(function() return vfx:IsActive() end)
        if ok_act and is_active == false then
            if key ~= "" then read_lore_cache[key] = true end
            return true
        end
        local ok_vis, is_vis = pcall(function() return vfx:IsVisible() end)
        if ok_vis and is_vis == false then
            if key ~= "" then read_lore_cache[key] = true end
            return true
        end
    end

    -- 5. Interaction component active state
    local ok_ic, ic = pcall(function() return actor.Interaction or actor.InteractionComponent end)
    if ok_ic and valid(ic) then
        local ok_act, act = pcall(function() return ic.bIsActive end)
        if ok_act and act == false then
            if key ~= "" then read_lore_cache[key] = true end
            return true
        end
    end

    return false
end

local lore_cache, lore_cache_at = {}, 0
local function find_lore_items(range)
    local now = engine.real_time_seconds()
    if now - lore_cache_at > 2.5 or #lore_cache == 0 then
        lore_cache_at = now
        local ok, list = pcall(FindAllOf, "BP_LoreItem_C")
        local found = {}
        if ok and list then
            local count = 0
            pcall(function() count = #list end)
            if count == 0 then pcall(function() count = list:Num() end) end
            for i = 1, math.min(tonumber(count) or 0, 500) do
                local actor = nil
                pcall(function() actor = list[i] end)
                if valid(actor) and engine.call(actor, "IsHidden") ~= true then
                    local loc = world_position(actor)
                    if loc then
                        found[#found + 1] = { actor = actor, location = loc }
                    end
                end
            end
        end
        lore_cache = found
    end
    local pawn = engine.local_pawn()
    local origin = world_position(pawn)
    if not origin then return {} end
    local results = {}
    local controller = engine.local_controller()
    for _, item in ipairs(lore_cache) do
        local dist = math.sqrt((item.location.X - origin.X)^2 + (item.location.Y - origin.Y)^2 + (item.location.Z - origin.Z)^2) / 100
        if dist <= range then
            local is_read = is_lore_read(item.actor, controller)
            results[#results + 1] = {
                actor = item.actor,
                location = item.location,
                distance = dist,
                kind = "lore",
                state = is_read and 1 or 0,
                is_read = is_read,
                label = is_read and "Read Lore" or "Unread Lore",
            }
        end
    end
    table.sort(results, function(a, b) return a.distance < b.distance end)
    return results
end

local function marker(index)
    local existing = state.markers[index]
    if existing and valid(existing.widget) then return existing end
    if not valid(state.chest_layer) then return nil end
    local tex = load_texture("icon_chest_unopened")
    local widget = nil
    if tex then
        widget = create_image(state.tree, tex)
    else
        widget = create_text(state.tree, "◆", 14, COLORS[0])
    end
    local slot = widget and add_canvas(state.chest_layer, widget, 0, 0, 18, 18, 100 + index) or nil
    if not widget or not slot then return nil end
    pcall(function() slot:SetAlignment({ X = 0.5, Y = 0.5 }) end)
    existing = { widget = widget, slot = slot, shown = false, is_image = (tex ~= nil) }
    state.markers[index] = existing
    return existing
end

local function set_marker_visible(value, visible)
    if value and valid(value.widget) then
        pcall(function() value.widget:SetVisibility(visible and 3 or 1) end)
        value.shown = visible
    end
end

local function update_markers(force)
    local value = settings()
    if not value or not valid(state.chest_layer) or not valid(state.view) then
        for _, item in ipairs(state.markers) do set_marker_visible(item, false) end
        state.shown = 0
        return
    end
    if not value.showChests and not value.showLore then
        for _, item in ipairs(state.markers) do set_marker_visible(item, false) end
        state.shown = 0
        return
    end

    local extent_units = (value.range == 50 and 15000) or (value.range == 200 and 60000) or 30000
    local scan_dist = math.max(value.range or 100, math.floor(extent_units / 100))

    local targets = {}
    if value.showChests then
        local chest_targets = chest_finder.chest_targets(scan_dist, value.showEmptied, force == true)
        if chest_targets then
            for _, t in ipairs(chest_targets) do
                t.kind = t.is_buried and "buried_chest" or "chest"
                targets[#targets + 1] = t
            end
        end
    end
    if value.showLore ~= false then
        local lore_items = find_lore_items(scan_dist)
        for _, l in ipairs(lore_items) do
            targets[#targets + 1] = l
        end
    end
    table.sort(targets, function(a, b) return a.distance < b.distance end)

    local pawn_location = world_position(engine.local_pawn())
    local shown, projected = 0, 0
    for index = 1, math.min(#targets, MAX_MARKERS) do
        local target = targets[index]
        local u, v = view_coordinates(target.location, state.view, false)
        if not u or not v then
            if pawn_location then
                u = 0.5 + (target.location.Y - pawn_location.Y) / extent_units
                v = 0.5 - (target.location.X - pawn_location.X) / extent_units
            end
        end
        if u and v then
            projected = projected + 1
            local du, dv = u - 0.5, v - 0.5
            local in_circle = (du * du + dv * dv) <= (0.47 * 0.47)
            if in_circle then
                shown = shown + 1
                local item = marker(shown)
                if item and valid(item.widget) and valid(item.slot) then
                    pcall(function()
                        item.slot:SetAnchors({ Minimum = { X = u, Y = v }, Maximum = { X = u, Y = v } })
                        item.slot:SetPosition({ X = 0, Y = 0 })
                    end)
                    local tex = nil
                    if target.kind == "lore" then
                        tex = load_texture("icon_lore")
                    elseif target.kind == "quest" then
                        tex = load_texture("icon_quest")
                    elseif target.kind == "npc" then
                        tex = load_texture("icon_npc")
                    elseif target.state == 1 or target.state == 2 then
                        tex = load_texture("icon_chest_opened")
                    else
                        tex = load_texture("icon_chest_unopened")
                    end
                    if item.is_image and tex then
                        pcall(function() item.widget:SetBrushFromTexture(tex, false) end)
                        local tint = (target.kind == "lore" and target.is_read) and { R = 0.40, G = 0.55, B = 0.65, A = 0.60 }
                            or (target.is_buried and { R = 0.85, G = 0.60, B = 0.30, A = 1 } or { R = 1, G = 1, B = 1, A = 1 })
                        pcall(function() item.widget:SetColorAndOpacity(tint) end)
                    else
                        local col = target.kind == "lore" and { R = 0.5, G = 0.85, B = 1.0, A = 1.0 }
                            or (COLORS[target.state] or COLORS[0])
                        pcall(function() item.widget:SetColorAndOpacity({
                            SpecifiedColor = col, ColorUseRule = 0 }) end)
                    end
                    set_marker_visible(item, true)
                end
            end
        end
    end
    for index = shown + 1, #state.markers do set_marker_visible(state.markers[index], false) end
    state.shown, state.targets, state.projected, state.error = shown, #targets, projected, nil
end

local function update_position(controller)
    local value = settings()
    if not value or not valid(state.panel_slot) then return end
    local width, height = viewport_size(controller)
    local is_osrs = value.osrsHUD ~= false
    local D = value.size
    local panel_w = is_osrs and (D + 70) or D
    local panel_h = is_osrs and (D + 30) or D
    local margin = 32
    local pos = tostring(value.position or "top-right"):lower()
    local base_x, base_y
    if pos == "top-left" then
        base_x = margin
        base_y = margin
    elseif pos == "bottom-left" then
        base_x = margin
        base_y = height - margin - panel_h
    elseif pos == "bottom-right" then
        base_x = width - margin - panel_w
        base_y = height - margin - panel_h
    else -- "top-right" (default)
        base_x = width - margin - panel_w
        base_y = margin
    end
    pcall(function()
        state.panel_slot:SetPosition({ X = base_x, Y = base_y })
        state.panel_slot:SetSize({ X = panel_w, Y = panel_h })
    end)
    local rotation = engine.call(controller, "GetControlRotation")
    local raw_yaw = 0
    if rotation then pcall(function() raw_yaw = numeric(rotation.Yaw) or 0 end) end
    -- Rotate the dedicated MapViewComponent directly so the Slate disc remains a clean upright circle
    if valid(state.view) then
        local target_yaw = value.rotate and raw_yaw or 0
        pcall(function()
            state.view:K2_SetWorldRotation({ Pitch = 0, Yaw = target_yaw, Roll = 0 }, false, {}, true)
        end)
    end
    if valid(state.mapbox) then
        pcall(function() state.mapbox:SetRenderTransformAngle(0) end)
    end

    if is_osrs and valid(state.compass_needle) then
        pcall(function()
            state.compass_needle:SetRenderTransformAngle(-raw_yaw)
        end)
    elseif valid(state.north_slot) then
        local cx, cy, R = D * 0.5, D * 0.5, D * 0.5
        local NS = state.north_size or 24
        if value.rotate then
            local angle_rad = math.rad(-raw_yaw - 90)
            local nx = cx + (R - 2) * math.cos(angle_rad) - NS * 0.5
            local ny = cy + (R - 2) * math.sin(angle_rad) - NS * 0.5
            pcall(function() state.north_slot:SetPosition({ X = nx, Y = ny }) end)
        else
            local nx = cx - NS * 0.5
            local ny = cy - (R - 2) - NS * 0.5
            pcall(function() state.north_slot:SetPosition({ X = nx, Y = ny }) end)
        end
    end
end

local function clear_destination_layer()
    if valid(destination_layer) then engine.call(destination_layer, "RemoveFromParent") end
    destination_layer, destination_parent, destination_markers = nil, nil, {}
end

local function get_world_map_poi_entries(range, show_emptied)
    local all = {}
    local chests = chest_finder.chest_targets(math.max(range, 200), show_emptied, false)
    if chests then
        for _, c in ipairs(chests) do
            local label = (c.state == 0 and "Unopened Chest") or (c.state == 1 and "Opened Chest") or "Emptied Chest"
            if c.is_buried then
                label = c.state == 0 and "Buried Chest (Unopened)" or "Buried Chest"
            end
            all[#all + 1] = {
                location = c.location,
                kind = c.is_buried and "buried_chest" or "chest",
                state = c.state,
                actor = c.actor,
                distance = c.distance,
                label = label,
                is_buried = c.is_buried,
            }
        end
    end
    local lore = find_lore_items(math.max(range, 200))
    if lore then
        for _, l in ipairs(lore) do
            all[#all + 1] = {
                location = l.location,
                kind = "lore",
                state = l.state,
                is_read = l.is_read,
                actor = l.actor,
                distance = l.distance,
                label = l.label or (l.is_read and "Read Lore" or "Unread Lore"),
            }
        end
    end
    table.sort(all, function(a, b) return a.distance < b.distance end)
    local max_count = 64
    if #all > max_count then
        for i = #all, max_count + 1, -1 do all[i] = nil end
    end
    return all
end

local function update_world_destinations()
    local screen = valid(state.world_map) and state.world_map or live_widget("WBP_TopNav_Map_C")
    if not valid(screen) then return end
    state.world_map = screen
    local map = engine.field_object(screen, { "Map" })
    local view = engine.field_object(map, { "MapViewComp" })
    local canvas = engine.field_object(map, { "Canvas_IconsAboveFog" })
    if not view or not canvas then return end
    if not valid(destination_layer) or engine.full_name(canvas) ~= destination_parent then
        clear_destination_layer()
        local tree = engine.field_object(map, { "WidgetTree" }) or canvas
        local layer = construct(tree, "CanvasPanel")
        local slot = layer and add_canvas(canvas, layer, 0, 0, 0, 0, 100)
        if not slot then return end
        local configured = pcall(function()
            slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            layer:SetVisibility(3)
        end)
        if not configured then engine.call(layer, "RemoveFromParent"); return end
        destination_layer, destination_parent = layer, engine.full_name(canvas)
    end

    local value = settings()
    local entries = nil
    local custom_color = nil
    if destinations and destinations.entries then
        entries = destinations.entries
        custom_color = destinations.color
    elseif value and value.worldMapOverlay ~= false then
        local scan_range = math.max(value.range or 200, 200)
        entries = get_world_map_poi_entries(scan_range, value.showEmptied)
    end

    if not entries or #entries == 0 then
        for _, marker in ipairs(destination_markers) do
            if marker and valid(marker.widget) then
                engine.call(marker.widget, "SetVisibility", 1)
            end
        end
        return
    end

    local tree = engine.field_object(map, { "WidgetTree" }) or destination_layer
    for index, entry in ipairs(entries) do
        local marker = destination_markers[index]
        if not marker or not valid(marker.widget) then
            local tex = (entry.kind == "lore" and load_texture("icon_lore"))
                or (entry.kind == "quest" and load_texture("icon_quest"))
                or (entry.kind == "npc" and load_texture("icon_npc"))
                or ((entry.state == 1 or entry.state == 2) and load_texture("icon_chest_opened"))
                or load_texture("icon_chest_unopened")
            local img = nil
            if tex then
                img = create_image(tree, tex)
            else
                img = create_text(destination_layer, "◆" .. index, 16, custom_color or { R = 1, G = 0.8, B = 0.2, A = 1 }, true)
            end
            local slot = img and add_canvas(destination_layer, img, 0, 0, 26, 26, 100 + index)
            if slot then
                pcall(function() slot:SetAlignment({ X = 0.5, Y = 0.5 }) end)
                marker = { widget = img, slot = slot, is_image = (tex ~= nil) }
                destination_markers[index] = marker
            end
        end
        if marker and valid(marker.widget) then
            local u, v = view_coordinates(entry.location, view, false)
            local shown = u and v and u > 0.005 and u < 0.995 and v > 0.005 and v < 0.995
            if shown then
                pcall(function()
                    marker.slot:SetAnchors({ Minimum = { X = u, Y = v }, Maximum = { X = u, Y = v } })
                end)
                if marker.is_image then
                    local target_tex = (entry.kind == "lore" and load_texture("icon_lore"))
                        or (entry.kind == "quest" and load_texture("icon_quest"))
                        or (entry.kind == "npc" and load_texture("icon_npc"))
                        or ((entry.state == 1 or entry.state == 2) and load_texture("icon_chest_opened"))
                        or load_texture("icon_chest_unopened")
                    if target_tex then
                        pcall(function() marker.widget:SetBrushFromTexture(target_tex, false) end)
                        local tint = (entry.kind == "lore" and entry.is_read) and { R = 0.40, G = 0.55, B = 0.65, A = 0.60 }
                            or (entry.is_buried and { R = 0.85, G = 0.60, B = 0.30, A = 1 } or { R = 1, G = 1, B = 1, A = 1 })
                        pcall(function() marker.widget:SetColorAndOpacity(tint) end)
                    end
                end
            end
            engine.call(marker.widget, "SetVisibility", shown and 3 or 1)
        end
    end
    for index = #entries + 1, #destination_markers do
        local rem = destination_markers[index]
        if rem and valid(rem.widget) then
            engine.call(rem.widget, "SetVisibility", 1)
        end
    end
end

local function tick()
    local value = settings()
    if not value or (not value.enabled and not destinations and not value.worldMapOverlay) then return end
    local controller, pawn = engine.local_controller(), engine.local_pawn()
    if not controller or not pawn then
        destinations = nil
        clear_destination_layer()
        state.stage, state.error = "WAITING", "local player is unavailable"
        return
    end
    local current_pawn_key = engine.full_name(pawn)
    local now = engine.real_time_seconds()
    if destinations and now >= next_destination_update then
        next_destination_update = now + 0.20
        if destinations.pawn ~= current_pawn_key then
            destinations = nil
            clear_destination_layer()
        end
    end
    if not value.enabled and not destinations and not value.worldMapOverlay then return end
    if state.pawn_key and current_pawn_key ~= "" and state.pawn_key ~= current_pawn_key then
        destroy_ui()
    end
    if value.enabled and (not valid(state.widget) or not valid(state.holder)) then
        if engine.real_time_seconds() < state.next_build then return end
        state.next_build = engine.real_time_seconds() + 2
        local ok, build_error = build()
        if not ok then state.stage, state.error = "WAITING", build_error; return end
    end

    -- If the full-screen world map ('M' map) is open, hide the minimap HUD so it doesn't float over the map or intercept input
    if is_big_map_open() then
        if valid(state.holder) then
            pcall(function() state.holder:SetVisibility(1) end)
        end
        pcall(update_world_map_labels)
        if now >= next_destination_update then
            next_destination_update = now + 0.20
            update_world_destinations()
        end
        return
    else
        if valid(state.holder) then
            pcall(function() state.holder:SetVisibility(3) end)
        end
    end

    update_position(controller)
    if state.stage == "INITIALIZING" then
        if now - state.built_at < 0.4 then return end
        if not initialize_native_map() then
            state.stage, state.error = "WAITING", "native map initialization failed"
            return
        end
        log.info("in-game minimap native widget initialized")
    end
    refresh_native_map()
    update_orbs()
    if now >= state.next_markers then
        state.next_markers = now + MARKER_SECONDS
        pcall(function() hide_minimap_labels(state.widget) end)
        update_markers(false)
    end
end

local function schedule()
    local value = settings()
    if scheduled or not started or (not M.is_enabled() and not destinations and (not value or not value.worldMapOverlay)) then return end
    scheduled = true
    local my_generation = generation
    local ok, schedule_error = async.after(M.is_enabled() and TICK_SECONDS or 0.20, function()
        if not started or generation ~= my_generation then return end
        scheduled = false
        local ran, tick_error = pcall(tick)
        if not ran then state.error = tostring(tick_error); log.warn("minimap tick failed: " .. tostring(tick_error)) end
        schedule()
    end)
    if not ok then scheduled = false; state.error = tostring(schedule_error) end
end

function M.show_destinations(entries, color)
    clear_destination_layer()
    local pawn_name = engine.full_name(engine.local_pawn())
    destinations = entries and #entries > 0 and pawn_name ~= ""
        and { entries = entries, color = color, pawn = pawn_name } or nil
    next_destination_update = 0
    schedule()
end

local function preload_poi_textures()
    load_texture("icon_chest_unopened")
    load_texture("icon_chest_opened")
    load_texture("icon_lore")
    load_texture("icon_quest")
    load_texture("icon_npc")
end

function M.start()
    if started then schedule(); return true end
    restore_pawn_map_view()
    preload_poi_textures()
    started, generation = true, generation + 1
    schedule()
    log.info("in-game minimap service " .. M.VERSION .. " started")
    return true
end

function M.claim()
    local token = tostring({})
    owners[token] = true
    M.start()
    return token
end

function M.release(token)
    if not owners[token] then return true end
    owners[token] = nil
    if next(owners) == nil then return M.stop() end
    return true
end

function M.stop()
    started, scheduled = false, false
    generation = generation + 1
    destinations = nil
    clear_destination_layer()
    destroy_ui()
    restore_pawn_map_view()
    state.stage, state.error = "OFF", nil
    return true
end

function M.is_enabled() local value = settings(); return value and value.enabled == true or false end
function M.rotates() local value = settings(); return value and value.rotate == true or false end
function M.shows_chests() local value = settings(); return value and value.showChests == true or false end
function M.shows_emptied() local value = settings(); return value and value.showEmptied == true or false end
function M.shows_lore() local value = settings(); return value and value.showLore ~= false end
function M.find_lore_items(range)
    return find_lore_items(range or 1000)
end
function M.is_lore_read(actor)
    return is_lore_read(actor)
end
function M.toggle_lore()
    return toggle_field("showLore", "lore marker overlay enabled", "lore marker overlay disabled", false)
end
function M.shows_world_map_overlay() local value = settings(); return value and value.worldMapOverlay ~= false end
function M.toggle_world_map_overlay()
    return toggle_field("worldMapOverlay", "world map POI overlay enabled", "world map POI overlay disabled", false)
end
function M.range() local value = settings(); return value and value.range or 100 end
function M.size() local value = settings(); return value and value.size or 250 end
function M.range_options() return RANGE_OPTIONS end
function M.size_options() return SIZE_OPTIONS end
function M.position_options() return POSITIONS end
function M.position() local value = settings(); return value and value.position or "top-right" end
function M.position_name() local p = M.position(); return POSITION_NAMES[p] or "TOP-RIGHT" end

function M.cycle_position()
    local value = settings()
    if not value then return false, "map settings are unavailable" end
    local current = value.position or "top-right"
    local next_pos = "top-right"
    for i, p in ipairs(POSITIONS) do
        if p == current then
            next_pos = POSITIONS[(i % #POSITIONS) + 1]
            break
        end
    end
    value.position = next_pos
    local saved, save_error = save_settings()
    if not saved then return false, save_error end
    if valid(state.panel_slot) then
        update_position(engine.local_controller())
    end
    return true, ("minimap position set to %s"):format(POSITION_NAMES[next_pos] or next_pos)
end

local function toggle_field(field, on_message, off_message, rebuild)
    local value = settings()
    if not value then return false, "map settings are unavailable" end
    value[field] = not value[field]
    local saved, save_error = save_settings()
    if not saved then value[field] = not value[field]; return false, save_error end
    if rebuild then destroy_ui() end
    if value.enabled then M.start(); tick() end
    return true, value[field] and on_message or off_message
end

function M.toggle()
    local value = settings()
    if not value then return false, "map settings are unavailable" end
    value.enabled = not value.enabled
    local saved, save_error = save_settings()
    if not saved then value.enabled = not value.enabled; return false, save_error end
    if value.enabled then M.start(); tick(); return true, "in-game minimap enabled" end
    destroy_ui(); state.stage, state.error = "OFF", nil
    return true, "in-game minimap disabled"
end

function M.toggle_rotate() return toggle_field("rotate", "camera rotation enabled", "north-up map enabled", false) end
function M.toggle_chests() return toggle_field("showChests", "chest overlay enabled", "chest overlay hidden", false) end
function M.toggle_emptied() return toggle_field("showEmptied", "emptied chests included", "emptied chests hidden", false) end
function M.is_osrs_hud() local value = settings(); return value and value.osrsHUD ~= false end
function M.toggle_osrs_hud() return toggle_field("osrsHUD", "OSRS minimap HUD enabled", "Minimal minimap HUD enabled", true) end

function M.set_range(range)
    range = tonumber(range)
    local allowed = false
    for _, option in ipairs(RANGE_OPTIONS) do if range == option then allowed = true end end
    if not allowed then return false, "unsupported minimap range" end
    local value = settings(); if not value then return false, "map settings are unavailable" end
    value.range = range
    local saved, save_error = save_settings(); if not saved then return false, save_error end
    destroy_ui(); if value.enabled then tick() end
    return true, ("minimap range set to %dm"):format(range)
end

function M.set_size(size)
    size = tonumber(size)
    local allowed = false
    for _, option in ipairs(SIZE_OPTIONS) do if size == option then allowed = true end end
    if not allowed then return false, "unsupported minimap size" end
    local value = settings(); if not value then return false, "map settings are unavailable" end
    value.size = size
    local saved, save_error = save_settings(); if not saved then return false, save_error end
    destroy_ui(); if value.enabled then tick() end
    return true, ("minimap size set to %d"):format(size)
end

function M.refresh()
    if not M.is_enabled() then return false, "enable the minimap first" end
    destroy_ui()
    local ok, build_error = build()
    if not ok then state.stage, state.error = "WAITING", build_error; return false, build_error end
    update_position(engine.local_controller())
    return true, "in-game minimap rebuilt; native initialization is settling"
end

function M.status()
    local value = settings() or {}
    local text = ("%s • %dm • chests %d/%d • native %d bg / %d icons"):format(
        state.stage, value.range or 100, state.shown or 0,
        state.targets or 0, state.backgrounds or 0, state.icons or 0)
    if state.error then text = text .. " • " .. tostring(state.error) end
    return text
end

return M
