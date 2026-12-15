-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- App frame: builds the session context, finds the receiver, runs the page stack and the window title.
local M = {}

local linkLib = use("core/link.lua")
local regsLib = use("core/regs.lua")
local engineLib = use("core/engine.lua")
local deviceLib = use("core/device.lua")
local radioLib = use("core/radio.lua")
local i18n = use("ui/i18n.lua")
local profileLib = use("ui/profile.lua")
local widgets = use("ui/widgets.lua")

M.AUTO_RETRY = 5
M.WANT_DT = 0.5
M.PAGE_NAMES = { "home", "expert", "servos", "settings", "group2", "flightmodes", "modelcheck", "probe", "receiver", "diagnose",
  "calib6", "backup", "wizard", "controls", "classic", "classiccal", "rbbox", "rbgyro" }
M.RX_INFO = "data/rx-info.txt"
M.READ_CHUNK = 4096
-- Lua RAM a page needs before it opens; the wizard loads its steps one by one (about 490 KB over all of them, X18RS
-- 26.1.2). Below it the page stays closed with a message: Ethos 26.1 crashed when it killed Lua with a tool shown.
M.MEM_PAGE = 250 * 1024
M.MEM_WIZARD = 550 * 1024
-- Our files are a few KB; a larger one is not ours, and reading it whole only fills the Lua heap.
M.READ_MAX = 256 * 1024
-- ctx fields loaded on first use, not with the session: the start page needs none of them (heap 64-bit: jobs 18,
-- plan 23, store 14, backup 15, products 11 KB). ctx.plane (ui/plane.lua, 38 KB) likewise.
M.LAZY = { jobs = "core/jobs.lua", plan = "core/plan.lua", store = "core/store.lua", backup = "core/backup.lua",
  products = "core/products.lua" }

local NL = string.char(10)

-- The register description is built on its first use: the start page reads no register and so keeps it (about 80 KB
-- on 64 bit) and the classic module off the heap. Until then ctx.layout and the engine hold this empty stand-in.
function M.lazyLayout(ctx)
  return setmetatable({}, { __index = function(_, k)
    local caps = ctx.caps or {}
    local classic = caps.classic or (ctx.device and ctx.device.classic)
    -- The engine asks for byte masks while it reads the device pages, and the register store whether an answer
    -- before detection is a setting: both come from core/addr.lua without building a layout for an unknown device
    if k == "keepMask" and not classic then return use("core/addr.lua").keepMask end
    if k == "isConfig" and not ctx.device then return use("core/addr.lua").isConfig end
    local L
    if classic then
      L = use("core/classic.lua").build()
    else
      -- A build started by layoutStep is finished here (the rest of it in this call)
      local b = ctx.layoutBuilder or use("core/layout.lua").builder(caps)
      L = b.step(math.huge)
    end
    ctx.layout, ctx.layoutBuilder = L, nil
    ctx.engine:setLayout(L)
    return L[k]
  end })
end

-- One part of the register description per call (core/layout.lua builder); true once it is built. All of it in one
-- wakeup took about 14000 instructions (user rule 30.11.2026: every call under 10000). Classic devices are small.
function M.layoutStep(ctx)
  if getmetatable(ctx.layout) == nil then return true end
  local caps = ctx.caps or {}
  if caps.classic or (ctx.device and ctx.device.classic) then
    local _ = ctx.layout.list
    return true
  end
  ctx.layoutBuilder = ctx.layoutBuilder or use("core/layout.lua").builder(caps)
  local L = ctx.layoutBuilder.step()
  if not L then return false end
  ctx.layout, ctx.layoutBuilder = L, nil
  ctx.engine:setLayout(L)
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- Adapters to the Ethos API (kept here so core stays free of Ethos globals)

-- File access relative to the script folder; parent folders are created once per session on first write.
function M.makeFs(root, mkdir, lister, remover, renamer)
  root = root or ""
  if mkdir == nil and os then mkdir = os.mkdir end
  if lister == nil and system then lister = system.listFiles end
  if remover == nil and os then remover = os.remove end
  if renamer == nil and os then renamer = os.rename end
  local fs, made = {}, {}
  local function full(path) return root .. path end
  local function ensureDirs(path)
    if not mkdir then return end
    local acc = ""
    for part in path:gmatch("([^/]+)/") do
      acc = acc .. part .. "/"
      if not made[acc] then
        made[acc] = true
        pcall(mkdir, full(acc:sub(1, -2)))
      end
    end
  end
  -- Ethos file handles reject read("a"), so whole files come in fixed-size chunks.
  function fs.read(path)
    local f = io.open(full(path), "r")
    if not f then return nil end
    local parts, size = {}, 0
    while true do
      local ok, chunk = pcall(f.read, f, M.READ_CHUNK)
      if not ok then
        f:close()
        return nil
      end
      if type(chunk) ~= "string" or chunk == "" then break end
      parts[#parts + 1] = chunk
      size = size + #chunk
      if size > M.READ_MAX then
        f:close()
        return nil
      end
    end
    f:close()
    return table.concat(parts)
  end
  local function writeFile(name, text)
    local f, err = io.open(name, "w")
    if not f then return false, tostring(err) end
    local ok, werr = f:write(tostring(text))
    local closed, cerr = f:close()
    if not ok then return false, tostring(werr) end
    -- A full card fails only on close, when the last block is flushed
    if closed == false or (closed == nil and cerr ~= nil) then return false, tostring(cerr) end
    return true
  end
  -- Written to <path>.tmp first and renamed: a write cut off (card full, power off) leaves the old file whole.
  function fs.write(path, text)
    ensureDirs(path)
    if not renamer or not remover then return writeFile(full(path), text) end
    local tmp = full(path) .. ".tmp"
    local ok, err = writeFile(tmp, text)
    if not ok then
      pcall(remover, tmp)
      return false, err
    end
    -- Ethos 26.2 (sim) renames onto an existing file in one go; where that fails (plain FAT), the old file goes
    -- first. Removed only when it is there: Ethos logs every f_unlink of a missing file as an error.
    local rok, res, rerr = pcall(renamer, tmp, full(path))
    if not (rok and res) then
      local old = io.open(full(path), "r")
      if old then
        old:close()
        pcall(remover, full(path))
      end
      rok, res, rerr = pcall(renamer, tmp, full(path))
    end
    if not rok or not res then return false, tostring(rok and rerr or res) end
    return true
  end
  function fs.exists(path)
    local f = io.open(full(path), "r")
    if f then
      f:close()
      return true
    end
    return false
  end
  function fs.list(dir)
    if not lister then return {} end
    -- Review H: listing a folder that is not there yet logged an opendir error in Ethos; it is created first
    if dir:sub(-1) == "/" then ensureDirs(dir) end
    local ok, list = pcall(lister, full(dir))
    if ok and type(list) == "table" then return list end
    return {}
  end
  function fs.remove(path)
    if not remover then return false, "unsupported" end
    local ok, res, err = pcall(remover, full(path))
    if not ok then return false, tostring(res) end
    if not res then return false, tostring(err or "remove failed") end
    return true
  end
  return fs
end

local function method(obj, name)
  local ok, v = pcall(function() return obj[name](obj) end)
  if ok then return v end
  return nil
end

M.SOURCE_RETRY_S = 2
-- core/radio.lua counts channels from 1; Ethos model.getChannel and CATEGORY_CHANNEL members count from 0.
function M.radioApi(modelLib, systemLib, category)
  local api, sources = {}, {}
  function api.getChannel(i)
    if not (modelLib and modelLib.getChannel) then return nil end
    local ok, ch = pcall(modelLib.getChannel, i - 1)
    if not ok or ch == nil then return nil end
    return { name = method(ch, "name") or "", direction = method(ch, "direction"), min = method(ch, "min"),
      max = method(ch, "max"), center = method(ch, "center") }
  end
  -- Review F: count() and names asked all five channel fields of every channel (64 channels: over 10000 per wakeup)
  function api.exists(i)
    if not (modelLib and modelLib.getChannel) then return false end
    local ok, ch = pcall(modelLib.getChannel, i - 1)
    return ok and ch ~= nil
  end
  function api.channelName(i)
    if not (modelLib and modelLib.getChannel) then return nil end
    local ok, ch = pcall(modelLib.getChannel, i - 1)
    if not ok or ch == nil then return nil end
    return method(ch, "name") or ""
  end
  -- Review F: one nil from getSource was kept for the session (probe page wrong until reopened); a miss is asked
  -- again after M.SOURCE_RETRY_S
  local missAt = {}
  function api.channelValue(i)
    local src = sources[i]
    if src == nil then
      local now = os.clock()
      if missAt[i] and now - missAt[i] < M.SOURCE_RETRY_S then return nil end
      if systemLib and systemLib.getSource and category ~= nil then
        local ok, s = pcall(systemLib.getSource, { category = category, member = i - 1,
          options = OPTION_CHANNEL_OUTPUT })
        if ok and s then src = s end
      end
      if not src then
        missAt[i] = now
        return nil
      end
      sources[i], missAt[i] = src, nil
    end
    return tonumber(method(src, "value"))
  end
  return api
end

---------------------------------------------------------------------------------------------------------------------
-- Session context (INTERFACES 5b); opts injects link, clock, fs, radioApi, tr, profile, date for tests.

function M.buildCtx(opts)
  opts = opts or {}
  -- cache: page caches tied to this session (ctx, layout); close empties it with the rest of ctx.
  local ctx = { errors = {}, cache = {} }
  ctx.clock = opts.clock or os.clock
  if opts.tr then
    ctx.tr = opts.tr
  else
    local locale = "en"
    if system and system.getLocale then
      local ok, l = pcall(system.getLocale)
      if ok and l then locale = l end
    end
    ctx.tr = i18n.load(locale)
  end
  ctx.profile = opts.profile or profileLib.get()
  ctx.layout, ctx.layoutBuilder = M.lazyLayout(ctx), nil
  ctx.regs = regsLib.new({ isConfig = function(addr) return ctx.layout.isConfig(addr) end })
  ctx.link = opts.link or linkLib.new({ simCfg = { clock = ctx.clock } })
  ctx.engine = engineLib.new(ctx.link, ctx.regs, ctx.layout, ctx.clock)
  ctx.radio = radioLib.new(opts.radioApi or M.radioApi(model, system, CATEGORY_CHANNEL))
  ctx.fs = opts.fs or M.makeFs("")
  ctx.W = widgets.new({ regs = ctx.regs, engine = ctx.engine, tr = ctx.tr, profile = ctx.profile })
  ctx.dialogs = widgets.dialogs()
  ctx.module = ctx.link.module and ctx.link:module() or 0
  -- No plan before a receiver is detected: onDetected clears planLoaded.
  ctx.device, ctx.caps, ctx.planState, ctx.planLoaded = nil, nil, nil, true
  setmetatable(ctx, { __index = function(t, k)
    local path = M.LAZY[k]
    local v
    if path then
      v = use(path)
    elseif k == "plane" then
      v = use("ui/plane.lua").new(t.profile)
    elseif k == "planState" then
      -- Read from the store on first use after detection (reloadPlan sets planLoaded); nil stays nil after that.
      if rawget(t, "planLoaded") then return nil end
      local ok, err = pcall(t.reloadPlan)
      if not ok then
        t.planLoaded = true
        print("StabiPlus: plan: " .. tostring(err))
      end
      return rawget(t, "planState")
    else
      return nil
    end
    rawset(t, k, v)
    return v
  end })

  function ctx.dialog(spec) ctx.dialogs:ask(spec) end
  function ctx.invalidate()
    if lcd and lcd.invalidate then lcd.invalidate() end
  end
  function ctx.retry() ctx.engine:retry() end
  function ctx.modelInfo()
    local okN, name = pcall(model.name)
    local okP, path = pcall(model.path)
    return { name = okN and name or "", path = okP and path or "" }
  end
  function ctx.dateText(fmt)
    if opts.date then return opts.date end
    local ok, s = pcall(os.date, fmt or "%Y-%m-%d_%H%M")
    if ok and type(s) == "string" then return s end
    return "0000-00-00_0000"
  end
  -- planState = {input, result, channels, source, dirTested}; result is plan.solve output for the current receiver
  function ctx.reloadPlan()
    ctx.planState, ctx.planLoaded = nil, true
    local info = ctx.modelInfo()
    local rec = ctx.store.load(ctx.fs, info.path)
    if type(rec) == "table" and type(rec.plan) == "table" then
      local ok, res = pcall(ctx.plan.solve, rec.plan, ctx.caps)
      if ok and type(res) == "table" then
        ctx.planState = { input = rec.plan, result = res, channels = rec.channels, source = "store",
          dirTested = rec.dirTested }
      end
    end
    return ctx.planState
  end
  return ctx
end

---------------------------------------------------------------------------------------------------------------------
-- Frame

-- quiet: a case the caller shows itself (a page that is not there yet opens "coming soon")
local function logError(A, where, err, quiet)
  local msg = where .. ": " .. tostring(err)
  local list = A.ctx.errors
  list[#list + 1] = msg
  if #list > 20 then table.remove(list, 1) end
  print("StabiPlus: " .. msg)
  -- The user saw none of these: the first one of a session is shown once (in the next wakeup, not inside paint)
  if not A.errorShown and not quiet then A.errorPending = where end
end

-- main.lua reports errors from outside safe() here
function M.reportError(A, where, err)
  if not A or not A.ctx or A.closed then return end
  logError(A, where, err)
end

local function errorNotice(A)
  if not A.errorPending or A.errorShown then return end
  A.errorShown, A.errorPending = true, nil
  local tr = A.ctx.tr
  A.ctx.dialog({ title = tr("app.error.title"), message = tr("app.error.msg"),
    buttons = { { label = tr("app.ok"), action = widgets.dismiss } } })
end

local function safe(A, where, fn, ...)
  if not fn then return nil end
  local res = table.pack(pcall(fn, ...))
  if not res[1] then
    logError(A, where, res[2])
    return nil
  end
  return table.unpack(res, 2, res.n)
end

local function top(A) return A.stack[#A.stack] end

local function loadPage(name)
  local ok, page = pcall(use, "pages/" .. tostring(name) .. ".lua")
  if ok and type(page) == "table" and type(page.build) == "function" then return page end
  if ok then return nil, "no page table" end
  return nil, page
end

local function pageTitle(A, name)
  local key = "page." .. tostring(name)
  local text = A.ctx.tr(key)
  if text == key then return tostring(name) end
  return text
end

local function soon(A, name)
  local tr = A.ctx.tr
  A.ctx.dialog({ title = tr("app.soon.title"), message = tr("app.soon.msg", { page = pageTitle(A, name) }),
    buttons = { { label = tr("app.ok"), action = widgets.dismiss } } })
end

local function memFree()
  if not (system and system.getMemoryUsage) then return nil end
  local ok, m = pcall(system.getMemoryUsage)
  if not ok or type(m) ~= "table" then return nil end
  return tonumber(m.luaRamAvailable)
end

local function enoughMemory(A, need)
  local free = memFree()
  if free == nil or free >= need then return true end
  collectgarbage()
  free = memFree()
  if free == nil or free >= need then return true end
  local tr = A.ctx.tr
  A.ctx.dialog({ title = tr("app.mem.title"), message = tr("app.mem.free", { free = free // 1024, need = need // 1024 })
    .. NL .. tr("app.mem.fix") .. NL .. tr("app.mem.fix2"),
    buttons = { { label = tr("app.ok"), action = widgets.dismiss } } })
  return false
end

local function leave(A)
  local e = top(A)
  if e and e.page.leave then safe(A, "leave " .. e.name, e.page.leave, A.ctx, e.st) end
end

local function wipe(t)
  if type(t) ~= "table" then return end
  for k in pairs(t) do t[k] = nil end
end

-- Ethos keeps every callback of a page for the whole Lua lifetime (sim pass 5), so a removed page keeps only empty tables.
local function discard(e, A)
  if not e then return end
  -- A page pushed over (suspended) never got its leave; it must empty its state before its st goes
  if A and e.suspended and e.page.leave then
    e.suspended = nil
    safe(A, "leave " .. e.name, e.page.leave, A.ctx, e.st)
  end
  widgets.dropHandles(e.st, true)
  wipe(e.st)
end

-- Leaves the top page and removes it from the stack; a later visit builds a new entry with a new st.
local function pop(A)
  leave(A)
  local e = top(A)
  A.stack[#A.stack] = nil
  discard(e, A)
  local below = top(A)
  if below then below.suspended = nil end
end

-- Second value: the compact status the title uses where the full one would run into the ETHOS logo.
local function statusText(A)
  local ctx, tr = A.ctx, A.ctx.tr
  if A.phase == "search" then return tr("app.status.search") end
  if A.phase == "noRx" then return tr("app.status.noRx") end
  if A.phase == "unsupported" then return tr("app.status.unknown") end
  if A.phase == "fw" then return tr("app.status.fwOld") end
  local s = ctx.engine:status()
  if s.twoRx then return tr("app.status.twoRx") end
  if s.mode == "offline" then return tr("app.status.offline") end
  if s.mode == "write" then return tr("app.status.write") end
  -- A job that has not reported a step count yet (factory reset) showed "Working 0/0"
  if s.mode == "job" and (s.total or 0) == 0 then return tr("app.status.jobBusy") end
  if s.mode == "job" or (s.mode == "read" and (s.total or 0) > 0) then
    local key = s.mode == "job" and "app.status.job" or "app.status.read"
    return tr(key, { done = s.done, total = s.total }), tostring(s.done) .. "/" .. tostring(s.total)
  end
  if A.statusOverride then return A.statusOverride end
  -- The receiver name is on the receiver page; the title has no room for it on X14 and TWXLITE.
  return tr("app.status.connected")
end

-- At most WANT_MAX new reads per call; true when more are left (queued in the next wakeup).
M.WANT_MAX = 16
local function wantAddrs(A)
  local e = top(A)
  if A.phase ~= "ready" or not e or not e.page.addrs then return false end
  local list = safe(A, "addrs " .. e.name, e.page.addrs, A.ctx, e.st)
  if type(list) ~= "table" or #list == 0 then return false end
  local _, more = A.ctx.engine:want(list, A.ctx.engine.VISIBLE, M.WANT_MAX)
  return more
end

local function moduleChoices(tr)
  return { { tr("app.module.int"), 0 }, { tr("app.module.ext"), 1 } }
end

-- Wrapped over full-width lines: static text is cut, not wrapped ("Meist lieg" on X14, sim pass 3).
local function fullRow(A, text)
  return A.ctx.W:para(text)
end

-- Frame callbacks reach A only through this build's handle: slots outlive the session, A must not stay reachable.
local function frameHandle(A)
  if not A.h then A.h = widgets.handle(A, { A = A }) end
  return A.h
end

local function moduleGet(h)
  local A = h.A
  if not A then return nil end
  if A.moduleWanted ~= nil then return A.moduleWanted end
  return A.ctx and A.ctx.module
end

local function moduleSet(h, _, v)
  local A = h.A
  if A and A.ctx then A.ctx.setModule(v) end
end

local function retryPress(h)
  if h.A then h.A.retryWanted = true end
end

local function moduleRow(A)
  local ctx = A.ctx
  local line = form.addLine(ctx.tr("app.module"))
  ctx.cache.moduleChoices = ctx.cache.moduleChoices or moduleChoices(ctx.tr)
  local h = frameHandle(A)
  form.addChoiceField(line, nil, ctx.cache.moduleChoices, widgets.slot("app.module.get", h, moduleGet),
    widgets.slot("app.module.set", h, moduleSet))
end

local function retryButton(A)
  local ctx = A.ctx
  local line = form.addLine("")
  local slots = form.getFieldSlots(line, { 0 })
  form.addButton(line, slots and slots[1], { text = ctx.tr("app.retry"),
    press = widgets.slot("app.retry", frameHandle(A), retryPress) })
end

local function moduleName(A)
  local key = A.ctx.module == 1 and "app.module.ext" or "app.module.int"
  return A.ctx.tr(key)
end

local function saveRxInfo(A)
  local ctx, f = A.ctx, A.found or {}
  local v = {}
  local okV, ver = pcall(system.getVersion)
  if okV and type(ver) == "table" then v = ver end
  local lines = { "StabiPlus " .. tostring(APP_VERSION) .. " receiver info", "date=" .. ctx.dateText(),
    "ethos=" .. tostring(v.version or "") .. " board=" .. tostring(v.board or ""), "module=" .. tostring(ctx.module),
    "family=" .. tostring(f.family), "id=" .. tostring(f.id), "fw=" .. tostring(f.fwText or ""), "" }
  local ok, err = ctx.fs.write(M.RX_INFO, table.concat(lines, NL))
  A.savedInfo = ok and M.RX_INFO or false
  A.saveErr = err
  ctx.rebuild()
end

local function savePress(h)
  if h.A and h.A.ctx then saveRxInfo(h.A) end
end

-- Screens before the start page (mockups Z-Suche, Z-Kein-Empfaenger, Z-Nicht-unterstuetzt, firmware too old)
local function buildState(A)
  local ctx, tr = A.ctx, A.ctx.tr
  ctx.header = ctx.W:header(tr("ScriptName"), statusText(A))
  if A.phase == "search" then
    -- One short line each; create already runs close to the instruction limit, so no wrapping here.
    ctx.W:text(nil, tr("app.search.head"))
    ctx.W:text(nil, tr("app.search.sub"))
    moduleRow(A)
  elseif A.phase == "noRx" then
    fullRow(A, tr("app.noRx.head"))
    fullRow(A, tr("app.noRx.sub", { module = moduleName(A) }))
    -- Question and hint in one wrapped text; the value half of a line cut the hints on every size.
    for _, k in ipairs({ "power", "bound", "telem", "module" }) do
      fullRow(A, tr("app.noRx." .. k) .. " " .. tr("app.noRx." .. k .. "Sub"))
    end
    moduleRow(A)
    retryButton(A)
  elseif A.phase == "unsupported" then
    local f = A.found or {}
    fullRow(A, tr("app.unsupported.head"))
    fullRow(A, tr("app.unsupported.sub", { module = moduleName(A) }))
    fullRow(A, tr("app.unsupported.read"))
    for _, fact in ipairs({ { "app.fact.family", f.family }, { "app.fact.id", f.id }, { "app.fact.fw", f.fwText } }) do
      form.addStaticText(form.addLine(tr(fact[1])), nil, tostring(fact[2] or "-"))
    end
    fullRow(A, tr("app.unsupported.hint"))
    if A.savedInfo then
      fullRow(A, tr("app.unsupported.saved", { path = A.savedInfo }))
    elseif A.savedInfo == false then
      fullRow(A, tr("app.unsupported.saveFailed", { err = tostring(A.saveErr) }))
    end
    local line = form.addLine("")
    local slots = form.getFieldSlots(line, { 0, 0 })
    local label = A.savedInfo and tr("app.unsupported.saveAgain") or tr("app.unsupported.save")
    local h = frameHandle(A)
    form.addButton(line, slots and slots[1], { text = label, press = widgets.slot("app.save", h, savePress) })
    form.addButton(line, slots and slots[2], { text = tr("app.retry"), press = widgets.slot("app.retry", h, retryPress) })
  elseif A.phase == "fw" then
    local f = A.found or {}
    fullRow(A, tr("app.fw.head"))
    fullRow(A, tr("app.fw.sub", { product = f.product and f.product.name or "?", found = f.fwText or "?",
      need = table.concat(deviceLib.MIN_FW, ".") }))
    fullRow(A, tr("app.fw.hint"))
    moduleRow(A)
    retryButton(A)
  end
end

local function build(A)
  local ctx = A.ctx
  form.clear()
  ctx.W:clear()
  widgets.dropHandles(A)
  A.h = nil
  ctx.header = nil
  A.builds = A.builds + 1
  if A.phase ~= "ready" then
    buildState(A)
  else
    local e = top(A)
    local title = pageTitle(A, e.name)
    if e.page.title then
      local t = safe(A, "title " .. e.name, e.page.title, ctx, e.st)
      if t then title = t end
    end
    ctx.header = ctx.W:header(title, statusText(A))
    widgets.dropHandles(e.st)
    safe(A, "build " .. e.name, e.page.build, ctx, e.st)
  end
  A.wantAt = 0
  A.waiting = nil
  ctx.invalidate()
end

-- Shown while the register description is still being built (wakeup): title of the new page, nothing to press.
-- A.dirty stays set, so the page itself is built once the description is complete.
local function waitPage(A, e)
  local ctx = A.ctx
  form.clear()
  ctx.W:clear()
  widgets.dropHandles(A)
  A.h = nil
  local title = pageTitle(A, e.name)
  if e.page.title then
    local t = safe(A, "title " .. e.name, e.page.title, ctx, e.st)
    if t then title = t end
  end
  ctx.header = ctx.W:header(title, statusText(A))
  A.waiting = e
  ctx.invalidate()
end

local function enterPage(A, entry)
  A.statusOverride = nil
  A.stack[#A.stack + 1] = entry
  A.dirty = true
end

-- Classic devices (RB-30/40, SxR) have no groups and no servo plan: their own page is the start page.
local function homeName(A)
  return A.ctx.caps and A.ctx.caps.classic and "classic" or "home"
end

local function goHome(A)
  local name = homeName(A)
  local page, err = loadPage(name)
  for _, e in ipairs(A.stack) do discard(e, A) end
  A.stack = {}
  if not page then
    logError(A, name, err)
    page = { build = function(ctx) form.addLine(ctx.tr("LoadError")) end }
  end
  enterPage(A, { name = name, page = page, st = {} })
end

-- main.lua gives the files of pages that left back (Ethos 26.2 or newer; nil where app.lua runs without main.lua).
-- Pages still on the stack keep theirs, use() finds them again: on the X18RS each visited page stayed until close.
-- The texts of the tool go with them (ui/i18n.lua): the page that shows next loads only its own groups.
local function releasePages(A)
  if unuse then unuse("pages/") end
  i18n.drop(A.ctx and A.ctx.tr)
end

local function applyNav(A)
  local nav = A.pendingNav
  if not nav then return end
  A.pendingNav = nil
  if A.phase ~= "ready" then return end
  if nav.op == "back" then
    if #A.stack <= 1 then return end
    pop(A)
    releasePages(A)
    A.statusOverride = nil
    A.dirty = true
  elseif nav.op == "home" then
    while #A.stack > 1 do pop(A) end
    releasePages(A)
    A.statusOverride = nil
    A.dirty = true
  else
    if nav.op == "replace" and #A.stack > 1 then
      -- pop clears the flag of the page below, but the new page covers it again: it still owes its leave
      local below = A.stack[#A.stack - 1]
      local wasSuspended = below and below.suspended
      pop(A)
      releasePages(A)
      if wasSuspended then below.suspended = true end
    else
      -- A page that comes back after the pushed one (wizard under the curves page) keeps its state: suspend, not leave
      local e = top(A)
      if e and e.page.suspend then
        e.suspended = true
        safe(A, "suspend " .. e.name, e.page.suspend, A.ctx, e.st)
      else
        leave(A)
      end
    end
    enterPage(A, { name = nav.name, page = nav.page, st = { params = nav.params } })
  end
end

local function capsOf(res)
  local caps = {}
  for k, v in pairs(res.caps or {}) do caps[k] = v end
  caps.family, caps.id, caps.fw = res.family, res.id, res.fw
  caps.name = res.product and res.product.name or nil
  return caps
end

-- Undo, probe results and page caches belong to one receiver; restoring them into another one wrote foreign values.
local function forgetReceiver(ctx)
  ctx.backupUndo, ctx.probeResults = nil, nil
  wipe(ctx.cache)
end

local function onDetected(A, res, silent)
  local ctx = A.ctx
  A.detecting = false
  if res.ok then
    local last = A.lastRx
    if last and (last.module ~= ctx.module or last.family ~= res.family or last.id ~= res.id) then
      forgetReceiver(ctx)
    end
    A.lastRx = { module = ctx.module, family = res.family, id = res.id }
    ctx.device = res
    ctx.caps = capsOf(res)
    ctx.layout, ctx.layoutBuilder = M.lazyLayout(ctx), nil
    ctx.engine:setLayout(ctx.layout)
    ctx.regs:reset()
    if res.classic then
      -- The silent 0xFE that led here is no link error. Classic devices have no servo plan.
      ctx.engine:retry()
      ctx.planState, ctx.planLoaded = nil, true
    else
      -- Loaded on first use (ctx.planState), the start page needs no plan.
      ctx.planState, ctx.planLoaded = nil, nil
    end
    A.phase = "ready"
    goHome(A)
    return
  end
  A.found = res
  local phase = "noRx"
  if res.reason == "unsupported" then phase = "unsupported" elseif res.reason == "fw" then phase = "fw" end
  A.retryAt = ctx.clock() + M.AUTO_RETRY
  if silent and phase == A.phase then return end
  A.phase = phase
  A.savedInfo, A.saveErr = nil, nil
  A.dirty = true
end

local function startDetect(A, silent)
  local ctx = A.ctx
  A.detectRun = A.detectRun + 1
  local run = A.detectRun
  A.detecting = true
  ctx.engine:retry()
  deviceLib.detect(ctx.engine, ctx.products, function(res)
    if run ~= A.detectRun then return end
    onDetected(A, res, silent)
  end)
end

local function restartSearch(A)
  local ctx = A.ctx
  leave(A)
  for _, e in ipairs(A.stack) do discard(e, A) end
  A.stack = {}
  A.detectRun = A.detectRun + 1
  ctx.engine:clear("module")
  ctx.engine:resetLinkCheck()
  ctx.regs:reset()
  ctx.device, ctx.caps, ctx.planState, ctx.planLoaded = nil, nil, nil, true
  forgetReceiver(ctx)
  A.recovering, A.recoverAt, A.restartWanted, A.twoRxShown = nil, nil, nil, nil
  ctx.layout, ctx.layoutBuilder = M.lazyLayout(ctx), nil
  ctx.engine:setLayout(ctx.layout)
  A.phase = "search"
  A.found = nil
  A.dirty = true
  startDetect(A, false)
end

local function applyModule(A)
  local m = A.moduleWanted
  if m == nil then return end
  A.moduleWanted = nil
  local ctx = A.ctx
  if m == ctx.module and A.phase ~= "noRx" then return end
  ctx.link:setModule(m)
  ctx.module = m
  restartSearch(A)
end

M.RECOVER_DT = 3

-- want() skips failed reads, so after a link loss nothing was read again (0 requests in 30 s); 0xFE decides the way back.
local function recover(A)
  local ctx = A.ctx
  local E = ctx.engine
  if A.phase ~= "ready" or A.recovering or not E:quiet() then return end
  local s = E:status()
  if not (s.mode == "offline" or (s.errCount or 0) > 0 or s.twoRx) then return end
  local now = ctx.clock()
  if now < (A.recoverAt or 0) then return end
  A.recoverAt = now + M.RECOVER_DT
  A.recovering = true
  local run = A.detectRun
  -- A classic device never answers 0xFE; any answer on its probe register means it is back.
  local classic = ctx.caps and ctx.caps.classic
  E:push({ op = "read", addr = classic and deviceLib.CLASSIC_PROBE or E.DEVICE_ADDR,
    onDone = function(w)
      A.recovering = false
      local dev = ctx.device
      if run ~= A.detectRun or not dev then return end
      if classic then
        E:retry()
        return
      end
      if dev.family ~= (w & 0xFF) or dev.id ~= ((w >> 8) & 0xFF) then
        -- With two receivers answering either one may win the request; that is no change of receiver.
        if not E:twoRx() then A.restartWanted = true end
        return
      end
      E:retry()
    end,
    onError = function() A.recovering = false end }, E.HIGH)
end

local function twoRxNotice(A)
  local ctx = A.ctx
  if A.phase ~= "ready" then return end
  if not ctx.engine:twoRx() then
    A.twoRxShown = nil
    return
  end
  if A.twoRxShown then return end
  A.twoRxShown = true
  local tr = ctx.tr
  ctx.dialog({ title = tr("app.twoRx.title"), message = tr("app.twoRx.msg"),
    buttons = { { label = tr("app.ok"), action = widgets.dismiss } } })
end

---------------------------------------------------------------------------------------------------------------------
-- Keys

local function isBreak(value)
  return value ~= nil and (value == KEY_EXIT_BREAK or value == KEY_RTN_BREAK)
end

-- Review F1: a close with a record save still queued finished it in one call (45450 instructions with 64 channels).
-- The tool's own ways out wait for the queue (a few wakeups, "Speichere ...") and exit then; only a close Ethos
-- starts itself (model change, power off) still finishes them in close.
local function exitTool(A)
  if A.saves and #A.saves > 0 then
    A.exitWhenSaved = true
    A.statusOverride = A.ctx.tr("app.status.saving")
    return true
  end
  return system and system.exit and pcall(system.exit) or false
end

local function dispatch(A, category, value, x, y)
  local e = top(A)
  if A.phase == "ready" and e and e.page.event then
    if safe(A, "event " .. e.name, e.page.event, A.ctx, e.st, category, value, x, y) then return true end
    if A.closed then return true end
  end
  if category == EVT_KEY and isBreak(value) then
    if A.phase == "ready" and #A.stack > 1 then
      A.ctx.nav.back()
      return true
    end
    -- Left to Ethos, a focused tile swallows the first RTN (focus jumps to the first tile), so the tool closes itself.
    if exitTool(A) then return true end
  end
  return false
end

-- Measured on 26.1.2: RTN press 99, release 35 (~0.1 s later); held, 131 (long) at +0.5..0.73 s, then 67 repeats until
-- the 35. Pages only ever see the break.
M.RTN_FIRST = 99
M.RTN_LONG = 131
M.RTN_REPEAT = 67
-- Longer than the latest measured 131 (0.73 s), so the fallback never acts while the key is still held.
M.RTN_WAIT_S = 1.0
M.RTN_PAIR_S = 1.5
-- RTN held this long always closes the tool: the way out of any page or wizard state that stopped answering.
M.RTN_EXIT_S = 3.0

-- A press whose release did not come acts anyway: Ethos keeps the 35 after some rebuilds and on an unfocused start page.
local function rtnDue(A, now)
  local r = A.rtn
  if not r or r.acted or (now and now - r.last < M.RTN_WAIT_S) then return false end
  r.acted = true
  return dispatch(A, EVT_KEY, KEY_RTN_BREAK)
end

-- An RTN press acts once, on its release: the 35 closes a dialog the press opened earlier (sim pass 4, X2).
local function rtnPress(A, value, x, y)
  local now = A.ctx.clock()
  local r = A.rtn
  if value == M.RTN_FIRST then
    rtnDue(A)
    if A.closed then return true end
    A.rtn = { last = now, first = now, acted = false }
    return true
  end
  -- Left to Ethos, a long RTN closes the whole tool without the page's say (sim pass 6).
  if value == M.RTN_LONG or value == M.RTN_REPEAT then
    if r then
      r.last = now
      -- system.exit runs close at once and close empties A, so nothing may touch the session afterwards
      if not r.acted and now - (r.first or now) >= M.RTN_EXIT_S and system and system.exit then
        exitTool(A)
        -- waiting for a save: the release of this hold must not go back a page meanwhile
        if A.exitWhenSaved then r.acted = true end
        return true
      end
    end
    return true
  end
  if isBreak(value) and r then
    A.rtn = nil
    if not r.acted then return dispatch(A, EVT_KEY, value, x, y) end
    if now - r.last <= M.RTN_PAIR_S then return true end
    return nil
  end
  rtnDue(A, now)
  if A.closed then return true end
  return nil
end

---------------------------------------------------------------------------------------------------------------------
-- Ethos callbacks (main.lua passes the table returned by create back into every callback)

-- into: optional table to fill (main.lua hands over the state Ethos already holds when it creates the app in a wakeup).
function M.create(opts, into)
  local ctx = M.buildCtx(opts)
  local A = into or {}
  A.ctx, A.stack, A.phase, A.dirty, A.builds, A.detectRun, A.wantAt = ctx, {}, "search", false, 0, 0, 0
  ctx.nav = {
    push = function(name, params)
      if not enoughMemory(A, name == "wizard" and M.MEM_WIZARD or M.MEM_PAGE) then return false, "memory" end
      local page, err = loadPage(name)
      if not page then
        logError(A, "page " .. tostring(name), err, true)
        soon(A, name)
        return false, err
      end
      A.pendingNav = { op = "push", name = name, page = page, params = params }
      return true
    end,
    replace = function(name, params)
      if not enoughMemory(A, name == "wizard" and M.MEM_WIZARD or M.MEM_PAGE) then return false, "memory" end
      local page, err = loadPage(name)
      if not page then
        soon(A, name)
        return false, err
      end
      A.pendingNav = { op = "replace", name = name, page = page, params = params }
      return true
    end,
    back = function() A.pendingNav = { op = "back" } return true end,
    home = function() A.pendingNav = { op = "home" } return true end,
  }
  function ctx.rebuild() A.dirty = true end
  -- Record saves from a press run in the next wakeups, one store.saveJob step each (a 64-channel record took about
  -- 28000 instructions in one call; user rule: every call under 10000). done(ok, err) follows the written file.
  A.saves = {}
  function ctx.saveLater(modelPath, rec, opts, done)
    A.saves[#A.saves + 1] = { job = ctx.store.saveJob(ctx.fs, modelPath, rec, opts), done = done }
  end
  -- The wizard asks before each step it loads: its steps never pass through nav.push
  function ctx.enoughMemory(need) return enoughMemory(A, need) end
  function ctx.status(text) A.statusOverride = text end
  function ctx.setModule(m)
    if m == 0 or m == 1 then A.moduleWanted = m end
  end
  build(A)
  startDetect(A, false)
  return A
end

function M.wakeup(A)
  if not A or not A.ctx or A.closed then return end
  local ctx = A.ctx
  safe(A, "title", ctx.W.titleTick, ctx.W)
  safe(A, "engine", ctx.engine.tick, ctx.engine)
  applyModule(A)
  if A.restartWanted then
    A.restartWanted = nil
    if A.phase == "ready" then restartSearch(A) end
  end
  safe(A, "recover", recover, A)
  safe(A, "twoRx", twoRxNotice, A)
  if A.retryWanted then
    A.retryWanted = false
    if not A.detecting then
      A.phase = "search"
      A.dirty = true
      startDetect(A, false)
    end
  end
  if A.phase ~= "ready" and A.phase ~= "search" and not A.detecting and A.retryAt and ctx.clock() >= A.retryAt then
    A.retryAt = nil
    startDetect(A, true)
  end
  -- system.exit runs close at once and close empties A, so nothing after it may touch the session (sim pass 6, X14).
  rtnDue(A, ctx.clock())
  if A.closed then return end
  applyNav(A)
  if A.closed then return end
  -- A page that reads registers is built once the register description is: one part per wakeup (layoutStep), the
  -- page and its wakeup wait meanwhile (a few tenths of a second). The start page reads none (NO_LAYOUT) and builds it
  -- ahead in its idle wakeups (below).
  -- Meanwhile the new page shows its title on an empty form: the old page's buttons must not stay pressable (a second
  -- press on the start page's tile would push the page twice).
  local e0 = top(A)
  if A.phase == "ready" and e0 and not e0.page.NO_LAYOUT and getmetatable(ctx.layout) ~= nil then
    if A.dirty and A.waiting ~= e0 then waitPage(A, e0) end
    if not M.layoutStep(ctx) then return end
  end
  local built = A.dirty
  if A.dirty then
    A.dirty = false
    build(A)
  end
  local e = top(A)
  -- A save step takes this wakeup's page share
  local sv = A.saves and A.saves[1]
  if sv then
    local ok, err = sv.job.step()
    if ok ~= nil then
      table.remove(A.saves, 1)
      if sv.done then safe(A, "save", sv.done, ok, err) end
    end
  elseif A.phase == "ready" and e and e.page.wakeup then
    safe(A, "wakeup " .. e.name, e.page.wakeup, ctx, e.st)
  end
  if A.exitWhenSaved and #A.saves == 0 then
    A.exitWhenSaved = nil
    -- system.exit runs close at once and close empties A
    if system and system.exit then pcall(system.exit) end
    return
  end
  -- The start page reads no register: its idle wakeups build the register description ahead, so the page after it
  -- need not wait (the setup needs it anyway, so the highest heap stays the same)
  if not sv and A.phase == "ready" and e and e.page.NO_LAYOUT and not A.dirty then M.layoutStep(ctx) end
  if A.closed then return end
  ctx.W:refresh()
  if ctx.header then ctx.header:status(statusText(A)) end
  local now = ctx.clock()
  -- A new page's reads are queued in the wakeup after its build (build sets wantAt to 0): both in one call took over
  -- 10000 instructions on the settings page (user rule 30.11.2026)
  if now >= A.wantAt and not built then
    A.wantAt = now + M.WANT_DT
    if wantAddrs(A) then A.wantAt = now end
  end
  safe(A, "errorNotice", errorNotice, A)
  ctx.dialogs:wakeup()
end

function M.paint(A)
  if not A or not A.ctx or A.closed or A.phase ~= "ready" or A.dirty then return end
  local e = top(A)
  if e and e.page.paint then safe(A, "paint " .. e.name, e.page.paint, A.ctx, e.st) end
end

function M.event(A, category, value, x, y)
  if not A or not A.ctx or A.closed then return false end
  if category == EVT_KEY then
    local done = rtnPress(A, value, x, y)
    if done ~= nil then return done end
  end
  return dispatch(A, category, value, x, y)
end

-- Objects of one session that form callbacks capture directly; shared modules in ctx (jobs, plan, ...) stay intact.
M.SESSION_KEYS = { "W", "dialogs", "header", "nav", "engine", "regs", "layout", "radio", "plane", "cache" }

-- Ethos keeps this table or form callbacks after close (sim pass 4: +117 KB per session), so all of it is emptied.
function M.close(A)
  if not A or not A.ctx or A.closed then return end
  -- Saves still queued are finished now (rare: a close right after a press), else the change would be lost
  for _, sv in ipairs(A.saves or {}) do pcall(sv.job.step, math.huge) end
  A.saves = nil
  leave(A)
  local ctx = A.ctx
  -- Nothing may load now: no lazy fields after close (M.LAZY).
  setmetatable(ctx, nil)
  if ctx.plane then ctx.plane:free() end
  ctx.engine:clear("close")
  if ctx.dialogs.free then ctx.dialogs:free() end
  ctx.W:clear()
  widgets.dropHandles(A, true)
  for _, e in ipairs(A.stack) do discard(e, A) end
  for _, k in ipairs(M.SESSION_KEYS) do wipe(ctx[k]) end
  wipe(ctx)
  wipe(A)
  A.closed = true
end

return M
