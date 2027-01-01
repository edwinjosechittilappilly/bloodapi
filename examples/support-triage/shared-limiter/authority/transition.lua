-- Internal authority transition. Only a separately authorized authority may invoke
-- publisher updates or supply the externally monitored time interval. This script
-- does not implement that service, fencing, recovery, or transport error mapping.
local MAX_RECORD, MAX_METERS, MAX_PRINCIPALS = 262144, 1024, 512
local MAX_NUMBER, MAX_TIME = 1000000000, 9223372036
local CLOSED_WEEK_RETENTION_SECONDS = 3600
local identity_parts, tenant_parts, principal_parts = {128, 128}, {10}, {10, 128, 128, 128}
local decoder = cjson.new()
decoder.decode_array_with_array_mt(true)
decoder.decode_max_depth(6)
decoder.decode_invalid_numbers(false)
local function integer(n, min, max)
  return type(n) == 'number' and n == math.floor(n) and n >= min and n <= max
end
local function text(s, max)
  return type(s) == 'string' and #s > 0 and #s <= max
end
local function object(t) return type(t) == 'table' and getmetatable(t) == nil end
local function fields(t, required, optional)
  if not object(t) then return false end
  for k in pairs(t) do
    if type(k) ~= 'string' or (not required[k] and not optional[k]) then return false end
  end
  for k in pairs(required) do if t[k] == nil then return false end end
  return true
end
-- CJSON rounds numbers and keeps the last duplicate member. Require unique
-- object names and exact decimal integer tokens before using the decoded map.
local function decode_unique(raw)
  if raw:find('\0', 1, true) then return nil end
  local ok, value = pcall(decoder.decode, raw)
  if not ok then return nil end
  local stack, pos = {}, 1
  while true do
    local i, _, token = raw:find('([{}"%d%-])', pos)
    if not i then return value end
    if token == '{' then
      stack[#stack + 1] = {}
    elseif token == '}' then
      stack[#stack] = nil
    elseif token == '"' then
      local first, escaped = i, false
      repeat
        i, _, token = raw:find('(["\\])', i + 1)
        if not i then return nil end
        if token == '\\' then i, escaped = i + 1, true end
      until token == '"'
      if raw:find('^%s*:', i + 1) then
        local key = escaped and decoder.decode(raw:sub(first, i)) or raw:sub(first + 1, i - 1)
        local seen = stack[#stack]
        if not seen or seen[key] then return nil end
        seen[key] = true
      end
    else
      local _, finish = raw:find('^%d+', i)
      if not finish or (token == '0' and i ~= finish) then return nil end
      local next_byte = raw:sub(finish + 1, finish + 1)
      if next_byte ~= '' and not next_byte:match('[%s,%]}]') then return nil end
      i = finish
    end
    pos = i + 1
  end
end
local function components(s, limits)
  local pos, first = 1, nil
  for index, max in ipairs(limits) do
    local start, finish, digits = s:find('^(%d+):', pos)
    if not start or #digits > 3 or (#digits > 1 and digits:sub(1, 1) == '0') then return false end
    local size = tonumber(digits)
    if size < 1 or size > max or finish + size > #s then return false end
    pos = finish + size + 1
    if index == 1 then first = s:sub(finish + 1, pos - 1) end
  end
  return pos == #s + 1, first
end
local function policy_valid(p)
  if not fields(p, {tenant_limit=true, free=true, pro=true, principals=true}, {}) or
     not integer(p.tenant_limit, 0, MAX_NUMBER) or not integer(p.free, 0, MAX_NUMBER) or
     not integer(p.pro, 0, MAX_NUMBER) or not object(p.principals) then return false end
  local count = 0
  for id, principal in pairs(p.principals) do
    count = count + 1
    if count > MAX_PRINCIPALS or not text(id, 264) or not components(id, identity_parts) or
       not fields(principal, {tier=true}, {override=true}) or
       (principal.tier ~= 'free' and principal.tier ~= 'pro') or
       (principal.override ~= nil and not integer(principal.override, 0, MAX_NUMBER)) then return false end
  end
  return true
end
local function part(s) return #s .. ':' .. s end
local function week_of(t) return math.floor((t + 259200) / 604800) * 604800 - 259200 end
local function number_arg(s)
  if type(s) ~= 'string' or not s:match('^%d+$') or (#s > 1 and s:sub(1, 1) == '0') then return nil end
  local n = tonumber(s)
  if not integer(n, 0, MAX_TIME) then return nil end
  return n
end
if #KEYS ~= 1 or not text(KEYS[1], 512) then return 'unavailable' end
local action, tenant = ARGV[1], ARGV[2]
local revision, week, low, high = number_arg(ARGV[3]), number_arg(ARGV[4]), number_arg(ARGV[5]), number_arg(ARGV[6])
if not text(tenant, 128) or not revision or not week or not low or not high or
   (action ~= 'debit' and action ~= 'usage' and action ~= 'update') or
   (action == 'update' and #ARGV ~= 7) or (action ~= 'update' and #ARGV ~= 10) then return 'unavailable' end
local tm = redis.call('TIME')
local now = tonumber(tm[1])
-- Both bounds are trusted, inclusive whole-second UTC bounds. Never infer
-- time health from Redis alone or accept an interval crossing a week boundary.
if high < low or high - low > 60 or now < low or now > high or
   week_of(low) ~= week or week_of(high) ~= week then return 'unavailable' end
local ok, raw = pcall(redis.call, 'GET', KEYS[1])
if not ok or type(raw) ~= 'string' or #raw > MAX_RECORD then return 'unavailable' end
local ttl_ok, ttl = pcall(redis.call, 'PTTL', KEYS[1])
if not ttl_ok or ttl ~= -1 then return 'unavailable' end
local record = decode_unique(raw)
if not fields(record, {tenant=true, revision=true, policy=true, meters=true}, {}) or
   record.tenant ~= tenant or not integer(record.revision, 1, MAX_NUMBER) or
   not policy_valid(record.policy) or not object(record.meters) then return 'unavailable' end
local meter_count, retained_count, balances = 0, 0, {}
for id, value in pairs(record.meters) do
  meter_count = meter_count + 1
  if meter_count > MAX_METERS or not text(id, 1024) or not integer(value, 1, MAX_NUMBER) then return 'unavailable' end
  local kind, body = id:sub(1, 1), id:sub(2)
  if kind ~= 't' and kind ~= 'p' then return 'unavailable' end
  local valid, stamp = components(body, kind == 't' and tenant_parts or principal_parts)
  local window = valid and number_arg(stamp)
  if not window or week_of(window) ~= window or window > week then return 'unavailable' end
  balances[window] = (balances[window] or 0) + (kind == 't' and value or -value)
  -- Validate even retired meters. Prune only with a debit that records the active week.
  if action == 'debit' and window + 604800 + CLOSED_WEEK_RETENTION_SECONDS <= low then
    record.meters[id] = nil
  else
    retained_count = retained_count + 1
  end
end
for _, difference in pairs(balances) do
  if difference ~= 0 then return 'unavailable' end
end
if revision ~= record.revision then return 'stale' end
if action == 'update' then
  if revision == MAX_NUMBER or #ARGV[7] > MAX_RECORD then return 'unavailable' end
  local policy = decode_unique(ARGV[7])
  if not policy_valid(policy) then return 'unavailable' end
  record.policy = policy
  record.revision = revision + 1
else
  local issuer, principal, route, requester = ARGV[7], ARGV[8], ARGV[9], ARGV[10]
  if not text(issuer, 128) or not text(principal, 128) or not text(route, 128) or
     not text(requester, 128) or requester ~= principal then return 'unavailable' end
  local identity = part(issuer) .. part(principal)
  local rule = record.policy.principals[identity]
  if not rule then return 'unavailable' end
  local limit = rule.override or record.policy[rule.tier]
  local tenant_meter = 't' .. part(tostring(week))
  local principal_meter = 'p' .. part(tostring(week)) .. part(issuer) .. part(principal) .. part(route)
  local tenant_used = record.meters[tenant_meter] or 0
  local used = record.meters[principal_meter] or 0
  if action == 'usage' then
    return table.concat({limit, used, math.max(0, limit - used), week + 604800}, '|')
  end
  if tenant_used >= record.policy.tenant_limit or used >= limit then
    -- With an integer reset, subtracting the decision's whole UTC second
    -- rounds the remaining delay up, including a fractional Redis TIME.
    return 'denied|' .. tostring(week + 604800 - now)
  end
  local additions = (record.meters[tenant_meter] == nil and 1 or 0) +
                    (record.meters[principal_meter] == nil and 1 or 0)
  if retained_count + additions > MAX_METERS or tenant_used >= MAX_NUMBER or used >= MAX_NUMBER then return 'unavailable' end
  record.meters[tenant_meter] = tenant_used + 1
  record.meters[principal_meter] = used + 1
end
local encoded, replacement = pcall(cjson.encode, record)
if not encoded or #replacement > MAX_RECORD then return 'unavailable' end
-- The only mutation, after every validation and the complete serialization.
redis.call('SET', KEYS[1], replacement)
return action == 'update' and 'updated' or 'accepted'
