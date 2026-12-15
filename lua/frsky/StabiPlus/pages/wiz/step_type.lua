-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Setup flow step 1 "Modellart" like Spektrum AS3X+: Normal, Kunstflug/3D or Nurfluegel set the wing type and the
-- flight modes only (decision 6.12.2026). The servo plan follows the channel names of the Ethos model and is shown for
-- confirmation; a name the receiver's fixed inputs cannot take blocks Weiter. Nothing is written here (step 2 does).
local common = use("pages/wiz/common.lua")

local M = {}

-- quick: true = 3 modes over CH14, false = 5 modes over CH14 + CH15 (hover and knife edge for 3D).
M.TYPES = {
  { key = "normal", title = "wiz.t.normal", sub = "wiz.t.normalSub", quick = true },
  { key = "aero", title = "wiz.t.aero", sub = "wiz.t.aeroSub", quick = false },
  { key = "wing", title = "wiz.t.wing", sub = "wiz.t.wingSub", quick = true, tail = "none" },
}

local function state(st)
  local s = st.stype
  if not s then
    s = {}
    st.stype = s
  end
  return s
end

local function selected(ctx, st)
  local input = common.input(ctx, st)
  if input.tail == "none" then return 3 end
  local quick = input.quick
  if quick == nil then quick = common.regValue(ctx, "g1.quick") ~= 0 end
  return quick and 1 or 2
end

local function setCounts(input, b)
  input.tail, input.ail, input.ele, input.rud = b.tail, b.ail, b.ele, b.rud
end

-- Normal and Kunstflug keep the surfaces found (cross or V-tail), Nurfluegel those of a delta; switching back and
-- forth restores what the names said.
function M.pick(ctx, st, i)
  local t = M.TYPES[i]
  if not t then return end
  local s = state(st)
  -- Before the names are read a pick would be overwritten by them
  if not s.derived then return end
  local input = common.input(ctx, st)
  local wing, base = t.tail == "none", s.base
  if wing and input.tail ~= "none" then
    if base and base.tail == "none" then
      setCounts(input, base)
    else
      common.setTail(input, "none")
      -- A fin rudder the names show stays stabilized (CH4, CH9)
      local r = s.rudNamed or 0
      if r > 0 then input.rud = math.min(r, 2) end
    end
  elseif not wing and input.tail == "none" then
    if base and base.tail ~= "none" then setCounts(input, base) else common.setTail(input, "cross") end
  elseif input.quick == t.quick then
    return
  end
  input.quick = t.quick
  common.touch(st)
  -- The tail line exists only for Normal and Kunstflug
  if not s.fromNames and ctx.rebuild then ctx.rebuild() end
end

function M.title(ctx)
  return ctx.tr("wiz.t.title")
end

-- Ethos keeps every callback for good: one getter/setter for the runtime, reaching the page through the slot's handle.
local function typeGet(h)
  return h.st and selected(h.ctx, h.st)
end

local function typeSet(h, _, v)
  if h.st then M.pick(h.ctx, h.st, v) end
end

-- Tail choice, only when the channel names do not tell it: the receiver must know a V-tail (it mixes it).
local function tailGet(h)
  if not h.st then return 1 end
  return common.input(h.ctx, h.st).tail == "v" and 2 or 1
end

function M.setTail(ctx, st, v)
  local input = common.input(ctx, st)
  if input.tail == "none" then return end
  local tail = v == 2 and "v" or "cross"
  if input.tail == tail then return end
  common.setTail(input, tail)
  if tail == "v" then input.ele, input.rud = 1, 1 end
  local s = state(st)
  if s.base then s.base.tail = tail end
  common.touch(st)
end

local function tailSet(h, _, v)
  if h.st then M.setTail(h.ctx, h.st, v) end
end

function M.build(ctx, st)
  local tr = ctx.tr
  local s = state(st)
  if not s.choices then
    s.choices = {}
    for i, t in ipairs(M.TYPES) do s.choices[i] = { tr(t.title), i } end
  end
  local line = form.addLine(tr("wiz.t.label"))
  local slots = form.getFieldSlots(line, { ctx.profile.fieldW })
  local h = common.handle(st, { ctx = ctx, st = st })
  local f = form.addChoiceField(line, slots[1], s.choices, common.slot("wiz.t.get", h, typeGet),
    common.slot("wiz.t.set", h, typeSet))
  common.focus(st, f)
  s.field = f
  if s.derived and not s.fromNames and selected(ctx, st) ~= 3 then
    s.tailChoices = s.tailChoices or { { tr("wiz.t.tailCross"), 1 }, { tr("wiz.t.tailV"), 2 } }
    local tl = form.addLine(tr("wiz.t.tail"))
    local ts = form.getFieldSlots(tl, { ctx.profile.fieldW })
    s.tailField = form.addChoiceField(tl, ts[1], s.tailChoices, common.slot("wiz.t.tget", h, tailGet),
      common.slot("wiz.t.tset", h, tailSet))
    return 2
  end
  return 1
end

---------------------------------------------------------------------------------------------------------------------
-- Servo plan from the Ethos channel names

-- Once per wizard run: the counts the names give replace those of the stored or receiver plan; the mounting stays.
local function derive(ctx, st, s)
  s.derived = true
  local names = common.channelNames(ctx)
  s.names = names
  local input = common.input(ctx, st)
  local counts, named = common.countsFromNames(names)
  s.fromNames = counts ~= nil
  s.rudNamed = named and named.rud or 0
  if counts then
    for k, v in pairs(counts) do input[k] = v end
    common.touch(st)
  end
  s.base = { tail = input.tail, ail = input.ail, ele = input.ele, rud = input.rud }
  -- Without names the tail line appears (build); the step was built before the names were read.
  if not s.fromNames and ctx.rebuild then ctx.rebuild() end
end

-- Stabilized channels with their short names: "CH1 QR links, CH2 Hoehe, CH4 Seite, CH5 QR rechts".
local function planText(ctx, res)
  local tr = ctx.tr
  local parts = {}
  for ch = 1, 24 do
    local c = res.channels[ch]
    if c and c.stab then
      local role = tostring(c.role or c.func)
      local key = "wizb.name." .. role
      local name = tr(key)
      if name == key then name = tr("role." .. role) end
      parts[#parts + 1] = "CH" .. ch .. " " .. name
    end
  end
  return tr("wiz.t.plan", { list = table.concat(parts, ", ") })
end

local function problemText(ctx, list)
  local tr = ctx.tr
  local first = list[1]
  local text = tr("wiz.s3.names", { ch = first.ch, name = first.name, want = tr("role." .. tostring(first.role)) })
  if #list > 1 then
    local more = {}
    for i = 2, #list do more[#more + 1] = "CH" .. list[i].ch end
    text = text .. " " .. tr("wiz.s3.namesAlso", { channels = table.concat(more, ", ") })
  end
  return text
end

-- One stage per wakeup (instruction limit on the radio): names, then solving, then the check and the texts.
function M.wakeup(ctx, st)
  local s = state(st)
  if not s.derived then
    derive(ctx, st, s)
    lcd.invalidate()
    return
  end
  if common.stale(st) then
    common.result(ctx, st)
    return
  end
  if s.checkedRev == st.planRev then return end
  local res = common.result(ctx, st)
  local c = res.conflicts and res.conflicts[1]
  s.problems = common.nameProblems(res, s.names or {})
  s.ok = res.ok == true and c == nil and #s.problems == 0
  if c and c.code == "badCount" then
    -- Name the channels behind the count, so the user knows which names to change in the sender.
    local chs = {}
    for ch = 1, 24 do
      local cat = common.nameCategory((s.names or {})[ch])
      if cat == c.params.what or (c.params.what == "ele" and cat == "vtail") then chs[#chs + 1] = "CH" .. ch end
    end
    s.warn = ctx.tr(c.key, { n = c.params.n, allowed = c.params.allowed, what = ctx.tr("role." .. c.params.what),
      channels = table.concat(chs, ", ") })
  elseif c then
    s.warn = ctx.tr(c.key, c.params)
  elseif #s.problems > 0 then
    s.warn = problemText(ctx, s.problems)
    -- The tile picked contradicts the names (elevons named, Normal picked, or the other way): say that first.
    local input = common.input(ctx, st)
    if s.fromNames and s.base and (s.base.tail == "none") ~= (input.tail == "none") then
      s.warn = ctx.tr(s.base.tail == "none" and "wiz.t.namesWing" or "wiz.t.namesTail") .. " " .. s.warn
    end
  else
    s.warn = nil
  end
  s.text = planText(ctx, res)
  if not s.fromNames then s.text = s.text .. " " .. ctx.tr("wiz.t.noNames") end
  s.checkedRev = st.planRev
  lcd.invalidate()
end

function M.canNext(ctx, st)
  local s = st.stype
  return s ~= nil and s.checkedRev == st.planRev and s.ok == true
end

---------------------------------------------------------------------------------------------------------------------
-- Picture

function M.paint(ctx, st)
  local area = st.area
  if not area then return end
  local p, tr = ctx.profile, ctx.tr
  local s = state(st)
  local lh = common.textH(p.fonts.small)
  local textH = 3 * lh + p.gap
  local tileH = math.min(area.h - textH, p.size == "L" and 170 or 130)
  local items = {}
  for i, t in ipairs(M.TYPES) do items[i] = { title = tr(t.title), sub = tr(t.sub) } end
  -- Kunstflug/3D flies a normal tail too: the same Ethos picture, the subtitle tells the two apart
  local tailPic = common.TAIL_PICS[(s.base and s.base.tail == "v") and 2 or 1]
  s.tiles = common.tiles(ctx, { x = area.x, y = area.y, w = area.w, h = tileH }, items, selected(ctx, st),
    function(i, x, y, w, h)
      common.picture(i == 3 and common.TAIL_PICS[3] or tailPic, x, y, w, h)
    end)
  if #s.tiles == 0 or not s.text then return end
  local C = common.colors()
  local y = area.y + tileH + p.gap
  local maxY = area.y + area.h
  lcd.font(p.fonts.small)
  if s.warn then
    common.color(C.warn)
    y = common.wrapped(area.x, y, area.w, maxY, s.warn)
  end
  common.color(C.text2)
  common.wrapped(area.x, y, area.w, maxY, s.text)
end

function M.event(ctx, st, category, value, x, y)
  if not common.isTouch(category, value) then return nil end
  local i = common.hit(st.stype and st.stype.tiles, x, y)
  if not i then return nil end
  M.pick(ctx, st, i)
  lcd.invalidate()
  return true
end

return M
