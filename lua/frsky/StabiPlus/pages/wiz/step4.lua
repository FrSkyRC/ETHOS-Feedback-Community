-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard direction test (5th step): per servo, one axis per screen; "Falsch" flips that servo's correction direction.
local kit = use("pages/wiz/stepkit.lua")
local widgets = use("ui/widgets.lua")
local common = use("pages/wiz/common.lua")
local textLib = use("ui/text.lua")

-- The frame's "Ueberspringen" is the explicit way to leave the test unfinished; it asks first (skipConfirm).
local M = { titleKey = "wizb.s4.title", skippable = true, skipConfirm = "wizb.s4.skipWarn", id = "dir" }

local REVERSED = 0xFF
local AUX = 1
local DONE = { ok = true }
-- Form lines above the rows (frame navigation, axis line); the header is the window title and takes no line
local FIXED_LINES = 2
-- Row heights kept free below the form for the five hint lines and the drawing
local PAINT_ROWS = 2

local function rollExpect(role)
  if role:find("_l", 1, true) then return "up" end
  if role:find("_r", 1, true) then return "down" end
  return "rightDown"
end

-- As many rows per screen as leave room for the hints and drawing below form.height() (3 on X20, 2 on X14/TWXLITE).
function M.rowsPerPage(ctx)
  local p = ctx.profile or {}
  local rowH = p.rowH or 40
  local n = math.floor((p.h or 0) / rowH) - FIXED_LINES - PAINT_ROWS
  return math.max(2, math.min(4, n))
end

-- Pages of rows from the plan; mixed wings get one row per axis on the input's direction bit (receiver mixes).
function M.pages(ctx, st)
  local p = kit.plan(ctx, st)
  if not p then return {} end
  local tr = ctx.tr
  local byAxis = { roll = {}, pitch = {}, yaw = {}, bench = {} }
  local function add(axis, row)
    row.axis = axis
    row.id = axis .. "." .. table.concat(row.chs, "+")
    local parts = {}
    for _, ch in ipairs(row.chs) do parts[#parts + 1] = "CH" .. ch end
    row.label = table.concat(parts, "+")
    local list = byAxis[axis]
    list[#list + 1] = row
  end
  local chs = p.channels or {}
  if p.wingType == 1 then
    local name = tr("wizb.s4.mixed.elevon")
    add("roll", { chs = { 1, 2 }, key = "g1.ch1.dir", kind = "dir", name = name, expect = "rightDown" })
    add("pitch", { chs = { 1, 2 }, key = "g1.ch2.dir", kind = "dir", name = name, expect = "up" })
  end
  if p.wingType == 2 then
    local name = tr("wizb.s4.mixed.vtail")
    add("pitch", { chs = { 2, 4 }, key = "g1.ch2.dir", kind = "dir", name = name, expect = "up" })
    add("yaw", { chs = { 2, 4 }, key = "g1.ch4.dir", kind = "dir", name = name, expect = "left" })
  end
  for ch = 1, 24 do
    local c = chs[ch]
    if c and c.group then
      local g = c.group
      if c.stab and c.func == "ail" then
        add("roll", { chs = { ch }, key = "g" .. g .. ".ch" .. ch .. ".dir", kind = "dir",
          name = kit.shortName(tr, c), expect = rollExpect(c.role or "") })
      elseif c.stab and c.func == "ele" then
        add("pitch", { chs = { ch }, key = "g" .. g .. ".ch" .. ch .. ".dir", kind = "dir",
          name = kit.shortName(tr, c), expect = "up" })
      elseif c.stab and c.func == "rud" then
        add("yaw", { chs = { ch }, key = "g" .. g .. ".ch" .. ch .. ".dir", kind = "dir",
          name = kit.shortName(tr, c), expect = "left" })
      elseif c.aux and c.func ~= "free" then
        -- A flap or extra on an AUX stabilizer input must not follow the gyro: only a bench test proves it
        add("bench", { chs = { ch }, key = "g" .. g .. ".ch" .. ch .. ".fn", kind = "aux",
          name = kit.shortName(tr, c), expect = "still" })
      end
    end
  end
  local pages = {}
  local per = M.rowsPerPage(ctx)
  for _, axis in ipairs({ "roll", "pitch", "yaw", "bench" }) do
    local list = byAxis[axis]
    local parts = math.ceil(#list / per)
    -- Even split (4 ailerons on 3-row screens: 2 + 2, not 3 + 1)
    local size = parts > 0 and math.ceil(#list / parts) or per
    -- Both V-tail halves yaw together: a single "rudder left" would send the pilot looking for a rudder
    local goal = (axis == "yaw" and p.wingType == 2) and "yawV" or axis
    for part = 1, parts do
      local rows = {}
      for i = (part - 1) * size + 1, math.min(#list, part * size) do rows[#rows + 1] = list[i] end
      pages[#pages + 1] = { axis = axis, goal = goal, rows = rows, part = part, parts = parts }
    end
  end
  return pages
end

local function allRows(s)
  local list = {}
  for _, pg in ipairs(s.pages or {}) do
    for _, r in ipairs(pg.rows) do list[#list + 1] = r end
  end
  return list
end

local function res(s, row)
  return s.res[row.id] or "open"
end

local function statusText(tr, row, state)
  if state == "open" then return tr("wizb.s4.expect." .. row.expect) end
  if state == "recheck" or state == "writing" then return tr("wizb.s4.st." .. state .. "." .. row.kind) end
  return tr("wizb.s4.st." .. state)
end

local function summary(tr, s, pg, done)
  local n = #pg.rows
  if done == nil then
    done = 0
    for _, r in ipairs(pg.rows) do
      if DONE[res(s, r)] then done = done + 1 end
    end
  end
  return tr("wizb.s4.summary", { page = s.page .. "/" .. #s.pages, done = done, n = n })
end

-- Every status a row of this page can show; the status column must hold the widest one, whatever the answer.
local function statusTexts(tr, pg)
  local list, seen = {}, {}
  local function add(text)
    if not seen[text] then
      seen[text] = true
      list[#list + 1] = text
    end
  end
  for _, row in ipairs(pg.rows) do
    for _, state in ipairs({ "open", "ok", "reading", "writing", "recheck", "error" }) do
      add(statusText(tr, row, state))
    end
  end
  return list
end

local function widest(texts)
  local w = 0
  for _, text in ipairs(texts) do w = math.max(w, common.textW(text)) end
  return w
end

-- Name | status | Stimmt | Falsch (header: axis | summary | < | >) in explicit columns: in the {0} value half the
-- status was cut on every radio. The status and summary keep their full width, only a long name is shortened.
function M.columns(ctx, need)
  local p = ctx.profile
  local wrongX = p.w - p.pad - need.btnW
  local okX = wrongX - p.gap - need.btnW
  local nextX = p.w - p.pad - need.arrowW
  local prevX = nextX - p.gap - need.arrowW
  local nameW = math.min(need.name, okX - 2 * p.gap - need.status - p.pad,
    prevX - 2 * p.gap - need.summary - p.pad)
  nameW = math.max(0, nameW)
  local x = p.pad + nameW + p.gap
  return {
    row = { { x = p.pad, w = nameW }, { x = x, w = okX - p.gap - x }, { x = okX, w = need.btnW },
      { x = wrongX, w = need.btnW } },
    head = { { x = p.pad, w = nameW }, { x = x, w = prevX - p.gap - x }, { x = prevX, w = need.arrowW },
      { x = nextX, w = need.arrowW } },
  }
end

-- The pager only asks: the wakeup measures the new page, the rebuild follows one wakeup later (instruction limit).
local function goPage(ctx, st, d)
  local s = kit.state(st, "s4")
  local cur = s.nextPage or s.page or 1
  local page = math.max(1, math.min(#s.pages, cur + d))
  if page == cur then return end
  s.nextPage = page
end

function M.title(ctx, st)
  return ctx.tr("wizb.s4.title")
end

-- Answers belong to one servo plan; a changed plan in step 3 needs a fresh test.
local function sync(ctx, st, s)
  s.pages = M.pages(ctx, st)
  if s.planRev ~= st.planRev then
    s.planRev = st.planRev
    s.res, s.flipReq, s.page = {}, {}, 1
  end
  s.res = s.res or {}
  s.flipReq = s.flipReq or {}
  s.flips = s.flips or {}
  s.page = math.max(1, math.min(#s.pages, s.page or 1))
end

-- Everything the measured columns depend on besides profile and language.
local function pageKey(s, pg)
  local parts = { pg.axis, pg.part, pg.parts, s.page, #s.pages }
  for _, row in ipairs(pg.rows) do
    parts[#parts + 1] = row.id .. "=" .. row.name .. ":" .. row.expect .. ":" .. row.kind
  end
  return table.concat(parts, "|")
end

-- Measured columns and shown names of one page, kept until the page changes, so a rebuild never measures.
local function layout(ctx, s, pg)
  local key = pageKey(s, pg)
  local L = s.lay
  if L and L.key == key and L.profile == ctx.profile and L.tr == ctx.tr then return L end
  local tr = ctx.tr
  local label = tr("wizb.s4.axis." .. pg.axis)
  if pg.parts > 1 then label = label .. " " .. pg.part .. "/" .. pg.parts end
  local okText, wrongText = tr("wizb.s4.ok"), tr("wizb.s4.wrong")
  local names = { label }
  for i, row in ipairs(pg.rows) do names[i + 1] = row.label .. " " .. row.name end
  local need = { name = widest(names), status = widest(statusTexts(tr, pg)),
    summary = common.textW(summary(tr, s, pg, #pg.rows)), arrowW = kit.buttonW(ctx, "<<"),
    btnW = math.max(kit.buttonW(ctx, okText), kit.buttonW(ctx, wrongText)) }
  local cols = M.columns(ctx, need)
  local nameW = cols.row[1].w
  -- Last resort for a name the status left no room for; the status itself is never shortened
  local shown = {}
  for i, text in ipairs(names) do
    shown[i] = need.name <= nameW and text or textLib.fit(textLib.clean(text), nameW, common.textW)
  end
  L = { key = key, profile = ctx.profile, tr = tr, cols = cols, names = shown, okText = okText, wrongText = wrongText }
  s.lay = L
  return L
end

-- Measures the screen the next rebuild shows; the frame runs it in a wakeup of its own before that rebuild.
function M.prepare(ctx, st)
  local s = kit.state(st, "s4")
  if s.nextPage then s.page, s.nextPage = s.nextPage, nil end
  sync(ctx, st, s)
  local pg = s.pages[s.page]
  if pg then layout(ctx, s, pg) end
end

-- Ethos keeps every callback for good: these module-level functions reach the step only through a slot's handle.
local function pagePress(h, d)
  if not h.s then return end
  h.s.focusKey = d < 0 and "prev" or "next"
  goPage(h.ctx, h.st, d)
end

-- Without an active stabilizer nothing moves, so an answer then would only be a guess (or flip a correct servo).
local function okPress(h, i)
  local s, row = h.s, h[i]
  if not (s and row and s.active) then return end
  s.focusKey = "ok" .. i
  local cur = res(s, row)
  -- After a failed write the direction is unchanged: "Stimmt" would confirm a flip that never happened.
  if cur == "writing" or cur == "reading" or cur == "error" then return end
  -- A second tap on the chosen answer clears it again (as in the design)
  s.res[row.id] = cur == "ok" and "open" or "ok"
  -- The last answer hands the wheel to Weiter; with ">" disabled it went on to Ueberspringen
  if cur ~= "ok" and M.canNext(h.ctx, h.st) then h.st.focusNextReq = true end
end

local function wrongPress(h, i)
  local s, row = h.s, h[i]
  if not (s and row and s.active) then return end
  s.focusKey = "wrong" .. i
  local cur = res(s, row)
  if cur == "writing" or cur == "reading" then return end
  s.flipReq[row.id] = true
  if s.flipAt then s.flipAt[row.id] = nil end
  s.res[row.id] = "reading"
end

function M.build(ctx, st, W)
  local tr = ctx.tr
  local s = kit.state(st, "s4")
  sync(ctx, st, s)
  s.fields = { rows = {} }
  s.cache = {}
  if #s.pages == 0 then
    form.addLine(tr("wizb.s4.none"))
    return 1
  end
  local pg = s.pages[s.page]
  local L = layout(ctx, s, pg)
  local cols, okText, wrongText = L.cols, L.okText, L.wrongText
  W = W or ctx.W
  local line, slots = W:row("", cols.head)
  s.fields.axis = form.addStaticText(line, slots[1], L.names[1])
  s.fields.summary = form.addStaticText(line, slots[2], summary(tr, s, pg))
  local h = widgets.handle(st, { ctx = ctx, st = st, s = s })
  s.fields.prev = kit.button(line, slots[3], "<", kit.slot("wiz.s4.prev", h, pagePress, -1))
  s.fields.next = kit.button(line, slots[4], ">", kit.slot("wiz.s4.next", h, pagePress, 1))
  kit.setEnabled(s.fields.prev, s.cache, "prev", s.page > 1)
  kit.setEnabled(s.fields.next, s.cache, "next", s.page < #s.pages)
  for i, row in ipairs(pg.rows) do
    local l, sl = W:row("", cols.row)
    local f = {}
    f.name = form.addStaticText(l, sl[1], L.names[i + 1])
    f.status = form.addStaticText(l, sl[2], statusText(tr, row, res(s, row)))
    h[i] = row
    f.ok = kit.button(l, sl[3], okText, kit.slot("wiz.s4.ok" .. i, h, okPress, i))
    f.wrong = kit.button(l, sl[4], wrongText, kit.slot("wiz.s4.wrong" .. i, h, wrongPress, i))
    kit.setEnabled(f.ok, s.cache, "ok" .. i, s.active)
    kit.setEnabled(f.wrong, s.cache, "wrong" .. i, s.active)
    s.fields.rows[i] = f
  end
  local key = s.focusKey or ""
  -- The wheel stays on the pressed arrow (X14: a second ">" took two steps); once it is disabled, the first open row
  local target = ({ prev = s.page > 1 and s.fields.prev, next = s.page < #s.pages and s.fields.next })[key] or nil
  local ri = tonumber(key:match("%d+$"))
  if s.active then
    if ri and s.fields.rows[ri] then target = s.fields.rows[ri][key:match("^%a+")] end
    if not target then
      for i, row in ipairs(pg.rows) do
        if not target and not DONE[res(s, row)] then target = s.fields.rows[i].ok end
      end
    end
    target = target or (s.fields.rows[1] and s.fields.rows[1].ok)
  elseif not target then
    -- Disabled rows must never hold the wheel; Ueberspringen only asks, so it is the harmless fallback
    target = (s.page < #s.pages and s.fields.next) or (s.page > 1 and s.fields.prev) or (st.wiz and st.wiz.btnSkip)
  end
  kit.focus(st, target)
  return 1 + #pg.rows
end

local function findRow(s, id)
  for _, r in ipairs(allRows(s)) do
    if r.id == id then return r end
  end
  return nil
end

-- Writes happen here (not in the press handler) so a flip waits until the current value was read.
M.FLIP_WAIT_S = 5
local function processFlips(ctx, s)
  local now = ctx.clock and ctx.clock() or 0
  s.flipAt = s.flipAt or {}
  for id in pairs(s.flipReq) do
    local row = findRow(s, id)
    local def = row and kit.def(ctx, row.key)
    s.flipAt[id] = s.flipAt[id] or now
    if not def then
      s.flipReq[id] = nil
      s.res[id] = "error"
    elseif now - s.flipAt[id] > M.FLIP_WAIT_S then
      -- No value within the wait (receiver gone): the request is dropped, so it can never write minutes later.
      s.flipReq[id], s.flipAt[id] = nil, nil
      s.res[id] = "error"
    else
      local v = widgets.read(ctx.regs, def)
      if v ~= nil then
        s.flipReq[id], s.flipAt[id] = nil, nil
        s.res[id] = "writing"
        local target = AUX
        if row.kind == "dir" then target = (v == 0) and REVERSED or 0 end
        local queued = ctx.engine:set(def, target, function(ok)
          if ok then
            s.res[id] = "recheck"
            if row.kind == "dir" then s.flips[id] = (s.flips[id] or 0) + 1 end
          else
            s.res[id] = "error"
          end
        end)
        if queued == false then s.res[id] = "error" end
      end
    end
  end
end

-- Every hint the mode line can show, so the layout keeps room for the widest one.
M.HINTS = { { "level", true }, { "stab", true }, { "off", false } }

-- Mode line text and icon: which mode is set and whether the receiver corrects at all (mode and CH13 gain).
function M.modeHint(tr, mode, active)
  if not active then return tr("wizb.s4.inactive"), "warn" end
  if mode == "level" then return tr("wizb.s4.mode.level"), "ok" end
  return tr("wizb.s4.mode.other", { mode = tr("wizb.mode." .. tostring(mode)) }), "warn"
end

local function hintKey(a, pg)
  return table.concat({ pg and (pg.axis .. ":" .. pg.goal) or "-", a.x, a.y, a.w, a.h }, ",")
end

-- Hints wrap ("Auto-Level.." cut on X14), full width below the drawing, which shrinks until all fit; own wakeup.
local function hintLayout(ctx, a, pg)
  local tr = ctx.tr
  kit.font(ctx, "small")
  local lh = kit.lineH()
  local icon = math.max(8, lh - 4)
  local motor, goal = kit.words(tr(kit.MOTOR_KEY))
  -- Room for the widest mode line, so a flipped switch never moves the drawing or the lines below
  local widest, widestW = "", -1
  for _, m in ipairs(M.HINTS) do
    local text = textLib.clean((M.modeHint(tr, m[1], m[2])))
    local w = lcd.getTextSize(text)
    if w > widestW then widest, widestW = text, w end
  end
  local mode = kit.words(widest)
  if pg then
    -- Tips (check in Auto-Level, turn the nose quickly) are in docs/ANLEITUNG.md
    goal = kit.words(tr("wizb.s4.goal." .. pg.goal))
  end
  kit.font(ctx, "label")
  local lhL = kit.lineH()
  local todo = pg and kit.words(tr("wizb.s4.do." .. pg.axis))
  -- A paragraph's lines at y run beside the drawing or, below it, over the full width
  local function widths(y, h, dw, dh)
    return function(k)
      if dw == 0 or y + (k - 1) * h >= a.y + dh + 4 then return a.w end
      return a.w - dw - 8
    end
  end
  -- Lines (build) or only heights for a drawing dw wide; lines below keep their place whatever the mode text
  local function place(dw, build)
    local dh = dw > 0 and math.min(a.h, math.floor(dw * 130 / 220)) or 0
    local side = (dw > 0 and a.w - dw - 8 or a.w) - icon - 4
    local out = { dw = dw, dh = dh, textW = side + icon + 4 }
    local nMotor, nMode = kit.countLines(motor, side), kit.countLines(mode, side)
    out.modeH = nMode * lh
    local y = a.y + (nMotor * lh) + out.modeH
    out.todoY = y - a.y + 2
    if build then
      kit.font(ctx, "small")
      out.motor = kit.breakLines(motor, side)
    end
    if pg then
      y = y + 2
      if build then
        kit.font(ctx, "label")
        out.todo = kit.breakLines(todo, widths(y, lhL, dw, dh))
        y = y + #out.todo * lhL
        kit.font(ctx, "small")
        out.goal = kit.breakLines(goal, widths(y, lh, dw, dh))
        y = y + #out.goal * lh
      else
        y = y + kit.countLines(todo, widths(y, lhL, dw, dh)) * lhL
        y = y + kit.countLines(goal, widths(y, lh, dw, dh)) * lh
      end
    end
    out.h = y - a.y
    return out
  end
  local dw = 0
  if pg and a.h >= 36 then
    dw = math.max(0, math.min(math.floor(a.w * 0.42), math.floor(a.h * 220 / 130)))
    local minDw, stepW = math.floor(a.w * 0.2), math.max(4, math.floor(a.w / 20))
    while dw > minDw and place(dw).h > a.h do dw = math.max(minDw, dw - stepW) end
    -- A drawing that leaves the hints no room is dropped, unless even that does not help
    if place(dw).h > a.h and place(0).h <= a.h then dw = 0 end
  end
  local H = place(dw, true)
  H.icon = icon
  if dw > 0 then H.box = { math.floor(a.x + a.w - dw), math.floor(a.y), dw, H.dh } end
  return H
end

-- The stored plan record, or nil: without a plan there is nothing the dirTested flag could describe.
local function loadRecord(ctx)
  local lib, fs = ctx.store, ctx.fs
  if not (lib and fs and ctx.modelInfo) then return nil end
  local ok, rec = pcall(lib.load, fs, common.modelPath(ctx))
  if ok and type(rec) == "table" and type(rec.plan) == "table" then return rec end
  return nil
end

-- After the record holds the flag: a reset of the wizard then also puts the record from before the wizard back, and
-- home and model check read ctx.planState (a reload would solve the plan again, the flag is all that changed).
local function recordWritten(ctx, st, tested, ok)
  if not ok then return end
  if st.wiz then st.wiz.planSaved = true end
  if type(ctx.planState) == "table" then ctx.planState.dirTested = tested end
end

-- Save job for the record with the flag (store.saveJob merges; the record's own savedAt stays the date of the setup).
local function recordJob(ctx, st, rec, tested)
  if st.wiz then st.wiz.dirTested = tested end
  if not rec then return nil end
  rec.dirTested = tested
  return ctx.store.saveJob(ctx.fs, common.modelPath(ctx), rec)
end

-- The plan record says whether this plan's directions were confirmed (home and model check warn otherwise).
-- From a press: the app writes it in the next wakeups (ctx.saveLater), a whole record in one call is too much.
function M.markTested(ctx, st, tested)
  local rec = loadRecord(ctx)
  if st.wiz then st.wiz.dirTested = tested end
  if not rec then return end
  rec.dirTested = tested
  local function done(ok) recordWritten(ctx, st, tested, ok) end
  if ctx.saveLater then
    ctx.saveLater(common.modelPath(ctx), rec, nil, done)
  else
    done(ctx.store.save(ctx.fs, common.modelPath(ctx), rec))
  end
end

function M.wakeup(ctx, st)
  local s = st.s4
  if not (s and s.pages) then return end
  -- Weiter waits for the record: reading and writing it each get a wakeup apart from the press and the step change
  if s.markDone then
    if not s.markStage then
      s.markStage = "load"
    elseif s.markStage == "load" then
      s.markJob, s.markStage = recordJob(ctx, st, loadRecord(ctx), true), "write"
    else
      local ok = true
      if s.markJob then
        ok = s.markJob.step()
        if ok == nil then return end
        recordWritten(ctx, st, true, ok)
      end
      local done = s.markDone
      s.markDone, s.markJob, s.markStage = nil, nil, nil
      done(true)
    end
    return
  end
  -- Measuring, rebuild and the new page's drawing each get a callback of their own
  if s.nextPage then
    M.prepare(ctx, st)
    if ctx.rebuild then ctx.rebuild() end
    return
  end
  local pg = s.pages[s.page or 1]
  local a = kit.area(ctx, st)
  local key = hintKey(a, pg)
  local H = s.hint
  if not (H and H.key == key and H.tr == ctx.tr and H.profile == ctx.profile) then
    H = hintLayout(ctx, a, pg)
    H.key, H.tr, H.profile = key, ctx.tr, ctx.profile
    s.hint = H
    if lcd.invalidate then lcd.invalidate() end
    return
  end
  -- Building the drawing here keeps paint within its instruction budget; a new one costs thousands, so alone
  if H.box then
    local dx, dy, dw, dh = H.box[1], H.box[2], H.box[3], H.box[4]
    if not kit.hasDrawing(ctx, pg.axis, dx, dy, dw, dh) and #kit.drawing(ctx, pg.axis, dx, dy, dw, dh) > 0 then
      if lcd.invalidate then lcd.invalidate() end
      return
    end
  end
  local keys = { "g1.quick" }
  for _, r in ipairs(allRows(s)) do keys[#keys + 1] = r.key end
  kit.want(ctx, keys)
  processFlips(ctx, s)
  local tr = ctx.tr
  local changed = false
  if pg and s.fields then
    if kit.setText(s.fields.summary, s.cache, "summary", summary(tr, s, pg)) then changed = true end
    for i, row in ipairs(pg.rows) do
      local f = s.fields.rows[i]
      if f and kit.setText(f.status, s.cache, "row" .. i, statusText(tr, row, res(s, row))) then changed = true end
    end
  end
  local mode = kit.mode(ctx) or "unknown"
  local active = kit.active(mode, (kit.gain(ctx)))
  if mode ~= s.mode then
    s.mode = mode
    changed = true
  end
  if active ~= (s.active == true) then
    s.active = active
    -- A rebuild enables or locks the answers and moves the wheel off locked buttons (never focus a disabled field)
    if s.fields and ctx.rebuild then
      s.focusKey = nil
      ctx.rebuild()
    end
    changed = true
  end
  if changed and lcd.invalidate then lcd.invalidate() end
end

function M.paint(ctx, st)
  local s = st.s4
  if not (s and s.pages) then return end
  local a = kit.area(ctx, st)
  kit.font(ctx, "small")
  local lh = kit.lineH()
  if a.h < lh or a.w < 40 then return end
  local pg = s.pages[s.page or 1]
  -- Until the wakeup has laid out the hints of this screen there is nothing to paint (one frame)
  local H = s.hint
  if not (H and H.key == hintKey(a, pg)) then return end
  local pal = kit.pal(ctx)
  local maxY = a.y + a.h
  local y = a.y
  local tx, tw = a.x + H.icon + 4, H.textW - H.icon - 4
  if y + lh <= maxY then
    kit.icon(ctx, "warn", a.x, y + 2, H.icon)
    kit.color(pal.text)
    y = y + kit.drawLines(tx, y, H.motor, maxY)
  end
  if y + lh <= maxY then
    local text, icon = M.modeHint(ctx.tr, s.mode or "unknown", s.active == true)
    kit.icon(ctx, icon, a.x, y + 2, H.icon)
    kit.color(pal.text)
    kit.para(tx, y, text, tw, math.min(maxY, y + H.modeH))
  end
  -- The lines below keep the places the layout gave them (full width only below the drawing)
  y = a.y + H.todoY
  if pg then
    kit.font(ctx, "label")
    kit.color(pal.text)
    y = y + kit.drawLines(a.x, y, H.todo, maxY)
    kit.font(ctx, "small")
    kit.color(pal.text2)
    kit.drawLines(a.x, y, H.goal, maxY)
    -- A new page's drawing is built by the wakeup after its rebuild; paint only replays it
    if H.box then kit.drawIfBuilt(ctx, pg.axis, H.box[1], H.box[2], H.box[3], H.box[4]) end
  end
end

-- True once every servo row is confirmed; an unfinished test is left through the frame's skip.
function M.canNext(ctx, st)
  local s = st.s4
  if not (s and s.pages) then return false end
  for _, r in ipairs(allRows(s)) do
    if not DONE[res(s, r)] then return false end
  end
  return true
end

-- A complete test marks the plan record as tested; the record is saved in the next step wakeup (see wakeup).
function M.onNext(ctx, st, done)
  if not M.canNext(ctx, st) then return false end
  if not done then
    M.markTested(ctx, st, true)
    return true
  end
  st.s4.markDone = done
  return "wait"
end

-- Skipped through the frame's confirmation: the record must not claim a test that never happened.
function M.onSkip(ctx, st)
  M.markTested(ctx, st, false)
end

function M.event(ctx, st, category, value, x, y)
  return nil
end

-- Leaving the step (Zurück, Weiter, exit, reset) drops waiting flips: they must never write once the step is gone.
function M.leave(ctx, st)
  local s = st.s4
  if not s then return end
  for id in pairs(s.flipReq or {}) do
    s.flipReq[id] = nil
    if s.res and s.res[id] == "reading" then s.res[id] = "open" end
  end
  s.flipAt = nil
end

return M
