-- Minimal "Heli FBL" category in the model wizard (Ethos 27.0.0)
-- CH1 Aileron, CH2 Elevator, CH3 Collective, CH4 Rudder, CH5 Throttle
-- To be copied in /scripts/wizard-heli/ (main.lua, mask_heli.png, heli.png)

local CHANNELS = {
  {key="heli_ailerons", name="Aileron"},
  {key="heli_elevators", name="Elevator"},
  {key="heli_pitch", name="Collective"},
  {key="heli_rudders", name="Rudder"},
  {key="throttle", name="Throttle"},
}
local PICTURE = "heli.png"
local FOLDER = "BITMAPS:/models"
local nameFilled

local function wizardInit()
  nameFilled = false
end

-- the model picture must be in the models pictures folder
local function copyPicture()
  local destination = FOLDER .. "/" .. PICTURE
  if not os.stat(destination) then
    os.mkdir("BITMAPS:")
    os.mkdir(FOLDER)
    return os.copy(PICTURE, destination)
  end
  return true
end

local function buildPage()
  for channel, item in ipairs(CHANNELS) do
    form.addStaticText(form.addLine("CH" .. channel), nil, item.name)
  end
end

local function createMixes()
  for channel, item in ipairs(CHANNELS) do
    model.createMix(item.key, {channels={channel}})
  end
  -- run is called again when a page changes: name and picture filled once
  if not nameFilled then
    model.name("Heli FBL")
    if copyPicture() then
      model.bitmap(PICTURE)
    end
    nameFilled = true
  end
end

local function init()
  system.registerWizard("Heli FBL", lcd.loadMask("mask_heli.png"), {
    {title="Heli FBL: Channels", init=wizardInit, build=buildPage, run=createMixes},
  }, MODEL_TYPE_HELI)
end

return {init=init}
