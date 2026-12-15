-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Sender model access and the guided channel probe; the Ethos channel API is passed in.
local M = {}

M.STEPS = { "ele", "ail", "rud", "switch" }
M.THRESHOLD = 0.2
M.FULL_SCALE = 1024
local HISTORY_MAX = 400
local WATCH = { 13, 14, 15 }
local FLAP_HINTS = { "flap", "klappe" }

local function sorted(set)
  local list = {}
  for ch in pairs(set) do list[#list + 1] = ch end
  table.sort(list)
  return list
end

local function toSet(list)
  local s = {}
  for _, v in ipairs(list) do s[v] = true end
  return s
end

-- Channels the plan expects to move for a probe step, plus channels that may move without being an error.
function M.expected(step, planResult)
  local expected, tolerated = {}, {}
  if step == "switch" then
    return { 14 }, { 15 }
  end
  local channels = planResult and planResult.channels or {}
  for ch = 1, 24 do
    local c = channels[ch]
    if c then
      if c.stab and c.axis == step then expected[#expected + 1] = ch end
      -- Aileron/elevator to flap mixes (camber, snap flap) are normal sender setups.
      if c.func == "flap" and (step == "ail" or step == "ele") then tolerated[#tolerated + 1] = ch end
    end
  end
  return expected, tolerated
end

-- Stable plateaus of a switch channel; a pot or slider produces no stable levels.
function M.switchLevels(samples, fullScale)
  fullScale = fullScale or M.FULL_SCALE
  local tol = 0.05 * fullScale
  local levels, stableCount = {}, 0
  local i, n = 1, #samples
  while i <= n do
    local start = samples[i]
    local j = i
    while j + 1 <= n and math.abs(samples[j + 1] - start) <= tol do j = j + 1 end
    local len = j - i + 1
    if len >= 3 then
      stableCount = stableCount + len
      local merged = false
      for _, l in ipairs(levels) do
        if math.abs(l - start) <= tol then merged = true end
      end
      if not merged then levels[#levels + 1] = start end
    end
    i = j + 1
  end
  table.sort(levels)
  return { stable = n > 0 and #levels >= 2 and stableCount >= 0.8 * n, levels = levels, positions = #levels }
end

-- True when at least one channel the step expects has moved, i.e. the pilot moved the right stick.
function M.expectedMoved(result)
  local moved = toSet(result and result.moved or {})
  for _, ch in ipairs(result and result.expected or {}) do
    if moved[ch] then return true end
  end
  return false
end

-- Stabilized channels of another axis that moved together with the elevator: the sender mixes as well.
-- Without an elevator channel moving it was the wrong stick (sim pass 7, aileron in the elevator step), no mix.
function M.doubleMixing(eleResult, planResult)
  local hits = {}
  local channels = planResult and planResult.channels or {}
  if M.expectedMoved(eleResult) then
    for _, ch in ipairs(eleResult.moved or {}) do
      local c = channels[ch]
      if c and c.stab and c.axis ~= "ele" then hits[#hits + 1] = ch end
    end
  end
  return { detected = #hits > 0, channels = hits }
end

local function looksLikeFlap(name)
  local lower = (name or ""):lower()
  for _, h in ipairs(FLAP_HINTS) do
    if lower:find(h, 1, true) then return true end
  end
  return lower:find("%f[%w]wk%d*%f[%W]") ~= nil
end
M.looksLikeFlap = looksLikeFlap

-- Sender channels named like flaps that sit on a stabilized receiver input.
function M.flapOnStab(channelList, planResult)
  local stabSet = {}
  if planResult then
    for ch, c in pairs(planResult.channels) do
      if c.stab then stabSet[ch] = true end
    end
  else
    stabSet = toSet({ 1, 2, 4, 5, 6, 7, 8, 9, 10, 11 })
  end
  local hits = {}
  for _, c in ipairs(channelList) do
    if stabSet[c.index] and looksLikeFlap(c.name) then hits[#hits + 1] = { index = c.index, name = c.name } end
  end
  return hits
end

-- One decoding for tool and trim widget (core/fmode.lua).
local fmode = use("core/fmode.lua")
M.SWITCH_BAND = fmode.SWITCH_BAND
M.switchPos = fmode.switchPos
M.flightMode = fmode.flightMode

-- CH13 gain: 0 % at centre, 100 % at full travel to either side.
function M.gainPercent(value, fullScale)
  if type(value) ~= "number" then return nil end
  local p = math.floor(math.abs(value) * 100 / (fullScale or M.FULL_SCALE) + 0.5)
  if p > 100 then p = 100 end
  return p
end

local function backAtRest(p, now, limit)
  for _, ch in ipairs(p.wrong.moved) do
    if math.abs((now[ch] or 0) - (p.rest[ch] or 0)) > limit then return false end
  end
  return true
end

function M.new(api, opts)
  opts = opts or {}
  local R = { api = api, fullScale = opts.fullScale or M.FULL_SCALE, threshold = opts.threshold or M.THRESHOLD,
    maxChannels = opts.maxChannels or 24, plan = opts.plan }

  -- exists/channelName when the api has them: getChannel reads five fields per channel
  function R:count()
    local api = self.api
    local has = api.exists
    local n = 0
    for i = 1, self.maxChannels do
      if has then
        if not has(i) then break end
      elseif api.getChannel(i) == nil then
        break
      end
      n = i
    end
    return n
  end

  -- Names of channels 1..limit (fewer when the model has fewer): { [i] = name }
  function R:names(limit)
    local api, out = self.api, {}
    for i = 1, math.min(limit or self.maxChannels, self.maxChannels) do
      local name
      if api.channelName then
        name = api.channelName(i)
      else
        local c = api.getChannel(i)
        name = c and (c.name or "")
      end
      if name == nil then break end
      out[i] = name
    end
    return out
  end

  function R:channels()
    local list = {}
    for i = 1, self.maxChannels do
      local c = self.api.getChannel(i)
      if c == nil then break end
      list[#list + 1] = { index = i, name = c.name or "", direction = c.direction, min = c.min, max = c.max,
        center = c.center }
    end
    return list
  end

  function R:value(i)
    return self.api.channelValue(i) or 0
  end

  function R:snapshot()
    local s = {}
    for i = 1, self:count() do s[i] = self:value(i) end
    return s
  end

  function R:setPlan(planResult)
    self.plan = planResult
  end

  function R:probeStart(step, planResult)
    if planResult then self.plan = planResult end
    self.probe = { step = step, rest = self:snapshot() }
    self:probeClear()
    return self.probe
  end

  -- Drops the peaks and samples but keeps the rest position of the step.
  function R:probeClear()
    local p = self.probe
    if not p then return end
    local history = {}
    for _, ch in ipairs(WATCH) do history[ch] = {} end
    p.maxDev, p.samples, p.history = {}, 0, history
  end

  -- A wrong try counts again only once its stick is back, its peaks made a false "sender mixes" (sim pass 7).
  function R:probeTick()
    local p = self.probe
    if not p then return nil end
    local now = self:snapshot()
    if p.settle then
      if not backAtRest(p, now, self.threshold * self.fullScale) then return p.wrong end
      p.settle = nil
    end
    for i, v in pairs(now) do
      local dev = math.abs(v - (p.rest[i] or 0))
      if dev > (p.maxDev[i] or 0) then p.maxDev[i] = dev end
    end
    for _, ch in ipairs(WATCH) do
      local h = p.history[ch]
      if now[ch] ~= nil then
        h[#h + 1] = now[ch]
        if #h > HISTORY_MAX then table.remove(h, 1) end
      end
    end
    p.samples = p.samples + 1
    local res = self:probeResult()
    if res.wrongStick then
      p.wrong, p.settle = res, true
      self:probeClear()
      return res
    end
    if #res.moved == 0 and p.wrong then return p.wrong end
    p.wrong = nil
    return res
  end

  function R:probeResult()
    local p = self.probe
    if not p then return nil end
    local limit = self.threshold * self.fullScale
    local movedSet = {}
    for i, dev in pairs(p.maxDev) do
      if dev > limit then movedSet[i] = true end
    end
    local expected, tolerated = M.expected(p.step, self.plan)
    local expSet, tolSet = toSet(expected), toSet(tolerated)
    local unexpected, missing = {}, {}
    local moved = sorted(movedSet)
    for _, ch in ipairs(moved) do
      if not expSet[ch] and not tolSet[ch] then unexpected[#unexpected + 1] = ch end
    end
    -- An expected channel past half the threshold is on its way (a sender mix can lead it), not a wrong stick.
    local quiet = true
    for _, ch in ipairs(expected) do
      if not movedSet[ch] then missing[#missing + 1] = ch end
      if (p.maxDev[ch] or 0) > limit / 2 then quiet = false end
    end
    local res = { step = p.step, moved = moved, expected = expected, tolerated = tolerated, unexpected = unexpected,
      missing = missing, samples = p.samples }
    res.wrongStick = p.step ~= "switch" and #expected > 0 and #unexpected > 0 and quiet
    res.ok = p.samples > 0 and #expected > 0 and #missing == 0 and #unexpected == 0
    if p.step == "switch" then
      res.switch = { [14] = M.switchLevels(p.history[14], self.fullScale),
        [15] = M.switchLevels(p.history[15], self.fullScale) }
      res.ok = res.ok and res.switch[14].stable
    end
    return res
  end

  function R:probeStop()
    local res = self:probeResult()
    self.probe = nil
    return res
  end

  -- Gain comes from CH13 with 0 % at center, so a missing or centered CH13 means no stabilization.
  -- Whether the model has channel i (cheap with api.exists)
  function R:has(i)
    if self.api.exists then return self.api.exists(i) end
    return self.api.getChannel(i) ~= nil
  end

  function R:gainCheck()
    local present = self.api.getChannel(13) ~= nil
    local v = present and self:value(13) or 0
    local code = "ok"
    if not present then code = "missing" elseif math.abs(v) < 0.02 * self.fullScale then code = "zero" end
    return { present = present, value = v, percent = math.floor(v * 100 / self.fullScale + 0.5), code = code }
  end

  return R
end

return M
