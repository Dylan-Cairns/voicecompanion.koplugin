--[[--
Media-session bridge for Bluetooth earbuds (Android).

Android sends Bluetooth AVRCP play/pause commands to the app that owns the
active media session; they never enter the input queue that
`media_keys.lua` hooks, so a plugin cannot see them there.  The small Java
class in `voicecompanion/java/vc/MediaBridge.java` (built to
`voicecompanion/java/classes.dex`) owns a MediaSession only while read-aloud
is running and appends one word per press to a file.  This module loads that
class through `DexClassLoader` and polls the file.

Everything here is best effort: when the bridge cannot be loaded (missing
dex, no JNI, a Java error) read-aloud and the input-key hook keep working.
--]]

local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local JNI = require("voicecompanion/jni")

local MediaSession = {
    POLL_INTERVAL = 0.25,
    EVENT_FILE = "voicecompanion-media-keys",
}

MediaSession.__index = MediaSession

local function fileExists(path)
    if not path then return false end
    local f = io.open(path, "rb")
    if not f then return false end
    f:close()
    return true
end

--- Path of the built dex, next to this module's plugin.
function MediaSession.defaultDexPath()
    local source = debug.getinfo(1, "S").source or ""
    if source:sub(1, 1) == "@" then source = source:sub(2) end
    local root = source:match("^(.*)[/\\]voicecompanion[/\\]features[/\\][^/\\]+$")
    if not root then return nil end
    return root .. "/voicecompanion/java/classes.dex"
end

--- File the Java side appends presses to.
function MediaSession.defaultEventPath()
    return DataStorage:getDataDir() .. "/" .. MediaSession.EVENT_FILE
end

--- @param handler function(word): called with "toggle", "play" or "pause"
-- @param opts table|nil: jni, uimanager, dex_path and event_path (tests)
function MediaSession:new(handler, opts)
    opts = opts or {}
    return setmetatable({
        handler = handler,
        jni = opts.jni or JNI,
        uimanager = opts.uimanager or UIManager,
        dex_path = opts.dex_path or MediaSession.defaultDexPath(),
        event_path = opts.event_path or MediaSession.defaultEventPath(),
    }, self)
end

--- Load the Java bridge and start owning the media session.
-- @return boolean ok, string|nil error
function MediaSession:open()
    if self.active then return true end
    if not fileExists(self.dex_path) then
        return false, "media bridge classes.dex is missing"
    end
    os.remove(self.event_path)
    local ok, err = self.jni.run(function(J)
        local activity = J:activity()
        local cache = J:call(activity, "getCodeCacheDir", "()Ljava/io/File;")
        local cache_path = J:call(cache, "getAbsolutePath", "()Ljava/lang/String;")
        local parent = J:call(activity, "getClassLoader", "()Ljava/lang/ClassLoader;")
        local loader = J:new("dalvik/system/DexClassLoader",
            "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/ClassLoader;)V",
            self.dex_path, cache_path, nil, parent)
        local clazz = J:call(loader, "loadClass",
            "(Ljava/lang/String;)Ljava/lang/Class;", "vc.MediaBridge")
        self._loader = J:global(loader)
        self._clazz = J:global(clazz)
        J:callStaticOn(clazz, "start",
            "(Landroid/content/Context;Ljava/lang/String;)V", activity, self.event_path)
    end)
    if not ok then
        self:_release()
        return false, err
    end
    self.active = true
    self._generation = (self._generation or 0) + 1
    self:_schedule(self._generation)
    return true
end

--- Stop owning the session and throw away pending presses.
function MediaSession:close()
    self.active = false
    self._generation = (self._generation or 0) + 1
    self:_release()
    os.remove(self.event_path)
end

--- Tell the system (and the earbuds) whether read-aloud is playing.
function MediaSession:setPlaying(playing)
    local clazz = self._clazz
    if not clazz then return end
    local ok, err = self.jni.run(function(J)
        J:callStaticOn(clazz, "setPlaying", "(Z)V", playing and true or false)
    end)
    if not ok then
        logger.warn("VoiceCompanion: media session state not set:", err)
    end
end

--- Release the Java objects.  The class reference keeps its class loader
-- alive, so both have to be deleted.
function MediaSession:_release()
    local clazz, loader = self._clazz, self._loader
    self._clazz, self._loader = nil, nil
    if not clazz and not loader then return end
    self.jni.run(function(J)
        if clazz then
            pcall(J.callStaticOn, J, clazz, "stop", "()V")
            J:deleteGlobal(clazz)
        end
        if loader then J:deleteGlobal(loader) end
    end)
end

function MediaSession:_schedule(generation)
    self.uimanager:scheduleIn(self.POLL_INTERVAL, function()
        if not self.active or generation ~= self._generation then return end
        self:_drain()
        self:_schedule(generation)
    end)
end

--- Hand every complete word in the event file to the handler, then delete
-- the file.  Each word is written with a trailing newline by the Java side.
function MediaSession:_drain()
    local f = io.open(self.event_path, "r")
    if not f then return end
    local data = f:read("*a")
    f:close()
    if not data or data == "" then return end
    os.remove(self.event_path)
    for word in data:gmatch("[^\r\n]+") do
        if self.handler then
            local ok, err = pcall(self.handler, word)
            if not ok then
                logger.warn("VoiceCompanion: media session handler failed:", err)
            end
        end
    end
end

return MediaSession
