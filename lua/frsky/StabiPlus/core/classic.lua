-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Classic stabilizer register set (RB-30/RB-40, SxR, Archer SRX): one value per address, no groups, no 0xFE/0xFF.
-- Addresses, ranges and codings as in FrSky's OpenTX scripts "RB30_40 STAB Set" 1.01 and "FrSky STAB RX" 2.02.
local M = {}

M.PROBE = 0x80
M.CALI = 0x9D
M.CALI_STEPS = 6
-- Live accelerometer X/Y/Z: 16 bit, byte-swapped, signed; read only.
M.LIVE = { 0x9E, 0x9F, 0xA0 }
-- RB-30/40 manual: CH9 gain (centre = 0 %), CH10/CH11 flight modes, CH12 self-check.
M.CH = { gain = 9, mode1 = 10, mode2 = 11, selfCheck = 12 }

local ONOFF = { { labelKey = "opt.off", value = 0 }, { labelKey = "opt.on", value = 1 } }
-- The classic receivers store Normal as 0xFF and Reverse as 0, the opposite of the SR group slots.
local DIR = { { labelKey = "opt.normal", value = 0xFF }, { labelKey = "opt.reverse", value = 0 } }
local WING = { { labelKey = "opt.wing.normal", value = 0 }, { labelKey = "opt.wing.delta", value = 1 },
  { labelKey = "opt.wing.vtail", value = 2 } }
local MOUNT = { { labelKey = "opt.mount.hor", value = 0 }, { labelKey = "opt.mount.horRev", value = 1 },
  { labelKey = "opt.mount.vert", value = 2 }, { labelKey = "opt.mount.vertRev", value = 3 } }

local function fnOptions(name)
  return { { labelKey = "opt.axisName", params = { name = name }, value = 0 }, { labelKey = "opt.aux", value = 1 } }
end

local function choice(key, addr, options, panel, labelKey, labelParams)
  return { key = key, addr = addr, options = options, kind = "choice", panel = panel, labelKey = labelKey,
    labelParams = labelParams }
end

local function gain(mode, axis, addr)
  return { key = "gain." .. mode .. "." .. axis, addr = addr, kind = "num", min = 0, max = 200, unit = "%",
    panel = "gain", labelKey = "lbl.gain." .. mode, labelParams = { axis = axis:upper() } }
end

-- Offsets travel as value + 0x80 (the scripts add 0x6C and subtract the minimum -20).
local function offset(mode, axis, addr)
  return { key = "ofs." .. mode .. "." .. axis, addr = addr, kind = "num", min = -20, max = 20, bias = 0x80,
    unit = "%", panel = "offset", labelKey = "lbl.ofs." .. mode, labelParams = { axis = axis:upper() } }
end

local function defs()
  return {
    choice("wing", 0x80, WING, "general", "lbl.wing"),
    choice("mount", 0x81, MOUNT, "general", "lbl.mount"),
    choice("stab", 0x9C, ONOFF, "general", "lbl.stab"),
    choice("quick", 0xAA, ONOFF, "general", "lbl.quick"),
    choice("ch5.fn", 0xA8, fnOptions("AIL2"), "channels", "lbl.chMode", { ch = "CH5" }),
    choice("ch6.fn", 0xA9, fnOptions("ELE2"), "channels", "lbl.chMode", { ch = "CH6" }),
    choice("dir.ail", 0x82, DIR, "channels", "lbl.chDir", { name = "AIL", ch = "CH1" }),
    choice("dir.ele", 0x83, DIR, "channels", "lbl.chDir", { name = "ELE", ch = "CH2" }),
    choice("dir.rud", 0x84, DIR, "channels", "lbl.chDir", { name = "RUD", ch = "CH4" }),
    choice("dir.ail2", 0x9A, DIR, "channels", "lbl.chDir", { name = "AIL2", ch = "CH5" }),
    choice("dir.ele2", 0x9B, DIR, "channels", "lbl.chDir", { name = "ELE2", ch = "CH6" }),
    gain("stab", "ail", 0x85), gain("stab", "ele", 0x86), gain("stab", "rud", 0x87),
    gain("level", "ail", 0x88), gain("level", "ele", 0x89),
    gain("hover", "ele", 0x8C), gain("hover", "rud", 0x8D),
    gain("knife", "ail", 0x8E), gain("knife", "rud", 0x90),
    offset("level", "ail", 0x91), offset("level", "ele", 0x92),
    offset("hover", "ele", 0x95), offset("hover", "rud", 0x96),
    offset("knife", "ail", 0x97), offset("knife", "rud", 0x99),
  }
end

M.PANELS = { "general", "channels", "gain", "offset" }

-- Signed live value from a reply word (the receiver sends the two bytes swapped).
function M.liveValue(word)
  if word == nil then return nil end
  local v = ((word & 0xFF) << 8) | ((word >> 8) & 0xFF)
  if v >= 0x8000 then v = v - 0x10000 end
  return v
end

-- Layout with the same interface the engine, the regs cache and ui/widgets use for the SR layout.
function M.build()
  local L = { defs = {}, list = {}, byAddr = {}, groups = {}, classic = true, has = {} }
  for _, def in ipairs(defs()) do
    def.byte, def.bias, def.group = 1, def.bias or 0, 0
    if def.kind == "num" then def.step = 1 end
    if def.kind == "choice" then
      local lo, hi = def.options[1].value, def.options[1].value
      for _, o in ipairs(def.options) do
        if o.value < lo then lo = o.value end
        if o.value > hi then hi = o.value end
      end
      def.min, def.max = lo, hi
    end
    L.defs[def.key] = def
    L.list[#L.list + 1] = def
    L.byAddr[def.addr] = { def }
  end
  function L.isConfig(addr) return L.byAddr[addr] ~= nil end
  L.isKnown = L.isConfig
  -- Only D1 holds the value; quick mode lives in bit 0 (FrSky's script masks the rest away).
  function L.keepMask(addr)
    if addr == 0xAA then return 0x000001 end
    return 0x0000FF
  end
  function L.groupAddrs() return {} end
  function L.whitelist() return {}, {} end
  function L.scope() return "" end
  function L.addrs()
    local list = {}
    for _, def in ipairs(L.list) do list[#list + 1] = def.addr end
    return list
  end
  return L
end

return M
