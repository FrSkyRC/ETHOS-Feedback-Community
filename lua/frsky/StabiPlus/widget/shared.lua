-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Link arbitration between the system tool and trim widget instances; main.lua and the widget share this module.
local M = {}

-- A tool or widget heartbeat older than this counts as gone (Ethos may skip close).
M.BEAT_S = 1.0

M.toolOpen = false
M.toolBeat = -math.huge

-- Weak, so a widget instance Ethos dropped never stays reachable from here.
local owner = setmetatable({}, { __mode = "v" })
local ownerBeat = -math.huge

function M.toolStart(now)
  M.toolOpen = true
  M.toolBeat = now
end

function M.toolTick(now)
  if M.toolOpen then M.toolBeat = now end
end

function M.toolStop()
  M.toolOpen = false
end

-- Tool and widget would poll the same receiver link; the open tool wins.
function M.toolActive(now)
  return M.toolOpen and now - M.toolBeat < M.BEAT_S
end

-- One widget instance talks at a time (the same widget on two screens).
function M.claim(w, now)
  local cur = owner.w
  if cur == nil or cur == w or now - ownerBeat >= M.BEAT_S then
    owner.w = w
    ownerBeat = now
    return true
  end
  return false
end

function M.release(w)
  if owner.w == w then
    owner.w = nil
    ownerBeat = -math.huge
  end
end

function M.owner()
  return owner.w
end

return M
