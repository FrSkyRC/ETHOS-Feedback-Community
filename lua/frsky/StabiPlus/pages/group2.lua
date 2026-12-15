-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Group 2 expert page: outer servos (CH7-CH11) with values of their own next to the group 1 values.
local M = {}

local S = use("pages/settings.lua")
local textLib = use("ui/text.lua")
local widgets = use("ui/widgets.lua")
local SAME_SLOTS = {}

-- Ethos keeps every choice table it gets, so both lists are built once per session.
local function choiceLists(ctx)
  local c = ctx.cache
  if not c then
    c = {}
    ctx.cache = c
  end
  local t = c.group2Choices
  if not t then
    local tr = ctx.tr
    t = { same = { { tr("g2.same"), 1 }, { tr("g2.own"), 0 } }, onOff = { { tr("opt.off"), 0 }, { tr("opt.on"), 1 } } }
    c.group2Choices = t
  end
  return t
end

M.ROWS = { "gain.stab.ail", "gain.stab.ele", "gain.stab.rud", "gain.level.ail", "gain.level.ele", "gain.hover.ele",
  "gain.hover.rud", "gain.knife.ail", "gain.knife.rud", "prio.ail.pos", "prio.ail.neg", "prio.ele.pos",
  "prio.ele.neg", "prio.rud.pos", "prio.rud.neg" }
M.SHARED = { "wing", "mount" }
-- Value rows added per wakeup; all 15 in one callback would exceed the Ethos instruction limit
M.ROWS_PER_STEP = 5

local function jobBusy(ctx, st)
  return st.job ~= nil or ctx.engine.jobName ~= nil
end

-- Rows that do not show "same": not linked, or linked but different on the receiver.
local function ownCount(ctx)
  local n = 0
  for _, id in ipairs(M.ROWS) do
    if not S.same(ctx, id) then n = n + 1 end
  end
  return n
end
M.ownCount = ownCount

function M.title(ctx)
  return S.label(ctx, "g2.title")
end

function M.addrs(ctx)
  return S.addrs(ctx)
end

local function widths(p)
  if p.size == "S" then return 56, 90, 84 end
  if p.size == "M" then return 80, 110, 100 end
  return 100, 130, 120
end

-- Group 1 value, group 2 field, "same" choice and write mark, right-aligned so they always fit the window.
function M.columns(p, need)
  local g1W, g2W, sameW = widths(p)
  need = need or {}
  g1W, g2W, sameW = math.max(g1W, need[1] or 0), math.max(g2W, need[2] or 0), math.max(sameW, need[3] or 0)
  local iw = S.markW(p)
  local mark = { x = p.w - p.pad - iw, w = iw }
  local same = { x = mark.x - p.gap - sameW, w = sameW }
  local g2 = { x = same.x - p.gap - g2W, w = g2W }
  local g1 = { x = g2.x - p.gap - g1W, w = g1W }
  return { g1, g2, same, mark }
end

local HEADS = { "g2.col.g1", "g2.col.g2", "g2.col.same" }

-- Long heads widen their columns while the row names keep their room, else the short forms ("Gruppe" + "1" on X14).
function M.heads(ctx)
  local p, tr = ctx.profile, ctx.tr
  local slack = math.floor((p.pad or 8) / 2)
  local nameW = 0
  for _, id in ipairs(M.ROWS) do nameW = math.max(nameW, widgets.textW(S.name(ctx, id))) end
  local labelRoom = math.min(nameW + slack, M.columns(p)[1].x - p.pad - p.gap)
  for _, short in ipairs({ p.size == "S", true }) do
    local texts, need = {}, {}
    for i, key in ipairs(HEADS) do
      local s = short and tr(key .. ".s")
      if not s or s == key .. ".s" then s = tr(key) end
      texts[i], need[i] = s, widgets.textW(s) + slack
    end
    local cols = M.columns(p, need)
    if short or cols[1].x - p.pad - p.gap >= labelRoom then return texts, cols end
  end
end

local function addRow(ctx, st, id)
  local line, r = ctx.W:row(S.name(ctx, id), st.cols, st.panels.values)
  local g1 = form.addStaticText(line, r[1], "")
  local h = st.h
  local f = S.numberField(ctx, line, r[2], id, 2, function(v)
    local cx = h.ctx
    if not cx then return end
    S.writeG2(cx, id, v)
    S.setLinked(cx, id, false)
  end, function()
    if h.st then S.remember(h.st, "v." .. id) end
  end, h)
  -- Ethos keeps every callback for the whole Lua lifetime: one getter/setter pair per row, re-pointed to this build's handle.
  local slot = SAME_SLOTS[id]
  if not slot then
    slot = {}
    slot.get = function()
      local cx = slot.h and slot.h.ctx
      if not cx then return 0 end
      return S.same(cx, id) and 1 or 0
    end
    slot.set = function(v)
      local s, cx = slot.h and slot.h.st, slot.h and slot.h.ctx
      if not s or not cx then return end
      S.remember(s, "s." .. id)
      if v == 1 then
        S.setLinked(cx, id, true)
        local g1v = S.value(cx, id, 1)
        if g1v ~= nil and S.valid(cx, id, 1) then S.writeG2(cx, id, g1v) end
      else
        S.setLinked(cx, id, false)
      end
    end
    SAME_SLOTS[id] = slot
  end
  slot.h = h
  local same = form.addChoiceField(line, r[3], choiceLists(ctx).same, slot.get, slot.set)
  local mark = form.addStaticText(line, r[4], "")
  st.byId[id] = f
  st.sameById[id] = same
  st.focusable["v." .. id] = f
  st.focusable["s." .. id] = same
  S.bind(ctx, st, "values", { field = g1, text = function() return S.format(ctx, id, S.value(ctx, id, 1)) end })
  S.bind(ctx, st, "values", { field = f, en = function() return not S.syncOn(ctx) and S.valid(ctx, id, 2) end })
  S.bind(ctx, st, "values", { field = same, en = function()
    return not S.syncOn(ctx) and S.valid(ctx, id, 1) and S.valid(ctx, id, 2)
  end })
  S.bind(ctx, st, "values", { mark = mark, ids = { id }, groups = { 2 }, known = { 2 } })
end

local function buildValues(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local panel = form.addExpansionPanel(tr("g2.panel.values"))
  st.panels.values = panel
  local heads
  heads, st.cols = M.heads(ctx)
  local head, hs = W:row(tr("g2.col.value"), { st.cols[1], st.cols[2], st.cols[3] }, panel)
  for i = 1, 3 do S.static(ctx, head, hs[i], heads[i]) end
  st.rowQueue = {}
  for _, id in ipairs(M.ROWS) do
    if #S.defs(ctx, id, 2) > 0 then st.rowQueue[#st.rowQueue + 1] = id end
  end
end

-- Text of the copy row: job running, all same, n own values, or with sync on n values that still differ.
function M.allText(ctx, st)
  local tr = ctx.tr
  if st.job == "copy" then return tr("set.st.job") end
  if S.syncOn(ctx) then
    local n = #S.differs(ctx).list
    if n == 0 then return S.label(ctx, "g2.all.none") end
    if n == 1 then return tr("g2.all.differ1") end
    return tr("g2.all.differN", { n = n })
  end
  local n = ownCount(ctx)
  if n == 0 then return S.label(ctx, "g2.all.none") end
  if n == 1 then return tr("g2.all.one") end
  return tr("g2.all.many", { n = n })
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}

local function pressAll()
  local s = CUR.h and CUR.h.st
  if not s then return end
  S.remember(s, "all")
  s.ask = "all"
end

local function followGet()
  local cx = CUR.h and CUR.h.ctx
  if not cx then return 0 end
  return S.syncOn(cx) and 1 or 0
end

local function followSet(v)
  local h = CUR.h
  local s, cx = h and h.st, h and h.ctx
  if not s or not cx then return end
  S.remember(s, "follow")
  S.syncChoice(cx, s, v == 1)
end

local function buildAll(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local btnW = p.size == "S" and 150 or 190
  local line, slots = W:row("", S.textAndControl(p, btnW))
  local title = form.addStaticText(line, slots[1], "")
  local btn = form.addButton(line, slots[2], { text = tr("g2.all.button"), options = FONT_S, press = pressAll })
  st.allButton = btn
  st.focusable.all = btn
  S.bind(ctx, st, "all", { field = title, lazy = true, w = 5, text = function() return M.allText(ctx, st) end })
  S.bind(ctx, st, "all", { field = btn, lazy = true, w = 5, en = function()
    return not jobBusy(ctx, st) and (not S.syncOn(ctx) or #S.differs(ctx).list > 0)
  end })
end

local function buildShared(ctx, st)
  local tr, W = ctx.tr, ctx.W
  local panel = form.addExpansionPanel(tr("g2.panel.shared"))
  st.panels.shared = panel
  -- One note and full-width rows instead of a narrow note column, which cut "always the same" on 480 (sim).
  W:text(form.addLine("", panel), tr("g2.shared.always"))
  for _, id in ipairs(M.SHARED) do
    local def = S.defs(ctx, id, 1)[1]
    if def then
      local value = W:text(form.addLine("", panel), "")
      local label = tr(def.labelKey)
      local function name(g)
        local v = S.value(ctx, id, g)
        for _, o in ipairs(def.options or {}) do
          if o.value == v then return tr(o.labelKey, o.params) end
        end
        return nil
      end
      -- Always written to both groups, but a receiver set up elsewhere may still hold another group 2 value
      S.bind(ctx, st, "shared", { field = value, lazy = true, text = function()
        local g1, own = name(1), name(2)
        local text = tr("g2.shared.row", { label = label, value = g1 or "-" })
        if own and g1 and own ~= g1 then text = text .. textLib.SEP .. tr("g2.shared.differs", { value = own }) end
        return text
      end })
    end
  end
end

function M.build(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  S.resetBinds(st)
  widgets.dropHandles(st)
  st.h = widgets.handle(st, { st = st, ctx = ctx })
  CUR.h = st.h
  st.byId, st.sameById, st.panels, st.focusable = {}, {}, {}, {}
  st.rowQueue = {}
  st.statusShown = nil
  S.loadState(ctx)
  if not S.hasG2(ctx) then
    W:text(nil, tr("g2.none"))
    return
  end
  local line, slots = W:row(S.label(ctx, "g2.follow"), { p.fieldW })
  st.followField = form.addChoiceField(line, slots[1], choiceLists(ctx).onOff, followGet, followSet)
  st.focusable.follow = st.followField
  buildValues(ctx, st)
  buildAll(ctx, st)
  buildShared(ctx, st)
  for _, panel in pairs(st.panels) do
    if panel.open then panel:open(true) end
  end
  st.focusPending = true
  st.justBuilt = true
  S.restoreFocus(st, "follow")
end

local function startCopy(ctx, st)
  if jobBusy(ctx, st) then return end
  st.job = "copy"
  S.touch(st, "all")
  ctx.jobs.copyGroup(ctx.engine, ctx.layout, 1, 2, function(res)
    local msg
    if res.ok then
      S.linkAll(ctx, M.ROWS)
    else
      local reason = res.reason
      if reason == nil and res.errors and res.errors[1] then reason = res.errors[1].reason end
      msg = ctx.tr("g2.all.fail", { reason = tostring(reason) })
    end
    -- app.lua empties st when the page leaves the stack before the job ends
    if st.byId == nil then
      if msg then S.notify(ctx, msg) end
      return
    end
    st.job = nil
    S.touch(st, "all")
    st.msg = msg
  end)
end
M.startCopy = startCopy

-- Kept by Ethos for good: one slot for the runtime, the dialog handle reaches the page.
local function dlgAll(h)
  if h.ctx and h.st then startCopy(h.ctx, h.st) end
  return true
end

function M.wakeup(ctx, st)
  local filled = false
  if st.justBuilt then
    -- The app builds inside wakeup, so the first rows wait for the next call
    st.justBuilt = false
    filled = true
  elseif st.rowQueue and #st.rowQueue > 0 then
    for _ = 1, M.ROWS_PER_STEP do
      local id = table.remove(st.rowQueue, 1)
      if not id then break end
      addRow(ctx, st, id)
    end
    filled = true
  end
  S.showStatus(ctx, st, S.refresh(ctx, st, filled and 0 or nil))
  -- After the refresh: the lazy "copy all" button has its enable state only once its first pass ran
  S.restoreFocus(st, "follow")
  local tr = ctx.tr
  local ask = st.ask
  st.ask = nil
  if ask == "all" then
    local dh = widgets.dialogHandle(st, { st = st, ctx = ctx })
    ctx.dialog({ title = tr("g2.all.button"), message = tr("g2.all.ask"), buttons = {
      { label = tr("set.apply"), action = widgets.slot("g2.dlg.all", dh, dlgAll) },
      { label = tr("set.cancel"), action = widgets.dismiss } } })
  elseif ask == "sync" then
    S.openSyncAsk(ctx, st, S.label(ctx, "g2.follow"))
  end
  if st.msg then
    local msg = st.msg
    st.msg = nil
    ctx.dialog({ title = S.label(ctx, "g2.title"), message = msg,
      buttons = { { label = tr("set.ok"), action = widgets.dismiss } } })
  end
end

return M
