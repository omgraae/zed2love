--
-- zed2love hot-reload coordinator (dev-only; excluded from .love & WASM builds)
--
-- Activated automatically by src/lovemap.lua when ZED2LOVE_HOTRELOAD=1 (via `make hotlove`
-- or Zed's "Debug with Hot-Reload" task).
--
-- Features:
--   - Live Lua module hotswapping via rxi/lurker (LÖVE 11.5-patched) without re-running love.load()
--   - Manual full reload via F5 (re-runs love.load() cleanly)
--   - Scoped non-Lua asset watching (default: assets/, shaders/ for .png/.jpg/.glsl/etc.)
--   - Unbuffered, timestamped stdout logging back to Zed's task terminal
--

local lurker = require("src.dev.lurker")
local lume = require("src.dev.lume")

local hotreload = {
    _installed = false,
    _lovemap = nil,
    _asset_modtimes = {},
    _asset_listeners = {},
    watch_dirs = { "assets", "shaders" },
    watch_extensions = {
        ".png",
        ".jpg",
        ".jpeg",
        ".bmp",
        ".tga",
        ".glsl",
        ".frag",
        ".vert",
        ".fs",
        ".vs",
    },
    lua_ignore = {
        "src/dev",
        "src/moonshine",
        "examples",
        "build",
        "dist",
        "docs",
        "skills",
        ".git",
        ".zed",
    },
}

local function log(fmt, ...)
    local ts = os.date("%H:%M:%S")
    local msg = select("#", ...) > 0 and string.format(fmt, ...) or tostring(fmt)
    print(string.format("[hotreload %s] %s", ts, msg))
    if io.stdout then
        io.stdout:flush()
    end
end

local function normalizePath(path)
    return (path:gsub("^%./", ""):gsub("\\", "/"):gsub("/+", "/"))
end

local function getExtension(path)
    return path:match("(%.[^./\\]+)$")
end

local function isWatchedExtension(ext)
    if not ext then
        return false
    end
    local lower = ext:lower()
    for _, allowed in ipairs(hotreload.watch_extensions) do
        if lower == allowed:lower() then
            return true
        end
    end
    return false
end

local function listFilesRecursive(dir_path, out)
    out = out or {}
    local info = love.filesystem.getInfo(dir_path)
    if not info or info.type ~= "directory" then
        return out
    end
    for _, item in ipairs(love.filesystem.getDirectoryItems(dir_path)) do
        if not item:match("^%.") then
            local child = dir_path == "" and item or (dir_path .. "/" .. item)
            local cinfo = love.filesystem.getInfo(child)
            if cinfo then
                if cinfo.type == "directory" then
                    listFilesRecursive(child, out)
                elseif cinfo.type == "file" then
                    table.insert(out, normalizePath(child))
                end
            end
        end
    end
    return out
end

local function scanWatchedFilePaths()
    local files = {}
    local seen = {}

    for _, dir_path in ipairs(hotreload.watch_dirs) do
        local clean_dir = normalizePath(dir_path)
        for _, path in ipairs(listFilesRecursive(clean_dir)) do
            if not seen[path] and isWatchedExtension(getExtension(path)) then
                seen[path] = true
                table.insert(files, path)
            end
        end
    end

    -- Also watch any asset explicitly loaded via lovemap.loadImage / lovemap.loadShader
    local lovemap = hotreload._lovemap
    if lovemap and lovemap._asset_cache then
        for path in pairs(lovemap._asset_cache) do
            if not seen[path] then
                seen[path] = true
                table.insert(files, path)
            end
        end
    end

    return files
end

local function snapshotAssets()
    hotreload._asset_modtimes = {}
    for _, path in ipairs(scanWatchedFilePaths()) do
        local info = love.filesystem.getInfo(path, "file")
        if info and info.modtime then
            hotreload._asset_modtimes[path] = info.modtime
        end
    end
end

local function reloadCachedAsset(path)
    local lovemap = hotreload._lovemap
    if not lovemap or not lovemap._asset_cache then
        return nil
    end
    local entry = lovemap._asset_cache[path]
    if not entry then
        return nil
    end

    local t0 = love.timer.getTime()
    if entry.kind == "image" then
        local ok, new_img = pcall(love.graphics.newImage, path)
        if not ok then
            log("Failed to reload image '%s': %s", path, tostring(new_img))
            return nil
        end
        if entry.asset and entry.asset.getFilter then
            local min_f, mag_f, aniso = entry.asset:getFilter()
            new_img:setFilter(min_f, mag_f, aniso)
            local wrap_h, wrap_v = entry.asset:getWrap()
            new_img:setWrap(wrap_h, wrap_v)
            entry.asset:release()
        end
        entry.asset = new_img
        log("Reloaded image '%s' in %.3fs", path, love.timer.getTime() - t0)
        return new_img
    elseif entry.kind == "shader" then
        local ok, new_shader = pcall(love.graphics.newShader, path)
        if not ok then
            log("GLSL error reloading shader '%s' (keeping previous shader):\n%s", path, tostring(new_shader))
            return nil
        end
        if entry.asset and entry.asset.release then
            entry.asset:release()
        end
        entry.asset = new_shader
        log("Reloaded shader '%s' in %.3fs", path, love.timer.getTime() - t0)
        return new_shader
    end

    return nil
end

function hotreload.scanAssets()
    for _, path in ipairs(scanWatchedFilePaths()) do
        local info = love.filesystem.getInfo(path, "file")
        if info and info.modtime then
            local prev = hotreload._asset_modtimes[path]
            if prev ~= nil and prev ~= info.modtime then
                hotreload._asset_modtimes[path] = info.modtime
                log("Asset changed: '%s'", path)
                local reloaded = reloadCachedAsset(path)
                local ext = getExtension(path) or ""
                for _, listener in ipairs(hotreload._asset_listeners) do
                    local ok, err = pcall(listener, path, ext, reloaded)
                    if not ok then
                        log("Asset reload callback error for '%s': %s", path, tostring(err))
                    end
                end
            elseif prev == nil then
                hotreload._asset_modtimes[path] = info.modtime
            end
        end
    end
end

function hotreload.watchAssets(opts)
    if type(opts) ~= "table" then
        return
    end
    if type(opts.dirs) == "table" then
        hotreload.watch_dirs = opts.dirs
    end
    if type(opts.extensions) == "table" then
        hotreload.watch_extensions = opts.extensions
    end
    snapshotAssets()
    log("Asset watch updated -> dirs: [%s]", table.concat(hotreload.watch_dirs, ", "))
end

function hotreload.onAssetReload(fn)
    assert(type(fn) == "function", "hotreload.onAssetReload requires a function")
    table.insert(hotreload._asset_listeners, fn)
end

--- Manually re-runs love.load() (bound to F5 in hot-reload mode).
function hotreload.reloadGame()
    log("Manual reload (F5): re-running love.load()...")
    if lurker.state == "error" then
        lurker.exiterrorstate()
    end
    if hotreload._lovemap and hotreload._lovemap._resetRenderState then
        hotreload._lovemap._resetRenderState()
    end
    local load_fn = lurker.lovefuncs.load or love.load
    if type(load_fn) == "function" then
        local t0 = love.timer.getTime()
        local ok = xpcall(function()
            load_fn(arg or {})
        end, lurker.onerror)
        if ok then
            log("Manual reload (F5): love.load() completed in %.3fs", love.timer.getTime() - t0)
        end
    else
        log("Manual reload (F5): no love.load() function defined")
    end
end

--- Installs lurker + scoped asset watching into the running LÖVE session.
--- @param lovemap table The src.lovemap module
function hotreload.install(lovemap)
    if hotreload._installed then
        return hotreload
    end
    hotreload._installed = true
    hotreload._lovemap = lovemap

    -- Ensure immediate output in Zed's task terminal
    pcall(function()
        if io.stdout then
            io.stdout:setvbuf("no")
        end
    end)

    -- Allow optional env var override for watched asset directories (comma-separated)
    local env_dirs = os.getenv("ZED2LOVE_WATCH_DIRS")
    if env_dirs and env_dirs ~= "" then
        local parsed = {}
        for dir in env_dirs:gmatch("[^,]+") do
            local trimmed = lume.trim(dir)
            if trimmed ~= "" then
                table.insert(parsed, trimmed)
            end
        end
        if #parsed > 0 then
            hotreload.watch_dirs = parsed
        end
    end

    lurker.ignore = hotreload.lua_ignore
    lurker.interval = 0.5
    lurker.protected = true
    lurker.quiet = false
    lurker.resetall()

    lurker.onerrorhook = function()
        if lovemap and lovemap._resetRenderState then
            lovemap._resetRenderState()
        end
    end

    lurker.postswap = function(f)
        if f == "main.lua" then
            log("Tip: state preserved on main.lua swap (press F5 to manually re-run love.load())")
        end
    end

    lurker.ontick = function()
        hotreload.scanAssets()
    end

    -- Wrap LÖVE callbacks and drive lurker.update() before user love.update()
    -- Putting lurker.update() inside lurker.funcwrappers.update guarantees polling
    -- survives main.lua hotswaps that redefine love.update().
    lurker.state = "normal"
    lurker.initwrappers()
    local base_update_wrapper = lurker.funcwrappers.update
    lurker.funcwrappers.update = function(...)
        lurker.update()
        return base_update_wrapper(...)
    end
    love.update = lurker.funcwrappers.update

    snapshotAssets()
    log("Enabled | Lua scope: project root (ignoring: %s)", table.concat(hotreload.lua_ignore, ", "))
    log("Asset scope: dirs=[%s] | Press F5 to manually re-run love.load()", table.concat(hotreload.watch_dirs, ", "))

    return hotreload
end

hotreload.lurker = lurker

return hotreload
