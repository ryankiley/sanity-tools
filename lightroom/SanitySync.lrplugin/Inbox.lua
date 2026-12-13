-- Automation inbox: lets scripts drive Lightroom through this plugin (lightroom/send.mjs).
--
-- A command is a text file dropped into <Lightroom app data>/Sanity Sync/inbox/ as NAME.cmd.
-- Its first line is the action and its arguments, separated by tabs; each line after that names
-- a photo as "path<TAB>uuid" (either may be empty). The answer is written to outbox/NAME.done:
-- a first line starting "ok" or "error", then details.
--
--   ping                                  is the plugin running?
--   selftest                              run SelfTest.lua inside Lightroom
--   flag [collection] / unflag [...]      set or clear the pick flag; add to / remove from a
--                                         regular collection
--   add <published collection>            add photos to a Sanity collection (to publish)
--   remove <published collection>         take photos out of it
--   mark <published collection>           mark photos to republish, as "Mark to Republish" does
--   publish <published collection>        publish what is waiting, as the Publish button does
--   pull [full]                           pull from Sanity now
--   link <published collection> [apply]   match images already on Sanity; "apply" links them
--   status <published collection>         list photos in a collection and their state
--   info                                  show the synced fields of the given photos
--   forget                                clear this plugin's fields on the given photos
--                                         (their title, caption and GPS are left alone)

local LrTasks = import 'LrTasks'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrApplication = import 'LrApplication'
local Services = require 'Services'
local Pull = require 'Pull'
local Link = require 'Link'

local Inbox = {}
Inbox.dir = LrPathUtils.child(LrPathUtils.getStandardFilePath('appData'), 'Sanity Sync')
local inbox = LrPathUtils.child(Inbox.dir, 'inbox')
local outbox = LrPathUtils.child(Inbox.dir, 'outbox')

function Inbox.setup()
  LrFileUtils.createAllDirectories(inbox)
  LrFileUtils.createAllDirectories(outbox)
end

local function finish(name, lines)
  local tmp = LrPathUtils.child(outbox, name .. '.tmp')
  local f = io.open(tmp, 'w')
  if not f then return end
  f:write(table.concat(lines, '\n'), '\n')
  f:close()
  LrFileUtils.move(tmp, LrPathUtils.child(outbox, name .. '.done'))
end

local function oneLine(s)
  return (tostring(s or ''):gsub('[\r\n\t]+', ' / '))
end

local function photosFrom(lines, catalog)
  local photos, missing = {}, {}
  for i = 2, #lines do
    local path, uuid = lines[i]:match('^([^\t]*)\t?(.*)$')
    local photo = (path ~= '' and catalog:findPhotoByPath(path)) or (uuid ~= '' and catalog:findPhotoByUuid(uuid)) or nil
    if photo then photos[#photos + 1] = photo else missing[#missing + 1] = 'missing\t' .. lines[i] end
  end
  return photos, missing
end

local function counted(action, photos, missing)
  local out = { string.format('ok\t%s\tphotos=%d\tmissing=%d', action, #photos, #missing) }
  for _, m in ipairs(missing) do out[#out + 1] = m end
  return out
end

local function needCollection(name)
  local collection, service = Services.findCollection(name or '')
  if not collection then error('no Sanity collection named "' .. tostring(name) .. '"', 0) end
  return collection, service
end

local actions = {}

function actions.ping() return { 'ok\tping' } end

function actions.selftest() return require('SelfTest').run() end

local function pick(action, args, lines, catalog)
  local photos, missing = photosFrom(lines, catalog)
  local name = args[1] or ''
  catalog:withWriteAccessDo('Sanity Sync: ' .. action, function()
    local collection = (name ~= '' and #photos > 0) and catalog:createCollection(name, nil, true) or nil
    for _, p in ipairs(photos) do p:setRawMetadata('pickStatus', action == 'flag' and 1 or 0) end
    if collection then
      if action == 'flag' then collection:addPhotos(photos) else collection:removePhotos(photos) end
    end
  end, { timeout = 60 })
  return counted(action, photos, missing)
end
function actions.flag(args, lines, catalog) return pick('flag', args, lines, catalog) end
function actions.unflag(args, lines, catalog) return pick('unflag', args, lines, catalog) end

function actions.add(args, lines, catalog)
  local collection = needCollection(args[1])
  local photos, missing = photosFrom(lines, catalog)
  catalog:withWriteAccessDo('Sanity Sync: add', function() collection:addPhotos(photos) end, { timeout = 60 })
  return counted('add', photos, missing)
end

function actions.remove(args, lines, catalog)
  local collection = needCollection(args[1])
  local photos, missing = photosFrom(lines, catalog)
  catalog:withWriteAccessDo('Sanity Sync: remove', function() collection:removePhotos(photos) end, { timeout = 60 })
  return counted('remove', photos, missing)
end

-- Puts the photos named into "Modified Photos to Re-Publish", or takes them out of it.
-- Lightroom puts a published photo there whenever it rewrites the photo's develop
-- settings, including when an update moves them to a new Camera Raw version without any
-- edit; `accept` clears that, so the next publish doesn't upload the photo again.
local function setEdited(action, label, flag, args, lines, catalog)
  local collection = needCollection(args[1])
  local photos, missing = photosFrom(lines, catalog)
  local wanted = {}
  for _, p in ipairs(photos) do wanted[p.localIdentifier] = true end
  local changed = 0
  catalog:withWriteAccessDo('Sanity Sync: ' .. label, function()
    for _, published in ipairs(collection:getPublishedPhotos()) do
      if wanted[published:getPhoto().localIdentifier] and published:getEditedFlag() ~= flag then
        published:setEditedFlag(flag)
        changed = changed + 1
      end
    end
  end, { timeout = 60 })
  local out = counted(action, photos, missing)
  out[1] = out[1] .. '\t' .. action .. 'ed=' .. changed
  return out
end

function actions.mark(args, lines, catalog)
  return setEdited('mark', 'mark to republish', true, args, lines, catalog)
end

function actions.accept(args, lines, catalog)
  return setEdited('accept', 'accept as published', false, args, lines, catalog)
end

function actions.publish(args)
  local collection = needCollection(args[1])
  local done = false
  collection:publishNow(function() done = true end)
  for _ = 1, 1200 do
    if done then break end
    LrTasks.sleep(0.5)
  end
  return { (done and 'ok' or 'error') .. '\tpublish\t' .. (done and 'finished' or 'still running after 10 minutes') }
end

function actions.pull(args)
  return Pull.lines(Pull.allServices({ full = args[1] == 'full' }))
end

function actions.link(args)
  local collection, service = needCollection(args[1])
  local plan = Link.plan(service)
  local out = Link.lines(plan)
  if args[2] == 'apply' and #plan.matched > 0 then
    Link.apply(service, collection, plan)
    out[1] = out[1]:gsub('^ok\tlink', 'ok\tlinked')
  end
  return out
end

function actions.status(args)
  local collection = needCollection(args[1])
  local out = { 'ok\tstatus' }
  for _, published in ipairs(collection:getPublishedPhotos()) do
    local photo = published:getPhoto()
    out[#out + 1] = table.concat({
      photo:getFormattedMetadata('fileName'), photo:getRawMetadata('uuid'),
      tostring(published:getRemoteId()), published:getEditedFlag() and 'modified' or 'published',
    }, '\t')
  end
  out[1] = out[1] .. '\tphotos=' .. (#out - 1)
  return out
end

function actions.info(args, lines, catalog)
  local photos, missing = photosFrom(lines, catalog)
  local out = counted('info', photos, missing)
  for _, p in ipairs(photos) do
    local gps = p:getRawMetadata('gps')
    local function field(id) return oneLine(p:getPropertyForPlugin(_PLUGIN, id, nil, true)) end
    out[#out + 1] = table.concat({
      p:getFormattedMetadata('fileName'),
      'title=' .. oneLine(p:getFormattedMetadata('title')),
      'caption=' .. oneLine(p:getFormattedMetadata('caption')),
      'gps=' .. (gps and (gps.latitude .. ',' .. gps.longitude) or ''),
      'alt=' .. field('altText'), 'tags=' .. field('tags'), 'site=' .. field('visibility'),
      'doc=' .. field('docId'), 'pulled=' .. field('pulledAt'),
    }, '\t')
  end
  return out
end

function actions.forget(args, lines, catalog)
  local photos, missing = photosFrom(lines, catalog)
  catalog:withWriteAccessDo('Sanity Sync: forget', function()
    for _, p in ipairs(photos) do
      for _, id in ipairs({ 'docId', 'altText', 'tags', 'visibility', 'pulledAt', 'rev', 'pulledGps' }) do
        p:setPropertyForPlugin(_PLUGIN, id, nil)
      end
    end
  end, { timeout = 60 })
  return counted('forget', photos, missing)
end

local function run(file)
  local name = LrPathUtils.removeExtension(LrPathUtils.leafName(file))
  local work = file .. '.working'
  LrTasks.pcall(LrFileUtils.move, file, work)
  if LrFileUtils.exists(file) or not LrFileUtils.exists(work) then return end -- someone else has it
  local f = io.open(work, 'r')
  local text = f and f:read('*a') or ''
  if f then f:close() end
  LrFileUtils.delete(work)

  local lines = {}
  for l in text:gmatch('[^\r\n]+') do lines[#lines + 1] = l end
  local args = {}
  for a in ((lines[1] or '') .. '\t'):gmatch('([^\t]*)\t') do args[#args + 1] = a end
  local action = table.remove(args, 1) or ''
  local handler = actions[action]
  if not handler then return finish(name, { 'error\tunknown action "' .. action .. '"' }) end

  local ok, result = LrTasks.pcall(handler, args, lines, LrApplication.activeCatalog())
  if ok then finish(name, result) else finish(name, { 'error\t' .. action .. '\t' .. oneLine(result) }) end
end

function Inbox.poll()
  local queue = {}
  for file in LrFileUtils.files(inbox) do
    if file:match('%.cmd$') then queue[#queue + 1] = file end
  end
  table.sort(queue)
  for _, file in ipairs(queue) do LrTasks.pcall(run, file) end
end

return Inbox
