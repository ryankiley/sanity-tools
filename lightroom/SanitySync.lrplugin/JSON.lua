-- Small JSON encoder/decoder for Lightroom's Lua 5.1 (no bitwise operators, no goto).
--
-- JSON.encode(value): tables with keys 1..n become arrays, any other table an object.
-- An empty table encodes as {}; wrap it in JSON.array() to send [] instead.
-- JSON.decode(text): null becomes nil.

local JSON = {}

local arrayMeta = {}
function JSON.array(t)
  return setmetatable(t or {}, arrayMeta)
end

-- encode ------------------------------------------------------------------

local escapes = {
  ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
  ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function encodeString(s)
  local body = s:gsub('[%c"\\]', function(c)
    return escapes[c] or string.format('\\u%04x', c:byte())
  end)
  return '"' .. body .. '"'
end

local function isArray(t)
  if getmetatable(t) == arrayMeta then return true end
  local n = #t
  if n == 0 then return false end
  local count = 0
  for k in pairs(t) do
    if type(k) ~= 'number' or k < 1 or k > n or math.floor(k) ~= k then return false end
    count = count + 1
  end
  return count == n
end

local encodeValue

local function encodeNumber(n)
  if n ~= n or n == math.huge or n == -math.huge then error('JSON: cannot encode ' .. tostring(n), 0) end
  if math.floor(n) == n and math.abs(n) < 1e15 then return string.format('%d', n) end
  return string.format('%.14g', n)
end

encodeValue = function(v, depth)
  if depth > 64 then error('JSON: nested too deeply', 0) end
  local t = type(v)
  if v == nil then return 'null' end
  if t == 'boolean' then return v and 'true' or 'false' end
  if t == 'number' then return encodeNumber(v) end
  if t == 'string' then return encodeString(v) end
  if t ~= 'table' then error('JSON: cannot encode a ' .. t, 0) end
  local parts = {}
  if isArray(v) then
    for i = 1, #v do parts[i] = encodeValue(v[i], depth + 1) end
    return '[' .. table.concat(parts, ',') .. ']'
  end
  local keys = {}
  for k in pairs(v) do
    if type(k) ~= 'string' then error('JSON: object keys must be strings', 0) end
    keys[#keys + 1] = k
  end
  table.sort(keys)
  for i, k in ipairs(keys) do parts[i] = encodeString(k) .. ':' .. encodeValue(v[k], depth + 1) end
  return '{' .. table.concat(parts, ',') .. '}'
end

function JSON.encode(v)
  return encodeValue(v, 0)
end

-- decode ------------------------------------------------------------------

local function fail(pos, msg)
  error(string.format('JSON: %s at character %d', msg, pos), 0)
end

local function skip(str, pos)
  local _, e = str:find('^[ \n\r\t]*', pos)
  return e + 1
end

local function utf8(n)
  if n < 0x80 then return string.char(n) end
  if n < 0x800 then return string.char(0xC0 + math.floor(n / 0x40), 0x80 + n % 0x40) end
  if n < 0x10000 then
    return string.char(0xE0 + math.floor(n / 0x1000), 0x80 + math.floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
  end
  return string.char(0xF0 + math.floor(n / 0x40000), 0x80 + math.floor(n / 0x1000) % 0x40,
    0x80 + math.floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
end

local simpleEscapes = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }

local function parseString(str, pos)
  local buf, i = {}, pos + 1
  while true do
    local c = str:sub(i, i)
    if c == '' then fail(pos, 'unterminated string') end
    if c == '"' then return table.concat(buf), i + 1 end
    if c == '\\' then
      local e = str:sub(i + 1, i + 1)
      if simpleEscapes[e] then
        buf[#buf + 1] = simpleEscapes[e]
        i = i + 2
      elseif e == 'u' then
        local n = tonumber(str:sub(i + 2, i + 5), 16)
        if not n then fail(i, 'bad \\u escape') end
        i = i + 6
        if n >= 0xD800 and n <= 0xDBFF and str:sub(i, i + 1) == '\\u' then
          local lo = tonumber(str:sub(i + 2, i + 5), 16)
          if lo and lo >= 0xDC00 and lo <= 0xDFFF then
            n = 0x10000 + (n - 0xD800) * 0x400 + (lo - 0xDC00)
            i = i + 6
          end
        end
        buf[#buf + 1] = utf8(n)
      else
        fail(i, 'bad escape')
      end
    else
      local s, e = str:find('^[^"\\]+', i)
      buf[#buf + 1] = str:sub(s, e)
      i = e + 1
    end
  end
end

local parseValue

local function parseArray(str, pos)
  local arr, n = {}, 0
  pos = skip(str, pos + 1)
  if str:sub(pos, pos) == ']' then return arr, pos + 1 end
  while true do
    local v
    v, pos = parseValue(str, pos)
    n = n + 1
    arr[n] = v
    pos = skip(str, pos)
    local c = str:sub(pos, pos)
    if c == ']' then return arr, pos + 1 end
    if c ~= ',' then fail(pos, "expected ',' or ']'") end
    pos = skip(str, pos + 1)
  end
end

local function parseObject(str, pos)
  local obj = {}
  pos = skip(str, pos + 1)
  if str:sub(pos, pos) == '}' then return obj, pos + 1 end
  while true do
    if str:sub(pos, pos) ~= '"' then fail(pos, 'expected a key') end
    local key
    key, pos = parseString(str, pos)
    pos = skip(str, pos)
    if str:sub(pos, pos) ~= ':' then fail(pos, "expected ':'") end
    local v
    v, pos = parseValue(str, skip(str, pos + 1))
    obj[key] = v
    pos = skip(str, pos)
    local c = str:sub(pos, pos)
    if c == '}' then return obj, pos + 1 end
    if c ~= ',' then fail(pos, "expected ',' or '}'") end
    pos = skip(str, pos + 1)
  end
end

parseValue = function(str, pos)
  pos = skip(str, pos)
  local c = str:sub(pos, pos)
  if c == '{' then return parseObject(str, pos) end
  if c == '[' then return parseArray(str, pos) end
  if c == '"' then return parseString(str, pos) end
  if str:sub(pos, pos + 3) == 'true' then return true, pos + 4 end
  if str:sub(pos, pos + 4) == 'false' then return false, pos + 5 end
  if str:sub(pos, pos + 3) == 'null' then return nil, pos + 4 end
  local s, e = str:find('^-?%d+%.?%d*[eE]?[-+]?%d*', pos)
  if s then
    local n = tonumber(str:sub(s, e))
    if n then return n, e + 1 end
  end
  fail(pos, 'unexpected ' .. (c == '' and 'end of text' or "'" .. c .. "'"))
end

function JSON.decode(str)
  if type(str) ~= 'string' then error('JSON: expected text to decode', 0) end
  local v, pos = parseValue(str, 1)
  pos = skip(str, pos)
  if pos <= #str then fail(pos, 'trailing characters') end
  return v
end

return JSON
