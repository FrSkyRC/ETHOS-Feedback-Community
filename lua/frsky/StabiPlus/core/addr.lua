-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Register addresses and byte coding of the SR receivers; small so the trim widget never loads core/layout.lua.
local M = {}

M.BASIC = 0xA4
M.G1 = 0xA5
M.G1_GAP = 0xB2
M.G2 = 0xC0
M.SLOTS = 19

function M.slotAddr(g, s)
  if s < 0 or s >= M.SLOTS then return nil end
  if g == 1 then
    local a = M.G1 + s
    if a >= M.G1_GAP then a = a + 1 end
    return a
  elseif g == 2 then
    return M.G2 + s
  end
  return nil
end

-- Basic page and every group slot (group 1 skips the 6-axis command page 0xB2).
function M.isConfig(addr)
  if addr == M.BASIC then return true end
  if addr >= M.G1 and addr <= M.G1 + M.SLOTS then return addr ~= M.G1_GAP end
  return addr >= M.G2 and addr < M.G2 + M.SLOTS
end

-- Bytes that hold configuration; command bytes (0xA4 D2, slot 0 D2 self check and D3 reset) are never written back.
function M.keepMask(addr)
  if addr == M.BASIC then return 0xFF00FF end
  if addr == M.G1 or addr == M.G2 then return 0x0000FF end
  return 0xFFFFFF
end

-- Value of a def inside a register word, bias removed.
function M.decode(def, word)
  if word == nil then return nil end
  return ((word >> (8 * (def.byte - 1))) & 0xFF) - (def.bias or 0)
end

-- New register word with the def's byte replaced; other bytes stay as in word.
function M.encode(def, word, value)
  local shift = 8 * (def.byte - 1)
  -- Clamped, not wrapped: -1 must never become 0xFF.
  local raw = math.floor(value + (def.bias or 0) + 0.5)
  if raw < 0 then raw = 0 elseif raw > 0xFF then raw = 0xFF end
  return ((word or 0) & ~(0xFF << shift) & 0xFFFFFF) | (raw << shift)
end

return M
