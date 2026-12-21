-- Luacheck configuration for RASP (ReaScript for the REAPER DAW).
--
-- REAPER injects the `reaper` and `gfx` globals at runtime. `gfx` is a
-- mutable state table (gfx.x = ... etc.), so both are declared as writable
-- globals; any OTHER undefined global is still reported, which lets CI
-- catch typos.
--
-- Language target is Lua 5.3 (REAPER v6). REAPER v7 embeds Lua 5.4; the CI
-- workflow additionally parses every script with luac5.4 to guarantee
-- compatibility with both versions.

std = "lua53"

globals = { "reaper", "gfx" }

-- Warning categories not enforced in CI yet (existing code style).
-- To tighten the lint, remove entries here and fix the reported spots.
ignore = {
  "611", -- whitespace-only lines
  "612", -- trailing whitespace
  "631", -- lines longer than 120 characters
  "211", -- unused local variables
  "212", -- unused function arguments
  "311", -- assigned value never used
}
