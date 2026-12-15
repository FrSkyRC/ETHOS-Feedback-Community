-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- StabiPlus: setup tool for FrSky SR stabilizer receivers (Ethos 26 or newer).
-- The project's only version number: tools/package.py writes it into the Suite manifest, a release tag is "v" plus it (vX.Y.Z).
local VERSION = "1.0.0"
local MIN_ETHOS = {26, 0, 0}
-- Lua RAM the tool needs before it opens (X18RS, Ethos 26.1.2 simulator, 2026-11-08): the first open compiles app.lua
-- and the start page (about 490 KB), a later open only builds the session. From Ethos 26.2 close gives the modules
-- back, so every open is a first open again; MEM_REOPEN is left for older Ethos. With 44 other scripts the radio had 577 KB
-- free; the tool opened with 116 KB left and the next page made Ethos kill Lua and then crash (fixed in 26.2.0-RC7).
local MEM_OPEN = 650 * 1024
local MEM_REOPEN = 300 * 1024

-- Private global table so other scripts cannot overwrite our names (same idea as FrSky 3.0.14).
local env = setmetatable({}, { __index = _G })
env._G = env

function env.loadfile(path, mode, givenEnv)
  return _G.loadfile(path, mode, givenEnv or env)
end

-- Debug info (line numbers, local and upvalue names) is about two thirds of a compiled file's Lua RAM: settings.lua
-- takes 85 KB with it and 31 KB without (X18RS simulator 26.2.0, 2026-12-06). So every module is compiled, dumped
-- without it and loaded again from the dump. Runtime errors then name no file and line: a global STABIPLUS_DEBUG keeps
-- the debug info (the structural tests read upvalue names through it).
local STRIP = rawget(_G, "STABIPLUS_DEBUG") == nil
local function compile(path)
  local chunk, err = env.loadfile(path)
  if not (chunk and STRIP and string.dump) then return chunk, err end
  local ok, bin = pcall(string.dump, chunk, true)
  if not ok or type(bin) ~= "string" then return chunk end
  -- The full copy goes before the small one is built, so loading never needs both at once.
  chunk = nil
  local small = load(bin, "=" .. path, "b", env)
  if small then return small end
  return env.loadfile(path)
end

-- Each module file is executed once; later calls return the same table. Released modules (releaseModules below) stay
-- reachable through a weak table while someone still holds them, so a reopen never loads a second copy.
local loaded = {}
local released = setmetatable({}, { __mode = "v" })
local function use(path)
  local mod = loaded[path] or released[path]
  if mod == nil then
    local chunk, err = compile(path)
    if not chunk then
      error("use(" .. tostring(path) .. "): " .. tostring(err), 2)
    end
    mod = chunk()
    if mod == nil then mod = true end
  end
  loaded[path] = mod
  return mod
end
env.use = use
env.APP_VERSION = VERSION

-- Names for registering at power-on: a tiny fixed table, so no translations are loaded and kept for good while the
-- tool is never opened. Same texts as base.lua (ScriptName) and trim.lua (trim.name) in i18n/de and i18n/en.
local NAMES = {
  de = { tool = "StabiPlus", trim = "Auto-Level-Trimm" },
  en = { tool = "StabiPlus", trim = "Auto-level trim" },
}
local function name(key)
  local lang = tostring(system.getLocale and system.getLocale() or "en"):lower():sub(1, 2)
  return (NAMES[lang] or NAMES.en)[key]
end

-- i18n is optional here: the version message must work even if ui/i18n.lua is missing or broken.
local translate = false
local function text(key, fallback, params)
  if translate == false then
    translate = nil
    local ok, i18n = pcall(use, "ui/i18n.lua")
    if ok and type(i18n) == "table" and type(i18n.load) == "function" then
      local locale = system.getLocale and system.getLocale() or "en"
      local okLoad, tr = pcall(i18n.load, locale)
      if okLoad and type(tr) == "function" then translate = tr end
    end
  end
  if translate then
    local ok, s = pcall(translate, key, params)
    if ok and type(s) == "string" and s ~= key then return s end
  end
  if params == nil then return fallback end
  -- No Lua callback inside gsub: it would count against the radio's instruction limit (ui/i18n.lua).
  local repl = {}
  for k, v in pairs(params) do repl[k] = tostring(v) end
  return (fallback:gsub("{{(%w+)}}", repl))
end

local function ethosVersion()
  local ok, v = pcall(system.getVersion)
  if not ok or type(v) ~= "table" then return {0, 0, 0} end
  return {tonumber(v.major) or 0, tonumber(v.minor) or 0, tonumber(v.revision) or 0}
end

local function atLeast(have, need)
  for i = 1, 3 do
    if have[i] ~= need[i] then return have[i] > need[i] end
  end
  return true
end

-- Free Lua RAM in bytes after a full collection if needed, nil where Ethos cannot tell.
local function memFree(need)
  if not (system.getMemoryUsage) then return nil end
  local ok, m = pcall(system.getMemoryUsage)
  local free = ok and type(m) == "table" and tonumber(m.luaRamAvailable) or nil
  if free and free < need then
    collectgarbage()
    ok, m = pcall(system.getMemoryUsage)
    free = ok and type(m) == "table" and tonumber(m.luaRamAvailable) or free
  end
  return free
end

local app = nil
local blocked = true

-- Released modules (close and unuse below) need a host that lets go of a closed session's callbacks: Ethos 26.2 does
-- (X18RS simulator: 7 KB left after close, flat over four sessions). An older simulator kept every callback, so the
-- locals of a released module would stay while its table went and each reopen would add a copy; there they stay loaded.
local RELEASE_ETHOS = {26, 2, 0}
local keepModules = nil
local function keeping()
  if keepModules == nil then keepModules = not atLeast(ethosVersion(), RELEASE_ETHOS) end
  return keepModules
end

local function release(prefix)
  for path, mod in pairs(loaded) do
    if path:sub(1, #prefix) == prefix then
      released[path] = mod
      loaded[path] = nil
    end
  end
end

-- app.lua gives the page files back when a page leaves (pages still on the stack hold theirs and are found again).
function env.unuse(prefix)
  if not keeping() then release(prefix) end
end

-- Tool and widget would poll the same receiver link; the widget pauses while the tool is open.
local shared = use("widget/shared.lua")
-- Sessions not closed yet; weak, so main.lua itself never keeps one alive.
local open = setmetatable({}, { __mode = "k" })

-- Short lines: Ethos cuts a line label at about half the screen.
local function showMessage(...)
  form.clear()
  form.addLine(text("ScriptName", "StabiPlus") .. " " .. VERSION)
  for _, line in ipairs({ ... }) do form.addLine(line) end
end

local function create()
  blocked = true
  local have = ethosVersion()
  if not atLeast(have, MIN_ETHOS) then
    local need = table.concat(MIN_ETHOS, ".", 1, 2)
    showMessage(text("EthosTooOld", "Ethos {{need}} or newer required", {need = need}),
      text("EthosFound", "Installed: Ethos {{found}}", {found = table.concat(have, ".")}))
    return {}
  end
  -- A session Ethos never closed would otherwise stay on the heap for good (and count against the check below).
  for old in pairs(open) do
    open[old] = nil
    if app and app.close then pcall(app.close, old) end
  end
  local need = app == nil and MEM_OPEN or MEM_REOPEN
  local free = memFree(need)
  if free and free < need then
    local params = { free = free // 1024, need = need // 1024 }
    showMessage(text("app.mem.title", "Not enough Lua memory"), text("app.mem.free", "{{free}} KB free, {{need}} KB needed",
      params), text("app.mem.fix", "Restart the radio"), text("app.mem.fix2", "Or delete Lua scripts"))
    return {}
  end
  if app == nil then
    local ok, res = pcall(use, "app.lua")
    if not ok or type(res) ~= "table" then
      print("StabiPlus: app.lua failed: " .. tostring(res))
      showMessage(text("LoadError", "Script files damaged, reinstall"), tostring(res))
      return {}
    end
    app = res
  end
  blocked = false
  pcall(shared.toolStart, os.clock())
  -- The app is built in the first wakeup: create has a per-call instruction limit of about 20000, and the first page
  -- compiles its text groups (ui/i18n.lua) on their first use (test_idle_budget).
  local state = { deferred = true }
  open[state] = true
  return state
end

-- Review F: create and the parts of wakeup outside app's own safe() ran unprotected; an error there left an empty
-- screen. A failed start shows its message; later errors go to the app, which shows the first one once.
local function failed(state, where, err)
  print("StabiPlus: " .. where .. ": " .. tostring(err))
  if app and app.reportError and state and not state.deferred then pcall(app.reportError, state, where, err) end
end

local function startDeferred(state)
  state.deferred = nil
  if not app.create then return end
  local ok, err = pcall(app.create, nil, state)
  if not ok then
    print("StabiPlus: create: " .. tostring(err))
    blocked = true
    showMessage(text("LoadError", "Script could not be loaded"), tostring(err))
  end
end

local function wakeup(state)
  if blocked then return end
  pcall(shared.toolTick, os.clock())
  if state and state.deferred then return startDeferred(state) end
  if app.wakeup then
    local ok, err = pcall(app.wakeup, state)
    if not ok then failed(state, "wakeup", err) end
  end
end

local function paint(state)
  if not blocked and not (state and state.deferred) and app.paint then
    local ok, err = pcall(app.paint, state)
    if not ok then failed(state, "paint", err) end
  end
end

local function event(state, category, value, x, y)
  if not blocked and not (state and state.deferred) and app.event then
    local ok, res = pcall(app.event, state, category, value, x, y)
    if ok then return res end
    failed(state, "event", res)
  end
  return false
end

-- Everything the tool loaded (app, pages, core, translations) is given back on close: on the X18RS about 430 KB stayed
-- in use until power-off. The widget/* files stay in `loaded`, the trim widget may be running. A released module someone
-- still holds (the widget's ui/i18n.lua and ui/theme.lua) survives in `released`, so a reopen never loads a second copy.
-- Before Ethos 26.2 only the translations go, as up to 0.2.2.
local WIDGET = { ["widget/"] = true }
local function releaseModules()
  translate = false
  if keeping() then
    if loaded["ui/i18n.lua"] ~= nil then
      released["ui/i18n.lua"] = loaded["ui/i18n.lua"]
      loaded["ui/i18n.lua"] = nil
    end
    return
  end
  app = nil
  for path in pairs(loaded) do
    local dir = path:match("^[^/]*/")
    if not (dir and WIDGET[dir]) then
      released[path] = loaded[path]
      loaded[path] = nil
    end
  end
end

local function close(state)
  if state ~= nil then open[state] = nil end
  if not blocked and not (state and state.deferred) and app.close then pcall(app.close, state) end
  -- A late close of a session create already replaced must not stop the one still open.
  if next(open) ~= nil then return end
  pcall(shared.toolStop)
  blocked = true
  releaseModules()
  -- Frees the session, its bitmaps and the released modules now, not at some later allocation inside another script.
  collectgarbage()
  collectgarbage()
end

---------------------------------------------------------------------------------------------------------------------
-- Auto-Level-Trimm widget (widget/trim.lua), loaded on its first create; a broken file only disables the widget.

local trim = false
local trimFailed = {}

local function trimMod()
  if trim == false then
    trim = nil
    if atLeast(ethosVersion(), MIN_ETHOS) then
      local ok, res = pcall(use, "widget/trim.lua")
      if ok and type(res) == "table" then
        trim = res
      else
        print("StabiPlus: widget/trim.lua failed: " .. tostring(res))
      end
    end
  end
  return trim
end

-- Errors are printed once per callback name, a widget must never stop the main screen.
local function trimCall(name, ...)
  local m = trimMod()
  local fn = m and m[name]
  if not fn then return nil end
  local ok, res = pcall(fn, ...)
  if not ok then
    if not trimFailed[name] then
      trimFailed[name] = true
      print("StabiPlus: widget " .. name .. ": " .. tostring(res))
    end
    return nil
  end
  return res
end

local function trimCreate() return trimCall("create") or {} end
local function trimWakeup(w) trimCall("wakeup", w) end
local function trimPaint(w) trimCall("paint", w) end
local function trimEvent(w, category, value, x, y) return trimCall("event", w, category, value, x, y) == true end
local function trimConfigure(w) trimCall("configure", w) end
local function trimRead(w) trimCall("read", w) end
local function trimWrite(w) trimCall("write", w) end
local function trimDestroy(w) trimCall("destroy", w) end

local function init()
  if system.registerWidget then
    system.registerWidget({
      key = "stbtrim",
      name = name("trim"),
      create = trimCreate,
      wakeup = trimWakeup,
      paint = trimPaint,
      event = trimEvent,
      configure = trimConfigure,
      read = trimRead,
      write = trimWrite,
      destroy = trimDestroy,
      title = false,
    })
  end
  system.registerSystemTool({
    name = name("tool"),
    icon = lcd.loadMask("gfx/icon.png"),
    create = create,
    wakeup = wakeup,
    paint = paint,
    event = event,
    close = close,
  })
end

-- use: tests reach the module instances main.lua loaded (widget/shared.lua, widget/trim.lua) through it.
return { init = init, use = use }
