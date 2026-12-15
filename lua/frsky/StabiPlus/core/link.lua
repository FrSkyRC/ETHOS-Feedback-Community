-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- S.Port parameter link to the receiver (appId 0x0C30), or the simulated receiver with the same methods
local M = {}

M.APPID = 0x0C30

local Link = {}
Link.__index = Link

local function inSimulator()
  if system and system.getVersion then
    local ok, v = pcall(system.getVersion)
    return ok and type(v) == "table" and v.simulation == true
  end
  return false
end

function M.new(opts)
  opts = opts or {}
  local useSim = opts.sim
  if useSim == nil then useSim = inSimulator() end
  if useSim then
    local simLib = opts.simLib or use("core/sim.lua")
    local cfg = opts.simCfg or {}
    cfg.clock = cfg.clock or os.clock
    local S = simLib.new(cfg)
    S.isSim = true
    return S
  end
  local L = setmetatable({}, Link)
  L.sensor = opts.sensor or sport.getSensor(M.APPID)
  L.isSim = false
  -- Without an explicit call the sensor's module is unknown while the UI already shows the one in L.mod.
  L:setModule(opts.module or 0)
  return L
end

function Link:setModule(m)
  self.mod = m
  if self.sensor and self.sensor.module then self.sensor:module(m) end
end

function Link:module() return self.mod end

function Link:request(word)
  if not self.sensor then return false end
  return self.sensor:requestParameter(word) == true
end

function Link:write(addr, value)
  if not self.sensor then return false end
  return self.sensor:writeParameter(addr, value) == true
end

function Link:poll()
  if not self.sensor then return nil end
  return self.sensor:getParameter()
end

return M
