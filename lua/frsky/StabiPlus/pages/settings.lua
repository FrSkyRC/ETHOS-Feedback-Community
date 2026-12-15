-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Model settings: one value per flight mode and axis; group 1 is written, group 2 follows when the user wants it.
local M = {}

local widgets = use("ui/widgets.lua")
local textLib = use("ui/text.lua")

local WRITE_MARK, ERROR_MARK, UNKNOWN_MARK = "*", "!", "?"
-- Choice value shown as "-" while the register is unknown; never written
local UNKNOWN = -1
M.UNKNOWN = UNKNOWN
local NL = string.char(10)
-- Wing type, mounting and quick mode describe the whole model and the shared mode switches, so both groups get them
local SHARED = { wing = true, mount = true, quick = true }
local PRIO_CH = {
  [1] = { ail = { "ail1", "ail2" }, ele = { "ele1", "ele2" }, rud = { "rud" } },
  [2] = { ail = { "ail3", "ail4" }, ele = { "ele3", "ele4" }, rud = { "rud2" } },
}
local KIND = {
  gain = { min = 0, max = 200, step = 5, unit = " %" },
  -- Raw receiver value, unit unknown (not %); the trim widget shows the same number without a unit.
  ofs = { min = -20, max = 20, step = 1, unit = "", plus = true },
  angle = { min = 0, max = 80, step = 5, unit = "°" },
  pos = { min = 0, max = 100, step = 1, unit = " %", plus = true },
  neg = { min = -100, max = 0, step = 1, unit = " %", sign = -1 },
}
M.KIND = KIND
local AXES3 = { "set.axis.ail", "set.axis.ele", "set.axis.rud" }
local MODE_KEY = { stab = "set.mode.stab", level = "set.mode.level", hover = "set.mode.hover", knife = "set.mode.knife" }
local AXIS_KEY = { ail = "set.axis.ail", ele = "set.axis.ele", rud = "set.axis.rud" }

M.PANELS = {
  { key = "gain", title = "set.panel.gain", first = "set.col.mode", cols = AXES3, rows = {
    { label = "set.mode.stab", ids = { "gain.stab.ail", "gain.stab.ele", "gain.stab.rud" } },
    { label = "set.mode.level", ids = { "gain.level.ail", "gain.level.ele", false } },
    { label = "set.mode.hover", ids = { false, "gain.hover.ele", "gain.hover.rud" } },
    { label = "set.mode.knife", ids = { "gain.knife.ail", false, "gain.knife.rud" } } } },
  { key = "ofs", title = "set.panel.ofs", first = "set.col.mode", cols = AXES3, rows = {
    { label = "set.mode.level", ids = { "ofs.level.ail", "ofs.level.ele", false } },
    { label = "set.mode.hover", ids = { false, "ofs.hover.ele", "ofs.hover.rud" } },
    { label = "set.mode.knife", ids = { "ofs.knife.ail", false, "ofs.knife.rud" } } } },
  { key = "angle", title = "set.panel.angle", first = "set.col.limit", cols = { "set.axis.roll", "set.axis.pitch" },
    note = "set.angle.note", rows = { { label = "set.angle.row", ids = { "angle.roll", "angle.pitch" } } } },
  { key = "prio", title = "set.panel.prio", first = "set.col.dir", cols = AXES3, rows = {
    { label = "set.prio.pos", ids = { "prio.ail.pos", "prio.ele.pos", "prio.rud.pos" } },
    { label = "set.prio.neg", ids = { "prio.ail.neg", "prio.ele.neg", "prio.rud.neg" } } } },
}

M.VALUE_IDS = {}
for _, P in ipairs(M.PANELS) do
  for _, r in ipairs(P.rows) do
    for _, id in ipairs(r.ids) do
      if id then M.VALUE_IDS[#M.VALUE_IDS + 1] = id end
    end
  end
end
M.GENERAL_IDS = { "stab", "quick", "wing", "mount" }

M.CALS = {
  { step = 1, label = "set.cal.level" },
  { step = 2, label = "set.cal.center" },
  { step = 3, label = "set.cal.range" },
}

-- The whole page in one callback exceeds the Ethos instruction limit, so panels fill one per wakeup
M.FILL_ORDER = { "general", "gain", "ofs", "angle", "prio", "cal", "expert" }
-- Refresh weight per wakeup: a value field counts 1, a write mark 1 plus 1 per register address
M.CHUNK = 40

---------------------------------------------------------------------------------------------------------------------
-- Model-centric value access, shared with the group 2 and flight mode pages.

function M.kind(id)
  if id:sub(1, 5) == "gain." then return "gain" end
  if id:sub(1, 4) == "ofs." then return "ofs" end
  if id:sub(1, 6) == "angle." then return "angle" end
  if id:sub(1, 5) == "prio." then return id:match("%.(%a+)$") end
  return "choice"
end

local function keysFor(id, g)
  local p = "g" .. g .. "."
  local axis, sign = id:match("^prio%.(%a+)%.(%a+)$")
  if axis then
    local out = {}
    for _, ch in ipairs(PRIO_CH[g][axis]) do out[#out + 1] = p .. "prio." .. ch .. "." .. sign end
    return out
  end
  return { p .. id }
end

-- In ctx.cache, which close empties: a module table keyed by ctx or layout outlived the session (sim pass 4).
local WEAK_KEYS = { __mode = "k" }
local function sessionCache(ctx)
  local c = ctx.cache
  if not c then
    c = {}
    ctx.cache = c
  end
  return c
end

-- A new receiver search builds a new layout within the same session, hence one entry per layout.
local function layoutCache(ctx, name)
  local c = sessionCache(ctx)
  local t = c[name]
  if not t then
    t = setmetatable({}, WEAK_KEYS)
    c[name] = t
  end
  return t
end

-- Register defs behind a model value; the list is cached per layout and must not be changed by callers.
function M.defs(ctx, id, g)
  local L = ctx.layout
  local defCache = layoutCache(ctx, "settingsDefs")
  local byLayout = defCache[L]
  if not byLayout then
    byLayout = {}
    defCache[L] = byLayout
  end
  local byGroup = byLayout[g]
  if not byGroup then
    byGroup = {}
    byLayout[g] = byGroup
  end
  local list = byGroup[id]
  if not list then
    list = {}
    for _, k in ipairs(keysFor(id, g)) do
      local d = L.defs[k]
      if d then list[#list + 1] = d end
    end
    byGroup[id] = list
  end
  return list
end

function M.hasG2(ctx)
  return ctx.layout.groups ~= nil and ctx.layout.groups[2] ~= nil
end

-- Value of the first register behind id (bias removed), nil while unknown.
function M.value(ctx, id, g)
  local d = M.defs(ctx, id, g or 1)[1]
  if not d then return nil end
  return widgets.read(ctx.regs, d)
end

function M.valid(ctx, id, g)
  local list = M.defs(ctx, id, g or 1)
  if #list == 0 then return false end
  for _, d in ipairs(list) do
    if widgets.read(ctx.regs, d) == nil then return false end
  end
  return true
end

function M.std(ctx, id)
  local d = M.defs(ctx, id, 1)[1]
  return d and d.default or 0
end

function M.addrs(ctx)
  local L = ctx.layout
  local addrCache = layoutCache(ctx, "settingsAddrs")
  local list = addrCache[L]
  if not list then
    list = {}
    for g = 1, 2 do
      if L.groups and L.groups[g] then
        for _, a in ipairs(L.groupAddrs(g)) do list[#list + 1] = a end
      end
    end
    addrCache[L] = list
  end
  return list
end

-- Results that only change with the register cache are kept until regs.rev moves on.
local function cached(ctx, name, fn)
  local sc = sessionCache(ctx)
  local c = sc.settingsRev
  if not c or c.rev ~= ctx.regs.rev or c.layout ~= ctx.layout then
    c = { rev = ctx.regs.rev, layout = ctx.layout }
    sc.settingsRev = c
  end
  local v = c[name]
  if v == nil then
    v = fn()
    c[name] = v
  end
  return v
end

-- Flat register lists per layout, so the comparisons below run without def lookups.
local function flatOf(ctx)
  local L = ctx.layout
  local flatCache = layoutCache(ctx, "settingsFlat")
  local f = flatCache[L]
  if not f then
    f = { diff = {}, std = {} }
    for _, id in ipairs(M.VALUE_IDS) do
      local d1, d2 = M.defs(ctx, id, 1), M.defs(ctx, id, 2)
      local std = d1[1] and d1[1].default or 0
      for i, a in ipairs(d1) do
        local s1 = 8 * ((a.byte or 1) - 1)
        f.std[#f.std + 1] = { id = id, addr = a.addr, shift = s1, raw = std + (a.bias or 0) }
        local b = d2[i]
        if b then
          f.diff[#f.diff + 1] = { id = id, a1 = a.addr, s1 = s1, a2 = b.addr, s2 = 8 * ((b.byte or 1) - 1) }
        end
      end
    end
    flatCache[L] = f
  end
  return f
end

-- Ids whose group 1 and group 2 registers are both known and differ, plus the same as a set.
function M.differs(ctx)
  return cached(ctx, "differs", function()
    local list, set = {}, {}
    if M.hasG2(ctx) then
      local regs = ctx.regs
      for _, q in ipairs(flatOf(ctx).diff) do
        if not set[q.id] then
          local w1 = regs:word(q.a1)
          local w2 = w1 and regs:word(q.a2)
          if w2 and ((w1 >> q.s1) & 0xFF) ~= ((w2 >> q.s2) & 0xFF) then
            list[#list + 1] = q.id
            set[q.id] = true
          end
        end
      end
    end
    return { list = list, set = set }
  end)
end

function M.deviations(ctx)
  return cached(ctx, "deviations", function()
    local out, seen = {}, {}
    local regs = ctx.regs
    for _, q in ipairs(flatOf(ctx).std) do
      if not seen[q.id] then
        local w = regs:word(q.addr)
        if w and ((w >> q.shift) & 0xFF) ~= q.raw then
          out[#out + 1] = q.id
          seen[q.id] = true
        end
      end
    end
    return out
  end)
end

-- Sync and per-value links sit in the model's store record next to the servo plan, so they survive a restart.
local function modelPath(ctx)
  if not ctx.modelInfo then return nil end
  local ok, info = pcall(ctx.modelInfo)
  if ok and type(info) == "table" then return info.path end
  return nil
end

-- Re-reads the record of the current model; a damaged file is never overwritten, the flags then last this session.
function M.loadState(ctx)
  local path = modelPath(ctx)
  local rec, canSave = nil, false
  if path and ctx.store and ctx.fs then
    local ok, r, err = pcall(ctx.store.load, ctx.fs, path)
    if ok and type(r) == "table" then
      rec, canSave = r, true
    elseif ok and err == "missing" then
      rec, canSave = { version = 1 }, true
    end
  end
  local sc = sessionCache(ctx)
  local old = sc.settingsState
  local c = { path = path, rec = rec or {}, canSave = canSave, rev = (old and old.rev or 0) + 1 }
  sc.settingsState = c
  return c
end

local function state(ctx)
  return (sessionCache(ctx).settingsState or M.loadState(ctx)).rec
end

-- Counts changes of the sync flags so pages know when to refresh texts that depend on them.
function M.stateRev(ctx)
  local c = sessionCache(ctx).settingsState
  return c and c.rev or 0
end

-- Solved servo plan of the model, nil without one.
function M.planResult(ctx)
  local ps = ctx.planState
  if type(ps) == "table" and type(ps.result) == "table" then return ps.result end
  return nil
end

local function persist(ctx)
  local c = sessionCache(ctx).settingsState or M.loadState(ctx)
  c.rev = c.rev + 1
  if type(ctx.planState) == "table" then
    ctx.planState.g2Sync, ctx.planState.g2Links = c.rec.g2Sync, c.rec.g2Links
  end
  if not c.canSave then return false end
  -- From a press: the app writes it in the next wakeups (ctx.saveLater), a whole record in one call is too much
  if ctx.saveLater then
    ctx.saveLater(c.path, c.rec)
    return true
  end
  local ok, res = pcall(ctx.store.save, ctx.fs, c.path, c.rec)
  return ok and res == true
end

function M.syncOn(ctx)
  if not M.hasG2(ctx) then return false end
  local s = state(ctx).g2Sync
  if s ~= nil then return s ~= false end
  -- Never chosen here: groups that already differ were set up with values of their own
  return #M.differs(ctx).list == 0
end

function M.linked(ctx, id)
  if M.syncOn(ctx) then return true end
  local links = state(ctx).g2Links
  return links ~= nil and links[id] == true
end

-- "Same" as the pages show it: linked and not known to differ on the receiver.
function M.same(ctx, id)
  return M.linked(ctx, id) and not M.differs(ctx).set[id]
end

function M.mirrors(ctx, id)
  if not M.hasG2(ctx) or id == "stab" then return false end
  return SHARED[id] == true or M.linked(ctx, id)
end

local function setDefs(ctx, id, g, value)
  local n = 0
  for _, d in ipairs(M.defs(ctx, id, g)) do
    if widgets.read(ctx.regs, d) ~= value then
      ctx.engine:set(d, value)
      n = n + 1
    end
  end
  return n
end

-- Group 2 comes back on only by the plan: a session flag outlived module switches and wizard runs.
local function writeStab(ctx, value)
  local n = setDefs(ctx, "stab", 1, value)
  if not M.hasG2(ctx) then return n end
  local g2 = M.value(ctx, "stab", 2)
  if value == 0 then
    if g2 == 1 then n = n + setDefs(ctx, "stab", 2, 0) end
    return n
  end
  local plan = M.planResult(ctx)
  if plan and plan.group2On == true then
    if g2 == 0 then n = n + setDefs(ctx, "stab", 2, 1) end
  elseif not plan and g2 == 0 and ctx.dialog then
    ctx.dialog({ title = ctx.tr("set.title"), message = ctx.tr("set.stab.g2Off"),
      buttons = { { label = ctx.tr("set.ok"), action = widgets.dismiss } } })
  end
  return n
end

-- Writes a group 1 value and its group 2 twin when group 2 follows; returns the number of queued register edits.
function M.write(ctx, id, value, mirror)
  if id == "stab" then return writeStab(ctx, value) end
  -- Decided before the write: the group 1 edit alone would already count as a difference
  if mirror == nil then mirror = M.mirrors(ctx, id) end
  local n = setDefs(ctx, id, 1, value)
  if mirror then n = n + setDefs(ctx, id, 2, value) end
  return n
end

function M.writeG2(ctx, id, value)
  return setDefs(ctx, id, 2, value)
end

-- Brings every value that follows group 1 into line; used when sync is switched on.
function M.copyToG2(ctx, ids)
  local n = 0
  for _, id in ipairs(ids or M.VALUE_IDS) do
    local v = M.value(ctx, id, 1)
    if v ~= nil and M.valid(ctx, id, 1) then n = n + setDefs(ctx, id, 2, v) end
  end
  return n
end

function M.setSync(ctx, on)
  local s = state(ctx)
  s.g2Sync = on and true or false
  -- Empty table, not nil: store.save merges, so a missing key would bring the old links back
  s.g2Links = {}
  local n = 0
  if on then
    n = M.copyToG2(ctx)
    n = n + M.copyToG2(ctx, { "quick", "wing", "mount" })
  end
  persist(ctx)
  return n
end

-- Values that switching group 2 to follow would overwrite: known in both groups and different.
function M.syncDiffCount(ctx)
  if not M.hasG2(ctx) then return 0 end
  local n = #M.differs(ctx).list
  for _, id in ipairs({ "quick", "wing", "mount" }) do
    local a, b = M.value(ctx, id, 1), M.value(ctx, id, 2)
    if a ~= nil and b ~= nil and a ~= b then n = n + 1 end
  end
  return n
end

-- Sync choice of a page: own group 2 values are overwritten only after the user confirmed (st.ask = "sync").
function M.syncChoice(ctx, st, on)
  if on and not M.syncOn(ctx) then
    local n = M.syncDiffCount(ctx)
    if n > 0 then
      st.ask, st.syncN = "sync", n
      return false
    end
  end
  M.setSync(ctx, on)
  return true
end

function M.setLinked(ctx, id, on)
  local s = state(ctx)
  s.g2Links = s.g2Links or {}
  s.g2Links[id] = on and true or nil
  persist(ctx)
end

function M.linkAll(ctx, ids)
  local s = state(ctx)
  s.g2Links = s.g2Links or {}
  for _, id in ipairs(ids or M.VALUE_IDS) do s.g2Links[id] = true end
  persist(ctx)
end

function M.applyStd(ctx)
  local list = M.deviations(ctx)
  local mirror = {}
  for i, id in ipairs(list) do mirror[i] = M.mirrors(ctx, id) end
  local n = 0
  for i, id in ipairs(list) do n = n + M.write(ctx, id, M.std(ctx, id), mirror[i]) end
  return n
end

---------------------------------------------------------------------------------------------------------------------
-- Texts

function M.label(ctx, key)
  if ctx.profile and ctx.profile.size == "S" then
    local s = ctx.tr(key .. ".s")
    if s ~= key .. ".s" then return s end
  end
  return ctx.tr(key)
end

function M.name(ctx, id)
  local k = M.kind(id)
  if k == "gain" or k == "ofs" then
    local mode, axis = id:match("^%a+%.(%a+)%.(%a+)$")
    local text = M.label(ctx, MODE_KEY[mode]) .. " " .. ctx.tr(AXIS_KEY[axis])
    if k == "ofs" then return ctx.tr("set.name.ofs", { name = text }) end
    return text
  end
  if k == "angle" then return M.label(ctx, id == "angle.roll" and "set.axis.roll" or "set.axis.pitch") end
  if k == "pos" or k == "neg" then
    local axis = id:match("^prio%.(%a+)%.")
    return ctx.tr("set.prio." .. k) .. " " .. ctx.tr(AXIS_KEY[axis])
  end
  local d = M.defs(ctx, id, 1)[1]
  return d and ctx.tr(d.labelKey) or id
end

function M.format(ctx, id, v)
  if v == nil then return "-" end
  local k = KIND[M.kind(id)]
  if not k then return tostring(v) end
  v = v * (k.sign or 1)
  if M.kind(id) == "angle" and v == 0 then return ctx.tr("set.angle.off") end
  local s = tostring(v)
  if k.plus and v > 0 then s = "+" .. s end
  return s .. k.unit
end

-- The app header shows engine read, write and job states itself; this is the page text for the rest.
function M.statusText(ctx, busy)
  local tr = ctx.tr
  if busy then return tr("set.st.write") end
  if (ctx.engine.errCount or 0) > 0 then return tr("set.st.error") end
  return tr("set.st.idle")
end

function M.showStatus(ctx, st, busy)
  local text = M.statusText(ctx, busy)
  if text ~= st.statusShown and ctx.status then
    st.statusShown = text
    ctx.status(text)
  end
end

function M.headerTitle(ctx, key)
  local title = M.label(ctx, key)
  if ctx.modelInfo then
    local ok, info = pcall(ctx.modelInfo)
    if ok and type(info) == "table" and info.name and info.name ~= "" then
      return title .. textLib.SEP .. info.name
    end
  end
  return title
end

---------------------------------------------------------------------------------------------------------------------
-- Field bindings: enable state, texts and write marks are refreshed from wakeup in chunks, and only after a change.

local function uniqueAddrs(ctx, ids, groups)
  local list, seen = {}, {}
  for _, id in ipairs(ids) do
    for _, g in ipairs(groups) do
      for _, d in ipairs(M.defs(ctx, id, g)) do
        if not seen[d.addr] then
          seen[d.addr] = true
          list[#list + 1] = d.addr
        end
      end
    end
  end
  return list
end

-- known: addresses behind the shown fields; a number field can only show a number, so the mark says it is unknown.
local function markOf(ctx, addrs, known)
  local m = ""
  for _, a in ipairs(addrs) do
    local s = ctx.engine:addrState(a)
    if s.writing then return WRITE_MARK end
    if s.error then m = ERROR_MARK end
  end
  if m == "" and known then
    for _, a in ipairs(known) do
      if ctx.regs:word(a) == nil then return UNKNOWN_MARK end
    end
  end
  return m
end

function M.markFor(ctx, ids, groups)
  return markOf(ctx, uniqueAddrs(ctx, ids, groups))
end
M.WRITE_MARK, M.UNKNOWN_MARK = WRITE_MARK, UNKNOWN_MARK

-- Static text in an explicit rect; its text is tracked by ctx.W so later updates go through W:setText.
function M.static(ctx, line, rect, text)
  local f = form.addStaticText(line, rect, "")
  if f and text ~= nil and text ~= "" then ctx.W:setText(f, text) end
  return f
end

-- b = {field, en = fn} | {field, text = fn} | {mark = field, ids, groups, known = groups of the shown fields};
-- optional w = refresh weight and lazy = true for an expensive bind that waits for the first refresh pass.
function M.bind(ctx, st, group, b)
  st.binds = st.binds or {}
  st.bindOrder = st.bindOrder or {}
  local list = st.binds[group]
  if not list then
    list = {}
    st.binds[group] = list
    st.bindOrder[#st.bindOrder + 1] = group
  end
  list[#list + 1] = b
  if b.lazy then
    -- Panels fill after the first pass was listed, and without a change no later pass would reach them (sim pass 8)
    st.lazyQ = st.lazyQ or {}
    st.lazyQ[#st.lazyQ + 1] = b
  end
  if b.mark then
    b.addrs = uniqueAddrs(ctx, b.ids, b.groups)
    b.markShown = ""
    if b.known then
      b.knownAddrs = uniqueAddrs(ctx, b.ids, b.known)
      -- A panel filled while reading waits for no change signal: its unknown values are marked at once
      if markOf(ctx, b.addrs, b.knownAddrs) == UNKNOWN_MARK then
        b.markShown = UNKNOWN_MARK
        ctx.W:setText(b.mark, UNKNOWN_MARK)
      end
    end
  end
  if b.en and b.field and b.field.enable then
    b.enabled = (not b.lazy) and b.en() and true or false
    b.done = not b.lazy
    b.field:enable(b.enabled)
    st.enBind = st.enBind or {}
    st.enBind[b.field] = b
  end
  if b.text and b.field and not b.lazy then
    b.shown = b.text()
    ctx.W:setText(b.field, b.shown)
  end
  return b
end

-- Drops the binds of a group before its panel is cleared; a running refresh pass skips them.
function M.unbind(st, group)
  for _, b in ipairs(st.binds and st.binds[group] or {}) do
    b.dead = true
    if b.markShown == WRITE_MARK then st.writeMarks = st.writeMarks - 1 end
  end
  if st.binds and st.binds[group] then st.binds[group] = {} end
end

local function refreshBind(ctx, st, b)
  if b.dead then return 0 end
  if b.en and b.field then
    local en = b.en() and true or false
    b.done = true
    if en ~= b.enabled then
      b.enabled = en
      b.field:enable(en)
    end
  end
  if b.text and b.field then
    local t = b.text()
    if t ~= b.shown then
      b.shown = t
      ctx.W:setText(b.field, t)
    end
  end
  if b.mark then
    local m = markOf(ctx, b.addrs, b.knownAddrs)
    if m ~= b.markShown then
      if b.markShown == WRITE_MARK then st.writeMarks = st.writeMarks - 1 end
      if m == WRITE_MARK then st.writeMarks = st.writeMarks + 1 end
      b.markShown = m
      ctx.W:setText(b.mark, m)
    end
    return 1 + #b.addrs + (b.knownAddrs and #b.knownAddrs or 0)
  end
  return b.w or 1
end

local function changed(ctx, st)
  local E = ctx.engine
  local a, b = ctx.regs.rev, M.stateRev(ctx)
  local c = (E:idle() and 1 or 0) + (E.offline and 2 or 0) + (E.jobName and 4 or 0)
  local d = st.stamp or 0
  if a ~= st.sigA or b ~= st.sigB or c ~= st.sigC or d ~= st.sigD then
    st.sigA, st.sigB, st.sigC, st.sigD = a, b, c, d
    return true
  end
  return false
end

-- Page state changed (job, calibration); the named bind groups refresh completely in the next step.
function M.touch(st, ...)
  st.stamp = (st.stamp or 0) + 1
  st.urgent = st.urgent or {}
  for i = 1, select("#", ...) do st.urgent[select(i, ...)] = true end
end

-- One refresh step: urgent groups, then lazy binds not yet evaluated, then a pass over all binds that starts after a
-- change; limit (default M.CHUNK) weight per call. Returns true while a bound write mark shows an unconfirmed write.
function M.refresh(ctx, st, limit)
  if changed(ctx, st) then st.refAgain = true end
  if st.urgent and next(st.urgent) then
    local urgent = st.urgent
    st.urgent = {}
    for g in pairs(urgent) do
      for _, b in ipairs(st.binds and st.binds[g] or {}) do refreshBind(ctx, st, b) end
    end
  end
  limit = limit or M.CHUNK
  local w = 0
  local q = st.lazyQ
  if q and #q > 0 then
    local k = st.lazyPos or 1
    while k <= #q and w < limit do
      w = w + refreshBind(ctx, st, q[k])
      k = k + 1
    end
    if k > #q then st.lazyQ, st.lazyPos = {}, 1 else st.lazyPos = k end
  end
  if not st.refList then
    if not st.refAgain then return (st.writeMarks or 0) > 0 end
    st.refAgain = false
    local flat = {}
    for _, g in ipairs(st.bindOrder or {}) do
      for _, b in ipairs(st.binds[g] or {}) do flat[#flat + 1] = b end
    end
    st.refList, st.refPos = flat, 1
  end
  local list, i = st.refList, st.refPos
  while i <= #list and w < limit do
    w = w + refreshBind(ctx, st, list[i])
    i = i + 1
  end
  if i > #list then st.refList = nil else st.refPos = i end
  return (st.writeMarks or 0) > 0
end

-- Resets the bind state before a page build.
function M.resetBinds(st)
  st.binds, st.bindOrder, st.urgent = {}, {}, {}
  st.lazyQ, st.lazyPos, st.enBind = {}, 1, {}
  st.refList, st.refPos, st.refAgain, st.writeMarks = nil, nil, true, 0
  st.sigA = nil
end

-- Focus survives rebuilds, since radios without touch otherwise start again at the first line.
function M.remember(st, key)
  st.focusKey = key
end

-- true, false, or nil while a lazy enable state still waits for its first refresh pass.
local function focusOk(st, f)
  if not (f and f.focus) then return false end
  local b = st.enBind and st.enBind[f]
  if not b then return true end
  if not b.done then return nil end
  return b.enabled
end

-- alt maps a focus key to a harmless field for when its own field is disabled; the page default comes next.
function M.restoreFocus(st, default, alt)
  if not st.focusPending then return end
  local key = st.focusKey or default
  local fs = st.focusable or {}
  local f = fs[key]
  if not (f and f.focus) then return end
  local ok = focusOk(st, f)
  if ok == nil then return end
  if not ok then
    -- Ethos moves a focus off a disabled field to the next one (sim pass 8: "Öffnen" -> "Zurücksetzen")
    f = alt and alt[key] and fs[alt[key]]
    if not focusOk(st, f) then f = fs[default] end
    if not focusOk(st, f) then f = nil end
  end
  if f then pcall(f.focus, f) end
  st.focusPending = false
end

function M.markW(p)
  return p.size == "S" and 10 or (p.size == "M" and 12 or 14)
end

-- Label column plus n value columns and a narrow write-mark column at the right edge.
function M.grid(p, n)
  local iw = M.markW(p)
  local x0 = p.pad + p.labelW + p.gap
  local cw = math.min(p.colW, math.floor((p.w - p.pad - x0 - (n - 1) * p.gap - 2 - iw) / n))
  local rects, x = {}, x0
  for i = 1, n do
    rects[i] = { x = x, w = cw }
    x = x + cw + p.gap
  end
  rects[n + 1] = { x = x - p.gap + 2, w = iw }
  return rects
end

-- Explicit rects for a text on the left and one control of width w at the right edge of the window.
function M.textAndControl(p, w)
  local right = p.w - p.pad
  return { { x = p.pad, w = right - w - p.gap - p.pad }, { x = right - w, w = w } }
end

local function clamp(v, k)
  if v < k.min then return k.min end
  if v > k.max then return k.max end
  return v
end

-- 1 to 9 degrees have no effect on the receiver, so the field jumps between off (0) and 10.
function M.angleJump(old, v)
  if v >= 1 and v <= 9 then
    if v > (old or 0) then return 10 end
    return 0
  end
  return v
end

-- Number field for a model value in group g; writer(value) does the write (default M.write), onSet runs first.
-- h: page handle (widgets.handle) holding ctx; writer and onSet must reach page data only through such a handle.
-- Ethos keeps every callback for the whole Lua lifetime, so getter/setter exist once per field; each build re-points
-- the slot to its handle (emptied on leave). Without a handle the slot would hold ctx, so it stays in the session cache.
local SLOTS = {}
local function fieldSlot(ctx, key, make, h)
  local slots = SLOTS
  if not h then
    slots = sessionCache(ctx).settingsSlots
    if not slots then
      slots = {}
      sessionCache(ctx).settingsSlots = slots
    end
  end
  local s = slots[key]
  if not s then
    s = {}
    s.get, s.set = make(s)
    slots[key] = s
  end
  return s
end

function M.numberField(ctx, line, rect, id, g, writer, onSet, h)
  local k = KIND[M.kind(id)]
  local sign = k.sign or 1
  local slot = fieldSlot(ctx, "n:" .. id .. ":" .. g .. (writer and ":w" or ""), function(s)
    return function()
      local c = s.h and s.h.ctx
      if not c then return k.min end
      local v = M.value(c, id, g)
      -- A number field cannot show "-": the row's mark column says "?" while the value is unknown
      if v == nil then v = M.std(c, id) end
      return clamp(v * sign, k)
    end, function(v)
      local c = s.h and s.h.ctx
      if not c then return end
      if s.onSet then s.onSet() end
      if not M.valid(c, id, g) then return end
      v = math.floor(v + 0.5)
      if M.kind(id) == "angle" then v = M.angleJump(M.value(c, id, g), v) end
      if s.writer then s.writer(v * sign) else M.write(c, id, v * sign) end
    end
  end, h)
  slot.h, slot.writer, slot.onSet = h or { ctx = ctx }, writer, onSet
  local f = form.addNumberField(line, rect, k.min, k.max, slot.get, slot.set)
  if f then
    if f.step then f:step(k.step) end
    if f.suffix then f:suffix(k.unit) end
    if f.default then f:default(clamp(M.std(ctx, id) * sign, k)) end
    if f.enableInstantChange then f:enableInstantChange(false) end
  end
  return f
end

-- Ethos keeps every choice table it gets, so each list is built once per session and layout.
local function choicesFor(ctx, id)
  local byLayout = layoutCache(ctx, "settingsChoices")
  local t = byLayout[ctx.layout]
  if not t then
    t = {}
    byLayout[ctx.layout] = t
  end
  local c = t[id]
  if not c then
    c = widgets.choices(M.defs(ctx, id, 1)[1], ctx.tr)
    -- Shown while the register is unknown, so a locked field never presents the factory value as the receiver's
    c[#c + 1] = { "-", UNKNOWN }
    t[id] = c
  end
  return c
end

function M.choiceField(ctx, line, rect, id, onSet, h)
  local choices = choicesFor(ctx, id)
  local slot = fieldSlot(ctx, "c:" .. id, function(s)
    return function()
      local c = s.h and s.h.ctx
      if not c then return UNKNOWN end
      local v = M.value(c, id, 1)
      if v == nil then return UNKNOWN end
      return v
    end, function(v)
      local c = s.h and s.h.ctx
      if not c then return end
      if s.onSet then s.onSet() end
      if v ~= UNKNOWN and M.valid(c, id, 1) then M.write(c, id, v) end
    end
  end, h)
  slot.h, slot.onSet = h or { ctx = ctx }, onSet
  return form.addChoiceField(line, rect, choices, slot.get, slot.set)
end

---------------------------------------------------------------------------------------------------------------------
-- Page

local function stabOn(ctx)
  return M.value(ctx, "stab", 1) == 1
end

local function jobBusy(ctx, st)
  return st.calRun ~= nil or st.job ~= nil or ctx.engine.jobName ~= nil
end

function M.title(ctx)
  return M.headerTitle(ctx, "set.title")
end

local function focusable(st, key, field)
  st.focusable[key] = field
  return field
end

-- A disabled "Öffnen" would hand the focus on to the factory reset button below it
local FOCUS_ALT = { g2 = "sync" }

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}

local function pressAsk(key)
  local s = CUR.h and CUR.h.st
  if not s then return end
  M.remember(s, key)
  s.ask = key
end
local function pressStd() pressAsk("std") end
local function pressReset() pressAsk("reset") end

local function pressBackup()
  local h = CUR.h
  local s, cx = h and h.st, h and h.ctx
  if not s or not cx then return end
  M.remember(s, "backup")
  cx.nav.push("backup")
end

-- A calibration starts only from its instruction dialog, never on one press.
local CAL_PRESS = {}
local function calPress(step)
  local f = CAL_PRESS[step]
  if not f then
    f = function()
      local s = CUR.h and CUR.h.st
      if not s then return end
      M.remember(s, "cal" .. step)
      s.ask, s.askCal = "cal", step
    end
    CAL_PRESS[step] = f
  end
  return f
end

local function pressCalAbort()
  local s = CUR.h and CUR.h.st
  if not s or not s.calRun then return end
  s.calAbort = true
  if s.calJob and s.calJob.cancel then s.calJob.cancel() end
end

local function syncGet()
  local cx = CUR.h and CUR.h.ctx
  if not cx then return 0 end
  return M.syncOn(cx) and 1 or 0
end

local function syncSet(v)
  local h = CUR.h
  local s, cx = h and h.st, h and h.ctx
  if not s or not cx then return end
  M.remember(s, "sync")
  M.syncChoice(cx, s, v == 1)
end

local function pressG2()
  local h = CUR.h
  local s, cx = h and h.st, h and h.ctx
  if not s or not cx then return end
  M.remember(s, "g2")
  cx.nav.push("group2")
end

-- onSet for a field: remembers the focus key through the page handle only.
local function rememberFn(h, key)
  return function()
    local s = h.st
    if s then M.remember(s, key) end
  end
end

local function fillGeneral(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local panel = st.panels.general
  local iw = M.markW(p)
  local h = st.h
  for _, id in ipairs(M.GENERAL_IDS) do
    local def = M.defs(ctx, id, 1)[1]
    if def then
      local line, slots = W:row(tr(def.labelKey), { p.fieldW, iw }, panel)
      local f = M.choiceField(ctx, line, slots[1], id, rememberFn(h, id), h)
      local mark = form.addStaticText(line, slots[2], "")
      st.byId[id] = focusable(st, id, f)
      local groups = (id == "stab" or SHARED[id]) and { 1, 2 } or { 1 }
      M.bind(ctx, st, "general", { field = f, en = function() return M.valid(ctx, id, 1) end })
      M.bind(ctx, st, "general", { mark = mark, ids = { id }, groups = groups })
    end
  end
  if M.hasG2(ctx) then
    local note = W:text(form.addLine("", panel), "")
    M.bind(ctx, st, "general", { field = note, lazy = true, w = 5, text = function()
      return tr(M.syncOn(ctx) and "set.note.sync" or "set.note.own")
    end })
  end
end

-- Rows per wakeup: the gain panel (four rows, ten number fields) in one wakeup took over 10000 instructions
-- (user rule 30.11.2026); the panel queues itself again at the front of st.fill until its last row is there.
M.MATRIX_ROWS = 2

local function fillMatrix(ctx, st, P)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local panel = st.panels[P.key]
  local rects = M.grid(p, 3)
  local from = st.matrixAt[P.key]
  if not from then
    if st.filled[P.key] then
      M.unbind(st, P.key)
      panel:clear()
    end
    st.filled[P.key] = true
    local cols = { rects[1], rects[2], rects[3] }
    local head, hr = W:row(M.label(ctx, P.first), cols, panel)
    for i, key in ipairs(P.cols) do M.static(ctx, head, hr[i], M.label(ctx, key)) end
    from = 1
  end
  local to = math.min(#P.rows, from + M.MATRIX_ROWS - 1)
  for k = from, to do
    local row = P.rows[k]
    local line, r = W:row(M.label(ctx, row.label), { rects[1], rects[2], rects[3], rects[4] }, panel)
    local ids = {}
    for i = 1, 3 do
      local id = row.ids[i]
      if id then
        ids[#ids + 1] = id
        local f = M.numberField(ctx, line, r[i], id, 1, nil, rememberFn(st.h, id), st.h)
        st.byId[id] = focusable(st, id, f)
        M.bind(ctx, st, P.key, { field = f, en = function() return stabOn(ctx) and M.valid(ctx, id, 1) end })
      elseif id == false then
        form.addStaticText(line, r[i], "-")
      end
    end
    local mark = form.addStaticText(line, r[4], "")
    M.bind(ctx, st, P.key, { mark = mark, ids = ids, groups = { 1, 2 }, known = { 1 } })
  end
  if to < #P.rows then
    st.matrixAt[P.key] = to + 1
    table.insert(st.fill, 1, P.key)
    return
  end
  st.matrixAt[P.key] = nil
  if P.note then W:text(form.addLine("", panel), tr(P.note)) end
end

local function buildStd(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local btnW = p.size == "S" and 150 or 190
  local line, slots = W:row("", M.textAndControl(p, btnW))
  local title = form.addStaticText(line, slots[1], "")
  local btn = form.addButton(line, slots[2], { text = tr("set.std.button"), options = FONT_S, press = pressStd })
  st.stdButton = focusable(st, "std", btn)
  M.bind(ctx, st, "std", { field = title, lazy = true, w = 5, text = function()
    local n = #M.deviations(ctx)
    if n == 0 then return M.label(ctx, "set.std.none") end
    if n == 1 then return tr("set.std.one") end
    return tr("set.std.many", { n = n })
  end })
  M.bind(ctx, st, "std", { field = btn, lazy = true, en = function()
    return not jobBusy(ctx, st) and stabOn(ctx) and #M.deviations(ctx) > 0
  end })
end

local CAL_TEXT = { busy = "set.cal.busy", done = "set.cal.done", fail = "set.cal.fail", aborted = "set.cal.aborted" }

local function calText(ctx, st, step)
  local key = CAL_TEXT[st.cal[step]]
  return key and ctx.tr(key) or ""
end

-- app.lua empties st when the page leaves the stack; a job finishing later must not touch it (sim: "field 'cal'").
local function gone(st)
  return st.cal == nil
end

-- Result of a job whose page is gone: shown on whatever page is open now.
local function notify(ctx, msg)
  if not (ctx.dialog and ctx.tr) then return end
  ctx.dialog({ title = ctx.tr("set.title"), message = msg,
    buttons = { { label = ctx.tr("set.ok"), action = widgets.dismiss } } })
end
M.notify = notify

-- Timeout is the receiver's answer; every other end (cancel, module switch, close) stopped only the script.
local function calOutcome(res)
  if res.ok then return "done" end
  if res.reason == "timeout" then return "fail" end
  return "aborted"
end

-- Instructions of wizard step 5, shown before a calibration starts; stick travel moves the throttle to full.
function M.calMessage(ctx, step)
  local tr = ctx.tr
  local text = tr("wizb.s5.head." .. step) .. NL .. tr("wizb.s5.hint." .. step)
  if step == 3 then text = text .. NL .. tr("set.cal.motor") end
  return text
end

local function startCal(ctx, st, step)
  if jobBusy(ctx, st) then return end
  st.calRun, st.calAbort = step, nil
  st.cal[step] = "busy"
  M.touch(st, "cal", "std", "expert")
  local g2 = M.hasG2(ctx) and M.value(ctx, "stab", 2) == 1
  local name = M.label(ctx, M.CALS[step].label)
  local function finish(res)
    local out = calOutcome(res)
    local msg
    if out == "fail" then
      msg = ctx.tr("set.cal.failMsg", { reason = tostring(res.reason) })
    elseif out == "aborted" then
      msg = ctx.tr("set.cal.abortMsg")
    end
    if gone(st) then
      notify(ctx, msg or ctx.tr("set.cal.doneMsg", { name = name }))
      return
    end
    st.calRun, st.calJob, st.calAbort = nil, nil, nil
    st.cal[step] = out
    M.touch(st, "cal", "std", "expert")
    st.msg = msg
  end
  st.calJob = ctx.jobs.precali(ctx.engine, 1, step, function(res)
    if res.ok and g2 and not gone(st) and st.calAbort then res = { ok = false, reason = "cancelled" } end
    if res.ok and g2 then
      local run = ctx.jobs.precali(ctx.engine, 2, step, finish)
      if not gone(st) then st.calJob = run end
    else
      finish(res)
    end
  end)
end
M.startCal = startCal

local function fillCal(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local panel = st.panels.cal
  local stateW, btnW = p.size == "S" and 80 or 110, p.size == "S" and 70 or 100
  for _, c in ipairs(M.CALS) do
    local line, slots = W:row(M.label(ctx, c.label), { stateW, btnW }, panel)
    local text = form.addStaticText(line, slots[1], "")
    local btn = form.addButton(line, slots[2], { text = tr("set.cal.start"), options = FONT_S,
      press = calPress(c.step) })
    st.calButtons[c.step] = focusable(st, "cal" .. c.step, btn)
    M.bind(ctx, st, "cal", { field = text, text = function() return calText(ctx, st, c.step) end })
    M.bind(ctx, st, "cal", { field = btn, en = function()
      return not jobBusy(ctx, st) and not ctx.engine.offline and M.valid(ctx, "stab", 1)
    end })
  end
  local abortText = tr("set.cal.abort")
  local line, slots = W:row("", { math.max(btnW, W:buttonW(abortText)) }, panel)
  st.calAbortButton = form.addButton(line, slots[1], { text = abortText, options = FONT_S, press = pressCalAbort })
  M.bind(ctx, st, "cal", { field = st.calAbortButton, en = function() return st.calRun ~= nil end })
end

local function resetReport(ctx, groups, results)
  local tr = ctx.tr
  local lines, anyOk, allOk = {}, false, true
  for i = 1, #groups do
    if results[i] and results[i].ok then anyOk = true else allOk = false end
  end
  if allOk then return tr("set.reset.done"), true, {} end
  local failed = {}
  for i, g in ipairs(groups) do
    local r = results[i]
    if r == nil then
      lines[#lines + 1] = tr("set.reset.g.skip", { g = g })
    elseif r.ok then
      lines[#lines + 1] = tr("set.reset.g.ok", { g = g })
    else
      lines[#lines + 1] = tr("set.reset.g.fail", { g = g, reason = tostring(r.reason) })
      failed[#failed + 1] = g
    end
  end
  return table.concat(lines, NL), anyOk, failed
end

-- Text after a reset that reached the receiver: the plan (channel modes, wing, group 2) and directions are gone.
local function afterResetText(ctx)
  return ctx.tr(M.planResult(ctx) and "set.reset.after" or "set.reset.afterNoPlan")
end

local function startReset(ctx, st)
  if jobBusy(ctx, st) then return end
  st.job = "reset"
  M.touch(st, "cal", "std", "expert")
  local groups = M.hasG2(ctx) and { 1, 2 } or { 1 }
  local results = {}
  local function finish()
    local text, anyOk, failed = resetReport(ctx, groups, results)
    -- A failed reset leaves the group in an unknown state, so its cache is read again
    for _, g in ipairs(failed) do
      if ctx.regs and ctx.layout and ctx.layout.groupAddrs then ctx.regs:invalidate(ctx.layout.groupAddrs(g)) end
    end
    if anyOk then text = text .. NL .. afterResetText(ctx) end
    if gone(st) then
      notify(ctx, text)
      return
    end
    st.job = nil
    M.touch(st, "cal", "std", "expert")
    if anyOk then st.after = text else st.msg = text end
  end
  local function run(i)
    ctx.jobs.reset(ctx.engine, ctx.layout, groups[i], function(res)
      results[i] = res
      if res.ok and groups[i + 1] then run(i + 1) else finish() end
    end)
  end
  run(1)
end
M.startReset = startReset

-- Looked up by name or file: a step inserted before the direction test must not send the user to another screen.
M.DIRECTION_STEP_FILE = "pages/wiz/step4.lua"
M.DIRECTION_STEP = "dir"

function M.directionStep()
  local ok, wiz = pcall(use, "pages/wizard.lua")
  if ok and type(wiz) == "table" then
    local ids = wiz.STEP_IDS
    if type(ids) == "table" and tonumber(ids.dir) then return tonumber(ids.dir) end
    for i, f in ipairs(wiz.STEP_FILES or {}) do
      if f == M.DIRECTION_STEP_FILE then return i end
    end
  end
  return M.DIRECTION_STEP
end

-- After a factory reset: the saved plan goes back to the receiver, then the wizard repeats the direction test.
function M.writePlan(ctx, st)
  if jobBusy(ctx, st) then return end
  local result = M.planResult(ctx)
  if not result then
    ctx.nav.push("wizard")
    return
  end
  st.job = "plan"
  M.touch(st, "cal", "std", "expert")
  ctx.jobs.applyPlan(ctx.engine, ctx.layout, result, function(res)
    local reason = res.reason
    if reason == nil and res.errors and res.errors[1] then reason = res.errors[1].reason end
    local msg = not res.ok and ctx.tr("set.plan.fail", { reason = tostring(reason) }) or nil
    if gone(st) then
      notify(ctx, msg or ctx.tr("set.plan.done"))
      return
    end
    st.job = nil
    M.touch(st, "cal", "std", "expert")
    if res.ok then
      ctx.nav.push("wizard", { step = M.directionStep() })
    else
      st.msg = msg
    end
  end)
end

-- Status of group 2 for the expert panel: follows, differs (with count) or has values of its own.
function M.g2State(ctx)
  if not M.syncOn(ctx) then return M.label(ctx, "set.g2.own") end
  local n = #M.differs(ctx).list
  if n > 0 then return ctx.tr("set.g2.differs", { n = n }) end
  return M.label(ctx, "set.g2.locked")
end

local function fillExpert(ctx, st)
  local tr, W, p = ctx.tr, ctx.W, ctx.profile
  local panel = st.panels.expert
  local btnW = p.size == "S" and 70 or 100
  if M.hasG2(ctx) then
    local line, slots = W:row(M.label(ctx, "set.sync"), { p.fieldW }, panel)
    local sc = sessionCache(ctx)
    local choices = sc.settingsOffOn
    if not choices then
      choices = { { tr("opt.off"), 0 }, { tr("opt.on"), 1 } }
      sc.settingsOffOn = choices
    end
    st.syncField = focusable(st, "sync", form.addChoiceField(line, slots[1], choices, syncGet, syncSet))
    local l2, s2 = W:row(M.label(ctx, "set.g2"), { 0, btnW }, panel)
    local status = form.addStaticText(l2, s2[1], "")
    local open = form.addButton(l2, s2[2], { text = tr("set.g2.open"), options = FONT_S, press = pressG2 })
    st.g2Button = focusable(st, "g2", open)
    M.bind(ctx, st, "expert", { field = status, lazy = true, w = 5, text = function() return M.g2State(ctx) end })
    M.bind(ctx, st, "expert", { field = open, lazy = true, en = function()
      return not M.syncOn(ctx) or #M.differs(ctx).list > 0
    end })
  end
  -- Back up first sits beside the reset button: a third dialog button was dropped on S and Reset got preselected
  local bakText = tr("set.reset.backup")
  local l3, s3 = W:row(tr("set.reset"), { math.max(btnW, W:buttonW(bakText)), btnW + 40 }, panel)
  local backup = form.addButton(l3, s3[1], { text = bakText, options = FONT_S, press = pressBackup })
  st.backupButton = focusable(st, "backup", backup)
  local reset = form.addButton(l3, s3[2], { text = tr("set.reset.button"), options = FONT_S, press = pressReset })
  st.resetButton = focusable(st, "reset", reset)
  M.bind(ctx, st, "expert", { field = backup, en = function() return not jobBusy(ctx, st) end })
  M.bind(ctx, st, "expert", { field = reset, en = function() return not jobBusy(ctx, st) end })
end

local FILL = {
  general = fillGeneral,
  cal = fillCal,
  expert = fillExpert,
}
for _, P in ipairs(M.PANELS) do
  FILL[P.key] = function(ctx, st) fillMatrix(ctx, st, P) end
end

-- Wakeups a fresh build needs to fill every panel (tests: "right after the fill wakeups").
function M.fillCalls()
  local rows = {}
  for _, P in ipairs(M.PANELS) do rows[P.key] = #P.rows end
  local n = 0
  for _, key in ipairs(M.FILL_ORDER) do
    n = n + (rows[key] and math.ceil(rows[key] / M.MATRIX_ROWS) or 1)
  end
  return n
end

local function queueFill(st, key)
  for _, k in ipairs(st.fill) do
    if k == key then return end
  end
  st.fill[#st.fill + 1] = key
end

function M.build(ctx, st)
  local tr = ctx.tr
  M.resetBinds(st)
  widgets.dropHandles(st)
  st.h = widgets.handle(st, { st = st, ctx = ctx })
  CUR.h = st.h
  st.byId, st.panels, st.filled, st.calButtons, st.focusable, st.matrixAt = {}, {}, {}, {}, {}, {}
  st.cal = st.cal or {}
  st.open = st.open or {}
  st.statusShown = nil
  M.loadState(ctx)
  st.panels.general = form.addExpansionPanel(tr("set.panel.general"))
  for _, P in ipairs(M.PANELS) do st.panels[P.key] = form.addExpansionPanel(tr(P.title)) end
  buildStd(ctx, st)
  st.panels.cal = form.addExpansionPanel(tr("set.panel.cal"))
  st.panels.expert = form.addExpansionPanel(tr("set.panel.expert"))
  for key, panel in pairs(st.panels) do
    if panel.open then panel:open(st.open[key] ~= false) end
  end
  st.fill = {}
  for _, key in ipairs(M.FILL_ORDER) do st.fill[#st.fill + 1] = key end
  st.focusPending = true
end

-- Dialog actions: one slot per key for the whole runtime (Ethos keeps every handed-over callback), the handle per dialog.
local function dlgStd(h)
  if h.ctx then M.applyStd(h.ctx) end
  return true
end

local function dlgReset(h)
  if h.ctx and h.st then startReset(h.ctx, h.st) end
  return true
end

local function dlgCal(h, step)
  if h.ctx and h.st then startCal(h.ctx, h.st, step) end
  return true
end

local function dlgSync(h)
  if h.ctx then M.setSync(h.ctx, true) end
  return true
end

local function dlgPlan(h)
  if h.ctx and h.st then M.writePlan(h.ctx, h.st) end
  return true
end

-- Ethos lays buttons out from the right and drops what does not fit; the last one is preselected, so it is harmless.
local function ask2(ctx, title, message, label, key, fn, h, arg)
  ctx.dialog({ title = title, message = message, buttons = {
    { label = label, action = widgets.slot(key, h, fn, arg) },
    { label = ctx.tr("set.cancel"), action = widgets.dismiss } } })
end

-- Confirmation before group 2 follows group 1; st.syncN = number of group 2 values that would be overwritten.
function M.openSyncAsk(ctx, st, title)
  local dh = widgets.dialogHandle(st, { st = st, ctx = ctx })
  ask2(ctx, title, ctx.tr("set.sync.ask", { n = st.syncN or 0 }), ctx.tr("set.sync.copy"), "set.dlg.sync", dlgSync, dh)
end

local function openAsk(ctx, st)
  local tr = ctx.tr
  local ask = st.ask
  st.ask = nil
  -- A dialog handle outlives rebuilds, so a press after one still reaches the page
  local dh = widgets.dialogHandle(st, { st = st, ctx = ctx })
  if ask == "std" then
    local n = #M.deviations(ctx)
    if n == 0 then return end
    ask2(ctx, tr("set.std.button"), tr("set.std.ask", { n = n }), tr("set.apply"), "set.dlg.std", dlgStd, dh)
  elseif ask == "reset" then
    ask2(ctx, tr("set.reset"), tr("set.reset.ask"), tr("set.reset.button"), "set.dlg.reset", dlgReset, dh)
  elseif ask == "cal" then
    local step = st.askCal
    if not (step and M.CALS[step]) then return end
    ask2(ctx, M.label(ctx, M.CALS[step].label), M.calMessage(ctx, step), tr("set.cal.start"), "set.dlg.cal" .. step,
      dlgCal, dh, step)
  elseif ask == "sync" then
    M.openSyncAsk(ctx, st, M.label(ctx, "set.sync"))
  end
end

-- After a reset that reached the receiver: Later, or write the plan and repeat the direction test (preselected).
local function openAfterReset(ctx, st, text)
  local tr = ctx.tr
  local dh = widgets.dialogHandle(st, { st = st, ctx = ctx })
  local label = tr(M.planResult(ctx) and "set.reset.writePlan" or "set.reset.wizard")
  ctx.dialog({ title = tr("set.reset"), message = text, buttons = {
    { label = tr("set.reset.later"), action = widgets.dismiss },
    { label = label, action = widgets.slot("set.dlg.plan", dh, dlgPlan) } } })
end

function M.wakeup(ctx, st)
  local key = table.remove(st.fill, 1)
  if key then FILL[key](ctx, st) end
  M.showStatus(ctx, st, M.refresh(ctx, st, key and 0 or nil))
  M.restoreFocus(st, "stab", FOCUS_ALT)
  if st.ask then openAsk(ctx, st) end
  if st.after then
    local text = st.after
    st.after = nil
    openAfterReset(ctx, st, text)
  end
  if st.msg then
    local msg = st.msg
    st.msg = nil
    ctx.dialog({ title = ctx.tr("set.title"), message = msg,
      buttons = { { label = ctx.tr("set.ok"), action = widgets.dismiss } } })
  end
end

return M
