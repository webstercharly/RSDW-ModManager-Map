"""Read-only Map landing page and destination navigation regressions."""

import unittest
from pathlib import Path

try:
    from lupa.lua54 import LuaRuntime
except ImportError:
    LuaRuntime = None


ROOT = Path(__file__).resolve().parents[2]
ENTRY = ROOT / "Modules/Map/module.lua"


@unittest.skipIf(LuaRuntime is None, "lupa is not installed")
class MapNavigationTests(unittest.TestCase):
    def setUp(self):
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(
            r"""
            range, size = 100, 250
            markers = {}
            fake_map = {
                VERSION = "0.3.13",
                claim = function() return "lease" end,
                release = function() released = true end,
                stop = function() end,
                show_destinations = function(entries) markers = entries or {} end,
                is_enabled = function() return true end,
                rotates = function() return false end,
                is_osrs_hud = function() return true end,
                shows_world_map_overlay = function() return true end,
                shows_chests = function() return true end,
                shows_emptied = function() return false end,
                shows_lore = function() return true end,
                range = function() return range end,
                size = function() return size end,
                range_options = function() return { 50, 100, 200 } end,
                size_options = function() return { 200, 250, 300 } end,
                position_name = function() return "TOP-RIGHT" end,
                status = function() return "Ready" end,
                set_range = function(value) range = value; return true, "Range updated" end,
                set_size = function(value) size = value; return true, "Size updated" end,
            }
            for _, name in ipairs({ "toggle", "toggle_rotate", "toggle_osrs_hud",
                "toggle_world_map_overlay", "toggle_chests", "toggle_emptied", "toggle_lore",
                "cycle_position", "refresh" }) do
                fake_map[name] = function() return true, "Updated" end
            end
            package.loaded.rlm_log = { info = function() end }
            package.loaded.rlm_map_destinations = {
                categories = { { id = "npc", label = "NPCs", color = {} } },
                scan = function()
                    return { { label = "Wise Old Man", distance = 42,
                        location = { X = 1, Y = 2, Z = 3 } } }, nil, 1
                end,
            }
            io.open = function()
                return { read = function() return "return fake_map" end, close = function() end }
            end
            function has_row(view, value)
                for _, row in ipairs(view.rows) do if row.value == value then return row end end
            end
            """
        )
        source = ENTRY.read_text(encoding="utf-8")
        self.assertNotIn("teleport", source.lower())
        self.module = self.lua.eval(
            "function(body, name) return assert(load(body, name, 't'))() end"
        )(source, "@" + ENTRY.as_posix())

    def test_nested_views_keep_destination_selection_read_only(self):
        home = self.module.activate()
        self.assertEqual(3, len(list(home["rows"].values())))
        self.assertTrue(self.module.select_row(None, "nearby"))
        self.assertTrue(self.module.select_row(None, "category:npc"))
        self.assertEqual(1, len(list(self.lua.globals().markers.values())))
        self.assertTrue(self.module.select_row(None, "destination:1"))
        detail = self.module.activate()
        self.assertEqual("Wise Old Man", detail["preview"]["title"])
        self.assertEqual(0, len(list(detail["actionIds"].values())))

    def test_settings_update_range_without_leaving_the_view(self):
        self.assertTrue(self.module.select_row(None, "minimap"))
        self.assertIsNotNone(self.lua.globals().has_row(self.module.activate(), "dimensions"))
        self.assertTrue(self.module.select_row(None, "dimensions"))
        self.assertTrue(self.module.select_row(None, "range:200"))
        self.assertEqual(200, self.lua.globals().range)
        selected = self.lua.globals().has_row(self.module.activate(), "range:200")
        self.assertTrue(selected["selected"])


if __name__ == "__main__":
    unittest.main()
