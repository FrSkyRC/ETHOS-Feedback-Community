-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Receiver detection: product (0xFE) and firmware (0xFF) decide which pages exist; silent 0xFE tries the classic set
local M = {}

M.MIN_FW = { 3, 0, 0 }
M.CLASSIC_PROBE = 0x80
M.CLASSIC_NAME = "RB-30/RB-40, SxR"

local function fwAtLeast(fw, min)
  for i = 1, 3 do
    if fw[i] ~= min[i] then return fw[i] > min[i] end
  end
  return true
end
M.fwAtLeast = fwAtLeast

function M.detect(engine, products, cb)
  local res = { ok = false }
  local function readFw()
    engine:push({ op = "read", addr = 0xFF,
      onDone = function(w)
        res.fw = { w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF }
        res.fwText = string.format("%d.%d.%d", res.fw[1], res.fw[2], res.fw[3])
        if not res.product then
          res.reason = "unsupported"
        elseif not fwAtLeast(res.fw, M.MIN_FW) then
          res.reason = "fw"
        else
          res.ok = true
          res.caps = products.caps(res.product)
        end
        cb(res)
      end,
      onError = function(reason)
        res.reason = reason
        cb(res)
      end }, engine.HIGH)
  end
  -- Classic devices (RB-30/40, SxR) never answer 0xFE/0xFF, but they do answer their wing type register.
  local function probeClassic(reason)
    engine:push({ op = "read", addr = M.CLASSIC_PROBE, maxTries = 1,
      onDone = function()
        res.ok, res.classic = true, true
        res.product = { name = M.CLASSIC_NAME }
        res.caps = { classic = true, basic = false, g1 = false, g2 = false, cali6 = true }
        cb(res)
      end,
      onError = function()
        res.reason = reason
        cb(res)
      end }, engine.HIGH)
  end
  engine:push({ op = "read", addr = 0xFE,
    onDone = function(w)
      res.family = w & 0xFF
      res.id = (w >> 8) & 0xFF
      res.product = products.find(res.family, res.id)
      readFw()
    end,
    onError = function(reason)
      if reason == "timeout" then probeClassic(reason) else
        res.reason = reason
        cb(res)
      end
    end }, engine.HIGH)
end

return M
