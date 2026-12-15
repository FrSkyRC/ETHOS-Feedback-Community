-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Supported receivers: families, ids, names, SupportFields and CaliPrefix as in FrSky Stabilizer 3.0.15
-- SupportFields: 1 basic (0xA4), 2 group 1, 3 group 2, 4 six-axis calibration; pins = servo outputs of the product
-- pins and mount (i18n key of the manual's "... forwards the nose direction" note) checked in the FrSky manuals listed in
-- docs/INTERFACES.md section 4b; products without a mount key get the generic wiz.s2.hint
local M = {}

M.families = {
  {
    id = 2,
    name = "Receiver",
    products = {
      { id = 36, name = "TD SR12", supportFields = { 1, 2, 3, 4 }, caliPrefix = "ap_sr12p", pins = 12,
        mount = "prod.mount.antPins" },
      { id = 37, name = "TD SR18", supportFields = { 1, 2, 3, 4 }, caliPrefix = "td_sr18", pins = 18,
        mount = "prod.mount.sr18" },
      { id = 38, name = "TD SR10", supportFields = { 1, 2, 3, 4 }, caliPrefix = "ap_sr10p", pins = 10,
        mount = "prod.mount.antPins" },
      { id = 39, name = "TD SR6", supportFields = { 1, 2, 3, 4 }, caliPrefix = "td_sr6", pins = 6,
        mount = "prod.mount.antPins" },
      { id = 50, name = "TW SR12", supportFields = { 1, 2, 3, 4 }, caliPrefix = "ap_sr12p", pins = 12,
        mount = "prod.mount.antenna" },
      { id = 58, name = "TW SR8", supportFields = { 1, 2, 3, 4 }, caliPrefix = "ap_sr8", pins = 8,
        mount = "prod.mount.sr8" },
      { id = 59, name = "TW SR10", supportFields = { 1, 2, 3, 4 }, caliPrefix = "ap_sr8", pins = 10,
        mount = "prod.mount.twsr10" },
      { id = 64, name = "Archer+ SR10+", supportFields = { 2, 3, 4 }, caliPrefix = "ap_sr10p", pins = 10,
        mount = "prod.mount.antenna" },
      { id = 68, name = "Archer+ SR8", supportFields = { 2, 3, 4 }, caliPrefix = "ap_sr8", pins = 8,
        mount = "prod.mount.sr8" },
      { id = 76, name = "Archer+ SR12+", supportFields = { 2, 3, 4 }, caliPrefix = "ap_sr12p", pins = 12,
        mount = "prod.mount.antenna" },
      { id = 79, name = "SR6 Mini", supportFields = { 2, 3, 4 }, caliPrefix = "ap_sr6_mini", pins = 6,
        mount = "prod.mount.antenna" },
      { id = 80, name = "SR6 Mini E", supportFields = { 2, 3, 4 }, caliPrefix = "ap_sr6_mini", pins = 6,
        mount = "prod.mount.antenna" },
      -- No FrSky manual found for the SR6BL15A: 6 outputs and its mounting are unverified
      { id = 81, name = "SR6BL15A", supportFields = { 2, 3, 4 }, caliPrefix = "sr6bl15a", pins = 6 },
      { id = 82, name = "SR6Lite", supportFields = { 2, 3, 4 }, caliPrefix = "sr6l", pins = 6,
        mount = "prod.mount.sr6l" },
    },
  },
  {
    id = 3,
    name = "Sensor",
    products = {
      -- Output count of the RB35(S) is not confirmed by a manual, so no pin hints are derived for it.
      -- rbx: gyro mode switch, modes per switch position and heading hold gains (0xBA-0xBC / 0xD4-0xD6). No field 4:
      -- FrSky's RB tools calibrate the box on its own address (RB35S_Calibration, 0x0F00 0x60), here pages/rbbox.lua.
      -- Fields 2, 3 as FrSky's RB35_S 2.1.6 stab tool: the gyro (IMU) mode sits on the box (pages/rbbox.lua).
      { id = 22, name = "RB35(S)", supportFields = { 2, 3 }, caliPrefix = "rb35s", pins = nil, rbx = true },
      -- From FrSky's RB25_S tool 2.1.8 (ETHOS-Feedback-Community); its gyro (IMU) mode sits on the box address
      -- (pages/rbbox.lua), not on 0x0C30; output count not confirmed by a manual
      { id = 23, name = "RB25(S)", supportFields = { 2, 3 }, caliPrefix = "rb35s", pins = nil, rbx = true },
    },
  },
}

M.MOUNT_GENERIC = "wiz.s2.hint"

-- FrSky's own position pictures (StabilizerConfig cali/<CaliPrefix>/cali_1..6.png, 272 x 220, in gfx/rx/<prefix>/;
-- user decision 6.12.2026): 1 label up, 2 label down, 3 arrow down, 4 arrow up, 5 on the side arrow left, 6 arrow right.
-- RB-35/RB-25 have their own (pages/rbbox.lua).
M.PIC_DIR = "gfx/rx/"
M.PICS = { ap_sr8 = true, ap_sr10p = true, ap_sr12p = true, ap_sr6_mini = true, td_sr6 = true, td_sr18 = true,
  sr6l = true, sr6bl15a = true }

function M.picturePath(prefix, n)
  if not (prefix and M.PICS[prefix]) then return nil end
  return M.PIC_DIR .. prefix .. "/cali_" .. n .. ".png"
end

local function lookup(family, id)
  for _, fam in ipairs(M.families) do
    if fam.id == family then
      for _, p in ipairs(fam.products) do
        if p.id == id then return fam, p end
      end
    end
  end
  return nil
end

function M.find(family, id)
  local fam, p = lookup(family, id)
  if not p then return nil end
  return { family = fam.id, familyName = fam.name, id = p.id, name = p.name,
    supportFields = p.supportFields, caliPrefix = p.caliPrefix, pins = p.pins, mount = p.mount, rbx = p.rbx }
end

function M.caps(product)
  local has = {}
  for _, f in ipairs(product.supportFields) do has[f] = true end
  return { basic = has[1] == true, g1 = has[2] == true, g2 = has[3] == true, cali6 = has[4] == true, pins = product.pins,
    caliPrefix = product.caliPrefix, rbx = product.rbx == true }
end

-- Mounting note for wizard step 2; caps or product (both carry family and id), unknown receivers get the generic text.
function M.mountHintKey(c)
  if type(c) ~= "table" then return M.MOUNT_GENERIC end
  local _, p = lookup(c.family or 2, c.id)
  return (p and p.mount) or M.MOUNT_GENERIC
end

return M
