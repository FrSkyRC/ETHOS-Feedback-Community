-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Settings record of the Auto-Level-Trimm widget. widget/trim.lua compiles this file per read/write and drops it.
-- Ethos storage is positional (measured 26.1.2, X14 and TWXLITE: the key is ignored, values come back in write order;
-- FrSky issue #5495 says the same). So every value is written every time in a fixed order, an unset source as the
-- placeholder NO_SOURCE, framed by the format number at both ends: an old (81fc36b) or shifted record is detected and
-- replaced by the defaults, and a bad record can never switch a reverse on.
local M = {}

M.FORMAT = 2
M.KEYS = { "fmt", "srcAil", "srcEle", "revAil", "revEle", "step", "touch", "tone", "haptic", "module", "end" }
M.NO_SOURCE = 0

-- Source objects are userdata on the radio (tables in the tests); anything else in a source slot is no source.
local function isSource(v)
  local t = type(v)
  return t == "userdata" or (t == "table" and type(v.value) == "function")
end

local function isInt(v, lo, hi)
  return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi
end

-- Values in KEYS order -> cfg, or nil when anything is off.
function M.decode(vals, touch, trim)
  local F = M.FORMAT
  if vals[1] ~= F or vals[11] ~= F then return nil end
  local cfg = trim.defaults(touch)
  for i, k in ipairs({ "srcAil", "srcEle" }) do
    local v = vals[i + 1]
    if isSource(v) then
      cfg[k] = v
    elseif v ~= M.NO_SOURCE then
      return nil
    end
  end
  for i, k in ipairs({ "revAil", "revEle", "step", "touch", "tone", "haptic", "module" }) do
    local v = vals[i + 3]
    if k == "step" or k == "module" then
      if not isInt(v, k == "step" and 1 or 0, k == "step" and trim.STEP_MAX or 1) then return nil end
      cfg[k] = math.floor(v)
    elseif type(v) ~= "boolean" then
      return nil
    else
      cfg[k] = v
    end
  end
  if not touch then cfg.touch = false end
  return cfg
end

function M.encode(cfg, trim)
  local function src(v) return isSource(v) and v or M.NO_SOURCE end
  return { M.FORMAT, src(cfg.srcAil), src(cfg.srcEle), cfg.revAil == true, cfg.revEle == true,
    math.max(1, math.min(trim.STEP_MAX, math.floor(tonumber(cfg.step) or 1))), cfg.touch == true, cfg.tone ~= false,
    cfg.haptic ~= false, cfg.module == 1 and 1 or 0, M.FORMAT }
end

-- -> cfg or nil (defaults); w.storeBad tells the tests a record was there but refused.
function M.read(w, trim)
  local vals = {}
  if storage and storage.read then
    for i, k in ipairs(M.KEYS) do
      local ok, v = pcall(storage.read, k)
      if not ok then break end
      vals[i] = v
    end
  end
  local cfg = M.decode(vals, w.hasTouch, trim)
  w.storeBad = cfg == nil and vals[1] ~= nil
  if w.storeBad then print("StabiPlus: widget settings unreadable (old or shifted record), defaults used") end
  return cfg
end

function M.write(w, trim)
  if not (storage and storage.write) then return end
  for i, v in ipairs(M.encode(w.cfg, trim)) do pcall(storage.write, M.KEYS[i], v) end
end

return M
