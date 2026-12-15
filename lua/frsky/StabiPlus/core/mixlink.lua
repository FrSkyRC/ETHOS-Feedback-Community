-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Does a channel follow the source the user picked? Ethos cannot list or create mixes on a chosen channel, so the tool
-- checks the hand-made mix by watching the source and the channel move together (pure logic, values passed in).
local M = {}

M.FULL_SCALE = 1024
-- A source move counts from a quarter of full scale: one step of a 3-position switch is half of it.
M.SOURCE_MOVE = 0.25
-- The channel must move a tenth of full scale with it; curves may shrink the travel, never to nothing.
M.CHANNEL_MOVE = 0.1
-- Two matching moves prove the mix, two moves without a channel answer disprove it.
M.NEEDED = 2

local Link = {}
Link.__index = Link

function M.new(fullScale)
  return setmetatable({ fs = fullScale or M.FULL_SCALE, follows = 0, misses = 0 }, Link)
end

function Link:reset()
  self.follows, self.misses, self.src0, self.ch0 = 0, 0, nil, nil
end

-- One sample per wakeup; the anchor moves on after every counted source move.
function Link:feed(src, ch)
  if type(src) ~= "number" or type(ch) ~= "number" then return end
  if self.src0 == nil then
    self.src0, self.ch0 = src, ch
    return
  end
  if math.abs(src - self.src0) < M.SOURCE_MOVE * self.fs then return end
  if math.abs(ch - self.ch0) >= M.CHANNEL_MOVE * self.fs then
    self.follows = self.follows + 1
  else
    self.misses = self.misses + 1
  end
  self.src0, self.ch0 = src, ch
end

-- "ok" (the channel follows), "bad" (the source moves, the channel does not) or "wait" (not moved enough yet).
function Link:verdict()
  if self.follows >= M.NEEDED and self.follows > self.misses then return "ok" end
  if self.misses >= M.NEEDED and self.follows == 0 then return "bad" end
  return "wait"
end

return M
