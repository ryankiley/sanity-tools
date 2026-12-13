return {
  LrSdkVersion = 10.0,
  LrSdkMinimumVersion = 10.0,
  LrToolkitIdentifier = 'com.ryankiley.sanitysync',
  LrPluginName = 'Sanity Sync',
  LrPluginInfoUrl = 'https://github.com/ryankiley/sanity-tools/tree/main/lightroom',

  LrExportServiceProvider = { title = 'Sanity', file = 'PublishServiceProvider.lua' },
  LrMetadataProvider = 'MetadataDefinition.lua',

  LrInitPlugin = 'Automation.lua',
  LrForceInitPlugin = true,
  LrShutdownPlugin = 'Shutdown.lua',

  LrLibraryMenuItems = {
    { title = 'Pull from Sanity now', file = 'MenuPull.lua' },
    { title = 'Link photos already on Sanity…', file = 'MenuLink.lua' },
  },

  VERSION = { major = 0, minor = 1, revision = 0 },
}
