-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Flight modes: live gain (CH13), mode switches (CH14/CH15) and quick mode. Setting up the sender mixes is explained
-- in docs/ANLEITUNG.md, not on the radio (every text stays on the Lua heap).
local M = {}

local S = use("pages/settings.lua")
local radioLib = use("core/radio.lua")

-- Display table only; which mode is active comes from radio.flightMode so the decoding lives in one place
M.FULL = {
  { mode = "off", c14 = "mid", c15 = "any" },
  { mode = "stab", c14 = "down", c15 = "mid" },
  { mode = "level", c14 = "down", c15 = "down" },
  { mode = "hover", c14 = "down", c15 = "up" },
  { mode = "knife", c14 = "up", c15 = "mid" },
}
M.QUICK = {
  { mode = "off", c14 = "down" },
  { mode = "stab", c14 = "mid" },
  { mode = "level", c14 = "up" },
}

-- The pilot creates these by hand: model.createMix put them on the next free outputs and overwrote plan channels
M.MIXES = {
  { key = "gain", mixName = "fm.mixname.gain", channel = 13, source = "fm.guide.src.pot" },
  { key = "m1", mixName = "fm.mixname.m1", channel = 14, source = "fm.guide.src.sw" },
  { key = "m2", mixName = "fm.mixname.m2", channel = 15, source = "fm.guide.src.sw" },
}
-- Presence of CH13 costs several API calls, so it is checked every n-th wakeup only
M.GAIN_CHECK_TICKS = 25

local function quickOn(ctx)
  return S.value(ctx, "quick", 1) == 1
end

-- Active mode name ("off", "stab", ...) from the live CH14/CH15 values, nil without a defined mode.
function M.current(ctx)
  local R = ctx.radio
  if not R then return nil end
  -- Review D: without CH14 the missing value counted as 0 and showed "Stab"
  if not R:has(14) then return nil end
  return radioLib.flightMode(R:value(14), R:value(15), quickOn(ctx), R.fullScale)
end

-- A text over the free width and a compact button at the right edge of a new line; with a label the text starts
-- in the value column, the live gain value was drawn over "Gain | CH13" on every size (sim pass 3).
local function textAndButton(ctx, label, btnText)
  local p, W = ctx.profile, ctx.W
  local line = form.addLine(label or "")
  local ref = W:slot(line)
  local bw = W:buttonW(btnText, p.touch)
  local bx = p.w - p.pad - bw
  local x0 = (label and label ~= "") and ref.x or p.pad
  return line, { x = x0, y = ref.y, w = math.max(0, bx - p.gap - x0), h = ref.h },
    { x = bx, y = ref.y, w = bw, h = ref.h }
end

---------------------------------------------------------------------------------------------------------------------
-- Page

function M.title(ctx, st)
  return ctx.tr("fm.title")
end

function M.addrs(ctx)
  return S.addrs(ctx)
end

local function posText(ctx, pos)
  if pos == nil then return "-" end
  return ctx.tr("fm.pos." .. pos)
end

-- Live texts follow the sticks, so they are recomputed every wakeup from one sample of CH13 to CH15.
local function liveBind(st, group, field, text)
  st.live[group] = st.live[group] or {}
  local list = st.live[group]
  list[#list + 1] = { field = field, text = text }
end

local function sample(ctx, st)
  local R = ctx.radio
  local L = st.sample or {}
  st.sample = L
  if not R then return L end
  st.ticks = (st.ticks or 0) + 1
  if L.present == nil or st.ticks % M.GAIN_CHECK_TICKS == 0 then
    L.present = R:gainCheck().present
    L.has14 = R:has(14)
  end
  L.v13, L.v14, L.v15 = R:value(13), R:value(14), R:value(15)
  L.p14, L.p15 = radioLib.switchPos(L.v14, R.fullScale), radioLib.switchPos(L.v15, R.fullScale)
  -- Review D: without CH14 the missing value counted as 0 and showed "Stab"
  L.mode = L.has14 and radioLib.flightMode(L.v14, L.v15, st.quickShown == 1, R.fullScale) or nil
  return L
end

local function refreshLive(ctx, st)
  for _, list in pairs(st.live) do
    for _, b in ipairs(list) do
      local t = b.text(st.sample)
      if t ~= b.shown then
        b.shown = t
        ctx.W:setText(b.field, t)
      end
    end
  end
end

local function buildTable(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local panel = st.panels.modes
  if st.tableFilled then panel:clear() end
  st.tableFilled = true
  st.live.modes = {}
  local posW = p.size == "S" and 70 or (p.size == "M" and 90 or 110)
  local actW = p.size == "S" and 50 or 70
  local cols = { posW, posW, actW }
  local head, hs = W:row(tr("fm.col.mode"), cols, panel)
  form.addStaticText(head, hs[1], tr("fm.col.ch14"))
  form.addStaticText(head, hs[2], tr("fm.col.ch15"))
  local list = st.quickShown == 1 and M.QUICK or M.FULL
  for _, r in ipairs(list) do
    local line, rs = W:row(tr("fm.mode." .. r.mode), cols, panel)
    form.addStaticText(line, rs[1], posText(ctx, r.c14))
    form.addStaticText(line, rs[2], r.c15 and posText(ctx, r.c15) or "-")
    local act = form.addStaticText(line, rs[3], "")
    liveBind(st, "modes", act, function(L)
      if L.mode == r.mode then return tr("fm.active") end
      return ""
    end)
  end
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}
local function via(fn, key)
  return function()
    local h = CUR.h
    local ctx, st = h and h.ctx, h and h.st
    if ctx == nil or st == nil then return end
    fn(ctx, st, key)
  end
end
local function openControls(ctx, st)
  S.remember(st, "controls")
  ctx.nav.push("controls")
end
local PRESS = { controls = via(openControls) }

local function buildMain(ctx, st, h)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  -- Key-only radios never scroll above the first focusable field, so the gain line carries one
  local gl, gr, br = textAndButton(ctx, tr("fm.gain"), tr("cm.open.s"))
  st.gainText = form.addStaticText(gl, gr, "")
  st.controlsButton = form.addButton(gl, br, { text = tr("cm.open.s"), press = PRESS.controls })
  st.focusable.controls = st.controlsButton
  liveBind(st, "main", st.gainText, function(L)
    if not ctx.radio then return "-" end
    if not L.present then return tr("fm.gain.missing") end
    return tostring(radioLib.gainPercent(L.v13, ctx.radio.fullScale)) .. " %"
  end)
  local valueW = p.size == "S" and 110 or 150
  local ll, ls = W:row("", S.textAndControl(p, valueW))
  st.liveTitle = form.addStaticText(ll, ls[1], "")
  st.modeText = form.addStaticText(ll, ls[2], "")
  liveBind(st, "main", st.liveTitle, function()
    return tr(st.quickShown == 1 and "fm.live.quick" or "fm.live")
  end)
  liveBind(st, "main", st.modeText, function(L)
    if L.mode == nil then return "-" end
    return tr("fm.mode." .. L.mode)
  end)
  local posLine = W:text(nil, "")
  liveBind(st, "main", posLine, function(L)
    if st.quickShown == 1 then return tr("fm.live.pos.quick", { ch14 = posText(ctx, L.p14) }) end
    return tr("fm.live.pos", { ch14 = posText(ctx, L.p14), ch15 = posText(ctx, L.p15) })
  end)

  st.panels.modes = form.addExpansionPanel(tr("fm.panel.modes"))
  if st.panels.modes.open then st.panels.modes:open(true) end
  buildTable(ctx, st)

  local iw = S.markW(p)
  local ql, qs = W:row(tr("fm.quick"), { p.fieldW, iw })
  st.quickField = S.choiceField(ctx, ql, qs[1], "quick", function()
    if h.st then S.remember(h.st, "quick") end
  end, h)
  st.focusable.quick = st.quickField
  local mark = form.addStaticText(ql, qs[2], "")
  S.bind(ctx, st, "quick", { field = st.quickField, en = function() return S.valid(ctx, "quick", 1) end })
  S.bind(ctx, st, "quick", { mark = mark, ids = { "quick" }, groups = { 1, 2 } })
  local desc = W:text(nil, "")
  S.bind(ctx, st, "quick", { field = desc, text = function()
    return S.label(ctx, quickOn(ctx) and "fm.quick.on" or "fm.quick.off")
  end })
  -- After a quick change the saved curves give other modes: the warning shows once it changed during this visit
  st.quickWarn = W:text(nil, st.quickChanged and tr("cm.quickChanged") or "")
end

function M.build(ctx, st)
  S.resetBinds(st)
  st.panels, st.live, st.focusable = {}, {}, {}
  st.tableFilled = false
  st.quickShown = S.value(ctx, "quick", 1)
  st.statusShown = nil
  S.loadState(ctx)
  st.focusPending = true
  local W = use("ui/widgets.lua")
  W.dropHandles(st)
  local h = W.handle(st, { ctx = ctx, st = st })
  CUR.h = h
  buildMain(ctx, st, h)
  sample(ctx, st)
  refreshLive(ctx, st)
  S.restoreFocus(st, "controls")
end

function M.wakeup(ctx, st)
  local q = S.value(ctx, "quick", 1)
  if q ~= nil then
    if st.quickSeen == nil then
      st.quickSeen = q
    elseif q ~= st.quickSeen and not st.quickChanged then
      st.quickChanged = true
      if st.quickWarn then ctx.W:setText(st.quickWarn, ctx.tr("cm.quickChanged")) end
    end
  end
  if q ~= nil and (q == 1) ~= (st.quickShown == 1) then
    st.quickShown = q
    buildTable(ctx, st)
    st.focusPending = true
    -- The first receiver read also lands here; jumping to the quick field would scroll the gain line away
    S.restoreFocus(st, "controls")
  end
  sample(ctx, st)
  refreshLive(ctx, st)
  S.showStatus(ctx, st, S.refresh(ctx, st))
end

return M
