# RSDW Mod Manager: Map

A drop-in module for RSDW Mod Manager (RuneScape:
Dragonwilds, UE4SS). A native in-game minimap with independent overlay layers.

## Install

1. Install the Mod Manager first (see its README).
2. Copy the `Modules/Map` folder from this repository into
   `RSDWModManager/Modules/`. The `art/` folder must stay inside it.
3. Press **RELOAD MODS** in the manager, or restart the game.

## What it does

The minimap uses Dragonwilds' own loaded map widget and a dedicated map-view
component. No downloaded mod, native DLL or desktop overlay is involved.

- **Minimap** on the HUD with range, size, screen corner and camera-rotation
  options.
- **OSRS HUD style**: Old School RuneScape-style layout with a compass and
  Health, Prayer, Stamina and Special Attack orbs. Can be switched off.
- **Chest overlay**: loaded replicated chests as orange (unopened), cyan
  (opened) and grey (emptied) markers; buried chests have their own tint.
- **Lore overlay**: unread lore tomes in bright cyan, read ones dimmed.
- **World Map Overlay**: the same icons on the full-screen map (`M`).
- **Nearby Destinations**: browse loaded Chests, Buried Chests, Lore, Quest
  Items and NPCs. Choose a category, then open the world map to see numbered
  markers that match the list. Refresh after moving to see newly loaded actors.
- A compact landing page separates Nearby Destinations, Minimap Settings and
  Map Overlays. Destination detail cards show distance and coordinates but are
  deliberately read-only: the public Map never teleports the player.

If the game has not loaded its map widget yet, open the world map once and use
**Rebuild Minimap**. Toggling Minimap off also detaches its HUD holder.
The World Map Overlay setting controls the full map.

Only loaded, replicated actors are shown. Map never reads or changes chest
contents.

## Files

| File | Purpose |
|---|---|
| `Modules/Map/manifest.json` | Module identity. |
| `Modules/Map/module.lua` | Module screen and actions. |
| `Modules/Map/rlm_minimap.lua` | Native minimap, HUD orbs, marker layers, world-map overlay. |
| `Modules/Map/rlm_map_destinations.lua` | Nearby Destinations scanner. |
| `Modules/Map/rlm_chests.lua` | Read-only loaded-chest finder. |
| `Modules/Map/art/` | Minimap textures, loaded from this folder at runtime. |

Requires the manager's shared `rlm_engine`, `rlm_async`, `rlm_store` and `rlm_log`.
Settings are stored in the manager's `settings.json` under `map`.

## Licence

MIT. See `LICENSE`. Game assets, textures and text belong to Jagex.
