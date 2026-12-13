-- The Sanity publish services in the active catalog, and their collections.

local LrApplication = import 'LrApplication'

local Services = {}

function Services.all()
  return LrApplication.activeCatalog():getPublishServices(_PLUGIN.id) or {}
end

-- Finds a published collection by name in any Sanity service. Returns the collection and its service.
function Services.findCollection(name)
  for _, service in ipairs(Services.all()) do
    for _, collection in ipairs(service:getChildCollections() or {}) do
      if collection:getName() == name then return collection, service end
    end
  end
end

return Services
