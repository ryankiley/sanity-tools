-- Pulls what is written in Sanity back into Lightroom, for every photo linked to a document.
--
-- Into Lightroom's own fields: title, caption (as plain text) and GPS (when Sanity has a
-- location; removed again if that location is), so they show in the Metadata panel and the
-- Map module. Into this plugin's fields: alt text (Lightroom Classic has an Alt Text field,
-- but the SDK cannot reach it), tags, whether the photo is shown on the site, and the
-- document ID.
--
-- Each run asks only for documents changed since the last one, and a document whose revision
-- matches the one already pulled is skipped.

local LrApplication = import 'LrApplication'
local LrPrefs = import 'LrPrefs'
local LrDate = import 'LrDate'
local Sanity = require 'Sanity'
local Services = require 'Services'

local Pull = {}

local QUERY = [[*[_type == "media" && defined(lightroom.photoId) && _updatedAt >= $since] | order(_updatedAt asc) {
  _id, _rev, _updatedAt, title, altText, hidden, featured, location,
  "caption": pt::text(caption),
  "tags": tags[]->title,
  "photoId": lightroom.photoId
}]]

local EPOCH = '1970-01-01T00:00:00Z'

local function prefKey(settings)
  return (('pulled_' .. tostring(settings.projectId) .. '_' .. tostring(settings.dataset)):gsub('[^%w_]', '_'))
end

local function visibility(doc)
  if doc.hidden then return 'Hidden' end
  if doc.featured then return 'Featured' end
  return 'Shown'
end

local function tagList(tags)
  local list = {}
  for _, t in pairs(tags or {}) do
    if type(t) == 'string' then list[#list + 1] = t end
  end
  table.sort(list)
  return table.concat(list, ', ')
end

local function sameNumber(a, b)
  return a and b and math.abs(a - b) < 1e-6
end

local function apply(photo, doc, pulledAt)
  local title, caption = doc.title or '', doc.caption or ''
  if (photo:getFormattedMetadata('title') or '') ~= title then photo:setRawMetadata('title', title) end
  if (photo:getFormattedMetadata('caption') or '') ~= caption then photo:setRawMetadata('caption', caption) end
  -- GPS: written from Sanity's location, and remembered, so that if the location is later
  -- removed in Sanity the GPS this pull wrote goes too. GPS from the camera is never removed.
  local loc, gps = doc.location, photo:getRawMetadata('gps')
  local pulledGps = photo:getPropertyForPlugin(_PLUGIN, 'pulledGps', nil, true) or ''
  if type(loc) == 'table' and loc.lat and loc.lng then
    if not (gps and sameNumber(gps.latitude, loc.lat) and sameNumber(gps.longitude, loc.lng)) then
      photo:setRawMetadata('gps', { latitude = loc.lat, longitude = loc.lng })
    end
    photo:setPropertyForPlugin(_PLUGIN, 'pulledGps', loc.lat .. ',' .. loc.lng)
  elseif pulledGps ~= '' then
    local lat, lng = pulledGps:match('^([^,]+),(.+)$')
    if gps and sameNumber(gps.latitude, tonumber(lat)) and sameNumber(gps.longitude, tonumber(lng)) then
      photo:setRawMetadata('gps', nil)
    end
    photo:setPropertyForPlugin(_PLUGIN, 'pulledGps', '')
  end
  photo:setPropertyForPlugin(_PLUGIN, 'docId', doc._id)
  photo:setPropertyForPlugin(_PLUGIN, 'altText', doc.altText or '')
  photo:setPropertyForPlugin(_PLUGIN, 'tags', tagList(doc.tags))
  photo:setPropertyForPlugin(_PLUGIN, 'visibility', visibility(doc))
  photo:setPropertyForPlugin(_PLUGIN, 'pulledAt', pulledAt)
  photo:setPropertyForPlugin(_PLUGIN, 'rev', doc._rev)
end

-- opts.full: ask for every linked document and rewrite every field, not just recent changes.
function Pull.service(service, opts)
  opts = opts or {}
  local settings = service:getPublishSettings()
  local prefs = LrPrefs.prefsForPlugin()
  local key = prefKey(settings)
  local since = (not opts.full and prefs[key]) or EPOCH
  local docs = Sanity.query(settings, QUERY, { since = since }) or {}

  local catalog = LrApplication.activeCatalog()
  local result = { name = service:getName(), docs = #docs, updated = 0, unchanged = 0, notInCatalog = 0 }
  local latest, work = since, {}
  for _, doc in ipairs(docs) do
    local photo = doc.photoId and catalog:findPhotoByUuid(doc.photoId)
    if not photo then
      result.notInCatalog = result.notInCatalog + 1
    elseif not opts.full and photo:getPropertyForPlugin(_PLUGIN, 'rev', nil, true) == doc._rev then
      result.unchanged = result.unchanged + 1
    else
      work[#work + 1] = { photo = photo, doc = doc }
    end
    if doc._updatedAt and doc._updatedAt > latest then latest = doc._updatedAt end
  end

  if #work > 0 then
    local pulledAt = LrDate.timeToUserFormat(LrDate.currentTime(), '%Y-%m-%d %H:%M')
    catalog:withWriteAccessDo('Pull from Sanity', function()
      for _, w in ipairs(work) do apply(w.photo, w.doc, pulledAt) end
    end, { timeout = 60 })
    result.updated = #work
  end
  prefs[key] = latest
  return result
end

function Pull.allServices(opts)
  local results = {}
  for _, service in ipairs(Services.all()) do
    results[#results + 1] = Pull.service(service, opts)
  end
  return results
end

function Pull.describe(results)
  if #results == 0 then return 'There is no Sanity publish service yet. Set one up in the Publish Services panel.' end
  local lines = {}
  for _, r in ipairs(results) do
    lines[#lines + 1] = string.format('%s: %d photos updated, %d already current, %d documents point at photos not in this catalog.',
      r.name, r.updated, r.unchanged, r.notInCatalog)
  end
  return table.concat(lines, '\n')
end

function Pull.lines(results)
  local out = { 'ok\tpull\tservices=' .. #results }
  for _, r in ipairs(results) do
    out[#out + 1] = string.format('%s\tdocs=%d\tupdated=%d\tunchanged=%d\tnotInCatalog=%d', r.name, r.docs, r.updated, r.unchanged, r.notInCatalog)
  end
  return out
end

return Pull
