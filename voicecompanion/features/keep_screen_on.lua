--[[--
Keep the screen awake while read-aloud is playing (Android).

Android's FLAG_KEEP_SCREEN_ON must be changed on the activity's UI thread:
Window.addFlags() from the Lua/JNI thread ends in
ViewRootImpl.requestLayout(), which throws CalledFromWrongThreadException.
The small Java bridge in classes.dex posts the change through
Activity.runOnUiThread(); this module loads that bridge with DexClassLoader
and calls it.

The flag is held only while audio is actually playing.  Pause and stop clear
it so the device can sleep again.  When the bridge or JNI is unavailable
(desktop, older builds) the calls are no-ops.
--]]

local logger = require("logger")
local JNI = require("voicecompanion/jni")

local KeepScreenOn = {
    _active = false,
}

local bridge  -- { loader = global ref, clazz = global ref } while loaded

local function fileExists(path)
    if not path then return false end
    local f = io.open(path, "rb")
    if not f then return false end
    f:close()
    return true
end

local function load_bridge()
    if bridge then return true end
    local dex_path = require("voicecompanion/features/media_session").defaultDexPath()
    if not fileExists(dex_path) then
        return false, "classes.dex is missing"
    end
    local ok, err = JNI.run(function(J)
        local activity = J:activity()
        local cache = J:call(activity, "getCodeCacheDir", "()Ljava/io/File;")
        local cache_path = J:call(cache, "getAbsolutePath", "()Ljava/lang/String;")
        local parent = J:call(activity, "getClassLoader", "()Ljava/lang/ClassLoader;")
        local loader = J:new("dalvik/system/DexClassLoader",
            "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/ClassLoader;)V",
            dex_path, cache_path, nil, parent)
        local clazz = J:call(loader, "loadClass",
            "(Ljava/lang/String;)Ljava/lang/Class;", "vc.MediaBridge")
        bridge = { loader = J:global(loader), clazz = J:global(clazz) }
    end)
    if not ok then
        bridge = nil
        return false, err
    end
    return true
end

local function unload_bridge()
    local b = bridge
    bridge = nil
    if not b then return end
    JNI.run(function(J)
        J:deleteGlobal(b.clazz)
        J:deleteGlobal(b.loader)
    end)
end

local function set_flag(enabled)
    local ok, loaded, load_err = pcall(load_bridge)
    if not ok then return false, tostring(loaded) end
    if not loaded then return false, load_err end
    local clazz = bridge.clazz
    return JNI.run(function(J)
        J:callStaticOn(clazz, "setKeepScreenOn",
            "(Landroid/app/Activity;Z)V", J:activity(), enabled)
    end)
end

--- Ask Android to keep the screen on (true) or let it sleep again (false).
function KeepScreenOn.set(enabled)
    enabled = enabled and true or false
    if enabled == KeepScreenOn._active then return true end
    if not JNI.available() then return false end
    local ok, err = set_flag(enabled)
    if not ok then
        logger.warn("VoiceCompanion: keep screen on failed:", err)
        return false
    end
    KeepScreenOn._active = enabled
    if not enabled then unload_bridge() end
    logger.info("VoiceCompanion: keep screen on", enabled)
    return true
end

return KeepScreenOn
