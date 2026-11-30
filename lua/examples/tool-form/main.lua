-- Lua Tool example

local progress = nil
local progressValue = 0

local icon = lcd.loadMask("form.png")

local helpText = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Proin vitae sem at leo consequat pellentesque. \z
                  AliquamAliquam feugiat viverra quam non tincidunt. Donec purus nibh, bibendum sagittis quam ut, scelerisque \z 
                  auctorauctor velit.\n\n\z
                  Integer quam nunc, mollis ac dignissim eu, consectetur sed orci. Nullam eleifend ipsum eu viverra ornare. \n\z 
                  Phasellus interdum, odio non dictum congue, nulla justo finibus turpis, ut egestas neque nunc eget libero. \z 
                  Ut quis nulla magna. Pellentesque condimentum et urna vitae eleifend. Aliquam pulvinar diam ac dolor sagittis, \z 
                  vitae porta est suscipit. Curabitur tempor, magna eget tincidunt interdum, dui quam scelerisque leo,\z 
                  ullamcorper mattis arcu nulla ut dui. Ut id efficitur velit, cursus volutpat nunc.\n\n\z 
                  Vestibulum ante ipsum primis in faucibus orci luctus et ultrices posuere cubilia curae;\n\n\z
                  Pellentesque congue sapien ante, vel condimentum enim euismod ut. Morbi vestibulum aliquam nisi, \z
                  in vehicula urna suscipit sed. Praesent at odio a magna varius viverra. Nam massa est, ultricies id diam eu, \z 
                  lobortis fermentum ipsum. Quisque maximus dui quis ex consectetur fermentum. \n\n\z 
                  Quisque eleifend enim nibh, nec commodo risus malesuada id. Mauris efficitur, nibh eget tempus tincidunt, massa \z 
                  leo malesuada massa, porttitor placerat mi dui vitae mi. Maecenas eros augue, aliquet a tristique aliquet, pharetra ut mauris.\n"

local function fillPanel(data, panel)
    for i = 1, data.count do
        panel:addLine("Line " .. i) 
    end
end    

local function create()
    w, h = lcd.getWindowSize()

    local data = {
        text="", 
        color=lcd.RGB(100, 50, 50), 
        count=1,
        source=nil,
        sensor=nil,
        switch=nil,
        file=nil,
        bitmap=nil,
        number=5
    }

    button = form.addButton(nil, {x=w-170, y=0, w=160, h=160}, {
        text="Bitmap button", 
        icon=icon, 
        press=function() print("Button pressed") end,
        paint=function() 
            button:defaultPaint()
            -- a decoration, called after defaultPaint()
            lcd.color(ORANGE)
            lcd.drawFilledCircle(145, 15, 10)
            lcd.color(WHITE)
            lcd.font(FONT_S_BOLD)
            lcd.drawText(145, 7, "?", CENTERED)
        end
    })

    local line = form.addLine("Boolean field example")
    my_bool_value = true
    boolField = form.addBooleanField(line, nil, {
        set=function(value) my_bool_value = value end,
        get=function() return my_bool_value end,
        offLabel="NO",
        onLabel="YES",
        paint=function() 
            lcd.color(ORANGE)
            local rect = boolField:rect()
            lcd.drawFilledRectangle(0, 0, rect.w, rect.h) -- a background, called before defaultPaint()
            boolField:defaultPaint()
        end
    })
    local originalRect = boolField:rect()
    boolField:rect({
        x=originalRect.x - 50,
        y=originalRect.y,
        w=originalRect.w - 50,
        h=originalRect.h
    })

    line = form.addLine("TextDialog example")
    form.addButton(line, nil, {
        text="Press here", 
        press=function() 
            form.openDialog({
                width=w,
                title="Help",
                message=helpText, 
                buttons={{label="OK", action=function() return true end}}, 
                wakeup=function()
                        lcd.invalidate()
                    end,  
                paint=function() 
                        local w, h = lcd.getWindowSize()
                        local left = w * 0.75 - 10
                        local top = 10
                        w = w / 4
                        h = h / 4
                        lcd.drawLine(left, top + h/2, left+w, top + h/2)
                        lcd.color(YELLOW)
                        for i = 0,w do
                            local val = math.sin(i*math.pi/(w/2))
                            lcd.drawPoint(left + i, top + val*h/2+h/2)
                        end

                    end,
                options=TEXT_LEFT
            })
        end})

    local line = form.addLine("WaitDialog example")
    form.addTextButton(line, nil, "Press here", 
      function() 
        progress = form.openWaitDialog({title="Progress", message="Doing some long job ...", close=function() print("Progress dialog closed") end})
        progressValue = 0
      end)
    
    local line = form.addLine("Text example")
    form.addTextField(line, nil, function() return data.text end, function(newValue) data.text = newValue end)

    local line = form.addLine("Color example")
    local field = form.addColorField(line, nil, function() return data.color end, function(newValue) data.color = newValue end)
    field:focus()

    local panel = form.addExpansionPanel("Expansion panel")
    form.addButton(panel, {x=0, y=0, w=160, h=160}, {
        text="Button 1", 
        icon=icon, 
        press=function() print("Button 1 pressed") end
    })
    form.addButton(panel, {x=180, y=0, w=160, h=160}, {
        text="Button 2",
        icon=icon, 
        options=FONT_S,
        press=function() print("Button 2 pressed") end
    })

    local line = form.addLine("Expansion panel dynamic", false)
    local field = form.addNumberField(line, nil, 1, 5, function() return data.count end, function(value) 
        data.count = value
        panel:clear()
        fillPanel(data, panel)
    end)
    field:default(1)
    field:suffix(" lines")
    panel = form.addExpansionPanel("Lines")
    fillPanel(data, panel)
    panel:event(function(event) if event == EVT_OPEN then print("Expansion panel opened") elseif event == EVT_CLOSE then print("Expansion panel closed") end end)

    local line = form.addLine("Source example")
    form.addSourceField(line, nil, function() return data.source end, function(newValue) data.source = newValue end)

    local line = form.addLine("Switch example")
    local field = form.addSwitchField(line, nil, function() return data.switch end, function(newValue) data.switch = newValue end)
    field:enable(false)

    local line = form.addLine("Sensor example (mAh)")
    form.addSensorField(line, nil, function() return data.sensor end, function(newValue) data.sensor = newValue end, function(candidate) return candidate:unit() == UNIT_MILLIAMPERE_HOUR end)

    local line = form.addLine("File example")
    form.addFileField(line, nil, "/audio/en", "audio", function() return data.file end, function(newValue) data.file = newValue end)

    local line = form.addLine("Bitmap example")
    form.addBitmapField(line, nil, "/bitmaps/models", function() return data.bitmap end, function(newValue) data.bitmap = newValue end)

    local line = form.addLine("Number example")
    local field = form.addNumberField(line, nil, -100, 100, function() return data.number end, function(newValue) data.number = newValue end)
    field:help(helpText)

    local line = form.addLine("Number, only the steps 5, 25, 50")
    local field = form.addNumberField(line, nil, -100, 100, function() return data.number end, function(newValue) data.number = newValue end)
    field:steps({5, 25, 50}, 5, false) -- the available steps, the default one, false: the standard steps (1, 10, 100...) are removed

    local line = form.addLine("Number, steps 25 added")
    local field = form.addNumberField(line, nil, -100, 100, function() return data.number end, function(newValue) data.number = newValue end)
    field:steps({25}, 5, true) -- 25 is added to the standard steps (1, 10, 100...), the edition starts with 5

    local line = form.addLine("Number, step 5 locked")
    local field = form.addNumberField(line, nil, -100, 100, function() return data.number end, function(newValue) data.number = newValue end)
    field:steps({5}, 5, false) -- 5 is the only step, the user can't change it

    local line = form.addLine("Multi fields")
    local slots = form.getFieldSlots(line, {0, "-", 0})
    local field = form.addNumberField(line, slots[1], -100, 100, function() return data.number end, function(newValue) data.number = newValue end)
    field:help("Help1")
    form.addStaticText(line, slots[2], "-")
    local field = form.addNumberField(line, slots[3], -100, 100, function() return data.number end, function(newValue) data.number = newValue end)
    field:help("Acro Trainer gain. Acro trainer Mode is not self leveling but does limit the maximum pitch/roll angle. This determines how aggressively the helicopter tilts back to the maximum angle (if exceeded) while in Acro Trainer Mode")

    local line = form.addLine("Fields without line")
    for i=1, 3 do
        local y = form.height() + 10
        for x=10, w - 170, 180 do
            form.addNumberField(nil, {x=x, y=y, w=170, h=40}, -100, 100, function() return data.number end, function(newValue) data.number = newValue form.invalidate() end)
        end
    end

    return data
end    

local function wakeup(data)
    if progress then
        progressValue = progressValue + 1
        if progressValue == 100 then
            progress:close()
        elseif progressValue == 50 then
            progress:message("Very long job!")
        else    
            progress:value(progressValue)
        end
    end    
end

local function event(data, category, value, x, y)
    print("Event received:", category, value, x, y)
    return false
end

local function init()
    system.registerSystemTool({name="Lua Form", icon=icon, create=create, wakeup=wakeup, event=event})
end

return {init=init}
