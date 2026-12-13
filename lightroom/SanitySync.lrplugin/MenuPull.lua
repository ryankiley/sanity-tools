-- Library > Plug-in Extras > Pull from Sanity now: rewrites every linked photo's fields.

local LrFunctionContext = import 'LrFunctionContext'
local LrDialogs = import 'LrDialogs'
local Pull = require 'Pull'

LrFunctionContext.postAsyncTaskWithContext('Pull from Sanity', function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)
  local results = Pull.allServices({ full = true })
  LrDialogs.message('Pulled from Sanity', Pull.describe(results), 'info')
end)
