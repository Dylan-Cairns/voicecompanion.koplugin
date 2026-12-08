-- Integration: Voice + Async + Provider + AudioCache + Config with fake
-- network and a fake player.
local Stubs = require("spec/stubs")
local UIManager = require("ui/uimanager")
local Device = require("device")

package.preload["voicecompanion/audio/linux_player"] = function()
    return { canPlayMp3 = function() return false end, isAvailable = function() return true end }
end

local Config = require("voicecompanion/config")
local Voice = require("voicecompanion/voice")

local PCM = string.rep("\1\2", 200)

local function fakePlayer()
    local player = { played = {}, speeds = {}, stopped = 0 }
    function player:play(path, cb, opts)
        table.insert(self.played, path)
        table.insert(self.speeds, opts and opts.speed)
        UIManager:scheduleIn(0, function() cb(true) end)
    end
    function player:stop() self.stopped = self.stopped + 1 end
    function player:pause() end
    function player:resume() end
    function player:isPaused() return false end
    return player
end

local function newVoice()
    local voice = Voice:new()
    voice.player = fakePlayer()
    return voice
end

describe("Voice (cloud engine, fake player and network)", function()
    before_each(function()
        Stubs.cleanTmp()
        Stubs.http.reset()
        Stubs.http.handler = function() return 200, PCM end
        UIManager._reset()
        Device.android = false
        Config.file = Stubs.TMP .. "/configuration.lua"
        local f = assert(io.open(Config.file, "w"))
        f:write('return { providers = { openrouter = { api_key = "sk-test" } } }')
        f:close()
    end)

    it("speaks text: one request, player gets a WAV, callback fires", function()
        local voice = newVoice()
        local result
        voice:speak("Hello", { engine = "cloud" }, function(ok, err) result = { ok = ok, err = err } end)
        UIManager._drain()
        assert_true(result and result.ok, result and tostring(result.err))
        assert_eq(#Stubs.http.requests, 1)
        assert_eq(#voice.player.played, 1)
        assert_match(voice.player.played[1], "%.wav$")
        assert_match(Stubs.http.requests[1].body, '"response_format":"pcm"')
    end)

    it("serves a repeat from the cache without a new request", function()
        local voice = newVoice()
        local n = 0
        voice:speak("Hello", { engine = "cloud" }, function() n = n + 1 end)
        UIManager._drain()
        voice:speak("Hello", { engine = "cloud" }, function() n = n + 1 end)
        UIManager._drain()
        assert_eq(n, 2)
        assert_eq(#Stubs.http.requests, 1)
        assert_eq(#voice.player.played, 2)
        assert_eq(voice.player.played[1], voice.player.played[2])
    end)

    it("shares one request between prepare and speak", function()
        local voice = newVoice()
        local prepared, spoken
        voice:prepare("Hello", { engine = "cloud" }, function(ok) prepared = ok end)
        voice:speak("Hello", { engine = "cloud" }, function(ok) spoken = ok end)
        UIManager._drain()
        assert_eq(prepared, true)
        assert_eq(spoken, true)
        assert_eq(#Stubs.http.requests, 1)
    end)

    it("stop() before the work completes suppresses the callback", function()
        local voice = newVoice()
        local called = false
        voice:speak("Hello", { engine = "cloud" }, function() called = true end)
        voice:stop()
        UIManager._drain()
        assert_eq(called, false)
        assert_eq(#voice.player.played, 0)
    end)

    it("fails clearly without an API key", function()
        local f = assert(io.open(Config.file, "w"))
        f:write("return {}")
        f:close()
        local voice = newVoice()
        local ok, err
        voice:speak("Hello", { engine = "cloud" }, function(o, e) ok, err = o, e end)
        assert_eq(ok, false)
        assert_match(err, "No API key")
        assert_eq(#Stubs.http.requests, 0)
    end)

    it("reports provider errors to the callback", function()
        Stubs.http.handler = function() return 401, '{"error":{"message":"bad key"}}' end
        local voice = newVoice()
        local ok, err
        voice:speak("Hello", { engine = "cloud" }, function(o, e) ok, err = o, e end)
        UIManager._drain()
        assert_eq(ok, false)
        assert_match(err, "HTTP 401")
        assert_eq(#voice.player.played, 0)
    end)

    it("reports a configuration error", function()
        local f = assert(io.open(Config.file, "w"))
        f:write("return {")
        f:close()
        local ok, err
        newVoice():speak("Hello", {}, function(o, e) ok, err = o, e end)
        assert_eq(ok, false)
        assert_match(err, "configuration.lua has an error")
    end)

    it("speakSequence plays items in order and finishes with on_done(true)", function()
        local voice = newVoice()
        local items, done = {}, nil
        Stubs.http.handler = function(req) return 200, PCM .. req.body end   -- distinct audio per text
        voice:speakSequence({ "A.", "B.", "C." }, { engine = "cloud" }, {
            on_item = function(i, text) table.insert(items, i .. ":" .. text) end,
            on_done = function(ok) done = ok end,
        })
        UIManager._drain()
        assert_eq(items, { "1:A.", "2:B.", "3:C." })
        assert_eq(done, true)
        assert_eq(#voice.player.played, 3)
        assert_eq(#Stubs.http.requests, 3, "each text fetched once, prefetch must not duplicate")
    end)

    it("speakSequence stops with on_done(false) on failure", function()
        Stubs.http.handler = function() return 500, "boom" end
        local voice = newVoice()
        local done, err
        voice:speakSequence({ "A.", "B." }, { engine = "cloud" }, {
            on_done = function(ok, e) done, err = ok, e end,
        })
        UIManager._drain()
        assert_eq(done, false)
        assert_match(err, "HTTP 500")
    end)

    it("speakSequence fetches ahead only after the current item's audio is ready", function()
        local voice = newVoice()
        Stubs.http.handler = function(req) return 200, PCM .. req.body end
        voice:speakSequence({ "A.", "B.", "C." }, { engine = "cloud", prefetch = 2 }, {})
        assert_eq(#Stubs.http.requests, 1, "only the first item is requested up front")
        UIManager._drain()
        assert_eq(#Stubs.http.requests, 3)
        assert_eq(#voice.player.played, 3)
    end)

    it("reports states: loading, playing, idle (none between sequence items)", function()
        local voice = newVoice()
        local states = {}
        voice.on_state = function(s) table.insert(states, s) end
        Stubs.http.handler = function(req) return 200, PCM .. req.body end
        voice:speakSequence({ "A.", "B.", "C." }, { engine = "cloud" }, {})
        assert_eq(voice:canPause(), false, "audio still loading cannot pause")
        UIManager._drain()
        assert_eq(states, { "loading", "playing", "idle" })
    end)

    it("reports idle on stop() and on failure", function()
        local voice = newVoice()
        local states = {}
        voice.on_state = function(s) table.insert(states, s) end
        voice:speak("Hello", { engine = "cloud" })
        voice:stop()
        assert_eq(states, { "loading", "idle" })
        Stubs.http.handler = function() return 500, "boom" end
        states = {}
        voice:speak("Other", { engine = "cloud" })
        UIManager._drain()
        assert_eq(states, { "loading", "idle" })
    end)

    it("retries a request once after a server error", function()
        local calls = 0
        Stubs.http.handler = function()
            calls = calls + 1
            if calls == 1 then return 503, "busy" end
            return 200, PCM
        end
        local voice = newVoice()
        local ok
        voice:speak("Hello", { engine = "cloud" }, function(o) ok = o end)
        UIManager._drain()
        assert_eq(ok, true)
        assert_eq(calls, 2)
    end)

    it("does not retry a client error", function()
        Stubs.http.handler = function() return 400, "bad" end
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" })
        UIManager._drain()
        assert_eq(#Stubs.http.requests, 1)
    end)

    it("stop() cancels requests made ahead", function()
        local voice = newVoice()
        local called = false
        voice:prepare("Ahead", { engine = "cloud" }, function() called = true end)
        assert_eq(voice._fetching, 1)
        voice:stop()
        UIManager._drain()
        assert_eq(called, false)
        assert_eq(voice._fetching, 0)
        assert_eq(next(voice._inflight), nil)
    end)

    it("speakSequence fetches ahead with up to `parallel` requests at once", function()
        for _, parallel in ipairs({ 1, 2 }) do
            -- A different text set per run, so the second run isn't cached.
            local voice = newVoice()
            local max = 0
            -- The fake network answers inside the request, so the number of
            -- requests in flight is visible there.
            Stubs.http.handler = function(req)
                max = math.max(max, voice._fetching)
                return 200, PCM .. req.body
            end
            local items = {}
            for i = 1, 5 do items[i] = parallel .. ":" .. i end
            local before = #Stubs.http.requests
            voice:speakSequence(items, { engine = "cloud", prefetch = 3, parallel = parallel }, {})
            UIManager._drain()
            assert_eq(max, parallel, "parallel = " .. parallel)
            assert_eq(#voice.player.played, 5)
            assert_eq(#Stubs.http.requests - before, 5, "each text fetched once")
        end
    end)

    it("speakSequence reports on_play for each item", function()
        local voice = newVoice()
        Stubs.http.handler = function(req) return 200, PCM .. req.body end
        local played = {}
        voice:speakSequence({ "A.", "B." }, { engine = "cloud" }, {
            on_play = function(i, text) table.insert(played, i .. ":" .. text) end,
        })
        UIManager._drain()
        assert_eq(played, { "1:A.", "2:B." })
    end)

    it("trimmed pcm audio gets its own cache entry", function()
        local voice = newVoice()
        local cfg = Config.load()
        local trimmed = voice:_plan("Hi", { engine = "cloud" }, cfg)
        cfg.trim_silence = false
        local untrimmed = voice:_plan("Hi", { engine = "cloud" }, cfg)
        assert_true(trimmed.path ~= untrimmed.path)
    end)

    it("speakSequence accepts a generator function", function()
        local voice = newVoice()
        local texts = { "One.", "Two." }
        local done
        voice:speakSequence(function(i) return texts[i] end, { engine = "cloud", prefetch = 0 },
            { on_done = function(ok) done = ok end })
        UIManager._drain()
        assert_eq(done, true)
        assert_eq(#voice.player.played, 2)
    end)

    local function setPlaybackSpeed(speed)
        local f = assert(io.open(Config.file, "w"))
        f:write('return { providers = { openrouter = { api_key = "sk-test" } }, playback_speed = '
            .. tostring(speed) .. " }")
        f:close()
    end

    it("plays cloud audio at the configured playback speed", function()
        setPlaybackSpeed(1.5)
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" }, function() end)
        UIManager._drain()
        assert_eq(voice.player.speeds[1], 1.5)
    end)

    it("plays at normal speed when playback_speed is not set", function()
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" }, function() end)
        UIManager._drain()
        assert_eq(voice.player.speeds[1], 1.0)
    end)

    it("keeps a slow request slower than the configured speed", function()
        setPlaybackSpeed(1.5)
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud", speed = 0.7 }, function() end)
        UIManager._drain()
        local speed = voice.player.speeds[1]
        assert_true(math.abs(speed - 1.05) < 1e-6, "got " .. tostring(speed))
    end)

    it("never asks the provider for a different speed", function()
        setPlaybackSpeed(1.5)
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud", speed = 0.7 }, function() end)
        UIManager._drain()
        assert_nil(Stubs.http.requests[1].body:find('"speed"', 1, true))
    end)

    it("reuses one download when only the playback speed changes", function()
        setPlaybackSpeed(1.0)
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" }, function() end)
        UIManager._drain()
        setPlaybackSpeed(1.5)
        voice:speak("Hello", { engine = "cloud", speed = 0.7 }, function() end)
        UIManager._drain()
        assert_eq(#Stubs.http.requests, 1)
        assert_eq(voice.player.speeds[1], 1.0)
        assert_true(math.abs(voice.player.speeds[2] - 1.05) < 1e-6,
            "got " .. tostring(voice.player.speeds[2]))
    end)

    it("clamps the playback speed and ignores a bad setting", function()
        local voice = newVoice()
        assert_eq(voice:_playbackSpeed({ playback_speed = 4 }, {}), 2.0)
        assert_eq(voice:_playbackSpeed({ playback_speed = 0.1 }, { speed = 0.5 }), 0.5)
        assert_eq(voice:_playbackSpeed({ playback_speed = "fast" }, {}), 1.0)
        assert_eq(voice:_playbackSpeed({}, { speed = 0.7 }), 0.7)
    end)

    it("stops the sequence and reports a clip that ends early", function()
        local voice = newVoice()
        local played = 0
        function voice.player:play(_, cb)
            played = played + 1
            UIManager:scheduleIn(0, function()
                cb(false, "playback stopped at 1.0s of 2.0s")
            end)
        end
        local done, err
        voice:speakSequence({ "A.", "B." }, { engine = "cloud" }, {
            on_done = function(ok, e) done, err = ok, e end,
        })
        UIManager._drain()
        assert_eq(done, false)
        assert_match(err, "playback stopped")
        assert_eq(played, 1, "the next group is not started")
    end)

    local function setProviderTimeout(provider_timeout)
        local f = assert(io.open(Config.file, "w"))
        f:write('return { timeout = 20, providers = { openrouter = { api_key = "sk-test"')
        if provider_timeout then
            f:write(", timeout = " .. provider_timeout)
        end
        f:write(" } } }")
        f:close()
    end

    local function inFlightBudget(voice)
        local handle
        for _, h in pairs(voice._handles) do handle = h end
        assert_true(handle, "a request should be in flight")
        return handle.budget
    end

    it("gives a request the provider's own timeout, plus room for the retry", function()
        setProviderTimeout(7)
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" }, function() end)
        assert_eq(inFlightBudget(voice), 7 * 2 + Voice.RETRY_DELAY)
    end)

    it("falls back to the configured timeout when the provider sets none", function()
        setProviderTimeout(nil)
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" }, function() end)
        assert_eq(inFlightBudget(voice), 20 * 2 + Voice.RETRY_DELAY)
    end)

    it("logs why a request was cancelled", function()
        local voice = newVoice()
        voice:speak("Hello", { engine = "cloud" }, function() end)
        voice:stop("unit test")
        local f = assert(io.open(Stubs.TMP .. "/data/cache/voicecompanion/timing.log", "r"))
        local text = f:read("*a")
        f:close()
        assert_match(text, "fetch cancel")
        assert_match(text, "%(unit test%)")
    end)
end)
