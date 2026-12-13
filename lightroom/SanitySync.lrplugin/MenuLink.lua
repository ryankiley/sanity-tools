-- Library > Plug-in Extras > Link photos already on Sanity: shows what would be linked to the
-- Sanity service's first collection, and links them on confirmation.

local LrFunctionContext = import 'LrFunctionContext'
local LrDialogs = import 'LrDialogs'
local LrProgressScope = import 'LrProgressScope'
local Services = require 'Services'
local Link = require 'Link'
local Pull = require 'Pull'

LrFunctionContext.postAsyncTaskWithContext('Link photos already on Sanity', function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)
  local service = Services.all()[1]
  local collection = service and (service:getChildCollections() or {})[1]
  if not collection then
    LrDialogs.message('No Sanity collection yet', 'Set up the Sanity service in the Publish Services panel first. It makes a collection called Portfolio.', 'info')
    return
  end

  local progress = LrProgressScope { title = 'Matching Sanity images to this catalog', functionContext = context }
  progress:setIndeterminate()
  local plan = Link.plan(service)
  progress:done()

  if #plan.matched == 0 then
    LrDialogs.message('Nothing to link', Link.describe(plan), 'info')
    return
  end
  local answer = LrDialogs.confirm(
    string.format('Link %d photos to "%s"?', #plan.matched, collection:getName()),
    Link.describe(plan) .. '\n\nLinked photos count as published, so nothing is uploaded again until you edit one. Their titles, captions, locations and alt text then come from Sanity.',
    'Link them', 'Cancel')
  if answer ~= 'ok' then return end
  Link.apply(service, collection, plan)
  local results = Pull.allServices({ full = true })
  LrDialogs.message('Linked', string.format('%d photos are linked.\n\n%s', #plan.matched, Pull.describe(results)), 'info')
end)
