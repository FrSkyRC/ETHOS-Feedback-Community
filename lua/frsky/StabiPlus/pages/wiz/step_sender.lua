-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard step "Prepare the radio": the user picks pot and switch, sets up the CH13-CH15 mixes, each checked live.
local kit = use("pages/wiz/stepkit.lua")
local widgets = use("ui/widgets.lua")
local mixlink = use("core/mixlink.lua")

-- Without the mixes the direction test cannot work, so leaving the step unready asks first (skipConfirm).
local M = { titleKey = "wizb.sender.title", skippable = true, skipConfirm = "wizb.sender.skipWarn", id = "radio" }

-- Below this the corrections are too small to judge by eye in the direction test.
M.MIN_GAIN = 20
-- Once ready, the gain may sag this much before Weiter locks again: a pot resting on the limit flickered (ADC noise).
M.GAIN_HYST = 2
-- Same three mixes as the flight modes guide (pages/flightmodes.lua M.MIXES), same texts.
M.MIXES = {
  { mixName = "fm.mixname.gain", channel = 13, source = "fm.guide.src.pot" },
  { mixName = "fm.mixname.m1", channel = 14, source = "fm.guide.src.sw" },
  { mixName = "fm.mixname.m2", channel = 15, source = "fm.guide.src.sw" },
}

-- The user names the pot and the switch; the guide then says exactly what to pick, and each mix is checked live.
M.SOURCES = {
  { key = "gain", label = "wizb.sender.srcGain", channels = { 13 } },
  { key = "mode", label = "wizb.sender.srcMode", channels = { 14, 15 } },
}

local STATE = "sSender"

local function sourceName(src)
  if src == nil or src.name == nil then return nil end
  local ok, n = pcall(src.name, src)
  if ok and type(n) == "string" and n ~= "" then return n end
  return nil
end

-- Channels a source has to drive: CH15 only without quick mode.
local function channelsOf(entry, quick)
  local list = {}
  for _, ch in ipairs(entry.channels) do
    if not (quick and ch == 15) then list[#list + 1] = ch end
  end
  return list
end

function M.title(ctx, st)
  return ctx.tr("wizb.sender.title")
end

-- Small radios take the short variant of a guide text when the language has one (as on the flight modes page).
local function label(ctx, key)
  if ctx.profile and ctx.profile.size == "S" then
    local s = ctx.tr(key .. ".s")
    if s ~= key .. ".s" then return s end
  end
  return ctx.tr(key)
end

-- Quick mode decides which switch positions mean Auto-Level; unread counts as ON (FrSky default, like kit.mode).
function M.quick(ctx)
  local q = kit.value(ctx, "g1.quick")
  return q == nil or q == 1
end

-- Live state: mode through the shared CH14/CH15 decoding, gain through radio:gainCheck.
function M.check(ctx)
  local mode = kit.mode(ctx)
  local code, pct = kit.gain(ctx)
  return { mode = mode, gain = code, pct = pct, ready = mode == "level" and code == "ok" and pct >= M.MIN_GAIN }
end

local function modeText(ctx, c)
  local name = (c and c.mode) and ctx.tr("wizb.mode." .. c.mode) or "-"
  return ctx.tr("wizb.sender.mode", { mode = name })
end

local function gainText(ctx, c)
  if not c then return ctx.tr("wizb.sender.gain", { p = "-" }) end
  if c.gain == "missing" then return ctx.tr("wizb.sender.gainMissing") end
  return ctx.tr("wizb.sender.gain", { p = c.pct })
end

-- One line per picked source and channel: follows, does not follow, or still to be moved.
-- Sources still to be moved share one line, so the checks never push the channel warning off the screen.
function M.linkStatus(ctx, s, quick)
  local list, waiting = {}, {}
  if not (s and s.src) then return list end
  for _, e in ipairs(M.SOURCES) do
    local name = sourceName(s.src[e.key])
    if name then
      local moved = false
      for _, ch in ipairs(channelsOf(e, quick)) do
        local l = s.links and s.links[ch]
        local v = l and l:verdict() or "wait"
        if v ~= "wait" then
          moved = true
          list[#list + 1] = { v == "ok" and "ok" or "warn", ctx.tr("wizb.sender.link." .. v, { ch = ch, src = name }) }
        end
      end
      if not moved then waiting[#waiting + 1] = name end
    end
  end
  if #waiting > 0 then list[#list + 1] = { nil, ctx.tr("wizb.sender.link.wait", { src = table.concat(waiting, ", ") }) } end
  return list
end

-- What is still missing, one item each; ready gives one confirming line.
-- Ethos lists the sticks first among the analog sources (members 0-3); pots and sliders follow.
M.STICKS = 4

-- True for a stick: picked as gain or mode source it changes the gain or the mode with every control input
-- (simulator 13.12.: the rudder stick was taken as gain source without a word).
function M.isStick(src)
  if src == nil or CATEGORY_ANALOG == nil or type(src.category) ~= "function" or type(src.member) ~= "function" then
    return false
  end
  local ok, c = pcall(src.category, src)
  local ok2, m = pcall(src.member, src)
  return ok and ok2 and c == CATEGORY_ANALOG and type(m) == "number" and m < M.STICKS
end

local function stickRows(ctx, s, list)
  local src = s and s.src
  if not src then return end
  for _, e in ipairs(M.SOURCES) do
    if M.isStick(src[e.key]) then
      list[#list + 1] = { "warn", ctx.tr("wizb.sender.stick", { name = sourceName(src[e.key]) or "?" }) }
    end
  end
end

function M.status(ctx, c, quick, s)
  local tr = ctx.tr
  local links = M.linkStatus(ctx, s, quick)
  if c.ready then
    local list = { { "ok", tr("wizb.sender.ready", { p = c.pct }) } }
    stickRows(ctx, s, list)
    for _, l in ipairs(links) do list[#list + 1] = l end
    return list
  end
  local list = {}
  stickRows(ctx, s, list)
  if c.gain == "missing" then
    list[#list + 1] = { "warn", tr("wizb.sender.todo.mixes") }
  elseif c.gain ~= "ok" or c.pct < M.MIN_GAIN then
    list[#list + 1] = { "warn", tr("wizb.sender.todo.gain", { min = M.MIN_GAIN }) }
  end
  if c.mode ~= "level" then
    list[#list + 1] = { "warn", tr(quick and "wizb.sender.todo.levelQuick" or "wizb.sender.todo.levelFull") }
  end
  for _, l in ipairs(links) do list[#list + 1] = l end
  return list
end

-- Below the status: the mixes to create (how to create them is in docs/ANLEITUNG.md) and the channel warning.
function M.guide(ctx, quick, s)
  local tr = ctx.tr
  local src = s and s.src or {}
  local list = {}
  for i, mix in ipairs(M.MIXES) do
    if not quick or mix.channel ~= 15 then
      local picked = sourceName(src[mix.channel == 13 and "gain" or "mode"])
      list[#list + 1] = { nil, tr("fm.guide.row", { n = i, name = tr(mix.mixName), ch = "CH" .. mix.channel,
        source = picked or tr(mix.source) }) }
    end
  end
  -- The channel warning last: with quick mode the CH15 row is left out.
  list[#list + 1] = { "warn", label(ctx, "fm.guide.warn") }
  return list
end

local function openControls(h)
  if h.ctx then h.ctx.nav.push("controls") end
end

local function srcGet(h, key)
  local s = h.st and h.st[STATE]
  return s and s.src and s.src[key] or nil
end

-- A new source starts its checks over; the guide is laid out again with the new name.
local function srcSet(h, key, value)
  local s = h.st and h.st[STATE]
  if not s then return end
  s.src = s.src or {}
  s.src[key] = value
  for _, e in ipairs(M.SOURCES) do
    if e.key == key then
      for _, ch in ipairs(e.channels) do
        if s.links and s.links[ch] then s.links[ch]:reset() end
      end
    end
  end
  s.lay = nil
end

-- One row as before the source pickers: each picker sits left of its live value (gain or mode), which names it.
function M.build(ctx, st, W)
  local s = kit.state(st, STATE)
  local p = ctx.profile
  W = W or ctx.W
  s.fields, s.cache = {}, {}
  s.src = s.src or {}
  local h = widgets.handle(st, { ctx = ctx, st = st })
  local inner = p.w - 2 * p.pad
  local half = math.floor((inner - p.gap) / 2)
  local srcW = math.floor(half * 0.28)
  local cols = {}
  for i = 1, 2 do
    local x = p.pad + (i - 1) * (half + p.gap)
    cols[#cols + 1] = { x = x, w = srcW }
    cols[#cols + 1] = { x = x + srcW + 4, w = half - srcW - 4 }
  end
  local line, slots = W:row("", cols)
  for i, e in ipairs(M.SOURCES) do
    form.addSourceField(line, slots[2 * i - 1], widgets.slot("wiz.sender.src.get." .. e.key, h, srcGet, e.key),
      widgets.slot("wiz.sender.src.set." .. e.key, h, srcSet, e.key))
    s.fields[e.key] = form.addStaticText(line, slots[2 * i], "")
  end
  kit.setText(s.fields.mode, s.cache, "mode", modeText(ctx, s.state))
  kit.setText(s.fields.gain, s.cache, "gain", gainText(ctx, s.state))
  -- Weiter stays locked until the radio is ready; Ueberspringen only asks, so the wheel waits there
  if not (s.state and s.state.ready) and st.wiz then kit.focus(st, st.wiz.btnSkip) end
  return 1
end

-- The curves button sits left of Zurueck in the frame's row: its own line pushed the channel warning off the screen.
function M.navLeft(ctx, st, line, rect)
  local s = kit.state(st, STATE)
  local h = widgets.handle(st, { ctx = ctx, st = st })
  s.controls = form.addButton(line, rect, { text = ctx.tr("wizb.sender.curves"),
    press = widgets.slot("wiz.sender.controls", h, openControls) })
end

-- Summed word widths round below the measured line, so a full line keeps a few pixels of slack.
local SLACK = 4

-- Lines of one item list at width w in the given font: {icon, font, lines}.
local function place(ctx, items, font, w, icon)
  kit.font(ctx, font)
  local out = {}
  for i, it in ipairs(items) do
    local inset = it[1] and (icon + 4) or 0
    out[i] = { icon = it[1], font = font, inset = inset,
      lines = kit.breakLines(kit.words(it[2]), w - inset - SLACK) }
  end
  return out
end

-- A picked source changes the guide text, so srcSet drops s.lay; the key covers area and quick mode.
function M.layoutKey(a, quick)
  return table.concat({ a.x, a.y, a.w, a.h, tostring(quick) }, ",")
end

-- Wraps status and guide for the paint area; runs in wakeup only (measuring every word costs instructions).
local function layout(ctx, s, a, quick, items)
  local L = s.lay
  local gkey = M.layoutKey(a, quick)
  if not (L and L.gkey == gkey and L.tr == ctx.tr and L.profile == ctx.profile) then
    kit.font(ctx, "small")
    local icon = math.max(8, kit.lineH() - 4)
    L = { gkey = gkey, tr = ctx.tr, profile = ctx.profile, icon = icon,
      guide = place(ctx, M.guide(ctx, quick, s), "small", a.w, icon) }
    s.lay = L
  end
  local texts = {}
  for i, it in ipairs(items) do texts[i] = tostring(it[1]) .. ":" .. it[2] end
  local skey = table.concat(texts, "|")
  if L.skey ~= skey then
    L.skey = skey
    L.status = place(ctx, items, "label", a.w, L.icon)
    return true
  end
  return false
end

-- Samples every picked source with its channels for the live mix check.
function M.feed(ctx, s, quick)
  local R = ctx.radio
  if not (R and s.src) then return end
  s.links = s.links or {}
  for _, e in ipairs(M.SOURCES) do
    local src = s.src[e.key]
    if src and src.value then
      local ok, v = pcall(src.value, src)
      if ok and type(v) == "number" then
        for _, ch in ipairs(channelsOf(e, quick)) do
          local l = s.links[ch]
          if not l then
            l = mixlink.new(R.fullScale)
            s.links[ch] = l
          end
          l:feed(v, R:value(ch))
        end
      end
    end
  end
end

function M.wakeup(ctx, st)
  local s = kit.state(st, STATE)
  kit.want(ctx, { "g1.quick" })
  local prev = s.state
  local c = M.check(ctx)
  if prev and prev.ready and not c.ready and c.mode == "level" and c.gain == "ok" and c.pct >= M.MIN_GAIN - M.GAIN_HYST then
    c.ready = true
  end
  s.state = c
  if s.fields then
    kit.setText(s.fields.mode, s.cache, "mode", modeText(ctx, c))
    kit.setText(s.fields.gain, s.cache, "gain", gainText(ctx, c))
  end
  local was = prev ~= nil and prev.ready
  if c.ready and not was then st.focusNextReq = true end
  -- Weiter locks again: the wheel goes to Ueberspringen by focus, not by a rebuild. form.clear while the user picks a
  -- source by moving it (mode switch, pot) removed the field under Ethos' open source dialog.
  if was and not c.ready and st.wiz then kit.focus(st, st.wiz.btnSkip) end
  local quick = M.quick(ctx)
  M.feed(ctx, s, quick)
  if layout(ctx, s, kit.area(ctx, st), quick, M.status(ctx, c, quick, s)) and lcd.invalidate then lcd.invalidate() end
end

local function drawBlocks(ctx, blocks, x, y, maxY, icon, color)
  local pal = kit.pal(ctx)
  for _, b in ipairs(blocks) do
    kit.font(ctx, b.font)
    local lh = kit.lineH()
    if y + lh > maxY then return y end
    if b.icon then kit.icon(ctx, b.icon, x, y + 2, icon) end
    kit.color(color or pal.text)
    y = y + kit.drawLines(x + b.inset, y, b.lines, maxY)
  end
  return y
end

function M.paint(ctx, st)
  local s = st[STATE]
  local L = s and s.lay
  if not (L and L.status) then return end
  local a = kit.area(ctx, st)
  -- Until the wakeup has laid out this area there is nothing to paint (one frame)
  if L.gkey ~= M.layoutKey(a, M.quick(ctx)) then return end
  local maxY = a.y + a.h
  local y = drawBlocks(ctx, L.status, a.x, a.y, maxY, L.icon)
  drawBlocks(ctx, L.guide, a.x, y + 4, maxY, L.icon, kit.pal(ctx).text2)
end

function M.canNext(ctx, st)
  local s = st[STATE]
  return s ~= nil and s.state ~= nil and s.state.ready == true
end

function M.event(ctx, st, category, value, x, y)
  return nil
end

return M
