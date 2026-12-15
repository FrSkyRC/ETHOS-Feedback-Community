-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Flight mode decoding of CH14/CH15 (INTERFACES section 4); small so the trim widget never loads core/radio.lua.
local M = {}

M.FULL_SCALE = 1024
M.SWITCH_BAND = 0.1

-- FrSky reads "down" as PWM above 1550 us, which is a positive channel value; 10 % of full scale is the mid band.
function M.switchPos(value, fullScale)
  if type(value) ~= "number" then return nil end
  local h = M.SWITCH_BAND * (fullScale or M.FULL_SCALE)
  if value > h then return "down" end
  if value < -h then return "up" end
  return "mid"
end

-- Flight mode as the receiver decodes CH14/CH15; nil where no mode is defined.
function M.flightMode(ch14, ch15, quick, fullScale)
  local p14 = M.switchPos(ch14, fullScale)
  if p14 == nil then return nil end
  if quick then
    -- SR6L manual, Quick Mode table: positive = off, center = stabilization, negative = auto-level.
    if p14 == "down" then return "off" end
    if p14 == "up" then return "level" end
    return "stab"
  end
  if p14 == "mid" then return "off" end
  local p15 = M.switchPos(ch15, fullScale)
  if p14 == "down" then
    if p15 == "mid" then return "stab" end
    if p15 == "down" then return "level" end
    if p15 == "up" then return "hover" end
    return nil
  end
  if p15 == "mid" then return "knife" end
  return nil
end

return M
