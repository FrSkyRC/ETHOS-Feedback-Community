-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Translations: tr(key, params) from one language table (new() also falls back to en); unknown placeholders stay visible.
local M = {}

M.FALLBACK = "en"
M.SUPPORTED = { de = true, en = true }

-- Ethos reports locales like "de", "de-CH" or "DE"; only the language part selects a file.
function M.normalize(locale)
  local lang = tostring(locale or ""):lower():match("^(%a%a)")
  if lang and M.SUPPORTED[lang] then return lang end
  return M.FALLBACK
end

-- A Lua callback inside gsub runs non-yieldable and piles up the radio's instruction count over idle wakeups.
function M.format(text, params)
  if params == nil or not text:find("{{", 1, true) then return text end
  local repl = {}
  for k, v in pairs(params) do repl[k] = tostring(v) end
  return (text:gsub("{{([%w_]+)}}", repl))
end

-- tables = {de = {...}, en = {...}}; returns tr bound to the selected locale.
function M.new(tables, locale)
  local lang = M.normalize(locale)
  local primary = tables[lang] or {}
  local fallback = tables[M.FALLBACK] or {}
  local function tr(key, params)
    local text = primary[key]
    if text == nil then text = fallback[key] end
    if text == nil then return tostring(key) end
    return M.format(text, params)
  end
  return tr, lang
end

-- Group of a key: the part before the first dot ("wizb.title" -> "wizb"); keys without a dot are in "base".
-- Each group is its own file i18n/<lang>/<group>.lua, so the heap holds only the texts the open page shows.
function M.group(key)
  return key:match("^([^%.]+)%.") or "base"
end

-- tr -> { cache = its loaded groups, fetch = fetch(group) } for warm() and drop(); weak: a tr nobody holds goes.
local slots = setmetatable({}, { __mode = "k" })

-- loadfile, not use(): a module loaded through use() stays on the heap until close, a group must go with drop().
local function defaultLoader(lang, group)
  if loadfile == nil then return nil end
  local chunk = loadfile("i18n/" .. lang .. "/" .. group .. ".lua")
  if not chunk then return nil end
  local ok, t = pcall(chunk)
  if ok and type(t) == "table" then return t end
  return nil
end

-- loader(lang, group) returns the string table of one group; defaults to the file i18n/<lang>/<group>.lua.
-- Only the one language (the whole second one cost 89 KB, 64-bit test run). de and en hold the same keys
-- (test_i18n), so a key missing here is missing in both.
function M.load(locale, loader)
  loader = loader or defaultLoader
  local lang = M.normalize(locale)
  local cache = {}
  -- Second result: true when this call read the file.
  local function fetch(g)
    local t = cache[g]
    if t ~= nil then return t, false end
    t = loader(lang, g) or false
    cache[g] = t
    return t, true
  end
  local function tr(key, params)
    if type(key) ~= "string" then return tostring(key) end
    local t = fetch(M.group(key))
    local text = t and t[key]
    if not text then return key end
    return M.format(text, params)
  end
  slots[tr] = { cache = cache, fetch = fetch }
  return tr, lang
end

-- Loads one group ahead of its first text; true when this call read the file. The radio charges the parser to the
-- callback that compiles: the wizard loads its groups one per wakeup, apart from the wakeup that builds the form.
function M.warm(tr, group)
  local slot = slots[tr]
  if not slot then return false end
  local _, read = slot.fetch(group)
  return read
end

-- Gives the loaded groups of tr back (app.lua when a page leaves); its next call loads only the groups it needs.
-- Only that tr: the widget keeps its own, it would else compile its texts again inside paint.
function M.drop(tr)
  local slot = slots[tr]
  if not slot then return end
  for g in pairs(slot.cache) do slot.cache[g] = nil end
end

return M
