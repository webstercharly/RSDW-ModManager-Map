# Test plan: Map

A box is checked only after the scenario has passed in Dragonwilds. Static
validation does not count. The shell's own checks are in the Mod Manager
repository's `Docs/TEST_PLAN.md`.

## Minimap

- [ ] Map appears as a module in the manager.
- [ ] With the minimap and world overlay on, reload modules twice and turn off the minimap. Confirm its HUD holder disappears and the full map still draws its overlay. Re-enable and confirm one HUD attachment.
- [ ] If Map initially reports its widget unavailable, open the world map once and Rebuild Minimap successfully.
- [ ] Enabling Minimap creates one circular native map on the HUD without intercepting clicks.
- [ ] A newly attached minimap displays terrain rather than remaining a black disc.
- [ ] The metallic bezel, compass marker and OSRS orbs render from the module's `art/` folder (no missing-texture log lines).
- [ ] With zero tracker backgrounds, check the startup log for a direct background and confirm that it renders terrain.
- [ ] Native POIs, active quest markers, pins and the current waypoint appear and update without reopening the full map.
- [ ] Minimap remains visible after notification toasts expire and after at least one minute of normal play.
- [ ] Minimap stays non-focusable and does not interfere with movement, combat or pause-menu input.
- [ ] North-up mode remains fixed; camera-rotation mode turns the map in the correct direction.
- [ ] The 50m, 100m and 200m choices change both map extent and marker discovery range.
- [ ] The 200, 250 and 300 size choices resize and reposition the map without clipping.
- [ ] The OSRS HUD style shows live Health, Prayer, Stamina and Special Attack values and can be switched off.
- [ ] Each screen corner position works without clipping.

## Overlays

- [ ] With a loaded chest nearby, Map status reports non-zero discovered, projected and visible counts.
- [ ] Chest markers stay correctly projected while walking and turning.
- [ ] Unopened, opened and emptied loaded chests use orange, cyan and grey markers respectively.
- [ ] Buried chests use their own tint and appear only under Buried Chests in Nearby Destinations.
- [ ] Unread and read lore use distinct tints; the Lore category labels each entry `(Unread)` or `(Read)`.
- [ ] Hide Emptied removes grey markers on the next marker refresh.
- [ ] World Map Overlay shows chest and lore icons on the full-screen map while panning and zooming.

## Nearby Destinations

- [ ] The Map landing page opens Nearby Destinations, Minimap Settings and Map
  Overlays, and every nested view returns to the same landing page.
- [ ] Open each category and confirm its numbered markers align with the world map while panning and zooming.
- [ ] Refresh after travelling to see newly loaded actors.
- [ ] Selecting a row shows its distance and coordinates with no teleport or
  other game-state action.

## Lifecycle

- [ ] Rebuild Minimap removes the prior widget/component and creates only one replacement.
- [ ] Reload Mods preserves the active minimap through the new/old module ownership handoff without duplicates.
- [ ] Reload Mods with markers displayed: old markers clear and the overlay works with the HUD minimap off.
- [ ] After a Map service update, Reload Mods shows the new version in Map details and logs the path of the installed service.
- [ ] Disabling Map removes its HUD container and dedicated map-view component.
- [ ] Leave Map enabled for ten minutes without recurring attachment logs, input lag or material updates.
- [ ] The module runs from a fresh install on a different drive or folder (no hardcoded paths).
