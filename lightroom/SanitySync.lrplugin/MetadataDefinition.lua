-- Fields this plugin keeps on each photo. Filled in by the pull from Sanity; read-only here,
-- because Sanity is where they are written. Fields without a title are internal.

return {
  metadataFieldsForPhotos = {
    { id = 'altText', title = 'Alt text', dataType = 'string', readOnly = true, searchable = true },
    { id = 'tags', title = 'Sanity tags', dataType = 'string', readOnly = true, searchable = true, browsable = true },
    { id = 'visibility', title = 'On the site', dataType = 'string', readOnly = true, searchable = true, browsable = true },
    { id = 'docId', title = 'Sanity document', dataType = 'string', readOnly = true, searchable = true },
    { id = 'pulledAt', title = 'Pulled from Sanity', dataType = 'string', readOnly = true },
    { id = 'rev', dataType = 'string' },
    { id = 'pulledGps', dataType = 'string' },
  },
  schemaVersion = 2,
}
