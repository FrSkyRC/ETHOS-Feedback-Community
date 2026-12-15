-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Icon masks from gfx/ (made by tools/gen_icons.py), loaded once; nil when a file is missing so callers show text.
local M = {}

M.DIR = "gfx/"
M.STATUS = { ok = "st_ok", warn = "st_warn", open = "st_open", busy = "st_busy", info = "st_info" }

local cache = {}

-- Ethos returns an empty object instead of nil for a missing file, so only a mask with a width counts.
function M.mask(name)
  if not name then return nil end
  local path = M.DIR .. name .. ".png"
  if cache[path] == nil then
    local ok, m = pcall(lcd.loadMask, path)
    local okW, w = false, 0
    if ok and (type(m) == "table" or type(m) == "userdata") then okW, w = pcall(function() return m:width() end) end
    cache[path] = okW and (w or 0) > 0 and m or false
  end
  return cache[path] or nil
end

-- Tile icons: 40 px on large radios, the "_s" variant with 28 px on M and S.
function M.tile(name, size)
  if not name then return nil end
  return M.mask(size == "L" and name or (name .. "_s"))
end

function M.status(kind)
  return M.mask(M.STATUS[kind])
end

function M.clear()
  cache = {}
end

return M
