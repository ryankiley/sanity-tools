-- Defaults for a new publish service, read from the repo's .env when the plugin is used from
-- a sanity-tools checkout (lightroom/SanitySync.lrplugin sits two folders below it).

local LrPathUtils = import 'LrPathUtils'
local LrFileUtils = import 'LrFileUtils'

local Config = {}

function Config.env()
  local env = {}
  local repo = LrPathUtils.parent(LrPathUtils.parent(_PLUGIN.path))
  local path = repo and LrPathUtils.child(repo, '.env')
  if not (path and LrFileUtils.exists(path)) then return env end
  for line in (LrFileUtils.readFile(path) or ''):gmatch('[^\r\n]+') do
    local key, value = line:match('^%s*([%w_]+)%s*=%s*(.-)%s*$')
    if key and value ~= '' then env[key] = (value:gsub('^["\'](.*)["\']$', '%1')) end
  end
  return env
end

return Config
