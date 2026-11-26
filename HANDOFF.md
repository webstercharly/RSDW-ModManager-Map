# Handoff

## Read-only nested Map navigation in 0.3.14 (26 November 2026)

- Added a compact landing page for Nearby Destinations, Minimap Settings and
  Map Overlays, plus framed links/actions and selected range/size rows using the
  public shell contract.
- Nearby destination details remain read-only. The integrated build's teleport,
  shortcut and private cheat-service paths were intentionally excluded; the
  public source contains no teleport or private automation dependency.
- The existing 0.3.13 minimap service and reload ownership are unchanged.
  Static tests cover nested navigation and the no-teleport boundary; live UI
  and world-map marker acceptance remain open below.

## HUD ownership in 0.3.13

- Keep the public service through a package cache reset. An old scheduled
  callback exits before it touches the pending state of a newer generation.
- Hide the active holder before detaching it. Drop handles from the old pawn
  without calling into those objects. The full map overlay keeps its own setting.
- The corresponding duplicate-holder behavior was observed in the integrated
  build. The extracted public module still needs the live reload and toggle check.

- Lua and JSON syntax and the mocked repeated module reload passed.

## Baseline (Map 0.3.12)

- Active objective: live validation in Dragonwilds with the Mod Manager shell.
- Exact next step: install the module, work through `Docs/TEST_PLAN.md`, and
  record observed results here.

### Static validation done

- All Lua files in `Modules/Map/` parse (luaparse, Lua 5.3 grammar). Every
  `require("rlm_*")` resolves against the shell or this folder, and every texture
  named by `rlm_minimap.lua` exists in `Modules/Map/art/`.
- Textures load from this module's own `art/` folder, found from the running
  file's path, not from a hardcoded drive path.
- `rlm_chests.lua` is the read-only chest finder shared by the minimap and
  Nearby Destinations. Its detection logic is unchanged; a mocked run checked
  range filtering, emptied filtering and ordering only.

### Live results

- None recorded for this layout.

### Risks

- The services moved from the shell's `Scripts/` into this module folder and are
  found through `package.path`. Reload Mods clears `rlm_chests` when the service
  is replaced; this has not been run in game.
