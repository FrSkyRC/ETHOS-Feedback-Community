-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Settings form of the Auto-Level-Trimm widget; loaded on the first configure only (not needed for flying).
local M = {}

-- Ethos keeps every callback for good: one stable wrapper per field reaches the widget through the current handle.
local SLOTS = {}
local function slot(key, h, fn, arg)
  local s = SLOTS[key]
  if not s then
    s = {}
    s.call = function(...)
      local f, sh = s.fn, s.h
      if f and sh then return f(sh, s.arg, ...) end
      return nil
    end
    SLOTS[key] = s
  end
  s.h, s.fn, s.arg = h, fn, arg
  return s.call
end

-- Weak: the module-level slots must not keep a widget Ethos deleted alive.
local WEAK = { __mode = "v" }

local function cfgGet(h, name)
  local w = h.w
  if not w or not w.cfg then return nil end
  return w.cfg[name]
end

local function cfgSet(h, name, value)
  local w = h.w
  if not w or not w.cfg then return end
  w.cfg[name] = value
  w.cfgRev = w.cfgRev + 1
  if name == "srcAil" then w.src.ail = {} end
  if name == "srcEle" then w.src.ele = {} end
  w.rev = w.rev + 1
end

-- Option tables once per language pair (numbers and texts only).
local MODULE_CHOICES = {}
local function moduleChoices(tr)
  local int, ext = tr("app.module.int"), tr("app.module.ext")
  local key = int .. "/" .. ext
  local c = MODULE_CHOICES[key]
  if not c then
    c = { { int, 0 }, { ext, 1 } }
    MODULE_CHOICES[key] = c
  end
  return c
end

function M.drop(w)
  local h = w.cfgHandle
  if h then
    h.w = nil
    w.cfgHandle = nil
  end
end

local BOOLS = { { "revAil", "trim.cfg.revAil" }, { "revEle", "trim.cfg.revEle" } }
local BOOLS2 = { { "touch", "trim.cfg.touch" }, { "tone", "trim.cfg.tone" }, { "haptic", "trim.cfg.haptic" } }

function M.configure(w, trim)
  M.drop(w)
  local h = setmetatable({ w = w }, WEAK)
  w.cfgHandle = h
  local tr = w.tr
  local function line(key) return form.addLine(tr(key)) end
  form.addSourceField(line("trim.cfg.srcAil"), nil, slot("get.srcAil", h, cfgGet, "srcAil"),
    slot("set.srcAil", h, cfgSet, "srcAil"))
  form.addSourceField(line("trim.cfg.srcEle"), nil, slot("get.srcEle", h, cfgGet, "srcEle"),
    slot("set.srcEle", h, cfgSet, "srcEle"))
  for _, b in ipairs(BOOLS) do
    form.addBooleanField(line(b[2]), nil, slot("get." .. b[1], h, cfgGet, b[1]), slot("set." .. b[1], h, cfgSet, b[1]))
  end
  form.addNumberField(line("trim.cfg.step"), nil, 1, trim.STEP_MAX, slot("get.step", h, cfgGet, "step"),
    slot("set.step", h, cfgSet, "step"))
  for _, b in ipairs(BOOLS2) do
    if b[1] ~= "touch" or w.hasTouch then
      form.addBooleanField(line(b[2]), nil, slot("get." .. b[1], h, cfgGet, b[1]),
        slot("set." .. b[1], h, cfgSet, b[1]))
    end
  end
  form.addChoiceField(line("app.module"), nil, moduleChoices(tr), slot("get.module", h, cfgGet, "module"),
    slot("set.module", h, cfgSet, "module"))
end

return M
