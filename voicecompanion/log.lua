--[[--
Append one line to cache/voicecompanion/timing.log.

The file is rotated when it grows past MAX_BYTES, so a device without logcat
still keeps a recent record of requests, playback and read-aloud state.  Every
line starts with the local time, so a log pulled after a failure can be read
against other logs (logcat, the book's position).

Shared by the voice (requests and playback), the read-aloud state machine and
the media-button handlers.
--]]

local Async = require("voicecompanion/async")
local logger = require("logger")

local MAX_BYTES = 64 * 1024

--- @param fmt string  a string.format pattern
local function log(fmt, ...)
    local line = string.format(fmt, ...)
    local ok, err = pcall(function()
        local path = Async.tempDir() .. "/timing.log"
        local f = io.open(path, "a")
        if not f then return end
        if f:seek("end") > MAX_BYTES then
            f:close()
            f = io.open(path, "w")
            if not f then return end
        end
        f:write(os.date("%H:%M:%S "), line, "\n")
        f:close()
    end)
    if not ok then logger.dbg("VoiceCompanion: timing log failed:", err) end
end

return log
