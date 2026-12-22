-- Lua Wizard category example: a "Jet" category in the model wizard
-- (system.registerWizard()), next to Plane, Glider, Heli...
--
-- The first page chooses the layout, it gives the defaults of the next pages:
--   Canard delta (like J-10): elevons, canard, thrust vectoring in High Alpha
--   Tailerons, 2 rudders (like F-22): flaps, airbrake with the rudders, 2 nozzles
--   Tailerons, LEX (like F-18): flaps, leading edge flaps, airbrake
--   Tailerons, flaperons (like F-35): flaps in the flaperons, leading edge flaps
-- Then: Power (turbines, landing gear), Surfaces, Flaps, Vectoring, Flight modes
-- and Mixes (the percentages), then the channels review and the model name and
-- picture, pre-filled with the layout (e.g. "Jet F-22" and jet-f22.png): they follow
-- the layout until the user changes them. The picture of the layout is copied in the
-- models pictures folder (bitmaps/models, on the SD card or in the radio, as set in
-- the radio settings) when it is not there yet.
--
-- The model is a plane (MODEL_TYPE_PLANE, Ethos 27.0.0): the ailerons, elevators,
-- rudders and throttle are the mixes of the planes (with their trims), the other
-- surfaces are free mixes. The flight modes are created with the mixes.
--
-- Signs: as in the mixes of the planes, the left output of a pair gets the
-- opposite of the right one when the surfaces move in opposite directions
-- (ailerons, tailerons in roll), the same value otherwise. The rudders mix gives
-- the opposite values to the 2 rudders: once the rudders move the right way, the
-- toe-in (airbrake) is a negative offset on both channels.
-- A flap down is a negative offset. Check each surface before the first flight
-- (Model / Outputs: invert the channel when it moves the wrong way).
--
-- The Layout page shows the 4 layouts as pictures, the Surfaces, Flaps and Vectoring
-- pages show the picture of the chosen layout next to the choices: the surfaces of
-- the model light up in their colour (orange: ailerons, elevons, flaperons; blue:
-- tailerons; purple: rudders; cyan: canard; yellow: flaps; teal: leading edge flaps;
-- red: thrust vectoring). The pictures are in pictures/ (see pictures/README.md).
--
-- To be copied in /scripts/wizard-jet/ (main.lua, jet.png and pictures/) on the radio.

local icon = lcd.loadMask("jet.png")

local LAYOUT_CANARD = 0
local LAYOUT_TAILERONS = 1
local LAYOUT_LEX = 2
local LAYOUT_FLAPERONS = 3

local GEAR_NONE = 0
local GEAR_BRAKES = 1
local GEAR_STEERING = 2

local FLAPS_NONE = 0
local FLAPS_CHANNELS = 1
local FLAPS_IN_FLAPERONS = 2

local AIRBRAKE_NONE = 0
local AIRBRAKE_CHANNEL = 1
local AIRBRAKE_RUDDERS = 2

local TV_NONE = 0
local TV_PITCH = 1
local TV_PITCH_YAW = 2
local TV_NOZZLES = 3

local TV_ALWAYS = 0
local TV_SWITCH = 1
local TV_HIGH_ALPHA = 2

-- Switches indexes: SA = 0, SB = 1...
local SB, SC, SD, SE, SF = 1, 2, 3, 4, 5
local UP, MIDDLE, DOWN = 0, 1, 2

-- The pictures: <name>.png is the tile of the Layout page, <name>_base.png the top view
-- with grey surfaces, <name>_<surface>.png a surface in its colour at {x, y, w, h} in
-- the top view (pictures/make_pictures.py)
local PICTURES = {
  [LAYOUT_CANARD] = {name="j10", label={"Canard delta"}, example="like J-10", width=183, height=320, tileWidth=137, tileHeight=240,
                     surfaces={ailerons={0, 246, 183, 12}, rudders={90, 271, 3, 26}, canard={50, 97, 83, 48}, tv={83, 298, 17, 19}}},
  [LAYOUT_TAILERONS] = {name="f22", label={"Tailerons", "2 rudders"}, example="like F-22", width=232, height=320, tileWidth=174, tileHeight=240,
                        surfaces={ailerons={15, 233, 202, 20}, tailerons={41, 267, 150, 52}, rudders={65, 221, 102, 67}, flaps={39, 234, 154, 28}}},
  [LAYOUT_LEX] = {name="f18", label={"Tailerons", "LEX"}, example="like F-18", width=225, height=320, tileWidth=169, tileHeight=240,
                  surfaces={ailerons={3, 219, 219, 13}, tailerons={53, 272, 118, 47}, rudders={79, 228, 66, 71}, flaps={41, 213, 143, 23}, lef={4, 161, 216, 47}}},
  [LAYOUT_FLAPERONS] = {name="f35", label={"Tailerons", "flaperons"}, example="like F-35", width=221, height=320, tileWidth=165, tileHeight=240,
                        surfaces={ailerons={0, 228, 221, 26}, tailerons={35, 270, 151, 50}, rudders={60, 234, 101, 79}, lef={0, 146, 221, 68}}},
}

-- The bitmaps of the current page, loaded when they are first drawn. Each page starts a new
-- table (newPage()): the bitmaps of the other pages can be freed
local bitmaps = {}

local function newPage()
  bitmaps = {}
end
local function getBitmap(name)
  local bitmap = bitmaps[name]
  if not bitmap then
    bitmap = lcd.loadBitmap("pictures/" .. name .. ".png")
    bitmaps[name] = bitmap
  end
  return bitmap
end

local function stick(member)
  return system.getSource({category=CATEGORY_ANALOG, member=member})
end

local function switchPosition(switch, position)
  return system.getSource({category=CATEGORY_SWITCH_POSITION, member=switch * 3 + position})
end

local function flightModeSource(index)
  return system.getSource({category=CATEGORY_FLIGHT_MODE, member=index})
end

-- The configuration, the defaults depend on the layout
local c

local function setLayout(layout)
  c = {
    layout = layout,
    throttles = 1,
    gear = GEAR_STEERING,
    gearSwitch = system.getSource({category=CATEGORY_SWITCH, member=SF}),
    brakes = system.getSource({category=CATEGORY_NONE, member=0}),
    ailerons = 2,
    canards = 0,
    tailerons = 2,
    rudders = 2,
    flaps = FLAPS_NONE,
    lef = 0,
    airbrake = AIRBRAKE_NONE,
    airbrakeSwitch = switchPosition(SD, DOWN),
    toeInTakeOff = false,
    tv = TV_NONE,
    tvActive = TV_HIGH_ALPHA,
    tvSwitch = switchPosition(SE, DOWN),
    modes = {
      {name="Take-off", enabled=true, condition=switchPosition(SB, MIDDLE)},
      {name="Landing", enabled=true, condition=switchPosition(SB, DOWN)},
      {name="High Alpha", enabled=false, condition=switchPosition(SC, DOWN)},
    },
    -- the percentages (Mixes page)
    w = {
      aileron = 100,
      elevator = 100,
      tailerons = 40,
      canard = -45,
      canardExpo = 30,
      canardHighAlpha = -70,
      rudder = 100,
      noseWheel = 80,
      tvPitch = 50,
      tvYaw = 50,
      tvRoll = 30,
      toeIn = 60,
      flapsTakeOff = 0,
      flapsLanding = 50,
      lefTakeOff = 0,
      lefLanding = 40,
    },
  }

  if layout == LAYOUT_CANARD then
    c.canards = 1
    c.tailerons = 0
    c.rudders = 1
    c.tv = TV_PITCH
    c.modes[3].enabled = true
    c.w.elevator = 60
  elseif layout == LAYOUT_TAILERONS then
    c.flaps = FLAPS_CHANNELS
    c.airbrake = AIRBRAKE_RUDDERS
    c.tv = TV_NOZZLES
    c.modes[3].enabled = true
    c.w.tvPitch = 60
  elseif layout == LAYOUT_LEX then
    c.flaps = FLAPS_CHANNELS
    c.lef = 1
    c.airbrake = AIRBRAKE_CHANNEL
    c.w.tailerons = 30
    c.w.flapsTakeOff = 30
    c.w.flapsLanding = 60
    c.w.lefTakeOff = 20
  else
    c.flaps = FLAPS_IN_FLAPERONS
    c.lef = 2
    c.airbrake = AIRBRAKE_RUDDERS
    c.w.tailerons = 35
  end
end

local function getWingName()
  if c.layout == LAYOUT_CANARD then
    return "Elevon"
  elseif c.layout == LAYOUT_FLAPERONS then
    return "Flaperon"
  else
    return "Aileron"
  end
end

local function isModeEnabled(index)
  return c.modes[index].enabled
end

-- The pages with a picture: the fields are placed by the script, the sizes depend on the screen

local function getFieldHeight(width)
  return math.max(28, math.floor(width / 20))
end

-- true when the model has the surface (it lights up in its colour)
local function isSurfaceUsed(surface)
  if surface == "ailerons" then
    return c.ailerons > 0
  elseif surface == "canard" then
    return c.canards > 0
  elseif surface == "tailerons" then
    return c.tailerons > 0
  elseif surface == "rudders" then
    return c.rudders > 0
  elseif surface == "flaps" then
    return c.flaps == FLAPS_CHANNELS
  elseif surface == "lef" then
    return c.lef > 0
  elseif surface == "tv" then
    return c.tv ~= TV_NONE
  end
  return false
end

-- The top view of the layout, centered in the rectangle
local function drawPicture(x, y, w, h)
  local picture = PICTURES[c.layout]
  local scale = math.min(w / picture.width, h / picture.height)
  x = x + (w - picture.width * scale) / 2
  y = y + (h - picture.height * scale) / 2
  lcd.drawBitmap(math.floor(x), math.floor(y), getBitmap(picture.name .. "_base"), math.floor(picture.width * scale), math.floor(picture.height * scale))
  for surface, r in pairs(picture.surfaces) do
    if isSurfaceUsed(surface) then
      lcd.drawBitmap(math.floor(x + r[1] * scale), math.floor(y + r[2] * scale), getBitmap(picture.name .. "_" .. surface),
                     math.max(1, math.floor(r[3] * scale)), math.max(1, math.floor(r[4] * scale)))
    end
  end
end

-- The current picture page: the picture on the left, the rows of fields on the right
local page = {}

local function startPicturePage()
  newPage()
  local w, h = lcd.getWindowSize()
  page.pictureWidth = math.floor(w * 0.34)
  page.height = h
  page.fieldHeight = getFieldHeight(w)
  page.gap = math.floor(page.fieldHeight / 4)
  page.x = page.pictureWidth + page.gap
  page.y = page.gap
  page.width = w - page.x - page.gap
end

local function paintPicturePage()
  drawPicture(0, 0, page.pictureWidth, page.height)
end

-- A row of the picture page: the label, then the field in the given rectangle
local function addRow(label, addField)
  local labelWidth = math.floor(page.width * 0.42)
  form.addStaticText(nil, {x=page.x, y=page.y, w=labelWidth, h=page.fieldHeight}, label)
  addField({x=page.x + labelWidth, y=page.y, w=page.width - labelWidth, h=page.fieldHeight})
  page.y = page.y + page.fieldHeight + page.gap
end

-- A choice row, the picture follows the choice. The label is the title of the choices menu
local function addChoice(label, values, key)
  addRow(label, function(rect)
    local field = form.addChoiceField(nil, rect, values, function() return c[key] end, function(value)
      c[key] = value
      lcd.invalidate()
    end)
    field:title(label)
  end)
end

-- A switch (or switch position) row, used as a condition
local function addSwitch(label, key)
  addRow(label, function(rect)
    form.addSwitchField(nil, rect, function() return c[key] end, function(value) c[key] = value end)
  end)
end

-- Page 1: layout

-- The name and the picture given to the model, nil before the first run
local filledName, filledPicture

local function wizardInit()
  setLayout(LAYOUT_CANARD)
  filledName = nil
  filledPicture = nil
end

-- A tile: the name of the layout, its picture, the example, framed when it is chosen
local function paintTile(button, layout, w, h)
  button:defaultPaint()
  local picture = PICTURES[layout]
  local _, textHeight = lcd.getTextSize("Ay")
  local margin = math.floor(textHeight / 4)
  local y = margin
  for _, text in ipairs(picture.label) do
    lcd.drawText(w // 2, y, text, CENTERED)
    y = y + textHeight
  end
  local top = margin + 2 * textHeight + margin
  local bottom = h - textHeight - margin
  local scale = math.min((w - 2 * margin) / picture.tileWidth, (bottom - top - margin) / picture.tileHeight)
  local pw, ph = math.floor(picture.tileWidth * scale), math.floor(picture.tileHeight * scale)
  lcd.drawBitmap((w - pw) // 2, top + (bottom - top - ph) // 2, getBitmap(picture.name), pw, ph)
  lcd.drawText(w // 2, bottom, picture.example, CENTERED)
  if c.layout == layout then
    lcd.color(lcd.themeColor(THEME_HIGHLIGHT_COLOR))
    lcd.drawRectangle(0, 0, w, h, 3)
  end
end

local function buildLayoutPage()
  newPage()
  local w, h = lcd.getWindowSize()
  local fieldHeight = getFieldHeight(w)
  local gap = math.floor(fieldHeight / 4)
  local tileWidth = (w - 5 * gap) // 4
  local tileHeight = h - fieldHeight - 3 * gap
  for i = 0, 3 do
    local layout = LAYOUT_CANARD + i
    local button
    button = form.addButton(nil, {x=gap + i * (tileWidth + gap), y=gap, w=tileWidth, h=tileHeight}, {
      text="",
      press=function()
        setLayout(layout)
        lcd.invalidate()
      end,
      paint=function() paintTile(button, layout, tileWidth, tileHeight) end,
    })
  end
end

-- Page 2: power, landing gear

-- A choice line (pages without picture), the label is the title of the choices menu
local function addChoiceLine(label, values, key)
  local line = form.addLine(label)
  local field = form.addChoiceField(line, nil, values, function() return c[key] end, function(value) c[key] = value end)
  field:title(label)
end

local function buildPowerPage()
  newPage()
  addChoiceLine("Turbines / EDF", {{"No power", 0}, {"1 channel", 1}, {"2 channels", 2}}, "throttles")
  addChoiceLine("Landing gear", {{"None", GEAR_NONE}, {"Gear + brakes", GEAR_BRAKES}, {"Gear + brakes + nose wheel", GEAR_STEERING}}, "gear")

  local line = form.addLine("Gear switch")
  form.addSourceField(line, nil, function() return c.gearSwitch end, function(value) c.gearSwitch = value end)

  line = form.addLine("Brakes")
  form.addSourceField(line, nil, function() return c.brakes end, function(value) c.brakes = value end)
end

-- Page 3: surfaces

local function buildSurfacesPage()
  startPicturePage()
  addChoice(getWingName() .. "s", {{"None", 0}, {"2 channels", 2}, {"4 channels", 4}}, "ailerons")
  if c.layout == LAYOUT_CANARD then
    addChoice("Canard", {{"None", 0}, {"1 channel", 1}, {"2 channels", 2}}, "canards")
  else
    addChoice("Tailerons", {{"None", 0}, {"2 channels", 2}}, "tailerons")
  end
  addChoice("Rudder", {{"None", 0}, {"1 channel", 1}, {"2 channels", 2}}, "rudders")
end

-- Page 4: flaps, airbrake

local function buildFlapsPage()
  startPicturePage()
  local values = {{"None", FLAPS_NONE}, {"2 channels", FLAPS_CHANNELS}}
  if c.layout == LAYOUT_FLAPERONS then
    values[#values + 1] = {"In the flaperons", FLAPS_IN_FLAPERONS}
  end
  addChoice("Flaps", values, "flaps")
  addChoice("LE flaps", {{"None", 0}, {"1 channel", 1}, {"2 channels", 2}}, "lef")
  addChoice("Airbrake", {{"None", AIRBRAKE_NONE}, {"1 channel", AIRBRAKE_CHANNEL}, {"Via rudders", AIRBRAKE_RUDDERS}}, "airbrake")
  addSwitch("Airbrake switch", "airbrakeSwitch")
  addRow("Toe-in at take-off", function(rect)
    form.addBooleanField(nil, rect, function() return c.toeInTakeOff end, function(value) c.toeInTakeOff = value end)
  end)
end

-- Page 5: thrust vectoring

local function buildVectoringPage()
  startPicturePage()
  addChoice("Thrust vectoring", {{"None", TV_NONE}, {"Pitch (1 servo)", TV_PITCH}, {"Pitch + yaw (2 servos)", TV_PITCH_YAW}, {"2 nozzles pitch + roll", TV_NOZZLES}}, "tv")
  addChoice("Active", {{"Always", TV_ALWAYS}, {"By switch", TV_SWITCH}, {"In High Alpha", TV_HIGH_ALPHA}}, "tvActive")
  addSwitch("Vectoring switch", "tvSwitch")
end

-- Page 6: flight modes

local function buildFlightModesPage()
  newPage()
  local line = form.addLine("Normal")
  form.addStaticText(line, nil, "Default flight mode")

  for _, mode in ipairs(c.modes) do
    line = form.addLine(mode.name)
    local slots = form.getFieldSlots(line, {0, 0})
    form.addBooleanField(line, slots[1], function() return mode.enabled end, function(value) mode.enabled = value end)
    form.addSwitchField(line, slots[2], function() return mode.condition end, function(value) mode.condition = value end)
  end
end

-- Page 7: the percentages of the mixes

local function addPercent(label, key, min, max)
  local line = form.addLine(label)
  local field = form.addNumberField(line, nil, min or -100, max or 100, function() return c.w[key] end, function(value) c.w[key] = value end)
  field:suffix("%")
end

local function buildMixesPage()
  newPage()
  local takeOff = isModeEnabled(1)
  local landing = isModeEnabled(2)
  local highAlpha = isModeEnabled(3)

  if c.ailerons > 0 then
    addPercent(getWingName() .. "s: aileron", "aileron")
  end

  if c.layout == LAYOUT_CANARD then
    if c.ailerons > 0 then
      addPercent("Elevons: elevator", "elevator")
    end
    if c.canards > 0 then
      addPercent("Canard: elevator", "canard")
      addPercent("Canard: expo", "canardExpo")
      if highAlpha then
        addPercent("Canard: High Alpha", "canardHighAlpha")
      end
    end
  elseif c.tailerons > 0 then
    addPercent("Tailerons: elevator", "elevator")
    addPercent("Tailerons: aileron", "tailerons")
  end

  if c.rudders > 0 then
    addPercent("Rudder", "rudder")
  end

  if c.flaps ~= FLAPS_NONE then
    if takeOff then
      addPercent("Flaps: take-off (down)", "flapsTakeOff", 0, 100)
    end
    if landing then
      addPercent("Flaps: landing (down)", "flapsLanding", 0, 100)
    end
  end

  if c.lef > 0 then
    if takeOff then
      addPercent("LE flaps: take-off (down)", "lefTakeOff", 0, 100)
    end
    if landing then
      addPercent("LE flaps: landing (down)", "lefLanding", 0, 100)
    end
  end

  if c.rudders == 2 and (c.airbrake == AIRBRAKE_RUDDERS or c.toeInTakeOff) then
    addPercent("Rudders: toe-in", "toeIn", 0, 100)
  end

  if c.tv ~= TV_NONE then
    addPercent("Vectoring: pitch", "tvPitch")
    if c.tv == TV_PITCH_YAW then
      addPercent("Vectoring: yaw", "tvYaw")
    elseif c.tv == TV_NOZZLES then
      addPercent("Vectoring: roll", "tvRoll")
    end
  end

  if c.gear == GEAR_STEERING then
    addPercent("Nose wheel", "noseWheel")
  end
end

-- The model: flight modes, mixes and channels names (called each time the choices change)

-- Copies a picture of the script in the models pictures folder, returns false when it fails
local function copyPicture(source, picture)
  local folder = "BITMAPS:/models"
  local destination = folder .. "/" .. picture
  if os.stat(destination) then
    return true
  end
  if not os.stat(folder) then
    os.mkdir("BITMAPS:") -- the pictures folder may be missing too
    os.mkdir(folder)
  end
  local result, failure = os.copy(source, destination)
  if not result then
    print("Jet: " .. picture .. " not copied: " .. tostring(failure))
  end
  return result
end

-- The name and the picture of the last page, those of the layout: run is called again
-- when the user goes back and changes a page, they are changed only when the user didn't
-- change them on the last page
local function fillNameAndPicture()
  local p = PICTURES[c.layout]
  local name = "Jet " .. p.example:gsub("like ", "")
  if filledName == nil or model.name() == filledName then
    model.name(name)
    filledName = name
  end
  local picture = "jet-" .. p.name .. ".png"
  if (filledPicture == nil or model.bitmap() == filledPicture) and copyPicture("pictures/" .. p.name .. ".png", picture) then
    model.bitmap(picture)
    filledPicture = picture
  end
end

local function createModel()
  fillNameAndPicture()

  -- the channels, in the order of the plan of the concept (ailerons, throttle, rudder...)
  local names = {}
  local nextChannel = 1
  local function take(name)
    local channel = nextChannel
    names[channel] = name
    nextChannel = nextChannel + 1
    return channel
  end

  -- flight modes (the first one is the default one)
  model.getFlightMode(0):name("Normal")
  local modeIndexes = {}
  local count = 1
  for i, mode in ipairs(c.modes) do
    if mode.enabled then
      local fm = model.createFlightMode()
      if fm then
        fm:name(mode.name)
        fm:activeCondition(mode.condition)
        modeIndexes[i] = count
        count = count + 1
      end
    end
  end
  local takeOff = modeIndexes[1] and flightModeSource(modeIndexes[1])
  local landing = modeIndexes[2] and flightModeSource(modeIndexes[2])
  local highAlpha = modeIndexes[3] and flightModeSource(modeIndexes[3])

  local wingName = getWingName()
  local wing = {}
  if c.ailerons >= 2 then
    wing[1] = take(wingName .. " L")
    wing[2] = take(wingName .. " R")
  end
  local throttles = {}
  if c.throttles >= 1 then
    throttles[1] = take(c.throttles == 2 and "Throttle L" or "Throttle")
  end
  local rudders = {}
  if c.rudders >= 1 then
    rudders[1] = take(c.rudders == 2 and "Rudder L" or "Rudder")
  end
  local canards = {}
  local tailerons = {}
  if c.layout == LAYOUT_CANARD then
    if c.canards == 1 then
      canards[1] = take("Canard")
    elseif c.canards == 2 then
      canards[1] = take("Canard L")
      canards[2] = take("Canard R")
    end
  elseif c.tailerons == 2 then
    tailerons[1] = take("Taileron L")
    tailerons[2] = take("Taileron R")
  end
  if c.rudders == 2 then
    rudders[2] = take("Rudder R")
  end
  if c.ailerons == 4 then
    wing[3] = take(wingName .. " L2")
    wing[4] = take(wingName .. " R2")
  end
  local flaps = {}
  if c.flaps == FLAPS_CHANNELS then
    flaps[1] = take("Flap L")
    flaps[2] = take("Flap R")
  end
  local lef = {}
  if c.lef == 1 then
    lef[1] = take("LE flaps")
  elseif c.lef == 2 then
    lef[1] = take("LEF L")
    lef[2] = take("LEF R")
  end
  local airbrake = c.airbrake == AIRBRAKE_CHANNEL and take("Airbrake")
  local tvPitch, tvYaw
  local nozzles = {}
  if c.tv == TV_PITCH or c.tv == TV_PITCH_YAW then
    tvPitch = take("TV pitch")
    if c.tv == TV_PITCH_YAW then
      tvYaw = take("TV yaw")
    end
  elseif c.tv == TV_NOZZLES then
    nozzles[1] = take("Nozzle L")
    nozzles[2] = take("Nozzle R")
  end
  local gear, brakes, noseWheel
  if c.gear ~= GEAR_NONE then
    gear = take("Gear")
    brakes = take("Brakes")
    if c.gear == GEAR_STEERING then
      noseWheel = take("Nose wheel")
    end
  end
  if c.throttles == 2 then
    throttles[2] = take("Throttle R")
  end

  -- an offset (negative = down) in a flight mode, nil when the flight mode is disabled
  local function offsets(list)
    local actions = {}
    for _, item in ipairs(list) do
      local condition, value = item[1], item[2]
      if condition and value ~= 0 then
        actions[#actions + 1] = {key="offset", activeCondition=condition, offsetActive=value, offsetInactive=0}
      end
    end
    return actions
  end

  -- the mixes of the planes
  if #wing > 0 then
    local name = (c.layout == LAYOUT_CANARD and "Elevon roll") or (c.layout == LAYOUT_FLAPERONS and "Flaperons") or nil
    model.createMix("ailerons", {name=name, channels=wing, weight=c.w.aileron})
  end
  if c.layout == LAYOUT_CANARD then
    if #wing > 0 then
      model.createMix("elevators", {name="Elevon pitch", channels=wing, weight=c.w.elevator})
    end
  elseif #tailerons > 0 then
    model.createMix("elevators", {name="Tailerons", channels=tailerons, weight=c.w.elevator})
  end
  if #rudders > 0 then
    model.createMix("rudders", {channels=rudders, weight=c.w.rudder})
  end
  if #throttles > 0 then
    model.createMix("throttle", {channels=throttles})
  end

  -- tailerons in roll, like the ailerons
  if #tailerons > 0 then
    model.createMix("free", {name="Taileron roll", input=stick(ANALOG_STICK_AILERON),
                             channels={{index=tailerons[1], invert=true}, {index=tailerons[2]}},
                             actions={{key="weight", weight=c.w.tailerons}}})
  end

  -- canard: opposite to the elevator, more in High Alpha
  if #canards > 0 then
    local weight = c.w.canard
    if highAlpha then
      weight = {defaultValue=c.w.canard, rates={{condition=highAlpha, value=c.w.canardHighAlpha}}}
    end
    model.createMix("free", {name="Canard", input=stick(ANALOG_STICK_ELEVATOR), channels=canards,
                             actions={{key="curve", curve={type="expo", expo=c.w.canardExpo}}, {key="weight", weight=weight}}})
  end

  -- flaps by flight mode
  if #flaps > 0 then
    model.createMix("free", {name="Flaps", channels=flaps,
                             actions=offsets({{takeOff, -c.w.flapsTakeOff}, {landing, -c.w.flapsLanding}})})
  elseif c.flaps == FLAPS_IN_FLAPERONS and #wing > 0 then
    model.createMix("free", {name="Flaperon flaps", channels=wing,
                             actions=offsets({{takeOff, -c.w.flapsTakeOff}, {landing, -c.w.flapsLanding}})})
  end
  if #lef > 0 then
    model.createMix("free", {name="LE flaps", channels=lef,
                             actions=offsets({{takeOff, -c.w.lefTakeOff}, {landing, -c.w.lefLanding}})})
  end

  -- airbrake
  if airbrake then
    model.createMix("free", {name="Airbrake", channels={airbrake},
                             actions={{key="offset", activeCondition=c.airbrakeSwitch, offsetActive=100, offsetInactive=-100}}})
  end
  if #rudders == 2 then
    local toeIn = {}
    if c.airbrake == AIRBRAKE_RUDDERS then
      toeIn[#toeIn + 1] = {c.airbrakeSwitch, -c.w.toeIn}
    end
    if c.toeInTakeOff then
      toeIn[#toeIn + 1] = {takeOff, -c.w.toeIn}
    end
    if #toeIn > 0 then
      model.createMix("free", {name="Rudders toe-in", channels=rudders, actions=offsets(toeIn)})
    end
  end

  -- thrust vectoring
  if c.tv ~= TV_NONE then
    local activeCondition, activeFlightModes
    if c.tvActive == TV_SWITCH then
      activeCondition = c.tvSwitch
    elseif c.tvActive == TV_HIGH_ALPHA and modeIndexes[3] then
      activeFlightModes = {modeIndexes[3]}
    end
    local function vectoringMix(name, input, channels, weight)
      model.createMix("free", {name=name, input=stick(input), channels=channels, activeCondition=activeCondition,
                               activeFlightModes=activeFlightModes, actions={{key="weight", weight=weight}}})
    end
    if tvPitch then
      vectoringMix("TV pitch", ANALOG_STICK_ELEVATOR, {tvPitch}, c.w.tvPitch)
    end
    if tvYaw then
      vectoringMix("TV yaw", ANALOG_STICK_RUDDER, {tvYaw}, c.w.tvYaw)
    end
    if #nozzles > 0 then
      vectoringMix("Nozzles pitch", ANALOG_STICK_ELEVATOR, nozzles, c.w.tvPitch)
      vectoringMix("Nozzles roll", ANALOG_STICK_AILERON, {{index=nozzles[1], invert=true}, {index=nozzles[2]}}, c.w.tvRoll)
    end
  end

  -- landing gear
  if gear then
    model.createMix("free", {name="Gear", input=c.gearSwitch, channels={gear}})
    model.createMix("free", {name="Brakes", input=c.brakes, channels={brakes}})
  end
  if noseWheel then
    -- only when the gear is down (gear switch down)
    local activeCondition
    if c.gearSwitch:category() == CATEGORY_SWITCH then
      activeCondition = switchPosition(c.gearSwitch:member(), DOWN)
    end
    model.createMix("free", {name="Nose wheel", input=stick(ANALOG_STICK_RUDDER), channels={noseWheel},
                             activeCondition=activeCondition, actions={{key="weight", weight=c.w.noseWheel}}})
  end

  -- the channels names
  for channel, name in pairs(names) do
    local output = model.getChannel(channel - 1)
    if output then
      output:name(name)
    end
  end
end

local function init()
  system.registerWizard("Jet", icon, {
    {title="Jet: Layout", init=wizardInit, build=buildLayoutPage, run=createModel},
    {title="Jet: Power", build=buildPowerPage},
    {title="Jet: Surfaces", build=buildSurfacesPage, paint=paintPicturePage},
    {title="Jet: Flaps", build=buildFlapsPage, paint=paintPicturePage},
    {title="Jet: Thrust vectoring", build=buildVectoringPage, paint=paintPicturePage},
    {title="Jet: Flight modes", build=buildFlightModesPage},
    {title="Jet: Mixes", build=buildMixesPage},
  }, MODEL_TYPE_PLANE)
end

return {init=init}
