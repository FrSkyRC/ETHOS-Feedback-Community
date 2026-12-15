-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Servos page: fixed screen with the Ethos airplane picture, the used channels and a per-servo detail view.
local widgets = use("ui/widgets.lua")
local textLib = use("ui/text.lua")

local M = {}

-- Receiver axis of each stabilizer input is fixed in the firmware, independent of the servo plan.
local AXIS_OF = { [1] = "ail", [5] = "ail", [7] = "ail", [10] = "ail", [2] = "ele", [6] = "ele", [8] = "ele",
  [11] = "ele", [4] = "rud", [9] = "rud" }
local AXIS_MASTER = { ail = "g1.prio.ail1", ele = "g1.prio.ele1", rud = "g1.prio.rud" }
local SERVO_FUNCS = { ail = true, ele = true, rud = true, elevon = true, ruddervator = true, thr = true, flap = true,
  extra = true }
local GROUP_CH = { 1, 2, 4, 5, 6, 7, 8, 9, 10, 11 }
local GAIN_CH = 13
local REVERSED = 0xFF
local WARN_BG = { dark = 0x1D1A15, light = 0xFFF3DF }
local ROW_H = { L = 25, M = 22, S = 26 }
local CHIP = { L = { 100, 30 }, M = { 88, 26 }, S = { 88, 26 } }
local BTN_W = { L = 120, M = 100, S = 76 }
local LEGEND_H = { L = 22, M = 22 }
local GAIN_EVERY = 0.5

-- Colours are asked for many times per paint: each hex value is converted once (paint stays under 10000 instructions)
local RGB = {}
local function rgb(hex)
  local c = RGB[hex]
  if c == nil then
    c = lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF)
    RGB[hex] = c
  end
  return c
end

local function tr(ctx, key, params)
  if ctx.tr then return ctx.tr(key, params) end
  return key
end

local function now(ctx)
  return (ctx.clock or os.clock)()
end

local function read(ctx, def)
  if not def then return nil end
  return widgets.read(ctx.regs, def)
end

local function sizeOf(ctx)
  return (ctx.profile and ctx.profile.size) or "L"
end

local function palette(ctx)
  local p = ctx.profile or {}
  return p.palette or {}, (p.dark == false) and "light" or "dark"
end

local function measure(s)
  return (lcd.getTextSize(s))
end

local curFont

-- The font is tracked here because the fit cache key needs it and a getter is not relied on.
local function setFont(f)
  curFont = f
  lcd.font(f)
end

-- Cuts text to the pixel width with the current font (text.fit caches per font).
local function fit(text, maxW)
  if maxW <= 0 then return "" end
  return (textLib.fit(text, maxW, measure, nil, curFont))
end

---------------------------------------------------------------------------------------------------------------------
-- Receiver side of a channel: layout defs for mode, direction and stick priority.

local function defsOf(ctx, st, ch)
  if st.defsFor ~= ctx.layout then
    st.defsFor = ctx.layout
    st.defs = {}
  end
  local cached = st.defs[ch]
  if cached ~= nil then return cached or nil end
  local L = ctx.layout
  local g = ctx.plan and ctx.plan.groupOf(ch)
  local d = false
  if L and g and L.groups and L.groups[g] and L.defs["g" .. g .. ".ch" .. ch .. ".fn"] then
    local p = "g" .. g .. ".ch" .. ch
    local fn = L.defs[p .. ".fn"]
    d = { ch = ch, group = g, fn = fn, dir = L.defs[p .. ".dir"], stab = L.defs["g" .. g .. ".stab"],
      name = fn.chName or ("CH" .. ch), axis = AXIS_OF[ch] }
    local base = "g" .. g .. ".prio." .. string.lower(fn.chName or "")
    d.pos, d.neg = L.defs[base .. ".pos"], L.defs[base .. ".neg"]
    local master = d.axis and AXIS_MASTER[d.axis]
    -- The axis value lives on the group 1 channel of that axis; that channel has nothing to follow.
    if master and d.pos and L.defs[master .. ".pos"] and master .. ".pos" ~= d.pos.key then
      d.mpos, d.mneg = L.defs[master .. ".pos"], L.defs[master .. ".neg"]
    end
  end
  st.defs[ch] = d
  return d or nil
end

local function following(ctx, st, d)
  if not (d and d.mpos and d.pos) then return false end
  if st.unfollow[d.ch] then return false end
  local a, b = read(ctx, d.pos), read(ctx, d.neg)
  return a ~= nil and b ~= nil and a == read(ctx, d.mpos) and b == read(ctx, d.mneg)
end

---------------------------------------------------------------------------------------------------------------------
-- Servo plan: ctx.planState may hold a solve result, a stored record ({plan = input}) or a plan input.

local function planCaps(ctx)
  local caps = {}
  for k, v in pairs(ctx.caps or {}) do caps[k] = v end
  if caps.id == nil and type(ctx.device) == "table" then caps.id = ctx.device.id end
  return caps
end

local function resolvePlan(ctx)
  local ps = ctx.planState
  if type(ps) ~= "table" then return nil end
  if type(ps.channels) == "table" and ps.image then return ps end
  if type(ps.result) == "table" and ps.result.image then return ps.result end
  local input = type(ps.plan) == "table" and ps.plan or (type(ps.input) == "table" and ps.input) or ps
  if not (ctx.plan and ctx.plan.solve) then return nil end
  local ok, r = pcall(ctx.plan.solve, input, planCaps(ctx))
  if ok and type(r) == "table" and type(r.channels) == "table" then return r end
  return nil
end

local function nameOf(ctx, st, ch, pc)
  if pc then
    if pc.name and pc.name ~= "" then return pc.name end
    if pc.func == "free" then
      local d = defsOf(ctx, st, ch)
      return tr(ctx, "servos.freeName", { name = d and d.name or ("CH" .. ch) })
    end
    if pc.role then return tr(ctx, "role." .. pc.role) end
  end
  local d = defsOf(ctx, st, ch)
  return d and d.name or ("CH" .. ch)
end

-- Channels a user can pick: every servo of the plan plus the free stabilizer inputs (to switch them to AUX).
local function selectable(ctx, st)
  local list = {}
  local res = st.planRes
  if res then
    for ch = 1, 24 do
      local pc = res.channels[ch]
      if pc and (SERVO_FUNCS[pc.func] or pc.func == "free") then list[#list + 1] = ch end
    end
  else
    for _, ch in ipairs(GROUP_CH) do
      if defsOf(ctx, st, ch) then list[#list + 1] = ch end
    end
  end
  return list
end

local function refreshPlan(ctx, st)
  if st.planRef == ctx.planState and st.planLayout == ctx.layout and st.planDone then return false end
  st.planRef, st.planLayout, st.planDone = ctx.planState, ctx.layout, true
  st.planRes = resolvePlan(ctx)
  local list = selectable(ctx, st)
  local key = table.concat(list, ",")
  local changed = key ~= st.selKey
  st.selKey, st.selList = key, list
  st.viewDirty = true
  return changed
end

-- Channel numbers named in plan conflicts (params like from = "CH8", channels = "CH17, CH18").
local function conflictChannels(res)
  local set = {}
  for _, m in ipairs(res and res.conflicts or {}) do
    for _, v in pairs(m.params or {}) do
      for n in tostring(v):gmatch("CH(%d+)") do set[tonumber(n)] = true end
    end
  end
  return set
end

---------------------------------------------------------------------------------------------------------------------
-- Status of one channel: plan expectation against the mode and direction bytes in the receiver.

local function chState(ctx, st, ch, pc, warnSet)
  local s = { ch = ch, status = "aux", textKey = "servos.state.noStab", selectable = true }
  local d = defsOf(ctx, st, ch)
  s.hasDetail = d ~= nil
  if d then
    local fn, gs, dir = read(ctx, d.fn), read(ctx, d.stab), read(ctx, d.dir)
    s.known = fn ~= nil
    s.reversed = dir == REVERSED
    s.groupOff = gs == 0
    local stabilized = fn == 0 and gs ~= 0
    s.stabilized = stabilized
    if fn == nil then
      s.textKey = "servos.state.reading"
    elseif pc and pc.stab and fn == 0 and s.groupOff then
      -- Review D: the plan wants this channel stabilized but its group is off: a warning, not a grey "Gruppe aus"
      s.status, s.textKey = "warn", "servos.state.groupOff"
    elseif pc and pc.stab and fn ~= 0 then
      s.status, s.textKey = "warn", "servos.state.shouldStab"
    elseif pc and not pc.stab and stabilized then
      s.status, s.textKey = "warn", "servos.state.shouldAux"
    elseif stabilized then
      s.status = "stab"
      s.textKey = s.reversed and "opt.reverse" or "opt.normal"
    elseif s.groupOff then
      s.textKey = "servos.state.groupOff"
    end
  end
  if warnSet[ch] and s.status ~= "warn" then s.status, s.textKey = "warn", "servos.state.conflict" end
  return s
end

local function subText(ctx, st, ch)
  local d = defsOf(ctx, st, ch)
  if not d then return tr(ctx, "servos.subNoStab", { ch = "CH" .. ch }) end
  return tr(ctx, "servos.sub", { ch = "CH" .. ch, name = d.name, group = d.group })
end

local function gainText(ctx)
  local R = ctx.radio
  if not (R and R.gainCheck) then return nil end
  local ok, g = pcall(R.gainCheck, R)
  if not ok or type(g) ~= "table" or not g.present then return nil end
  return tr(ctx, "servos.gainLive", { pct = g.percent })
end

local function computeView(ctx, st)
  local res = st.planRes
  local warnSet = conflictChannels(res)
  local v = { rows = {}, badges = {}, free = {}, warnCount = 0, image = res and res.image or nil }
  local function add(s, name, surface)
    s.name = name
    s.text = tr(ctx, s.textKey)
    v.rows[#v.rows + 1] = s
    if s.status == "warn" then v.warnCount = v.warnCount + 1 end
    if res then
      v.badges[#v.badges + 1] = { ch = s.ch, surface = surface, status = s.status, selected = s.ch == st.sel,
        reversed = s.reversed and s.status ~= "aux" or nil }
    end
  end
  if res then
    for ch = 1, 24 do
      local pc = res.channels[ch]
      if pc and SERVO_FUNCS[pc.func] then
        add(chState(ctx, st, ch, pc, warnSet), nameOf(ctx, st, ch, pc), pc.surface)
      elseif pc and pc.func == "free" then
        local s = chState(ctx, st, ch, pc, warnSet)
        if s.status == "warn" then add(s, nameOf(ctx, st, ch, pc), nil) else v.free[#v.free + 1] = ch end
      elseif ch == GAIN_CH and pc then
        local text = gainText(ctx)
        if text then
          v.rows[#v.rows + 1] = { ch = ch, name = tr(ctx, "role.gain"), status = "aux", text = text, info = true }
        end
      end
    end
  else
    for _, ch in ipairs(GROUP_CH) do
      if defsOf(ctx, st, ch) then add(chState(ctx, st, ch, nil, warnSet), nameOf(ctx, st, ch, nil), nil) end
    end
  end
  -- Same count as the start tile; the list may also hold the gain row and AUX inputs with a warning.
  local n = #v.rows
  if res and ctx.plan and ctx.plan.outputCount then n = ctx.plan.outputCount(res) end
  if v.warnCount == 0 then
    v.summary = tr(ctx, "servos.summary", { n = n })
  elseif v.warnCount == 1 then
    v.summary = tr(ctx, "servos.summaryWarn1", { n = n })
  else
    v.summary = tr(ctx, "servos.summaryWarn", { n = n, w = v.warnCount })
  end
  local parts = {}
  for _, s in ipairs(v.rows) do
    parts[#parts + 1] = s.ch .. s.status .. tostring(s.text) .. tostring(s.reversed)
  end
  v.sig = table.concat(parts, "|") .. "#" .. table.concat(v.free, ",") .. "#" .. tostring(st.sel) .. tostring(st.tab)
  return v
end

local function rowOf(st, ch)
  for i, r in ipairs(st.view and st.view.rows or {}) do
    if r.ch == ch then return r, i end
  end
  return nil
end

local function canDetail(ctx, st, ch)
  return ch ~= nil and defsOf(ctx, st, ch) ~= nil
end

local function invalidate(ctx)
  if ctx.invalidate then ctx.invalidate() else lcd.invalidate() end
end

local function pick(ctx, st, ch)
  if st.sel == ch then return end
  st.sel = ch
  st.listSwiped = nil
  st.viewDirty = true
  invalidate(ctx)
end

local function defaultSelection(ctx, st)
  local v = computeView(ctx, st)
  for _, r in ipairs(v.rows) do
    if r.status == "warn" and canDetail(ctx, st, r.ch) then return r.ch end
  end
  for _, r in ipairs(v.rows) do
    if canDetail(ctx, st, r.ch) then return r.ch end
  end
  return st.selList and st.selList[1] or nil
end

-- Idle text for the app header; the app itself shows reads, writes and offline state.
local function showStatus(ctx, st, text)
  if text ~= st.statusShown and ctx.status then
    st.statusShown = text
    ctx.status(text)
  end
end

function M.addrs(ctx, st)
  local set, list = {}, {}
  local function put(def)
    if def and not set[def.addr] then
      set[def.addr] = true
      list[#list + 1] = def.addr
    end
  end
  for _, ch in ipairs(GROUP_CH) do
    local d = defsOf(ctx, st, ch)
    if d then
      put(d.fn); put(d.dir); put(d.stab); put(d.pos); put(d.neg); put(d.mpos); put(d.mneg)
    end
  end
  table.sort(list)
  return list
end

---------------------------------------------------------------------------------------------------------------------
-- Build: overview (selector line under the app header, picture painted below) or the detail form of one servo.

-- Selector and buttons span the whole line; the {0} value half left the selector a few characters wide (sim).
local function overviewRects(ctx, n)
  local p = ctx.profile or {}
  local pad, gap = p.pad or 8, p.gap or 8
  local btnW = BTN_W[sizeOf(ctx)] or BTN_W.L
  local right = (p.w or 0) - pad
  local cols = {}
  for i = n, 1, -1 do
    cols[i + 1] = { x = right - btnW, w = btnW }
    right = right - btnW - gap
  end
  cols[1] = { x = pad, w = right - pad }
  return cols
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}
local NONE = {}
local function cur() return CUR.h or NONE end

local function selGet()
  local h = cur()
  if not h.st then return 0 end
  return h.st.sel or h.first
end

local function selSet(value)
  local h = cur()
  if h.st then pick(h.ctx, h.st, value) end
end

local function pressTab()
  local h = cur()
  local s = h.st
  if not s then return end
  s.tab = s.tab == "list" and "picture" or "list"
  s.viewDirty = true
  s.focusKey = "tab"
  h.ctx.rebuild()
end

local function pressDetails()
  local h = cur()
  local s, c = h.st, h.ctx
  if s and canDetail(c, s, s.sel) then
    s.detail = s.sel
    s.testShown = false
    s.focusKey = "stab"
    c.rebuild()
  end
end

local function buildOverview(ctx, st)
  local size = sizeOf(ctx)
  local line, slots = ctx.W:row("", overviewRects(ctx, size == "S" and 2 or 1))
  local choices, texts = {}, {}
  for _, ch in ipairs(st.selList or {}) do
    local pc = st.planRes and st.planRes.channels[ch]
    choices[#choices + 1] = { "CH" .. ch .. " " .. nameOf(ctx, st, ch, pc), ch }
    texts[#texts + 1] = choices[#choices][1]
  end
  if #choices == 0 then choices[1] = { "-", 0 } end
  -- Ethos keeps every option table it gets: an unchanged list is handed over again instead of a new one.
  local cache = ctx.cache or {}
  local sig = table.concat(texts, "|")
  if cache.servoSel and cache.servoSel.sig == sig then
    choices = cache.servoSel.list
  else
    cache.servoSel = { sig = sig, list = choices }
  end
  CUR.h = widgets.handle(st, { st = st, ctx = ctx, first = choices[1][2] })
  st.selector = form.addChoiceField(line, slots[1], choices, selGet, selSet)
  local focusable = { selector = st.selector }
  if size == "S" then
    local label = st.tab == "list" and tr(ctx, "servos.tab.picture") or tr(ctx, "servos.tab.list")
    focusable.tab = form.addButton(line, slots[2], { text = label, options = FONT_S, press = pressTab })
  end
  st.detailsBtn = form.addButton(line, slots[#slots], { text = tr(ctx, "servos.details"), options = FONT_S,
    press = pressDetails })
  focusable.details = st.detailsBtn
  st.detailsOn = canDetail(ctx, st, st.sel)
  if st.detailsBtn and st.detailsBtn.enable then st.detailsBtn:enable(st.detailsOn) end
  return focusable
end

-- Field whose enable state is recomputed in wakeup (validity plus page rules).
local function track(st, field, rule)
  if not field then return nil end
  local t = { field = field, rule = rule }
  t.on = rule() and true or false
  if field.enable then field:enable(t.on) end
  st.tracked[#st.tracked + 1] = t
  return field
end

local function staticLine(ctx, text)
  return (ctx.W:text(nil, text or ""))
end

local function axisName(ctx, axis)
  return tr(ctx, "servos.axis." .. tostring(axis))
end

local function axisValues(ctx, d)
  local a, b = read(ctx, d.mpos), read(ctx, d.mneg)
  if a == nil or b == nil then return tr(ctx, "servos.d.axisUnknown", { axis = axisName(ctx, d.axis) }) end
  return tr(ctx, "servos.d.axisValues", { axis = axisName(ctx, d.axis), pos = a, neg = b })
end

-- Field callbacks reach the servo defs by key through the handle; Ethos keeps the callbacks for the whole Lua lifetime.
local function hGet(h, key)
  local c, dd = h.ctx, h.d
  if not c or not dd or not dd[key] then return nil end
  return read(c, dd[key])
end

local function hSet(h, key, value)
  local c, dd = h.ctx, h.d
  local def = dd and dd[key]
  if c and def and read(c, def) ~= nil then c.engine:set(def, value) end
end

local function defGet(key, sign, useDefault)
  return function()
    local h = cur()
    local def = useDefault and h.d and h.d[key]
    return (hGet(h, key) or (def and def.default) or 0) * sign
  end
end

local function defSet(key, sign)
  return function(value) hSet(cur(), key, value * sign) end
end

local DETAIL = {
  fnGet = defGet("fn", 1), fnSet = defSet("fn", 1),
  dirGet = defGet("dir", 1), dirSet = defSet("dir", 1),
  posGet = defGet("pos", 1, true), posSet = defSet("pos", 1),
  negGet = defGet("neg", -1, true), negSet = defSet("neg", -1),
}

function DETAIL.followGet()
  local h = cur()
  if not h.st then return 0 end
  return following(h.ctx, h.st, h.d) and 1 or 0
end

function DETAIL.followSet(value)
  local h = cur()
  local c, s, dd = h.ctx, h.st, h.d
  if not s then return end
  if value == 1 then
    local a, b = read(c, dd.mpos), read(c, dd.mneg)
    if a == nil or b == nil or read(c, dd.pos) == nil then return end
    s.unfollow[h.ch] = nil
    c.engine:set(dd.pos, a)
    c.engine:set(dd.neg, b)
  else
    s.unfollow[h.ch] = true
  end
end

function DETAIL.test()
  local s = cur().st
  if s then s.testShown = not s.testShown end
end

function DETAIL.close()
  local s = cur().st
  if s then s.closeDetail = true end
end

-- Ethos keeps every option table it gets, so the detail lists are built once per session.
local function detailChoices(ctx, d)
  local cache = ctx.cache or {}
  local c = cache.servoDetail
  if not c then
    c = { stab = { { tr(ctx, "servos.d.on"), 0 }, { tr(ctx, "servos.d.offAux"), 1 } },
      follow = { { tr(ctx, "opt.off"), 0 }, { tr(ctx, "opt.on"), 1 } }, dir = {} }
    cache.servoDetail = c
  end
  if d.dir and not c.dir[d.dir] then c.dir[d.dir] = widgets.choices(d.dir, ctx.tr) end
  return c
end

local function buildDetail(ctx, st)
  local ch = st.detail
  local d = defsOf(ctx, st, ch)
  st.tracked = {}
  local focusable = {}
  staticLine(ctx, subText(ctx, st, ch))
  local function valid(def) return read(ctx, def) ~= nil end
  local function stabilized() return read(ctx, d.fn) == 0 end
  CUR.h = widgets.handle(st, { st = st, ctx = ctx, d = d, ch = ch })
  local lists = detailChoices(ctx, d)

  local line = form.addLine(tr(ctx, "servos.d.stab"))
  focusable.stab = track(st, form.addChoiceField(line, nil, lists.stab, DETAIL.fnGet, DETAIL.fnSet),
    function() return valid(d.fn) end)

  if d.dir then
    line = form.addLine(tr(ctx, "servos.d.dir"))
    track(st, form.addChoiceField(line, nil, lists.dir[d.dir], DETAIL.dirGet, DETAIL.dirSet),
      function() return valid(d.dir) and stabilized() end)
  end

  if d.mpos then
    line = form.addLine(tr(ctx, "servos.d.follow", { axis = axisName(ctx, d.axis) }))
    track(st, form.addChoiceField(line, nil, lists.follow, DETAIL.followGet, DETAIL.followSet), function()
      return valid(d.pos) and valid(d.neg) and valid(d.mpos) and valid(d.mneg) and stabilized()
    end)
    st.axisText = staticLine(ctx, axisValues(ctx, d))
  end

  -- The minus side is shown negative, as on the settings page (sim showed +67 % here and -67 % there).
  for _, part in ipairs({ { d.pos, "servos.d.prioPos", 1, "pos" }, { d.neg, "servos.d.prioNeg", -1, "neg" } }) do
    local def, sign, key = part[1], part[3], part[4]
    if def then
      line = form.addLine(tr(ctx, part[2]))
      local lo, hi = def.min or 0, def.max or 100
      if sign < 0 then lo, hi = -hi, -lo end
      local f = form.addNumberField(line, nil, lo, hi, DETAIL[key .. "Get"], DETAIL[key .. "Set"])
      if f then
        if f.suffix then f:suffix(" %") end
        if f.default and def.default then f:default(def.default * sign) end
        -- One write per confirmed value instead of one per rotary step.
        if f.enableInstantChange then f:enableInstantChange(false) end
      end
      track(st, f, function()
        return valid(def) and stabilized() and not following(ctx, st, d)
      end)
    end
  end

  -- Sized by their labels from the right edge: the {0} half cut "Richtung testen" on TWXLITE (sim pass 7).
  local p, W = ctx.profile, ctx.W
  local testText, closeText = tr(ctx, "servos.d.test"), tr(ctx, "servos.d.close")
  local closeW, testW = W:buttonW(closeText, p.touch), W:buttonW(testText, p.touch)
  local closeX = p.w - p.pad - closeW
  local slots
  line, slots = W:row("", { { x = math.max(p.pad, closeX - p.gap - testW), w = testW }, { x = closeX, w = closeW } })
  st.testBtn = form.addButton(line, slots[1], { text = testText, press = DETAIL.test })
  focusable.test = st.testBtn
  form.addButton(line, slots[2], { text = closeText, press = DETAIL.close })
  st.testText1 = staticLine(ctx, "")
  st.testText2 = staticLine(ctx, "")
  st.noteText = staticLine(ctx, "")
  st.testShownNow = nil
  return focusable
end

function M.build(ctx, st)
  st.unfollow = st.unfollow or {}
  st.tab = st.tab or "picture"
  st.tracked = {}
  st.statusShown = nil
  widgets.dropHandles(st)
  refreshPlan(ctx, st)
  if st.detail and not canDetail(ctx, st, st.detail) then st.detail = nil end
  local known = false
  for _, ch in ipairs(st.selList or {}) do
    if ch == st.sel then known = true end
  end
  -- The first selection needs the whole view: it is picked in a later wakeup, not inside the build (the build of the
  -- page with it took over 10000 instructions without a servo plan)
  if not known then st.sel, st.pickSel = nil, true end
  local focusable
  if st.detail then
    focusable = buildDetail(ctx, st)
  else
    focusable = buildOverview(ctx, st)
  end
  -- Rotary-only radios would otherwise land on the first field after every rebuild.
  local f = st.focusKey and focusable[st.focusKey]
  if f and f.focus then f:focus() end
  st.view = nil
  st.viewDirty = true
  st.justBuilt = true
end

-- The app puts this into the window title: model name on the overview, servo name in the detail view.
function M.title(ctx, st)
  refreshPlan(ctx, st)
  if st.detail and canDetail(ctx, st, st.detail) then
    return nameOf(ctx, st, st.detail, st.planRes and st.planRes.channels[st.detail])
  end
  local model = ctx.modelInfo and ctx.modelInfo() or nil
  return tr(ctx, "servos.title", { model = model and model.name or "" })
end

---------------------------------------------------------------------------------------------------------------------
-- Wakeup: register reads, header status, enable states, view model; dialogs and rebuilds only from here.

local function detailWakeup(ctx, st)
  local d = defsOf(ctx, st, st.detail)
  if not d then return end
  for _, t in ipairs(st.tracked) do
    local on = t.rule() and true or false
    if on ~= t.on then
      t.on = on
      if t.field.enable then t.field:enable(on) end
    end
  end
  local W = ctx.W
  if st.axisText and d.mpos then W:setText(st.axisText, axisValues(ctx, d)) end
  if st.testShown ~= st.testShownNow then
    st.testShownNow = st.testShown
    local a, b = "", ""
    if st.testShown then
      a = tr(ctx, "servos.d.test." .. tostring(d.axis))
      b = tr(ctx, "servos.d.expect." .. tostring(d.axis))
    end
    W:setText(st.testText1, a)
    W:setText(st.testText2, b)
  end
  local note = ""
  if read(ctx, d.stab) == 0 then
    note = tr(ctx, "servos.d.groupOff", { group = d.group })
  end
  W:setText(st.noteText, note)
end

local function closeDetail(ctx, st)
  st.detail = nil
  st.closeDetail = nil
  st.testShown = false
  st.focusKey = "details"
  ctx.rebuild()
end

-- Prepares the list texts and the picture for the geometry of the last paint (defined with paint below)
local prewarm

function M.wakeup(ctx, st)
  -- The app built the page in this same wakeup, the selection already computed the view once: the rest waits one
  -- call (both in one wakeup took over 12000 instructions, the user's rule is under 10000)
  if st.justBuilt then
    st.justBuilt = false
    return
  end
  if st.pickSel then
    st.pickSel = nil
    if not st.sel then st.sel = defaultSelection(ctx, st) end
    st.viewDirty = true
    invalidate(ctx)
    return
  end
  local t = now(ctx)
  if refreshPlan(ctx, st) then ctx.rebuild() end
  if st.detail then
    if st.closeDetail then
      closeDetail(ctx, st)
      return
    end
    showStatus(ctx, st, tr(ctx, "servos.st.ok"))
    detailWakeup(ctx, st)
    return
  end
  -- The first paint of a geometry only filled the background: texts and picture are prepared here, not in paint
  -- (that first paint took up to 16000 instructions), and not in a wakeup that computes the view
  if st.geoKey and st.warm ~= st.geoKey and st.view and not st.viewDirty then
    -- List texts in one wakeup, the picture in the next (both in one took up to 9900 at M)
    if st.warmList ~= st.geoKey then
      prewarm(ctx, st, "list")
      st.warmList = st.geoKey
    else
      prewarm(ctx, st, "pic")
      st.warm = st.geoKey
      invalidate(ctx)
    end
    return
  end
  local rev = ctx.regs and ctx.regs.rev
  local gainDue = st.lastGain == nil or t - st.lastGain >= GAIN_EVERY
  if st.viewDirty or rev ~= st.viewRev or gainDue or not st.view then
    st.viewDirty = false
    st.viewRev = rev
    if gainDue then st.lastGain = t end
    local v = computeView(ctx, st)
    if not st.view or v.sig ~= st.view.sig then invalidate(ctx) end
    st.view = v
  end
  showStatus(ctx, st, st.view.summary)
  local on = canDetail(ctx, st, st.sel)
  if on ~= st.detailsOn and st.detailsBtn then
    st.detailsOn = on
    if st.detailsBtn.enable then st.detailsBtn:enable(on) end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Paint (overview only): picture with badges and chips, channel list, legend.

local function geometry(ctx)
  local w, h = lcd.getWindowSize()
  local p = ctx.profile or {}
  local size = sizeOf(ctx)
  local top = form.height() + (p.gap or 0)
  if top > h then top = h end
  local g = { size = size, w = w, h = h, top = top }
  local areaH = h - top
  if size == "S" then
    g.pic = { x = 0, y = top, w = w, h = areaH }
    g.list = { x = 0, y = top, w = w, h = areaH }
  else
    local listW = math.floor(w * 0.4)
    g.pic = { x = 0, y = top, w = w - listW, h = areaH }
    g.list = { x = w - listW, y = top, w = listW, h = areaH }
  end
  return g
end

local function ringColor(ctx, status)
  local pal = palette(ctx)
  if status == "stab" then return pal.ringStab or 0xFFB638 end
  if status == "warn" then return pal.ringWarn or 0xF0A030 end
  return pal.ringAux or 0x6B7480
end

local function drawBadge(ctx, x, y, r, ch, status, selected)
  local pal = palette(ctx)
  if selected then
    lcd.color(rgb(pal.selected or 0xFFFFFF))
    lcd.drawFilledCircle(x, y, r + 2)
  end
  lcd.color(rgb(ringColor(ctx, status)))
  lcd.drawFilledCircle(x, y, r)
  lcd.color(rgb(pal.badgeFill or 0x15181D))
  lcd.drawFilledCircle(x, y, r - 2)
  local p = ctx.profile or {}
  if p.fonts and p.fonts.badge then setFont(p.fonts.badge) end
  local txt = tostring(ch)
  local _, th = lcd.getTextSize(txt)
  lcd.color(rgb(pal.badgeText or 0xFFFFFF))
  lcd.drawText(x, y - math.floor((th or 0) / 2), txt, CENTERED)
end

local function drawChips(ctx, st, list, box, layoutInfo)
  if #list == 0 then return end
  local pal, mode = palette(ctx)
  local p = ctx.profile or {}
  local size = sizeOf(ctx)
  local cw, chh = CHIP[size][1], CHIP[size][2]
  local r = math.min(p.badgeR or 9, math.floor(chh / 2) - 3)
  -- Chips grow to their longest name ("ELE2 fr.." at the fixed width), up to a strip at the picture's edge
  if p.fonts and p.fonts.small then setFont(p.fonts.small) end
  local cap = math.max(cw, math.floor(box.w * 0.3))
  for _, b in ipairs(list) do
    local row = rowOf(st, b.ch)
    cw = math.min(cap, math.max(cw, measure(row and row.name or ("CH" .. b.ch)) + 2 * r + 12))
  end
  local gap = 4
  local y0 = box.y + gap
  local wing = layoutInfo and layoutInfo.parts and layoutInfo.parts[1]
  if wing and #layoutInfo.parts > 1 then y0 = wing.y + wing.h + gap end
  local cols = { box.x + gap, box.x + box.w - cw - gap }
  local col, y = 1, y0
  for _, b in ipairs(list) do
    if y + chh > box.y + box.h then
      col = col + 1
      y = y0
    end
    if col > #cols or y + chh > box.y + box.h then break end
    local x = cols[col]
    local warn = b.status == "warn"
    lcd.color(rgb(warn and WARN_BG[mode] or pal.card or 0x171A1F))
    lcd.drawFilledRectangle(x, y, cw, chh)
    lcd.color(rgb(warn and (pal.warn or 0xF0A030) or (pal.line or 0x2A2F37)))
    lcd.drawRectangle(x, y, cw, chh)
    local cx, cy = x + r + 4, y + math.floor(chh / 2)
    drawBadge(ctx, cx, cy, r, b.ch, b.status, b.ch == st.sel)
    if p.fonts and p.fonts.small then setFont(p.fonts.small) end
    local row = rowOf(st, b.ch)
    local name = fit(row and row.name or ("CH" .. b.ch), cw - (2 * r + 12))
    local _, th = lcd.getTextSize(name)
    lcd.color(rgb(warn and (pal.warn or 0xF0A030) or (pal.text or 0xE6E9ED)))
    lcd.drawText(cx + r + 4, cy - math.floor((th or 0) / 2), name)
    st.hitChips[#st.hitChips + 1] = { x = x, y = y, w = cw, h = chh, ch = b.ch }
    y = y + chh + gap
  end
end

local function drawLegend(ctx, box)
  local pal = palette(ctx)
  local p = ctx.profile or {}
  if p.fonts and p.fonts.small then setFont(p.fonts.small) end
  local items = { { "stab", "servos.legend.stab" }, { "aux", "servos.legend.aux" }, { "warn", "servos.legend.warn" } }
  local x = box.x + 8
  local cy = box.y + math.floor(box.h / 2)
  for _, it in ipairs(items) do
    local text = tr(ctx, it[2])
    local tw, th = lcd.getTextSize(text)
    if x + 14 + tw > box.x + box.w - 4 then break end
    lcd.color(rgb(ringColor(ctx, it[1])))
    lcd.drawFilledCircle(x + 5, cy, 5)
    lcd.color(rgb(pal.text2 or 0x9AA4B2))
    lcd.drawText(x + 14, cy - math.floor((th or 0) / 2), text)
    x = x + 14 + tw + 14
  end
end

-- Wrapped and centred as a block: one line cut "Start the wiz.." on X20S.
local function drawMessage(ctx, st, box, text)
  local pal = palette(ctx)
  local p = ctx.profile or {}
  if p.fonts and p.fonts.label then setFont(p.fonts.label) end
  lcd.color(rgb(pal.text2 or 0x9AA4B2))
  local _, th = lcd.getTextSize("A")
  th = th or 0
  local key = tostring(curFont) .. "|" .. (box.w - 16) .. "|" .. text
  if not (st.msgLines and st.msgLines.key == key) then
    st.msgLines = { key = key, list = textLib.wrap(text, box.w - 16, measure) }
  end
  local lines = st.msgLines.list
  local y = box.y + math.floor((box.h - #lines * th) / 2)
  for _, s in ipairs(lines) do
    lcd.drawText(box.x + 8, y, s)
    y = y + th
  end
end

local function drawPicture(ctx, st, v, box)
  st.hitChips = {}
  st.picDrawn = false
  st.missing = {}
  local legendH = LEGEND_H[sizeOf(ctx)] or 0
  local pb = { x = box.x, y = box.y, w = box.w, h = box.h - legendH }
  if not v.image then
    drawMessage(ctx, st, pb, tr(ctx, "servos.noPlan"))
    return
  end
  for _, b in ipairs(v.badges) do b.selected = b.ch == st.sel end
  local info, missing = ctx.plane:draw(v.image, pb.x, pb.y, v.badges, pb.w, pb.h)
  st.picDrawn = info ~= nil
  st.missing = missing or {}
  drawChips(ctx, st, st.missing, pb, info)
  if legendH > 0 then drawLegend(ctx, { x = box.x, y = box.y + box.h - legendH, w = box.w, h = legendH }) end
end

-- Fitted texts of a list row, kept by content and room: computeView makes new rows every half second while the texts
-- stay, and fitting them in every paint cost over 2000 instructions at L (user rule 30.11.2026: under 10000).
-- The small font must be set.
M.ROW_FIT_MAX = 64
local function rowTexts(st, r, room)
  local key = (r.name or "") .. "\0" .. (r.text or "") .. "\0" .. room
  local cache = st.rowFit
  local c = cache and cache[key]
  if c then return c end
  local needName, needDir = measure(r.name or ""), measure(r.text or "")
  -- The status (a warning like "soll AUX sein") keeps its full width; the name, also in the selector, gives way
  local dirW = needDir
  if needName + dirW > room then
    dirW = math.min(dirW, room - math.min(needName, math.floor(room * 0.35)))
  end
  local dirText = fit(r.text or "", dirW)
  local dw, dh = lcd.getTextSize(dirText)
  c = { dir = dirText, dw = dw, dh = dh, name = fit(r.name or "", room - dw) }
  if not cache or (st.rowFitN or 0) >= M.ROW_FIT_MAX then
    cache = {}
    st.rowFit, st.rowFitN = cache, 0
  end
  cache[key] = c
  st.rowFitN = st.rowFitN + 1
  return c
end

local function drawList(ctx, st, v, box)
  st.hitRows = {}
  local pal, mode = palette(ctx)
  local p = ctx.profile or {}
  local rowH = ROW_H[sizeOf(ctx)] or 28
  local pad = 6
  lcd.color(rgb(pal.card or 0x171A1F))
  lcd.drawFilledRectangle(box.x, box.y, box.w, box.h)
  if p.fonts and p.fonts.small then setFont(p.fonts.small) end
  local _, sh = lcd.getTextSize("CH")
  lcd.color(rgb(v.warnCount > 0 and (pal.warn or 0xF0A030) or (pal.text2 or 0x9AA4B2)))
  lcd.drawText(box.x + pad, box.y + math.floor((rowH - sh) / 2), fit(v.summary, box.w - 2 * pad))
  lcd.color(rgb(pal.line or 0x2A2F37))
  lcd.drawFilledRectangle(box.x, box.y + rowH - 1, box.w, 1)
  local footH = #v.free > 0 and rowH or 0
  local n = math.max(0, math.floor((box.h - rowH - footH) / rowH))
  local _, selIdx = rowOf(st, st.sel)
  local first = st.listFirst or 1
  if selIdx and not st.listSwiped then
    if selIdx < first then first = selIdx end
    if selIdx > first + n - 1 then first = selIdx - n + 1 end
  end
  first = math.max(1, math.min(first, #v.rows - n + 1))
  st.listFirst = first
  st.listBox = { x = box.x, y = box.y, w = box.w, h = box.h, rowH = rowH, maxFirst = math.max(1, #v.rows - n + 1) }
  local chW = (lcd.getTextSize("CH00")) + 6
  local room = box.w - pad - 20 - chW - 6
  for i = first, math.min(#v.rows, first + n - 1) do
    local r = v.rows[i]
    local y = box.y + rowH + (i - first) * rowH
    local sel = r.ch == st.sel
    local bg = pal.card or 0x171A1F
    if sel then bg = pal.cardSel or pal.card elseif r.status == "warn" then bg = WARN_BG[mode] end
    lcd.color(rgb(bg))
    lcd.drawFilledRectangle(box.x, y, box.w, rowH - 1)
    if sel or r.status == "warn" then
      lcd.color(rgb(sel and (pal.accent or 0xFFB638) or (pal.warn or 0xF0A030)))
      lcd.drawFilledRectangle(box.x, y, 3, rowH - 1)
    end
    local cy = y + math.floor(rowH / 2)
    lcd.color(rgb(ringColor(ctx, r.status)))
    lcd.drawFilledCircle(box.x + 12, cy, 4)
    local c = rowTexts(st, r, room)
    local dirColor = pal.text2 or 0x9AA4B2
    if r.status == "warn" then dirColor = pal.warn or 0xF0A030 elseif r.reversed then dirColor = pal.text or 0xE6E9ED end
    lcd.color(rgb(dirColor))
    lcd.drawText(box.x + box.w - pad, cy - math.floor(c.dh / 2), c.dir, RIGHT)
    lcd.color(rgb(pal.text or 0xE6E9ED))
    local ty = cy - math.floor(sh / 2)
    lcd.drawText(box.x + 20, ty, "CH" .. r.ch)
    lcd.drawText(box.x + 20 + chW, ty, c.name)
    if not r.info then
      st.hitRows[#st.hitRows + 1] = { x = box.x, y = y, w = box.w, h = rowH, ch = r.ch }
    end
  end
  if footH > 0 then
    local parts = {}
    for _, ch in ipairs(v.free) do parts[#parts + 1] = "CH" .. ch end
    local text = tr(ctx, "servos.freeAux", { channels = table.concat(parts, ", ") })
    lcd.color(rgb(pal.text2 or 0x9AA4B2))
    lcd.drawText(box.x + pad, box.y + box.h - footH + math.floor((rowH - sh) / 2), fit(text, box.w - 2 * pad))
  end
end

prewarm = function(ctx, st, part)
  local g, v = st.geo, st.view
  if part == "list" then
    local p = ctx.profile or {}
    if p.fonts and p.fonts.small then setFont(p.fonts.small) end
    local chW = (lcd.getTextSize("CH00")) + 6
    local room = g.list.w - 6 - 20 - chW - 6
    for _, r in ipairs(v.rows) do rowTexts(st, r, room) end
  elseif v.image and ctx.plane and ctx.plane.prepare then
    local legendH = LEGEND_H[sizeOf(ctx)] or 0
    ctx.plane:prepare(v.image, g.pic.x, g.pic.y, g.pic.w, g.pic.h - legendH)
  end
end

function M.paint(ctx, st)
  if st.detail or not st.view then return end
  local g = geometry(ctx)
  if g.h - g.top < 20 then return end
  local pal = palette(ctx)
  lcd.color(rgb(pal.bg or 0x0E1013))
  lcd.drawFilledRectangle(0, g.top, g.w, g.h - g.top)
  -- A new geometry: the next wakeup prepares the drawing (prewarm), this paint shows the background only
  local gk = g.w .. "x" .. g.h .. "+" .. g.top
  if st.warm ~= gk then
    st.geo, st.geoKey = g, gk
    return
  end
  local v = st.view
  if g.size == "S" then
    if st.tab == "list" then
      st.picDrawn, st.hitChips = false, {}
      drawList(ctx, st, v, g.list)
    else
      st.hitRows, st.listBox = {}, nil
      drawPicture(ctx, st, v, g.pic)
    end
  else
    drawPicture(ctx, st, v, g.pic)
    drawList(ctx, st, v, g.list)
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Touch selects a badge, chip or list row; EXIT closes the detail view before the page.

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function hitTest(ctx, st, x, y)
  if st.picDrawn then
    local ch = ctx.plane:hit(x, y)
    if ch then return ch end
  end
  for _, r in ipairs(st.hitChips or {}) do
    if inside(r, x, y) then return r.ch end
  end
  for _, r in ipairs(st.hitRows or {}) do
    if inside(r, x, y) then return r.ch end
  end
  return nil
end

-- Moves the list by whole rows under a dragging finger (TWXLITE: CH10/CH11 were reachable only by the selector).
function M.swipeList(ctx, st, dy)
  local box, t = st.listBox, st.touch
  if not (box and t) then return end
  t.acc = t.acc + dy
  local rows = t.acc >= 0 and t.acc // box.rowH or -((-t.acc) // box.rowH)
  if rows == 0 then return end
  t.acc = t.acc - rows * box.rowH
  local first = math.max(1, math.min(box.maxFirst, (st.listFirst or 1) - rows))
  if first == st.listFirst then return end
  st.listFirst = first
  st.listSwiped = true
  invalidate(ctx)
end

function M.event(ctx, st, category, value, x, y)
  if st.detail then
    if category == EVT_KEY and value ~= nil and (value == KEY_EXIT_BREAK or value == KEY_RTN_BREAK) then
      st.closeDetail = true
      return true
    end
    return nil
  end
  if category ~= EVT_TOUCH then return nil end
  -- A swipe ends with TOUCH_END under the finger; only a tap that stayed in place selects (sim).
  local slop = math.floor(((ctx.profile or {}).touch or 40) / 2)
  local function far(t)
    return t.x ~= nil and x ~= nil and (math.abs(x - t.x) > slop or math.abs(y - t.y) > slop)
  end
  if value == TOUCH_START then
    local box = st.listBox
    st.touch = { x = x, y = y, moved = false, lastY = y, acc = 0, list = box and x and y and inside(box, x, y) }
    return nil
  end
  if value == TOUCH_MOVE then
    local t = st.touch
    if not t then return nil end
    if far(t) then t.moved = true end
    if t.list and y and t.lastY and st.listBox then
      M.swipeList(ctx, st, y - t.lastY)
      t.lastY = y
      return true
    end
    return nil
  end
  if value == TOUCH_END and x and y then
    local t = st.touch
    st.touch = nil
    if t and (t.moved or far(t)) then return nil end
    local ch = hitTest(ctx, st, x, y)
    if ch then
      pick(ctx, st, ch)
      return true
    end
  end
  return nil
end

function M.leave(ctx, st)
  if ctx.plane and ctx.plane.free then ctx.plane:free() end
  st.picDrawn = false
  widgets.dropHandles(st)
end

return M
