-- Checks that run inside Lightroom's own Lua (5.1), where the plugin really runs.
-- Send "selftest" to the automation inbox to run them.

local JSON = require 'JSON'
local Publish = require 'Publish'

local SelfTest = {}

function SelfTest.run()
  local out, failures = {}, 0
  local function check(name, ok)
    if not ok then
      failures = failures + 1
      out[#out + 1] = 'fail\t' .. name
    end
  end

  local text = JSON.encode({ a = 1, b = { 1, 2, 3 }, c = 'quote " and\nnewline', d = true, e = JSON.array() })
  local back = JSON.decode(text)
  check('object round trip', back.a == 1 and back.b[3] == 3 and back.c == 'quote " and\nnewline' and back.d == true)
  check('empty array stays an array', text:find('"e":%[%]') ~= nil)
  check('empty table encodes as an object', JSON.encode({}) == '{}')
  check('unicode escapes', JSON.decode('"\\u00e9\\ud83d\\ude00"') == '\195\169\240\159\152\128')
  check('UTF-8 passes through', JSON.decode(JSON.encode('Haleakal\196\129')) == 'Haleakal\196\129')
  check('numbers', JSON.decode('{"x":[{"y":null,"z":-1.5e2}]}').x[1].z == -150 and JSON.encode(1712345678) == '1712345678')
  check('decimals', JSON.encode(45.2154) == '45.2154')
  check('bad JSON is an error', not pcall(JSON.decode, '{"a":'))

  local blocks = Publish.portableText('First paragraph.\n\nSecond one,\nwith a line break.')
  check('caption becomes two blocks', #blocks == 2 and blocks[2].children[1].text == 'Second one,\nwith a line break.')
  check('document IDs stay public', Publish.docIdFor('6F1E2A3B-AAAA-4BBB-8CCC-1234567890AB') == 'lr-6f1e2a3b-aaaa-4bbb-8ccc-1234567890ab')
  check('studio link', Publish.studioUrl({ studioUrl = 'https://x.sanity.studio/' }, 'lr-1') == 'https://x.sanity.studio/intent/edit/id=lr-1;type=media')

  table.insert(out, 1, (failures == 0 and 'ok' or 'error') .. '\tselftest\tfailures=' .. failures)
  return out
end

return SelfTest
