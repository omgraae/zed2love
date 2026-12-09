--
-- lurker (LÖVE 11.5-updated for zed2love)
--
-- Copyright (c) 2018 rxi
--
-- This library is free software; you can redistribute it and/or modify it
-- under the terms of the MIT license. See LICENSE for details.
--
-- zed2love updates for LÖVE 11.5:
--   - Fixed 0..1 color ranges in lurker.onerror (removed LÖVE 0.10 `, 256` multiplier)
--   - Nil-safe love.filesystem.getInfo() checks for atomic editor saves
--   - Added lurker.ignore directory filter, lurker.onerrorhook, and lurker.ontick
--   - Immediate stdout flushing in lurker.print for live Zed terminal feedback
--

-- Assumes lume is in the same directory as this file if it does not exist
-- as a global
local lume = rawget(_G, "lume") or require((...):gsub("[^/.\\]+$", "lume"))
local unpack_fn = unpack or table.unpack

local lurker = { _version = "1.0.1-zed2love" }

local dir = love.filesystem.getDirectoryItems or love.filesystem.enumerate
local time = love.timer.getTime or os.time

local function isdir(path)
    local info = love.filesystem.getInfo(path)
    return info ~= nil and info.type == "directory"
end

local function lastmodified(path)
    local info = love.filesystem.getInfo(path, "file")
    return info and info.modtime or nil
end

local lovecallbacknames = {
    "update",
    "load",
    "draw",
    "mousepressed",
    "mousereleased",
    "keypressed",
    "keyreleased",
    "focus",
    "quit",
}

local function isignored(relpath)
    if not lurker.ignore then
        return false
    end
    for _, pattern in ipairs(lurker.ignore) do
        if relpath == pattern or relpath:sub(1, #pattern + 1) == pattern .. "/" then
            return true
        end
    end
    return false
end

function lurker.init()
    lurker.path = "."
    lurker.ignore = {}
    lurker.preswap = function() end
    lurker.postswap = function() end
    lurker.onerrorhook = function() end
    lurker.ontick = function() end
    lurker.interval = 0.5
    lurker.protected = true
    lurker.quiet = false
    lurker.lastscan = 0
    lurker.lasterrorfile = nil
    lurker.files = {}
    lurker.funcwrappers = {}
    lurker.lovefuncs = {}
    lurker.state = "init"
    lurker.resetall()
    return lurker
end

function lurker.resetall()
    lurker.files = {}
    lume.each(lurker.getchanged(), lurker.resetfile)
end

function lurker.print(...)
    local ts = os.date("%H:%M:%S")
    print(string.format("[hotreload %s] %s", ts, lume.format(...)))
    if io.stdout then
        io.stdout:flush()
    end
end

function lurker.listdir(path, recursive, skipdotfiles)
    path = (path == ".") and "" or path
    local function fullpath(x)
        return path == "" and x or (path .. "/" .. x)
    end
    local t = {}
    for _, f in pairs(lume.map(dir(path), fullpath)) do
        local clean = lume.trim(f, "/")
        local is_dot = clean:match("^%.") or clean:match("/%.[^/]*$")
        if (not skipdotfiles or not is_dot) and not isignored(clean) then
            if recursive and isdir(clean) then
                t = lume.concat(t, lurker.listdir(clean, true, skipdotfiles))
            else
                table.insert(t, clean)
            end
        end
    end
    return t
end

function lurker.initwrappers()
    for _, v in pairs(lovecallbacknames) do
        lurker.funcwrappers[v] = function(...)
            local args = { ... }
            xpcall(function()
                return lurker.lovefuncs[v] and lurker.lovefuncs[v](unpack_fn(args))
            end, lurker.onerror)
        end
        lurker.lovefuncs[v] = love[v]
    end
    lurker.updatewrappers()
end

function lurker.updatewrappers()
    for _, v in pairs(lovecallbacknames) do
        if love[v] ~= lurker.funcwrappers[v] then
            lurker.lovefuncs[v] = love[v]
            love[v] = lurker.funcwrappers[v]
        end
    end
end

function lurker.onerror(e, nostacktrace)
    local stacktrace = nostacktrace and "" or lume.trim((debug.traceback("", 2):gsub("\t", "")))
    local msg = stacktrace ~= "" and lume.format("{1}\n\n{2}", { tostring(e), stacktrace }) or tostring(e)

    lurker.print("Error caught (watching for fix):\n{1}", { msg })
    lurker.state = "error"

    if lurker.onerrorhook then
        pcall(lurker.onerrorhook, e, msg)
    end

    -- Release mouse
    local setgrab = love.mouse.setGrabbed or love.mouse.setGrab
    if setgrab then
        setgrab(false)
    end

    -- Set up callbacks
    for _, v in pairs(lovecallbacknames) do
        love[v] = function() end
    end

    love.update = lurker.update

    love.keypressed = function(k)
        if k == "escape" then
            lurker.print("Exiting...")
            love.event.quit()
        end
    end

    -- LÖVE 11.5 uses 0..1 color ranges
    local colors = {
        { lume.color("#1e1e2c") },
        { lume.color("#f0a3a3") },
        { lume.color("#92b5b0") },
        { lume.color("#66666a") },
        { lume.color("#cdcdcd") },
    }
    love.graphics.setCanvas()
    love.graphics.reset()
    love.graphics.setFont(love.graphics.newFont(13))

    love.draw = function()
        local pad = 25
        local width = love.graphics.getWidth()

        local function drawhr(pos, color1, color2)
            local animpos = lume.smooth(pad, width - pad - 8, lume.pingpong(time()))
            if color1 then love.graphics.setColor(color1) end
            love.graphics.rectangle("fill", pad, pos, width - pad * 2, 1)
            if color2 then love.graphics.setColor(color2) end
            love.graphics.rectangle("fill", animpos, pos, 8, 1)
        end

        local function drawtext(str, x, y, color, limit)
            love.graphics.setColor(color)
            love.graphics[limit and "printf" or "print"](str, x, y, limit)
        end

        love.graphics.setBackgroundColor(colors[1])
        love.graphics.clear()

        drawtext("An error has occurred", pad, pad, colors[2])
        drawtext("zed2love hotreload", width - love.graphics.getFont():getWidth("zed2love hotreload") - pad, pad, colors[4])
        drawhr(pad + 32, colors[4], colors[5])
        drawtext("Save a fix to resume automatically (ESC to quit)", pad, pad + 46, colors[3])
        drawhr(pad + 72, colors[4], colors[5])
        drawtext(msg, pad, pad + 90, colors[5], width - pad * 2)

        love.graphics.reset()
    end
end

function lurker.exitinitstate()
    lurker.state = "normal"
    if lurker.protected then
        lurker.initwrappers()
    end
end

function lurker.exiterrorstate()
    lurker.state = "normal"
    for _, v in pairs(lovecallbacknames) do
        love[v] = lurker.funcwrappers[v]
    end
end

function lurker.update()
    if lurker.state == "init" then
        lurker.exitinitstate()
    end
    local diff = time() - lurker.lastscan
    if diff > lurker.interval then
        lurker.lastscan = lurker.lastscan + diff
        local changed = lurker.scan()
        if #changed > 0 and lurker.lasterrorfile then
            local f = lurker.lasterrorfile
            lurker.lasterrorfile = nil
            lurker.hotswapfile(f)
        end
        if lurker.ontick then
            lurker.ontick()
        end
    end
end

function lurker.getchanged()
    local function fn(f)
        if not f:match("%.lua$") then
            return false
        end
        local mod = lastmodified(f)
        return mod ~= nil and lurker.files[f] ~= mod
    end
    return lume.filter(lurker.listdir(lurker.path, true, true), fn)
end

function lurker.modname(f)
    return (f:gsub("%.lua$", ""):gsub("[/\\]", "."))
end

function lurker.resetfile(f)
    lurker.files[f] = lastmodified(f)
end

function lurker.hotswapfile(f)
    lurker.print("Hotswapping '{1}'...", { f })
    if lurker.state == "error" then
        lurker.exiterrorstate()
    end
    if lurker.preswap(f) then
        lurker.print("Hotswap of '{1}' aborted by preswap", { f })
        lurker.resetfile(f)
        return
    end
    local modname = lurker.modname(f)
    local t, ok, err = lume.time(lume.hotswap, modname)
    if ok then
        lurker.print("Swapped '{1}' in {2}s", { f, string.format("%.3f", t) })
    else
        lurker.print("Failed to swap '{1}': {2}", { f, tostring(err) })
        if not lurker.quiet and lurker.protected then
            lurker.lasterrorfile = f
            lurker.onerror(err, true)
            lurker.resetfile(f)
            return
        end
    end
    lurker.resetfile(f)
    lurker.postswap(f)
    if lurker.protected then
        lurker.updatewrappers()
    end
end

function lurker.scan()
    if lurker.state == "init" then
        lurker.exitinitstate()
    end
    local changed = lurker.getchanged()
    lume.each(changed, lurker.hotswapfile)
    return changed
end

return lurker.init()
