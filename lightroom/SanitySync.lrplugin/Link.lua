-- Links photos that were put on Sanity before this plugin existed to their Lightroom photos,
-- so they show as published in a collection and take part in the sync.
--
-- A Sanity image matches a catalog photo when the uploaded file's name, minus its extension,
-- is the photo's file name, and the document's date is the capture date (a day either side
-- allows for time zones). Anything less certain is left alone and counted:
--   * a name that several photos share on the same day, or virtual copies of it;
--   * two documents that would claim one photo, unless exactly one of them is shown on the site.

local LrApplication = import 'LrApplication'
local LrDate = import 'LrDate'
local Sanity = require 'Sanity'
local Publish = require 'Publish'

local Link = {}

local QUERY = [[*[_type == "media" && mediaType == "image" && defined(image.asset) && !defined(lightroom.photoId)
    && !(_id in path("drafts.**")) && !(_id in path("versions.**"))]{
  _id, date, hidden,
  "file": image.asset->originalFilename,
  "hasDraft": defined(*[_id == "drafts." + ^._id][0]._id)
}]]

local function baseName(name)
  if type(name) ~= 'string' or name == '' then return nil end
  return (name:gsub('%.[^%.]*$', '')):lower()
end

local function dayStart(dateString)
  local y, m, d = (dateString or ''):match('^(%d%d%d%d)-(%d%d)-(%d%d)')
  if not y then return nil end
  return LrDate.timeFromComponents(tonumber(y), tonumber(m), tonumber(d), 0, 0, 0, 'local')
end

-- Returns a plan: matched = { { doc, photo, uuid, fileName, byNameOnly } }, plus counts of
-- what was left alone.
function Link.plan(service)
  local settings = service:getPublishSettings()
  local docs = Sanity.query(settings, QUERY, {}, 'raw') or {}
  local wanted = {}
  for _, d in ipairs(docs) do
    local b = baseName(d.file)
    if b then
      wanted[b] = wanted[b] or {}
      table.insert(wanted[b], d)
    end
  end

  local catalog = LrApplication.activeCatalog()
  local photos = catalog:getAllPhotos()
  local names = catalog:batchGetFormattedMetadata(photos, { 'fileName' })
  local candidates, candidateList = {}, {}
  for _, p in ipairs(photos) do
    local b = baseName(names[p] and names[p].fileName)
    if b and wanted[b] then
      candidates[b] = candidates[b] or {}
      table.insert(candidates[b], p)
      candidateList[#candidateList + 1] = p
    end
  end
  local raw = catalog:batchGetRawMetadata(candidateList, { 'dateTimeOriginal', 'isVirtualCopy', 'uuid' })

  local plan = { docs = #docs, matched = {}, notInCatalog = 0, unsure = 0, duplicates = 0 }
  local claims, order = {}, {}
  for b, list in pairs(wanted) do
    local cands = candidates[b]
    for _, doc in ipairs(list) do
      if not cands then
        plan.notInCatalog = plan.notInCatalog + 1
      else
        local exact, near, copies = {}, {}, 0
        local day = dayStart(doc.date)
        for _, p in ipairs(cands) do
          local r = raw[p] or {}
          if r.isVirtualCopy then
            copies = copies + 1
          elseif not day then
            exact[#exact + 1] = p
          elseif r.dateTimeOriginal then
            local diff = r.dateTimeOriginal - day
            if diff >= 0 and diff < 86400 then
              exact[#exact + 1] = p
            elseif diff >= -86400 and diff < 2 * 86400 then
              near[#near + 1] = p
            end
          end
        end
        local hits = #exact > 0 and exact or near
        if #hits == 1 and copies == 0 then
          local uuid = raw[hits[1]].uuid
          if not claims[uuid] then
            claims[uuid] = { photo = hits[1], docs = {}, byNameOnly = not day }
            order[#order + 1] = uuid
          end
          table.insert(claims[uuid].docs, doc)
        elseif #hits == 0 and copies == 0 then
          plan.notInCatalog = plan.notInCatalog + 1
        else
          plan.unsure = plan.unsure + 1
        end
      end
    end
  end

  for _, uuid in ipairs(order) do
    local claim = claims[uuid]
    local doc = claim.docs[1]
    if #claim.docs > 1 then
      local shown = {}
      for _, d in ipairs(claim.docs) do
        if not d.hidden then shown[#shown + 1] = d end
      end
      doc = #shown == 1 and shown[1] or nil
      plan.duplicates = plan.duplicates + (#claim.docs - (doc and 1 or 0))
    end
    if doc then
      plan.matched[#plan.matched + 1] = {
        doc = doc, photo = claim.photo, uuid = uuid,
        fileName = names[claim.photo].fileName, byNameOnly = claim.byNameOnly,
      }
    end
  end
  return plan
end

function Link.describe(plan)
  local byName = 0
  for _, m in ipairs(plan.matched) do
    if m.byNameOnly then byName = byName + 1 end
  end
  return string.format(
    '%d Sanity images are not linked yet.\n\n%d match a photo in this catalog (%d by file name alone, because the document has no date).\n%d are not in this catalog (phone shots, scans, other catalogs).\n%d match more than one photo, so they are left alone.\n%d are duplicates of a matched image and stay unlinked.',
    plan.docs, #plan.matched, byName, plan.notInCatalog, plan.unsure, plan.duplicates)
end

function Link.lines(plan)
  local out = { string.format('ok\tlink\tdocs=%d\tmatched=%d\tnotInCatalog=%d\tunsure=%d\tduplicates=%d',
    plan.docs, #plan.matched, plan.notInCatalog, plan.unsure, plan.duplicates) }
  for _, m in ipairs(plan.matched) do
    out[#out + 1] = table.concat({ m.doc._id, m.fileName, m.doc.date or '', m.byNameOnly and 'name-only' or 'name+date' }, '\t')
  end
  return out
end

-- Marks each matched photo as already published in the collection, then writes the link into
-- Sanity (and into any open Studio draft, so publishing the draft does not drop it). Running it
-- again is safe: a photo already in the collection just gets its remote ID set again.
function Link.apply(service, collection, plan)
  local settings = service:getPublishSettings()
  local catalog = LrApplication.activeCatalog()
  catalog:withWriteAccessDo('Link photos already on Sanity', function()
    for _, m in ipairs(plan.matched) do
      collection:addPhotoByRemoteId(m.photo, m.doc._id, Publish.studioUrl(settings, m.doc._id), true)
    end
  end, { timeout = 120 })

  local batch = {}
  for i, m in ipairs(plan.matched) do
    local link = { photoId = m.uuid, fileName = m.fileName }
    batch[#batch + 1] = { patch = { id = m.doc._id, set = { lightroom = link } } }
    if m.doc.hasDraft then batch[#batch + 1] = { patch = { id = 'drafts.' .. m.doc._id, set = { lightroom = link } } } end
    if #batch >= 50 or i == #plan.matched then
      Sanity.mutate(settings, batch)
      batch = {}
    end
  end
end

return Link
