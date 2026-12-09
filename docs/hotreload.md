# Hot-Reload Development (`make hotlove`)

← Back to the [project README](../README.md)

`zed2love` includes a zero-cleanup hot-reload mode powered by a LÖVE 11.5-updated [rxi/lurker](https://github.com/rxi/lurker) + [rxi/lume](https://github.com/rxi/lume) (MIT) inside [`src/dev/`](../src/dev/).

Because `src/lovemap.lua` enables hot-reload only when `ZED2LOVE_HOTRELOAD=1` is set — and [`Makefile`](../Makefile) excludes `src/dev/*` from `.love` and WASM builds — **no hot-reload code ever needs to be added to or cleaned up from `main.lua` before publishing**.

## Launching in Hot-Reload Mode

- **In Zed:** Open the Task Picker (`Cmd+Shift+R` / `Ctrl+Shift+R`) and run **`Debug with Hot-Reload`**.
- **In Terminal:**
  ```sh
  make hotlove
  ```

All reload events, swap timings, asset updates, and error tracebacks are flushed immediately to Zed's task terminal with `[hotreload HH:MM:SS]` prefixes.

## Lua Module Hotswapping & Manual `love.load()` (`F5`)

- Saving any `.lua` file in your game (`main.lua` or modules in `src/`, excluding `src/dev/`, `src/moonshine/`, `examples/`, `build/`, `docs/`, `skills/`) hotswaps the module live.
- **State preservation:** `love.load()` is **not** re-run automatically when `main.lua` swaps, so your running game state stays intact while `lovemap.draw()` and `love.update(dt)` update live.
- **Manual full reload:** Press **`F5`** at any time while hot-reload is active to manually re-run `love.load()`.
- **Error recovery:** If a saved file contains a syntax or runtime error, `hotreload` logs the full traceback to Zed's terminal and displays a recoverable error screen in the LÖVE window. Saving a fix automatically resumes the game.

## Scoped Non-Lua Asset Reloading (`.png`, `.glsl`, etc.)

By default, hot-reload watches **`assets/`** and **`shaders/`** for changes to `.png`, `.jpg`, `.jpeg`, `.bmp`, `.tga`, `.glsl`, `.frag`, `.vert`, `.fs`, and `.vs` files.

### Option 1: Cached Live Loaders (`lovemap.loadImage` / `lovemap.loadShader`)

Call `lovemap.loadImage(path)` or `lovemap.loadShader(path)` when drawing. In production builds these act as simple cached loaders; under `make hotlove`, saving the file on disk swaps the cached `love.Image` or `love.Shader` automatically:

```lua
local lovemap = require("src.lovemap")

function love.load()
    lovemap.aspect(16, 9)
end

function lovemap.draw()
    local sprite = lovemap.loadImage("assets/player.png", { filter = "nearest" })
    local shader = lovemap.loadShader("shaders/tint.glsl")

    lovemap.withEffect(shader, function()
        love.graphics.draw(sprite, 760, 410)
    end)
end
```

If a `.glsl` edit has a syntax error, the compiler message is printed to Zed's terminal and the previous working shader stays active without crashing the game.

### Option 2: Custom Reload Hook (`lovemap.onAssetReload`) & Custom Scope

```lua
lovemap.watchAssets({
    dirs = { "assets", "shaders", "levels" },
    extensions = { ".png", ".glsl", ".json" },
})

lovemap.onAssetReload(function(path, ext, reloaded_asset)
    print("Reloaded:", path, ext)
end)
```

You can also override watched folders from the CLI via `ZED2LOVE_WATCH_DIRS`:

```sh
ZED2LOVE_WATCH_DIRS=assets,shaders,maps make hotlove
```
