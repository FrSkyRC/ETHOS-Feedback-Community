-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Register cache: one 24-bit word per receiver address plus its state flags
local M = {}

-- Command pages must never land in the cache, their replies are status frames, not settings
local COMMAND_PAGES = { [0xB2] = true, [0xB9] = true, [0xD3] = true }

local Regs = {}
Regs.__index = Regs

function M.new(opts)
  opts = opts or {}
  local R = setmetatable({}, Regs)
  R.cells = {}
  R.rev = 0
  R.isConfig = opts.isConfig or function(addr) return not COMMAND_PAGES[addr] end
  return R
end

function Regs:bump() self.rev = self.rev + 1 end

function Regs:get(addr)
  local c = self.cells[addr]
  if not c then
    c = { word = 0, valid = false, dirty = false, pending = false, err = nil }
    self.cells[addr] = c
  end
  return c
end

function Regs:word(addr)
  local c = self.cells[addr]
  if c and c.valid then return c.word end
  return nil
end

function Regs:byte(addr, b)
  local w = self:word(addr)
  if w == nil then return nil end
  return (w >> (8 * (b - 1))) & 0xFF
end

-- Passive update from a read reply; a dirty cell holds a user edit that must win
function Regs:absorb(addr, word)
  if not self.isConfig(addr) then return false end
  local c = self:get(addr)
  if c.dirty then return false end
  c.word = word & 0xFFFFFF
  c.valid = true
  c.pending = false
  c.err, c.misses = nil, nil
  self:bump()
  return true
end

function Regs:set(addr, word, dirty)
  local c = self:get(addr)
  c.word = word & 0xFFFFFF
  c.valid = true
  c.dirty = dirty and true or false
  c.err = nil
  self:bump()
end

-- Engine bookkeeping (pending, err) without touching the word
function Regs:mark(addr, fields)
  local c = self:get(addr)
  for k, v in pairs(fields) do c[k] = v end
  if fields.err == false then c.err = nil end
  self:bump()
end

function Regs:invalidate(list)
  if list == nil then
    for _, c in pairs(self.cells) do
      c.valid = false
      c.dirty = false
    end
  else
    for _, addr in ipairs(list) do
      local c = self:get(addr)
      c.valid = false
      c.dirty = false
    end
  end
  self:bump()
end

-- A register that timed out in M.DEAD_ROUNDS reads in a row while the receiver kept answering 0xFE does not exist on
-- this device: it keeps its error, otherwise every recovery read it again for good (RB-35 sim: "Reading 2/3" forever).
-- A new detection starts with fresh cells (reset), so it is tried again then.
M.DEAD_ROUNDS = 3

function Regs:dead(addr)
  local c = self.cells[addr]
  return c ~= nil and (c.misses or 0) >= M.DEAD_ROUNDS
end

function Regs:clearErr()
  for _, c in pairs(self.cells) do
    if (c.misses or 0) < M.DEAD_ROUNDS then c.err = nil end
  end
  self:bump()
end

function Regs:reset()
  self.cells = {}
  self:bump()
end

return M
