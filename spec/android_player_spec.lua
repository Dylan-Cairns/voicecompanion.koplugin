-- AndroidPlayer against a fake JNI: completion detection must tell the end of
-- a clip apart from a player that was paused or interrupted from outside.
local UIManager = require("ui/uimanager")

-- What the fake MediaPlayer reports on each poll.
local device = {}

local function fakePlayerObject()
    local mp = {}
    function mp:call(name, _, ...)
        if name == "setDataSource" then
            self.path = ...
        elseif name == "getPlaybackParams" then
            return { call = function(_, n, _, speed) if n == "setSpeed" then device.speed = speed end end }
        elseif name == "prepare" then
            self.prepared = true
        elseif name == "getDuration" then
            return device.duration
        elseif name == "start" then
            self.starts = (self.starts or 0) + 1
        elseif name == "pause" then
            self.pauses = (self.pauses or 0) + 1
        elseif name == "isPlaying" then
            device:next()
            return device.playing
        elseif name == "getCurrentPosition" then
            return device.position
        elseif name == "stop" or name == "release" then
            self.released = true
        end
    end
    return mp
end

--- Advance to the next scripted poll (the last one repeats).
function device:next()
    self.i = self.i + 1
    local p = self.script[self.i] or self.script[#self.script]
    self.playing, self.position = p.playing, p.position
end

local function reset(script, duration)
    device.script, device.i, device.duration = script, 0, duration
    device.playing, device.position = true, 0
    device.speed = nil
    UIManager._reset()
end

local FakeJNI = { available = function() return true end }

function FakeJNI.run(fn)
    local J = {}
    function J:new(class)
        assert_eq(class, "android/media/MediaPlayer")
        return fakePlayerObject()
    end
    function J:call(obj, name, sig, ...)
        if obj and obj.call then return obj:call(name, sig, ...) end
    end
    function J:global(obj) return obj end
    function J:deleteGlobal() end
    return pcall(fn, J)
end

-- Load the player with the fake JNI, then let other specs load the real one.
local real_jni = package.loaded["voicecompanion/jni"]
package.loaded["voicecompanion/jni"] = FakeJNI
local AndroidPlayer = require("voicecompanion/audio/android_player")
package.loaded["voicecompanion/jni"] = real_jni

local function play(player, on_done, opts)
    local ok = player:play("/tmp/clip.mp3", on_done, opts)
    assert_eq(ok, true)
    return ok
end

describe("AndroidPlayer", function()
    it("plays a clip and finishes at its end", function()
        reset({
            { playing = true, position = 0 },
            { playing = false, position = 1000 },
        }, 1000)
        local player = AndroidPlayer:new()
        local events = {}
        play(player, function(ok, err) table.insert(events, { ok = ok, err = err }) end)
        UIManager._drain()
        assert_eq(#events, 1)
        assert_eq(events[1].ok, true)
        assert_nil(player._mp, "the player is released")
    end)

    it("ignores a single not-playing poll right after start", function()
        reset({
            { playing = false, position = 0 },
            { playing = true, position = 100 },
            { playing = false, position = 995 },
        }, 1000)
        local player = AndroidPlayer:new()
        local events = {}
        play(player, function(ok) table.insert(events, ok) end)
        UIManager._drain()
        assert_eq(events, { true }, "a transient false poll is not the end")
    end)

    it("reports an early stop as a failure instead of skipping text", function()
        reset({
            { playing = true, position = 0 },
            { playing = false, position = 1000 },
        }, 10000)
        local player = AndroidPlayer:new()
        local result
        play(player, function(ok, err) result = { ok = ok, err = err } end)
        UIManager._drain()
        assert_true(result, "playback should end")
        assert_eq(result.ok, false)
        assert_match(result.err, "playback stopped at 1.0s of 10.0s")
    end)

    it("treats an unknown duration as the end of the clip", function()
        reset({
            { playing = true, position = 0 },
            { playing = false, position = 0 },
        }, 0)
        local player = AndroidPlayer:new()
        local events = {}
        play(player, function(ok) table.insert(events, ok) end)
        UIManager._drain()
        assert_eq(events, { true })
    end)

    it("pauses in place and resumes without ending the clip", function()
        reset({ { playing = true, position = 100 } }, 1000)
        local player = AndroidPlayer:new()
        local events = {}
        play(player, function(ok) table.insert(events, ok) end)

        player:pause()
        assert_true(player:isPaused())
        local pos, total = player:progress()
        assert_eq(pos, 0)
        assert_eq(total, 1000)

        player:resume()
        assert_eq(player:isPaused(), false)

        player:stop()
        UIManager._drain()
        assert_eq(#events, 0, "stopping drops the pending callback")
    end)

    it("drops the pending callback when stopped", function()
        reset({ { playing = true, position = 0 } }, 1000)
        local player = AndroidPlayer:new()
        local called = false
        play(player, function() called = true end)
        player:stop()
        UIManager._drain()
        assert_eq(called, false)
        assert_nil(player._mp)
    end)

    it("applies the playback speed before prepare", function()
        reset({ { playing = true, position = 0 }, { playing = false, position = 1000 } }, 1000)
        local player = AndroidPlayer:new()
        play(player, function() end, { speed = 1.5 })
        assert_eq(device.speed, 1.5)
        UIManager._drain()
    end)
end)
