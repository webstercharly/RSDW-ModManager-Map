"""Verify that changing the package cache does not orphan a Map service."""
import os
import sys
import unittest
from pathlib import Path

if lupa_path := os.environ.get("RSDW_LUPA_PATH"):
    sys.path.insert(0, lupa_path)
try:
    from lupa.lua54 import LuaRuntime
except ImportError:
    LuaRuntime = None

MAP_ENTRY = Path(__file__).resolve().parents[2] / "Modules/Map/module.lua"


@unittest.skipIf(LuaRuntime is None, "lupa is not installed")
class MapReloadTests(unittest.TestCase):
    def test_reloads_reuse_the_service_when_package_loaded_is_cleared(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.globals().SOURCE = MAP_ENTRY.read_text(encoding="utf-8")
        lua.globals().SOURCE_NAME = "@" + MAP_ENTRY.as_posix()
        loads, claims, releases = lua.execute("""
            loads, claims, releases = 0, 0, 0
            package.loaded.rlm_log = { info = function() end }
            package.loaded.rlm_map_destinations = {}
            io.open = function()
                return { read = function() return [=[
                    loads = loads + 1
                    return { VERSION = "0.3.13",
                        claim = function() claims = claims + 1; return claims end,
                        release = function() releases = releases + 1 end }
                ]=] end, close = function() end }
            end
            local previous = assert(load(SOURCE, SOURCE_NAME))()
            for _ = 1, 3 do
                package.loaded.rlm_minimap = nil
                local next_module = assert(load(SOURCE, SOURCE_NAME))()
                previous.stop()
                previous = next_module
            end
            return loads, claims, releases
        """)
        self.assertEqual((loads, claims, releases), (1, 4, 3))
