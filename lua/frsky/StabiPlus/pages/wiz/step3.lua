-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard step 3: servo plan (surfaces per axis, flaps, extras) with picture and list; Weiter writes it to the receiver.
local common = use("pages/wiz/common.lua")
local apply = use("pages/wiz/apply.lua")
local planeLib = use("ui/plane.lua")
local textLib = use("ui/text.lua")

local M = {}

M.VIEW_SERVOS, M.VIEW_PICTURE, M.VIEW_LIST = 1, 2, 3

-- "eglider" is a glider with a motor (throttle on CH3); a third type keeps the motor choice off a form line of its own.
M.CONTROLS = {
  modelType = { label = "wiz.s3.type", values = { "plane", "glider", "eglider" },
    texts = { "wiz.s3.plane", "wiz.s3.glider", "wiz.s3.eglider" } },
  tail = { label = "wiz.s3.tail", values = { "cross", "v", "none" },
    texts = { "wiz.s3.cross", "wiz.s3.vtail", "wiz.s3.none" } },
  ail = { label = "wiz.s3.ail", values = { 0, 1, 2, 4 } },
  flaps = { label = "wiz.s3.flaps", values = { 0, 2, 4 } },
  ele = { label = "wiz.s3.ele", values = { 1, 2, 4 } },
  rud = { label = "wiz.s3.rud", values = { 1, 2 } },
}
-- The tail is picked on its own page (step1, Ethos pictures); here it is only shown, so nothing is asked twice.
M.TAIL_NAMES = { "opt.wing.normal", "opt.wing.vtail", "wiz.s1.flying" }
-- Rudder servos of a delta (CH4, CH9): the rudder choice offers these while the tail is "none".
M.DELTA_RUD = common.DELTA_RUD
local PAIRS = { { "modelType", "tail" }, { "ail", "flaps" }, { "ele", "rud" } }

-- Receiver input names of the stabilizer channels (fixed in the receiver).
local FN = { [1] = "AIL1", [2] = "ELE1", [3] = "THR", [4] = "RUD", [5] = "AIL2", [6] = "ELE2", [7] = "AIL3",
  [8] = "ELE3", [9] = "RUD2", [10] = "AIL4", [11] = "ELE4", [13] = "GAIN", [14] = "MODE", [15] = "MODE" }

-- Below this height the servos view shows no picture (the Bild view still has the whole screen).
local MIN_PIC_H = 60

local function state(st)
  local s3 = st.s3
  if not s3 then
    s3 = { view = M.VIEW_SERVOS, fields = {}, cache = {} }
    st.s3 = s3
  end
  return s3
end

function M.title(ctx)
  return ctx.tr("wiz.s3.title")
end

-- Extras the plan had to move away from the channel they use in the sender: name -> target channel.
local function movedMap(res)
  local out = {}
  for _, c in ipairs(res.conflicts or {}) do
    if c.code == "extraMoved" and c.params then
      out[c.params.name] = tonumber(tostring(c.params.to or ""):match("%d+"))
    end
  end
  return out
end

-- Conflicts without a row of their own (a moved extra has its fix button in the extras rows).
local function plainConflicts(res)
  local out = {}
  for _, c in ipairs(res.conflicts or {}) do
    if c.code ~= "extraMoved" then out[#out + 1] = c end
  end
  return out
end

local function placedCh(res, name)
  for ch = 1, 24 do
    local c = res.channels[ch]
    if c and c.func == "extra" and c.name == name then return ch end
  end
  return nil
end

-- short: the list names surfaces like steps 4-7 ("QR li innen"), the long role name did not fit its column.
local function describe(ctx, res, ch, short)
  local tr = ctx.tr
  local c = res.channels[ch]
  if not c then return tr("wiz.s3.free"), "" end
  local name
  if c.func == "extra" then
    name = c.name or tr("role.extra")
  elseif c.func == "free" then
    name = tr("wiz.s3.free")
  else
    local role = tostring(c.role or c.func)
    local key = "wizb.name." .. role
    name = short and tr(key) or key
    if name == key then name = tr("role." .. role) end
  end
  local status = "plain"
  if c.reserved then
    status = "rx"
  elseif c.stab then
    status = "stab"
  elseif c.aux then
    status = "aux"
  end
  return name, tr("wiz.s3.stat." .. status)
end

---------------------------------------------------------------------------------------------------------------------
-- Channel order: sender names against the planned receiver inputs

-- Name check of the current plan; computed in a wakeup of its own, nil until then.
local function namesOf(s3, res)
  local N = s3.names
  if N and N.res == res then return N end
  return nil
end

local function checkNames(ctx, st, res)
  local s3 = state(st)
  local list = common.nameIssues(res, common.channelNames(ctx))
  local parts = {}
  for _, i in ipairs(list) do parts[#parts + 1] = i.ch .. "=" .. tostring(i.name) end
  s3.names = { res = res, list = list, sig = table.concat(parts, ";") }
  return s3.names
end

-- true: a mismatch blocks Weiter; false: names fit or the user overrode them; nil: not checked yet.
local function namesPending(s3, res)
  local N = namesOf(s3, res)
  if not N then return nil end
  return #N.list > 0 and s3.namesOk ~= N.sig
end

local function namesText(ctx, N)
  local tr = ctx.tr
  local first = N.list[1]
  local text = tr("wiz.s3.names", { ch = first.ch, name = first.name, want = tr("role." .. tostring(first.role)) })
  if #N.list > 1 then
    local more = {}
    for i = 2, #N.list do more[#more + 1] = "CH" .. N.list[i].ch end
    text = text .. " " .. tr("wiz.s3.namesAlso", { channels = table.concat(more, ", ") })
  end
  return text
end

-- Painted as one block: wrapped form lines cost a whole form row per text line (sim pass 10, TWXLITE y24).
local function namesBlock(ctx, s3, N)
  local p = ctx.profile
  local text = namesText(ctx, N)
  local B = s3.namesLay
  if B and B.text == text and B.profile == p then return B end
  B = { text = text, profile = p }
  -- The label font first, the small one when three label lines would not fit below the form (X14)
  for i, name in ipairs({ "label", "small" }) do
    lcd.font(p.fonts[name])
    local lines = textLib.wrap(textLib.clean(text), p.w - 2 * p.pad, function(s) return (lcd.getTextSize(s)) end)
    local _, lh = lcd.getTextSize("Ag")
    B[i] = { font = p.fonts[name], lines = lines, lh = lh, h = #lines * lh + 4 }
  end
  s3.namesLay = B
  if FONT_STD ~= nil then lcd.font(FONT_STD) end
  return B
end

-- Form rows of the servos view without the message: navigation, control pairs, the override button and extras.
local function namesFit(ctx, st, s3)
  local B = s3.namesLay
  if not (B and s3.names and B.text == namesText(ctx, s3.names)) then return nil end
  local p = ctx.profile
  local rows = 1 + #PAIRS + 1 + #(common.input(ctx, st).extras or {})
  local room = p.h - rows * p.rowH
  for _, v in ipairs(B) do
    if room >= v.h then return v end
  end
  return nil
end

local function summary(ctx, st, res)
  local tr, s3 = ctx.tr, state(st)
  if s3.sel and res.channels[s3.sel] then
    local name, status = describe(ctx, res, s3.sel)
    return tr("wiz.s3.selected", { ch = s3.sel, name = name, status = status })
  end
  local c = res.conflicts and res.conflicts[1]
  if c then return tr(c.key, c.params) end
  if namesPending(s3, res) then return namesText(ctx, s3.names) end
  if common.fromRx(st) then return tr("wiz.s3.fromRx") end
  local stab = 0
  for _, ch in pairs(res.channels) do
    if ch.stab then stab = stab + 1 end
  end
  return tr("wiz.s3.summary", { stab = stab, outputs = res.outputs or 0 })
end

local function signature(ctx, st, res)
  local s3 = state(st)
  local parts = { tostring(s3.view) }
  if s3.view == M.VIEW_SERVOS then
    local input = common.input(ctx, st)
    local moved = movedMap(res)
    for _, ex in ipairs(input.extras or {}) do
      parts[#parts + 1] = tostring(ex.name) .. "=" .. tostring(placedCh(res, ex.name)) .. ">" .. tostring(moved[ex.name])
    end
    parts[#parts + 1] = #plainConflicts(res) > 0 and "conflict" or "ok"
    -- The rudder choice offers other values on a delta
    parts[#parts + 1] = tostring(input.tail)
  elseif s3.view == M.VIEW_LIST then
    parts[#parts + 1] = tostring(st.planRev)
  end
  if s3.view ~= M.VIEW_PICTURE then
    parts[#parts + 1] = namesPending(s3, res) and s3.names.sig or "-"
  end
  return table.concat(parts, "|")
end

-- Choice values of a control for the current input (the rudder count of a delta starts at 0).
local function controlValues(input, key)
  if key == "rud" and input.tail == "none" then return M.DELTA_RUD end
  return M.CONTROLS[key].values
end

local function controlValue(input, key)
  if key == "modelType" and input.modelType == "glider" and input.motor == true then return "eglider" end
  return input[key]
end

function M.setInput(ctx, st, key, value)
  local input = common.input(ctx, st)
  if controlValue(input, key) == value then return end
  if key == "modelType" then
    -- motor is the plan input that puts throttle on CH3; a plain glider has none
    local motor = nil
    if value == "eglider" then motor = true elseif value == "glider" then motor = false end
    input.modelType, input.motor = value == "eglider" and "glider" or value, motor
  elseif key == "tail" then
    common.setTail(input, value)
  else
    input[key] = value
  end
  common.touch(st)
  local s3 = state(st)
  s3.focus = key
  s3.sel = nil
end

-- Ethos keeps every callback for good: these module-level functions reach the step only through a slot's handle.
local function viewGet(h)
  return h.s3 and h.s3.view
end

local function viewSet(h, _, v)
  local s3 = h.s3
  if not s3 or v == s3.view then return end
  s3.view = v
  s3.focus = "view"
  s3.rebuild = true
end

local function controlGet(h, key)
  if not h.st then return nil end
  local input = common.input(h.ctx, h.st)
  return common.indexOf(controlValues(input, key), controlValue(input, key)) or 1
end

local function controlSet(h, key, i)
  if not h.st then return end
  local v = controlValues(common.input(h.ctx, h.st), key)[i]
  if v ~= nil then M.setInput(h.ctx, h.st, key, v) end
end

local function namesOkPress(h)
  local s = h.s3
  if not (s and s.names) then return end
  s.namesOk = s.names.sig
  s.focusNext = true
  s.rebuild = true
end

local function extraFix(h, i)
  local s3h, to = h.s3, h["to" .. i]
  local e = s3h and to and (common.input(h.ctx, h.st).extras or {})[i]
  if not e then return end
  e.ch = to
  common.touch(h.st)
  s3h.focus = "extra" .. i
  s3h.rebuild = true
end

local function rowPress(h, ch)
  local s = h.s3
  if not s then return end
  s.focus = "row" .. ch
  if s.sel == ch then s.sel = nil else s.sel = ch end
end

local function layout(ctx, s3)
  local L = s3.layout
  if not (L and L.profile == ctx.profile and L.tr == ctx.tr) then
    L = { profile = ctx.profile, tr = ctx.tr }
    s3.layout = L
  end
  return L
end

local function viewChoice(ctx, st, line, rect)
  local tr, s3 = ctx.tr, state(st)
  local L = layout(ctx, s3)
  L.views = L.views or { { tr("wiz.s3.view.servos"), M.VIEW_SERVOS }, { tr("wiz.s3.view.pic"), M.VIEW_PICTURE },
    { tr("wiz.s3.view.list"), M.VIEW_LIST } }
  local h = common.handle(st, { s3 = s3 })
  s3.fields.view = form.addChoiceField(line, rect, L.views, common.slot("wiz.s3.view.get", h, viewGet),
    common.slot("wiz.s3.view.set", h, viewSet))
end

-- The frame puts the view selector into its navigation row, so four form lines leave room for the picture.
function M.navLeft(ctx, st, line, rect)
  local s3 = state(st)
  s3.fields, s3.cache = {}, {}
  viewChoice(ctx, st, line, rect)
  s3.viewInNav = true
end

-- Label width from the widest label, but the choice keeps room for its widest text and the arrow.
function M.controlCols(ctx)
  local tr, p = ctx.tr, ctx.profile
  local half = math.floor((p.w - 2 * p.pad - p.gap) / 2)
  local labelW, choiceW = 0, 0
  for _, key in ipairs(M.TAIL_NAMES) do labelW = math.max(labelW, common.textW(tr(key))) end
  for _, c in pairs(M.CONTROLS) do
    labelW = math.max(labelW, common.textW(tr(c.label)))
    for i, v in ipairs(c.values) do
      choiceW = math.max(choiceW, common.textW(c.texts and tr(c.texts[i]) or tostring(v)))
    end
  end
  -- The dropdown arrow is about one line height wide
  local _, lh = lcd.getTextSize("Ag")
  local lw = math.max(math.floor(half * 0.42), labelW + 4)
  lw = math.min(lw, half - 4 - (choiceW + lh + 2 * p.pad))
  return half, lw, half - lw - 4
end

-- Measured column layouts depend only on the radio and the language, so they are measured once per wizard run.
local function controlLayout(ctx, s3)
  local L = layout(ctx, s3)
  if not L.controls then
    L.controls = { M.controlCols(ctx) }
    -- Choice lists and labels are translated once too; every change of a control rebuilds the form
    L.choices, L.labels = {}, {}
    for key, c in pairs(M.CONTROLS) do
      local list = {}
      for i, v in ipairs(c.values) do list[i] = { c.texts and ctx.tr(c.texts[i]) or tostring(v), i } end
      L.choices[key], L.labels[key] = list, ctx.tr(c.label)
    end
    L.choices.rudDelta = {}
    for i, v in ipairs(M.DELTA_RUD) do L.choices.rudDelta[i] = { tostring(v), i } end
  end
  return L.controls[1], L.controls[2], L.controls[3], L
end

-- Elevator count only with a cross tail; the rudder also on a delta (V-tail halves are fixed).
local function enableControls(ctx, st, s3)
  local tail = common.input(ctx, st).tail
  common.setEnabled(s3.fields.ele, s3.cache, "ele", tail == "cross")
  common.setEnabled(s3.fields.rud, s3.cache, "rud", tail == "cross" or tail == "none")
end

-- The picked tail as text in the choice's place; it is changed on the tail page (step 1).
local function buildTail(ctx, st, s3, line, labelRect, rect)
  local sel = common.indexOf(M.CONTROLS.tail.values, common.input(ctx, st).tail) or 1
  form.addStaticText(line, labelRect, ctx.tr(M.CONTROLS.tail.label))
  s3.fields.tail = form.addStaticText(line, rect, ctx.tr(M.TAIL_NAMES[sel]))
end

local function buildControls(ctx, st)
  local p = ctx.profile
  local s3 = state(st)
  local half, lw, cw, L = controlLayout(ctx, s3)
  local h = common.handle(st, { ctx = ctx, st = st })
  local delta = common.input(ctx, st).tail == "none"
  for _, pair in ipairs(PAIRS) do
    local cols = {}
    for k = 1, 2 do
      local x = p.pad + (k - 1) * (half + p.gap)
      cols[#cols + 1] = { x = x, w = lw }
      cols[#cols + 1] = { x = x + lw + 4, w = cw }
    end
    local line, rects = ctx.W:row("", cols)
    for k, key in ipairs(pair) do
      if key == "tail" then
        buildTail(ctx, st, s3, line, rects[2 * k - 1], rects[2 * k])
      else
        form.addStaticText(line, rects[2 * k - 1], L.labels[key])
        local choices = (key == "rud" and delta) and L.choices.rudDelta or L.choices[key]
        s3.fields[key] = form.addChoiceField(line, rects[2 * k], choices,
          common.slot("wiz.s3.get." .. key, h, controlGet, key), common.slot("wiz.s3.set." .. key, h, controlSet, key))
      end
    end
  end
  enableControls(ctx, st, s3)
end

-- Mismatching channel names: the whole message wrapped over full lines, then the explicit override.
local function buildNames(ctx, st, res, canPaint)
  local p, s3 = ctx.profile, state(st)
  if plainConflicts(res)[1] or not namesPending(s3, res) then return end
  -- Form lines only when the block would not fit below the form (they scroll, a painted block would be cut)
  s3.namesPaint = canPaint and namesFit(ctx, st, s3) or false
  if not s3.namesPaint then ctx.W:para(namesText(ctx, s3.names)) end
  local label = ctx.tr("wiz.s3.namesOk")
  local line, rects = ctx.W:row("", { { x = p.pad, w = math.min(p.w - 2 * p.pad, common.buttonW(ctx, label)) } })
  local h = common.handle(st, { s3 = s3 })
  s3.fields.namesOk = form.addButton(line, rects[1], { text = label,
    press = common.slot("wiz.s3.namesOk", h, namesOkPress) })
end

local function extraText(ctx, res, ex)
  local tr = ctx.tr
  local ch = placedCh(res, ex.name)
  if not ch then return tr("wiz.s3.noChannel") end
  local _, status = describe(ctx, res, ch)
  local text = tr("wiz.s3.extraAt", { ch = ch, status = status })
  if ex.from and ex.from ~= ch then text = text .. " | " .. tr("wiz.s3.moveInModel", { from = ex.from, to = ch }) end
  return text
end

local function buildExtras(ctx, st, res)
  local tr, p = ctx.tr, ctx.profile
  local s3 = state(st)
  local moved = movedMap(res)
  local h = common.handle(st, { ctx = ctx, st = st, s3 = s3 })
  for i, ex in ipairs(common.input(ctx, st).extras or {}) do
    local line = form.addLine(tostring(ex.name))
    local to = moved[ex.name]
    if to then
      local slots = form.getFieldSlots(line, { 0, p.fieldW })
      form.addStaticText(line, slots[1], tr("wiz.s3.extraClash", { ch = ex.ch }))
      h["to" .. i] = to
      s3.fields["extra" .. i] = form.addButton(line, slots[2], { text = tr("wiz.s3.fix", { ch = to }),
        press = common.slot("wiz.s3.extra" .. i, h, extraFix, i) })
    else
      local slots = form.getFieldSlots(line, { 0 })
      form.addStaticText(line, slots[1], extraText(ctx, res, ex))
    end
  end
end

-- Channels the list shows: CH1-16 always, CH17-24 only when the plan uses them.
local function listChannels(res)
  local out = {}
  for ch = 1, 24 do
    if ch <= 16 or res.channels[ch] then out[#out + 1] = ch end
  end
  return out
end

-- Full-width columns from measured text: channel button, receiver input, name (cut to fit) and status.
function M.listCols(ctx)
  local tr, p = ctx.tr, ctx.profile
  local chW = common.buttonW(ctx, "CH24")
  local fnW = common.textW("-")
  for _, name in pairs(FN) do fnW = math.max(fnW, common.textW(name)) end
  local statW = 0
  for _, key in ipairs({ "stab", "aux", "plain", "rx" }) do
    statW = math.max(statW, common.textW(tr("wiz.s3.stat." .. key)))
  end
  local x = p.pad
  local cols = { { x = x, w = chW } }
  x = x + chW + p.gap
  cols[2] = { x = x, w = fnW }
  x = x + fnW + p.gap
  local statX = p.w - p.pad - statW
  cols[3] = { x = x, w = statX - p.gap - x }
  cols[4] = { x = statX, w = statW }
  return cols
end

local function listLayout(ctx, s3)
  local L = layout(ctx, s3)
  if not L.list then L.list = M.listCols(ctx) end
  return L.list
end

-- Row texts of the list view for the current plan; the wakeup prepares them so the rebuild only adds fields.
local function listRows(ctx, st, res)
  local s3 = state(st)
  local cols = listLayout(ctx, s3)
  local R = s3.rows
  if R and R.res == res and R.cols == cols then return R.list end
  local list = {}
  if FONT_STD ~= nil then lcd.font(FONT_STD) end
  for _, ch in ipairs(listChannels(res)) do
    local name, status = describe(ctx, res, ch, true)
    list[#list + 1] = { ch = ch, fn = FN[ch] or "-", name = common.fit(name, cols[3].w), status = status }
  end
  s3.rows = { res = res, cols = cols, list = list }
  return list
end

local function rowsReady(ctx, st, res)
  local R = st.s3 and st.s3.rows
  return R ~= nil and R.res == res and R.cols == listLayout(ctx, st.s3)
end

-- Every row starts with a focusable channel button: static rows cannot be reached by the wheel on radios without touch.
local function buildList(ctx, st, res)
  local tr = ctx.tr
  local s3 = state(st)
  for _, c in ipairs(res.conflicts or {}) do ctx.W:text(nil, tr(c.key, c.params)) end
  for _, h in ipairs(res.hints or {}) do ctx.W:text(nil, tr(h.key, h.params)) end
  local cols = listLayout(ctx, s3)
  local h = common.handle(st, { s3 = s3 })
  local rects
  for _, r in ipairs(listRows(ctx, st, res)) do
    -- Every row has the same rects; resolving them once saves instructions in this heavy rebuild
    local line
    if rects then line = form.addLine("") else line, rects = ctx.W:row("", cols) end
    local ch = r.ch
    s3.fields["row" .. ch] = form.addButton(line, rects[1], { text = "CH" .. ch,
      press = common.slot("wiz.s3.row" .. ch, h, rowPress, ch) })
    form.addStaticText(line, rects[2], r.fn)
    form.addStaticText(line, rects[3], r.name)
    form.addStaticText(line, rects[4], r.status)
  end
end

-- Measuring in the light navigation wakeup keeps it out of the first build of the step.
function M.enter(ctx, st)
  local s3 = state(st)
  controlLayout(ctx, s3)
  listLayout(ctx, s3)
end

function M.build(ctx, st)
  local p = ctx.profile
  local s3 = state(st)
  if not s3.viewInNav then
    s3.fields, s3.cache = {}, {}
    local line, rects = ctx.W:row("", { { x = p.pad, w = math.floor(p.fieldW * 0.7) } })
    viewChoice(ctx, st, line, rects[1])
  end
  s3.viewInNav = false
  local res = common.result(ctx, st)
  s3.summaryText = summary(ctx, st, res)
  s3.summary, s3.conflict, s3.namesPaint = nil, nil, false
  if s3.view == M.VIEW_SERVOS then
    buildControls(ctx, st)
    local c = plainConflicts(res)[1]
    -- A conflict blocks Weiter, so it gets a form line even when the picture has no room left
    if c then s3.conflict = ctx.W:text(nil, ctx.tr(c.key, c.params)) end
    buildNames(ctx, st, res, true)
    buildExtras(ctx, st, res)
  elseif s3.view == M.VIEW_LIST then
    s3.summary = ctx.W:text(nil, s3.summaryText)
    buildNames(ctx, st, res, false)
    buildList(ctx, st, res)
  end
  s3.sig = signature(ctx, st, res)
  local key = s3.focus or (s3.view == M.VIEW_SERVOS and "modelType" or "view")
  common.focus(st, s3.fields[key] or s3.fields.view)
  -- After the override the wheel goes to Weiter; the frame clears the request at every build, so it is set here
  if s3.focusNext then
    s3.focusNext = nil
    st.focusNextReq = true
  end
end

function M.wakeup(ctx, st)
  local s3 = st.s3
  if not (s3 and s3.fields) then return end
  if apply.wakeup(ctx, st) then return end
  -- Solving and the summary/rebuild check each take a wakeup of their own (instruction limit on the radio)
  if common.stale(st) then
    common.result(ctx, st)
    lcd.invalidate()
    return
  end
  local res = common.result(ctx, st)
  -- The sender names of a new plan are checked in a wakeup of their own (Weiter waits for it)
  if not namesOf(s3, res) then
    local N = checkNames(ctx, st, res)
    if #N.list > 0 then namesBlock(ctx, s3, N) end
    lcd.invalidate()
    return
  end
  -- The list texts of a new plan or view get their own wakeup too, before the rebuild is requested
  if s3.view == M.VIEW_LIST and not rowsReady(ctx, st, res) then
    listRows(ctx, st, res)
    return
  end
  enableControls(ctx, st, s3)
  local text = summary(ctx, st, res)
  if text ~= s3.summaryText then
    s3.summaryText = text
    lcd.invalidate()
  end
  ctx.W:setText(s3.summary, text)
  local c = plainConflicts(res)[1]
  if c then ctx.W:setText(s3.conflict, ctx.tr(c.key, c.params)) end
  local sig = signature(ctx, st, res)
  if s3.rebuild or sig ~= s3.sig then
    s3.rebuild = false
    s3.sig = sig
    ctx.rebuild()
    lcd.invalidate()
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Picture

local function badgesOf(ctx, res, sel)
  local tr = ctx.tr
  local moved = movedMap(res)
  local badges, chips = {}, {}
  for ch = 1, 24 do
    local c = res.channels[ch]
    if c and not c.reserved and c.func ~= "free" then
      local status = c.stab and "stab" or "aux"
      if c.func == "extra" and moved[c.name] then status = "warn" end
      local name = c.func == "extra" and (c.name or "") or tr("role." .. tostring(c.role or c.func))
      local b = { ch = ch, surface = c.surface, status = status, selected = sel == ch, name = name }
      if c.surface then badges[#badges + 1] = b else chips[#chips + 1] = b end
    end
  end
  return badges, chips
end

local RING = { stab = "ringStab", aux = "ringAux", warn = "ringWarn" }

-- One row of chips from chips[first]; returns the touch rects and the index of the first chip that did not fit.
local function drawChips(ctx, x, y, w, h, chips, first)
  local p = ctx.profile
  local C = common.colors()
  local r = p.badgeR
  local cy = y + math.floor(h / 2)
  local cx = x
  local rects = {}
  local i = first
  while chips[i] do
    local b = chips[i]
    if cx + 2 * r + 2 > x + w then break end
    lcd.font(p.fonts.small)
    local name = common.fit(b.name, x + w - (cx + 2 * r + 4))
    local tw = name ~= "" and lcd.getTextSize(name) or 0
    if b.selected then
      common.color(C.text)
      lcd.drawFilledCircle(cx + r, cy, r)
    end
    common.color(C[RING[b.status] or "ringAux"])
    lcd.drawFilledCircle(cx + r, cy, r)
    common.color(C.badgeFill)
    lcd.drawFilledCircle(cx + r, cy, r - 2)
    lcd.font(p.fonts.badge)
    common.color(C.badgeText)
    local num = tostring(b.ch)
    local _, nh = lcd.getTextSize(num)
    lcd.drawText(cx + r, cy - math.floor(nh / 2), num, CENTERED)
    if name ~= "" then
      lcd.font(p.fonts.small)
      common.color(C.text)
      local _, th = lcd.getTextSize(name)
      lcd.drawText(cx + 2 * r + 4, cy - math.floor(th / 2), name)
    end
    rects[#rects + 1] = { x = cx, y = cy - r, w = 2 * r + 4 + tw, h = 2 * r, ch = b.ch }
    cx = cx + 2 * r + 4 + tw + p.gap
    i = i + 1
  end
  return rects, i
end

-- Chip rows from y down to maxY; every rect goes into s3.chips for the touch hit test.
local function chipRows(ctx, s3, x, y, w, maxY, chips)
  local chipH = 2 * ctx.profile.badgeR + 6
  local i = 1
  while chips[i] and y + chipH <= maxY do
    local rects, nextI = drawChips(ctx, x, y, w, chipH, chips, i)
    for _, r in ipairs(rects) do s3.chips[#s3.chips + 1] = r end
    if nextI == i then break end
    i = nextI
    y = y + chipH + 2
  end
end

local function summaryLine(ctx, s3, x, y, w, maxY)
  lcd.font(ctx.profile.fonts.small)
  local _, lh = lcd.getTextSize("Ag")
  if y + lh > maxY then return y end
  local text = common.fit(s3.summaryText, w)
  common.color(common.colors().text2)
  if text ~= "" then lcd.drawText(x, y, text) end
  return y + lh + 2
end

-- plane:draw keeps the badge positions of its last call only, so both parts are collected for the hit test.
local function drawPart(ctx, s3, name, x, y, w, h, badges)
  local _, missing = ctx.plane:draw(name, x, y, badges, w, h)
  ctx.plane:hits(s3.hits)
  return missing or badges
end

-- Wing at full size with the tail beside it (scaled to the free height), summary and chips below the wing.
local function paintBeside(ctx, st, s3, res, area, noSummary)
  local p = ctx.profile
  local set = p.imgSet or (p.size == "L" and "L" or "S")
  local m = ctx.plane.margin and ctx.plane:margin() or (p.badgeR + 5)
  local image = res.image or {}
  local wing = image.wing and planeLib.info(image.wing, set)
  local tail = image.tail and planeLib.info(image.tail, set)
  local badges, chips = badgesOf(ctx, res, s3.sel)
  local tailW = 0
  if tail then
    local s = math.min(1, (area.h - 2) / tail.h, (area.w * 0.4) / tail.w)
    local tw, th = math.floor(tail.w * s), math.floor(tail.h * s)
    tailW = tw
    local ty = area.y + math.floor((area.h - th) / 2)
    -- Tail badges sit well inside the bitmap, so the ring margin of the box may reach above the area
    badges = drawPart(ctx, s3, image.tail, area.x + area.w - tw - m, ty - m, tw + 2 * m, th + 2 * m, badges)
  end
  local colW = area.w - (tailW > 0 and (tailW + p.gap) or 0)
  local y = area.y
  if wing then
    -- The height counts too: below the names block the area can be lower than the wing (L)
    local s = math.min(1, colW / wing.w, (area.h - m - 2) / wing.h)
    local ww, wh = math.floor(wing.w * s), math.floor(wing.h * s)
    local wx = area.x + math.floor((colW - ww) / 2)
    badges = drawPart(ctx, s3, image.wing, wx - m, area.y + 2 - m, ww + 2 * m, wh + 2 * m, badges)
    y = area.y + 2 + wh + p.imgGap
  end
  for _, b in ipairs(badges) do chips[#chips + 1] = b end
  local maxY = area.y + area.h
  if not noSummary then y = summaryLine(ctx, s3, area.x, y, colW, maxY) end
  chipRows(ctx, s3, area.x, y, colW, maxY, chips)
end

-- The names block on top of the free area; returns the area left below it.
local function paintNames(ctx, s3, area)
  local B = s3.namesPaint
  lcd.font(B.font)
  common.color(common.colors().text)
  local y, maxY = area.y + 2, area.y + area.h
  for _, l in ipairs(B.lines) do
    if y + B.lh > maxY then break end
    lcd.drawText(area.x, y, l)
    y = y + B.lh
  end
  return { x = area.x, y = area.y + B.h, w = area.w, h = area.h - B.h }
end

-- Bild view: the stacked Ethos picture over the whole free area, summary and one chip row below it.
local function paintStacked(ctx, st, s3, res, area)
  local p = ctx.profile
  local chipH = 2 * p.badgeR + 6
  lcd.font(p.fonts.small)
  local _, lh = lcd.getTextSize("Ag")
  -- Last line: badges need touch, so radios without it are pointed to the list view
  local picH = area.h - chipH - 2 * lh - 6
  if picH < 40 or area.w < 80 then return end
  local badges, chips = badgesOf(ctx, res, s3.sel)
  local missing = drawPart(ctx, s3, res.image, area.x, area.y, area.w, picH, badges)
  for _, b in ipairs(missing) do chips[#chips + 1] = b end
  local maxY = area.y + area.h
  local y = summaryLine(ctx, s3, area.x, area.y + picH, area.w, maxY)
  chipRows(ctx, s3, area.x, y, area.w, maxY, chips)
end

function M.paint(ctx, st)
  local s3 = st.s3
  if not (s3 and ctx.plane) or s3.view == M.VIEW_LIST then return end
  local area = common.area(ctx, 0)
  s3.hits, s3.chips = {}, {}
  if area.w < 80 then return end
  local res = common.lastResult(ctx, st)
  -- The block is the summary while names are open, so the summary line is not drawn a second time
  local names = s3.view == M.VIEW_SERVOS and s3.namesPaint and s3.namesLay ~= nil
  if names then area = paintNames(ctx, s3, area) end
  local same = names and s3.summaryText == s3.namesLay.text or false
  if s3.view == M.VIEW_PICTURE then
    paintStacked(ctx, st, s3, res, area)
  elseif area.h >= MIN_PIC_H then
    paintBeside(ctx, st, s3, res, area, same)
  elseif not same then
    summaryLine(ctx, s3, area.x, area.y, area.w, area.y + area.h)
  end
end

local function hitBadge(ctx, s3, x, y)
  local p = ctx.profile
  local reach = math.max(p.badgeR + 6, math.floor((p.touch or 0) / 2))
  local best, bestD = nil, reach * reach + 1
  for _, h in ipairs(s3.hits or {}) do
    local d = (h.x - x) ^ 2 + (h.y - y) ^ 2
    if d < bestD then best, bestD = h.ch, d end
  end
  if best then return best end
  for _, r in ipairs(s3.chips or {}) do
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return r.ch end
  end
  return nil
end

function M.event(ctx, st, category, value, x, y)
  local s3 = st.s3
  if not (s3 and s3.view ~= M.VIEW_LIST and common.isTouch(category, value)) then return nil end
  local ch = hitBadge(ctx, s3, x, y)
  if not ch then return nil end
  if s3.sel == ch then s3.sel = nil else s3.sel = ch end
  lcd.invalidate()
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- Apply

-- A sender with another channel order (TAER) would put the gyro on throttle: names must fit or be overridden.
function M.canNext(ctx, st)
  if apply.busy(st) then return false end
  local res = common.result(ctx, st)
  return res.ok == true and namesPending(state(st), res) == false
end

-- Writes the plan (incl. mount from step 2) through pages/wiz/apply.lua; the frame advances when done(true) arrives.
function M.onNext(ctx, st, done)
  local res = common.result(ctx, st)
  if not res.ok or namesPending(state(st), res) ~= false then return false end
  return apply.run(ctx, st, done)
end

return M
