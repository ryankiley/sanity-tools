-- Sanity HTTP API: GROQ queries, mutations and image uploads.
--
-- The token comes from a token saved in the publish service settings (kept in Lightroom's
-- password store, never in the catalog), else from the Sanity CLI login in
-- ~/.config/sanity/config.json, the same token the repo's scripts use.

local LrHttp = import 'LrHttp'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrPasswords = import 'LrPasswords'
local JSON = require 'JSON'

local API_VERSION = 'v2025-02-19'

local Sanity = {}

local function urlEncode(s)
  return (tostring(s):gsub('[^%w%-%._~]', function(c) return string.format('%%%02X', c:byte()) end))
end
Sanity.urlEncode = urlEncode

function Sanity.passwordKey(projectId)
  return 'sanity-sync:' .. tostring(projectId)
end

function Sanity.cliToken()
  local home = LrPathUtils.getStandardFilePath('home')
  local path = LrPathUtils.child(LrPathUtils.child(LrPathUtils.child(home, '.config'), 'sanity'), 'config.json')
  if not LrFileUtils.exists(path) then return nil end
  local ok, config = pcall(JSON.decode, LrFileUtils.readFile(path) or '')
  if ok and type(config) == 'table' and type(config.authToken) == 'string' and config.authToken ~= '' then
    return config.authToken
  end
end

-- Returns the token and a few words saying where it came from.
function Sanity.token(settings)
  if settings and settings.projectId and settings.projectId ~= '' then
    local saved = LrPasswords.retrieve(Sanity.passwordKey(settings.projectId))
    if saved and saved ~= '' then return saved, 'saved token' end
  end
  local cli = Sanity.cliToken()
  if cli then return cli, 'Sanity CLI login' end
end

local function endpoint(settings, kind)
  if not settings.projectId or settings.projectId == '' then error('Set the Sanity project ID in the publish service settings.', 0) end
  if not settings.dataset or settings.dataset == '' then error('Set the Sanity dataset in the publish service settings.', 0) end
  return string.format('https://%s.api.sanity.io/%s/%s/%s', settings.projectId, API_VERSION, kind, settings.dataset)
end

local function errorMessage(decoded, body)
  if type(decoded) == 'table' then
    local e = decoded.error
    if type(e) == 'table' then return e.description or e.message or e.type end
    return decoded.message or e
  end
  return body and body:sub(1, 300)
end

local function request(settings, url, body, contentType)
  local token = Sanity.token(settings)
  if not token then
    error('No Sanity token. Run `npx sanity login` in a terminal, or paste a token in the publish service settings.', 0)
  end
  local headers = { { field = 'Authorization', value = 'Bearer ' .. token } }
  if contentType then headers[#headers + 1] = { field = 'Content-Type', value = contentType } end
  local response, info = LrHttp.post(url, body, headers, 'POST', 300)
  if not response then
    local reason = info and info.error and (info.error.name or info.error.errorCode)
    error('Could not reach Sanity: ' .. tostring(reason or 'no response'), 0)
  end
  local ok, decoded = pcall(JSON.decode, response)
  local status = info and info.status
  if status and status >= 400 then
    error(string.format('Sanity answered %d: %s', status, tostring(errorMessage(ok and decoded, response))), 0)
  end
  if not ok then error('Sanity sent back something that is not JSON: ' .. response:sub(1, 200), 0) end
  return decoded
end

-- Runs a GROQ query and returns its result. Queries see published documents unless
-- perspective is 'raw', which also shows Studio drafts (IDs starting "drafts.").
function Sanity.query(settings, groq, params, perspective)
  local url = endpoint(settings, 'data/query') .. '?perspective=' .. (perspective or 'published')
  local body = JSON.encode({ query = groq, params = params or {} })
  return request(settings, url, body, 'application/json').result
end

-- Applies mutations in one transaction.
function Sanity.mutate(settings, mutations)
  if #mutations == 0 then return end
  local url = endpoint(settings, 'data/mutate') .. '?returnIds=true&visibility=sync'
  return request(settings, url, JSON.encode({ mutations = mutations }), 'application/json')
end

-- Uploads a JPEG and returns the asset document. Sanity reads the blur placeholder,
-- palette, GPS and EXIF from the file, as upload-curated.mjs asks it to.
function Sanity.uploadImage(settings, path, filename)
  local data = LrFileUtils.readFile(path)
  if not data then error('Could not read the rendered file ' .. tostring(path), 0) end
  local url = endpoint(settings, 'assets/images') .. '?filename=' .. urlEncode(filename)
    .. '&meta=lqip&meta=palette&meta=location&meta=exif'
  local result = request(settings, url, data, 'image/jpeg')
  return result and result.document
end

return Sanity
