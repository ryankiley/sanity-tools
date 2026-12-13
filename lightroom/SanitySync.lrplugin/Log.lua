-- Writes to ~/Library/Logs/Adobe/Lightroom/LrClassicLogs/SanitySync.log on a Mac.

local LrLogger = import 'LrLogger'

local logger = LrLogger('SanitySync')
logger:enable('logfile')

return logger
