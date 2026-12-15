-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Native model curves keep the control mapping active after the setup tool closes.
local fmode = use("core/fmode.lua")
local M = {}
M.MAX_CURVES = 50
M.NAMES = { gain = "StabiGain", ch14 = "StabiCH14", ch15 = "StabiCH15" }
M.MODES = { "off", "stab", "level" }
local X = { -100, 0, 100 }
local QUICK = { off = 100, stab = 0, level = -100 }
local FULL = { off = { 0, 0 }, stab = { 100, 0 }, level = { 100, 100 } }

function M.defaults()
  return { modes = { "off", "stab", "level" }, gain = 1 }
end

function M.valid(config)
  if type(config) ~= "table" or type(config.modes) ~= "table" then return false end
  if config.gain ~= 1 and config.gain ~= 2 and config.gain ~= 3 then return false end
  local seen = {}
  for i = 1, 3 do
    local mode = config.modes[i]
    if QUICK[mode] == nil or seen[mode] then return false end
    seen[mode] = true
  end
  return true
end

function M.specs(config, quick)
  if not M.valid(config) or type(quick) ~= "boolean" then return nil end
  local gain = config.gain == 1 and { 0, 50, 100 } or config.gain == 2 and { -100, 0, 100 } or { 100, 50, 0 }
  local out = { { name = M.NAMES.gain, values = gain }, { name = M.NAMES.ch14, values = {} } }
  if not quick then out[3] = { name = M.NAMES.ch15, values = {} } end
  for i, mode in ipairs(config.modes) do
    out[2].values[i] = quick and QUICK[mode] or FULL[mode][1]
    if not quick then out[3].values[i] = FULL[mode][2] end
  end
  return out
end

local function points(curve, customType)
  if not curve or curve:type() ~= customType or curve:pointsCount() ~= 3 then return nil end
  local values = {}
  for i = 1, 3 do
    local x, y = curve:point(i - 1)
    if x ~= X[i] or type(y) ~= "number" or y < -100 or y > 100 then return nil end
    values[i] = y
  end
  return values
end

function M.read(api, quick)
  local config = M.defaults()
  if not api or not api.getCurve then return config end
  local gain = points(api.getCurve(M.NAMES.gain), api.customType)
  if gain then
    if gain[1] == -100 and gain[2] == 0 and gain[3] == 100 then config.gain = 2
    elseif gain[1] == 100 and gain[2] == 50 and gain[3] == 0 then config.gain = 3 end
  end
  local c14 = points(api.getCurve(M.NAMES.ch14), api.customType)
  local c15 = not quick and points(api.getCurve(M.NAMES.ch15), api.customType) or nil
  if c14 and (quick or c15) then
    local modes = {}
    for i = 1, 3 do modes[i] = fmode.flightMode(c14[i], c15 and c15[i], quick, 100) end
    local candidate = { modes = modes, gain = config.gain }
    if M.valid(candidate) then config = candidate end
  end
  return config
end

local function write(curve, spec, customType)
  curve:name(spec.name)
  curve:type(customType)
  curve:pointsCount(3)
  curve:easyMode(true)
  curve:smooth(false)
  for i = 1, 3 do curve:point(i - 1, X[i], spec.values[i]) end
end

local function verify(curve, spec, customType)
  assert(curve:name() == spec.name)
  local values = points(curve, customType)
  for j = 1, 3 do assert(values and values[j] == spec.values[j]) end
end

function M.apply(api, config, quick)
  local specs = M.specs(config, quick)
  if not specs then return false, "invalid" end
  if not (api and api.getCurve and api.createCurve and api.customType ~= nil) then return false, "api" end
  local curves, before = {}, {}
  -- Validate every existing curve before changing one that may already drive a channel.
  for i, spec in ipairs(specs) do
    local ok, curve = pcall(api.getCurve, spec.name)
    if not ok then return false, "api" end
    curves[i] = curve
    if curve then
      local valid, values = pcall(points, curve, api.customType)
      if not valid or not values then return false, "conflict" end
      before[i] = { name = spec.name, values = values, easy = curve:easyMode(), smooth = curve:smooth() }
    end
  end
  local needed, used = 0, 0
  for i = 1, #specs do if not curves[i] then needed = needed + 1 end end
  if needed > 0 then
    for i = 0, M.MAX_CURVES - 1 do
      local good, curve = pcall(api.getCurve, i)
      if not good then return false, "api" end
      if curve then used = used + 1 end
    end
    if used + needed > M.MAX_CURVES then return false, "full" end
  end
  for i = 1, #specs do
    if not curves[i] then
      local ok, curve = pcall(api.createCurve)
      if not ok or not curve then return false, "full" end
      curves[i] = curve
    end
  end
  local ok = pcall(function()
    for i, spec in ipairs(specs) do
      write(curves[i], spec, api.customType)
      verify(curves[i], spec, api.customType)
      assert(curves[i]:easyMode() == true and curves[i]:smooth() == false)
    end
  end)
  if not ok then
    local restored = true
    for i, spec in pairs(before) do
      local done = pcall(function()
        write(curves[i], spec, api.customType)
        curves[i]:easyMode(spec.easy)
        curves[i]:smooth(spec.smooth)
        verify(curves[i], spec, api.customType)
        assert(curves[i]:easyMode() == spec.easy and curves[i]:smooth() == spec.smooth)
      end)
      if not done then restored = false end
    end
    return false, restored and "write" or "restore"
  end
  return true
end

return M
