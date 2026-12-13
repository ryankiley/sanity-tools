-- What publishing does to a Sanity document.
--
-- Lightroom owns the pixels; Sanity owns the words. So:
--   * a new photo becomes a new `media` document, seeded with whatever Lightroom knows
--     (title, caption, capture date, GPS) and the service's category;
--   * a republish swaps only `image.asset`, keeping the hotspot and every field written in
--     Sanity, in the published document and in any open Studio draft;
--   * taking a photo out of a collection hides the document (or deletes it, if the service is
--     set to), and putting it back un-hides it only if it was shown before Lightroom hid it.

local LrDate = import 'LrDate'
local LrPathUtils = import 'LrPathUtils'
local JSON = require 'JSON'
local Sanity = require 'Sanity'

local Publish = {}

function Publish.docIdFor(uuid)
  return 'lr-' .. (uuid:lower():gsub('[^%w%-]', ''))
end

function Publish.studioUrl(settings, docId)
  local base = settings.studioUrl
  if not base or base == '' then return nil end
  base = base:gsub('/+$', '')
  return base .. '/intent/edit/id=' .. docId .. ';type=media'
end

function Publish.now()
  return LrDate.timeToUserFormat(LrDate.currentTime(), '%Y-%m-%dT%H:%M:%S')
end

function Publish.portableText(text)
  local blocks = {}
  for para in (text .. '\n\n'):gmatch('(.-)\n%s*\n') do
    para = para:gsub('^%s+', ''):gsub('%s+$', '')
    if para ~= '' then
      local n = #blocks + 1
      blocks[n] = {
        _type = 'block', _key = 'lr' .. n, style = 'normal', markDefs = JSON.array(),
        children = { { _type = 'span', _key = 'lrs' .. n, marks = JSON.array(), text = para } },
      }
    end
  end
  return blocks
end

function Publish.categoryId(settings)
  if not settings.categorySlug or settings.categorySlug == '' then return nil end
  return Sanity.query(settings, '*[_type == "category" && slug.current == $slug][0]._id', { slug = settings.categorySlug })
end

function Publish.seed(settings, photo, docId, assetRef, categoryId, link)
  local doc = {
    _id = docId, _type = 'media', mediaType = 'image',
    image = { _type = 'image', asset = assetRef },
    featured = false, hidden = settings.newHidden and true or false,
    lightroom = link,
  }
  local title = photo:getFormattedMetadata('title')
  if title and title ~= '' then doc.title = title end
  local caption = photo:getFormattedMetadata('caption')
  if caption and caption ~= '' then doc.caption = Publish.portableText(caption) end
  local taken = photo:getRawMetadata('dateTimeOriginal')
  if taken then doc.date = LrDate.timeToUserFormat(taken, '%Y-%m-%d') end
  local gps = photo:getRawMetadata('gps')
  if gps and gps.latitude and gps.longitude then
    doc.location = { _type = 'geopoint', lat = gps.latitude, lng = gps.longitude }
  end
  if categoryId then doc.categories = { { _type = 'reference', _ref = categoryId, _key = 'lightroom' } } end
  return doc
end

-- Uploads one rendered photo and creates or updates its document. Returns the document ID.
function Publish.one(settings, rendition, path, categoryId)
  local photo = rendition.photo
  local uuid = photo:getRawMetadata('uuid')
  local fileName = photo:getFormattedMetadata('fileName')
  local asset = Sanity.uploadImage(settings, path, LrPathUtils.removeExtension(fileName) .. '.jpg')
  if not (asset and asset._id) then error('Sanity did not return the uploaded image.', 0) end

  local assetRef = { _type = 'reference', _ref = asset._id }
  local docId = rendition.publishedPhotoId or Publish.docIdFor(uuid)
  local link = { photoId = uuid, fileName = fileName }
  local existing = Sanity.query(settings,
    '*[_id in [$id, "drafts." + $id]]{_id, "removedAt": lightroom.removedAt}', { id = docId }, 'raw') or {}

  local mutations, published = {}, false
  for _, d in ipairs(existing) do
    if d._id == docId then published = true end
  end
  if not published then
    mutations[#mutations + 1] = { createIfNotExists = Publish.seed(settings, photo, docId, assetRef, categoryId, link) }
  end
  for _, d in ipairs(existing) do
    local set = { ['image.asset'] = assetRef, lightroom = link }
    if d.removedAt and not rendition.publishedPhotoId then set.hidden = false end
    mutations[#mutations + 1] = { patch = { id = d._id, setIfMissing = { image = { _type = 'image' } } } }
    mutations[#mutations + 1] = { patch = { id = d._id, set = set } }
  end
  Sanity.mutate(settings, mutations)
  return docId
end

-- Hides (or deletes) the document behind a photo taken out of a collection. Only a shown
-- document is marked `removedAt`, so putting the photo back restores what was there before.
function Publish.remove(settings, docId)
  local docs = Sanity.query(settings, '*[_id in [$id, "drafts." + $id]]{_id, hidden}', { id = docId }, 'raw') or {}
  local mutations = {}
  for _, d in ipairs(docs) do
    if settings.onRemove == 'delete' then
      mutations[#mutations + 1] = { delete = { id = d._id } }
    elseif not d.hidden then
      mutations[#mutations + 1] = { patch = { id = d._id, set = { hidden = true, ['lightroom.removedAt'] = Publish.now() } } }
    end
  end
  Sanity.mutate(settings, mutations)
end

return Publish
