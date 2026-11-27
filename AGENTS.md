# Agent entry point

This repository is the **Map** module for the RSDW Mod Manager. It installs as
`RSDWModManager/Modules/Map` and contains no shell code.

Before changing code, read the Mod Manager repository's `AGENTS.md`,
`README.md` (module contract), `.agent/SKILLS.md` and
`Docs/KnowledgeBase/`. The same crash rules and evidence gates apply here.

Module rules:

- Keep everything the module needs inside `Modules/Map/`: services, assets and
  the manifest. Add that folder to `package.path` at the top of `module.lua`.
- Do not edit or copy shell files. If the shell needs to change, change it in the
  Mod Manager repository and update the module contract there.
- `start(state)` must be idempotent; it runs again after every Reload Mods.
- Map only reads loaded, replicated actors. It must never change chest or world state.

- Parse every changed Lua file (`npx luaparse <file>`) and validate every changed
  JSON file. Never tick a `Docs/TEST_PLAN.md` box until the behaviour is confirmed
  inside Dragonwilds.
- Run `Tools/Test-PublicPackage.ps1` before a public commit or handoff.
- Update `HANDOFF.md` before ending a session: objective, next step, files changed,
  tests run, live results (kept separate from static checks) and open risks.
