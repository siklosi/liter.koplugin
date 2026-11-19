local Screen = {}

function Screen:getSize()
    return { w = 600, h = 800 }
end

function Screen:getWidth()
    return 600
end

function Screen:getHeight()
    return 800
end

local Device = {
    home_dir = "tests/tmp/home",
    screen = Screen,
}

function Device:hasKeyboard()
    return false
end

return Device
