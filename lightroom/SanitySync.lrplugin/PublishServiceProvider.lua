-- The "Sanity" publish service: Publish Services panel, Publish Manager settings, and the
-- callbacks Lightroom makes when photos are published or taken out of a collection.

local LrView = import 'LrView'
local LrHttp = import 'LrHttp'
local LrTasks = import 'LrTasks'
local LrFileUtils = import 'LrFileUtils'
local LrPasswords = import 'LrPasswords'
local Config = require 'Config'
local Sanity = require 'Sanity'
local Publish = require 'Publish'
local Log = require 'Log'

local env = Config.env()

local provider = {
  supportsIncrementalPublish = 'only',
  hideSections = { 'exportLocation', 'fileNaming', 'video' },
  allowFileFormats = { 'JPEG' },
  allowColorSpaces = { 'sRGB' },
  hidePrintResolution = true,
  canExportVideo = false,
  supportsCustomSortOrder = false,
  titleForPublishedCollection = 'Collection',
  titleForPublishedSmartCollection = 'Smart collection',
  titleForGoToPublishedCollection = 'Open Sanity Studio',
  titleForGoToPublishedPhoto = 'Open in Sanity Studio',
  exportPresetFields = {
    { key = 'projectId', default = env.SANITY_PROJECT_ID or '' },
    { key = 'dataset', default = env.SANITY_DATASET or 'production' },
    { key = 'categorySlug', default = 'photography' },
    { key = 'studioUrl', default = env.SANITY_STUDIO_URL or '' },
    { key = 'newHidden', default = true },
    { key = 'onRemove', default = 'hide' },
  },
}

function provider.getCollectionBehaviorInfo()
  return {
    defaultCollectionName = 'Portfolio',
    defaultCollectionCanBeDeleted = true,
    canAddCollection = true,
    maxCollectionSetDepth = 0,
  }
end

-- Sanity owns the words, so no metadata edit should send a photo back to "Modified Photos to
-- Re-Publish", including the ones the pull from Sanity writes. Develop edits still do.
function provider.metadataThatTriggersRepublish()
  return { default = false }
end

local function tokenStatus(props)
  local _, source = Sanity.token(props)
  if source then return 'Signed in to Sanity with your ' .. source .. '.' end
  return 'No Sanity token yet. Run `npx sanity login` in a terminal, or paste a token below.'
end

function provider.startDialog(props)
  props.tokenStatus = tokenStatus(props)
  props:addObserver('projectId', function() props.tokenStatus = tokenStatus(props) end)
end

function provider.endDialog(props, why)
  if why == 'ok' and props.tokenEntry and props.tokenEntry ~= '' and props.projectId ~= '' then
    LrPasswords.store(Sanity.passwordKey(props.projectId), props.tokenEntry)
    props.tokenEntry = nil
  end
end

function provider.sectionsForTopOfDialog(f, props)
  local bind, share = LrView.bind, LrView.share
  local function label(title)
    return f:static_text { title = title, alignment = 'right', width = share 'sanityLabel' }
  end
  return {
    {
      title = 'Sanity',
      synopsis = bind 'dataset',
      f:row { label 'Project ID:', f:edit_field { value = bind 'projectId', width_in_chars = 24 } },
      f:row { label 'Dataset:', f:edit_field { value = bind 'dataset', width_in_chars = 24 } },
      f:row { label 'Category:', f:edit_field { value = bind 'categorySlug', width_in_chars = 24 } },
      f:row { label 'Studio URL:', f:edit_field { value = bind 'studioUrl', width_in_chars = 36 } },
      f:row { label '', f:checkbox { title = 'New photos start hidden on the site', value = bind 'newHidden' } },
      f:row {
        label 'Taken out:',
        f:popup_menu {
          value = bind 'onRemove',
          items = {
            { title = 'Hide the photo on the site', value = 'hide' },
            { title = 'Delete its document from Sanity', value = 'delete' },
          },
        },
      },
      f:row {
        label '',
        f:static_text {
          title = 'The category is a slug and goes on new documents only. Images come from Lightroom; titles, captions, alt text, tags and locations are written in Sanity and pulled back here.',
          width_in_chars = 50, height_in_lines = 3,
        },
      },
      f:row { label '', f:static_text { title = bind 'tokenStatus', fill_horizontal = 1 } },
      f:row { label 'API token:', f:password_field { value = bind 'tokenEntry', width_in_chars = 36 } },
    },
  }
end

function provider.processRenderedPhotos(functionContext, exportContext)
  local session = exportContext.exportSession
  local settings = exportContext.propertyTable
  local count = session:countRenditions()
  local progress = exportContext:configureProgress {
    title = count == 1 and 'Publishing one photo to Sanity' or string.format('Publishing %d photos to Sanity', count),
  }
  local okCategory, categoryId = LrTasks.pcall(Publish.categoryId, settings)
  if not okCategory then
    Log:warn('category lookup failed: ' .. tostring(categoryId))
    categoryId = nil
  end
  for _, rendition in exportContext:renditions { stopIfCanceled = true } do
    local rendered, pathOrMessage = rendition:waitForRender()
    if progress:isCanceled() then break end
    if rendered then
      local ok, result = LrTasks.pcall(Publish.one, settings, rendition, pathOrMessage, categoryId)
      LrFileUtils.delete(pathOrMessage)
      if ok then
        rendition:recordPublishedPhotoId(result)
        local url = Publish.studioUrl(settings, result)
        if url then rendition:recordPublishedPhotoUrl(url) end
      else
        Log:error('publish failed: ' .. tostring(result))
        rendition:uploadFailed(tostring(result))
      end
    else
      rendition:uploadFailed(pathOrMessage)
    end
  end
end

function provider.deletePhotosFromPublishedCollection(publishSettings, arrayOfPhotoIds, deletedCallback)
  for _, docId in ipairs(arrayOfPhotoIds) do
    Publish.remove(publishSettings, docId)
    deletedCallback(docId)
  end
end

function provider.goToPublishedPhoto(publishSettings, info)
  if info.publishedUrl then LrHttp.openUrlInBrowser(info.publishedUrl) end
end

function provider.goToPublishedCollection(publishSettings)
  if publishSettings.studioUrl and publishSettings.studioUrl ~= '' then
    LrHttp.openUrlInBrowser(publishSettings.studioUrl)
  end
end

return provider
