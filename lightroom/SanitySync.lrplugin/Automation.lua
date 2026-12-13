-- Runs while Lightroom is open: watches the automation inbox (see Inbox.lua) and pulls from
-- Sanity every few minutes, so words written in Sanity reach Lightroom without asking.
-- Set the interval in minutes with the plugin preference `pullMinutes` (0 turns it off).

local LrTasks = import 'LrTasks'
local LrDate = import 'LrDate'
local LrPrefs = import 'LrPrefs'
local Inbox = require 'Inbox'
local Pull = require 'Pull'
local Log = require 'Log'

local token = {}
_G.SanitySyncLoop = token

LrTasks.startAsyncTask(function()
  Inbox.setup()
  Log:info('automation started; inbox at ' .. Inbox.dir)
  local lastPull = 0
  while _G.SanitySyncLoop == token do
    local ok, err = LrTasks.pcall(Inbox.poll)
    if not ok then Log:error('inbox: ' .. tostring(err)) end
    local minutes = LrPrefs.prefsForPlugin().pullMinutes or 5
    if minutes > 0 and LrDate.currentTime() - lastPull >= minutes * 60 then
      lastPull = LrDate.currentTime()
      local pulled, result = LrTasks.pcall(Pull.allServices)
      if pulled then
        for _, line in ipairs(Pull.lines(result)) do Log:info('pull: ' .. line) end
      else
        Log:warn('pull failed: ' .. tostring(result))
      end
    end
    LrTasks.sleep(2)
  end
end)
