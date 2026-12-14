-- Number Go Up: sharing with friends
-- Friends who also run the addon swap a small summary of their progress in
-- the background, over hidden addon whispers (nothing shows in chat).
--
--   R              "send me your data" (also tells them you're online)
--   D:id:i:n:text  one chunk of a data message (addon messages max 255 bytes)
--   N              "I have sharing turned off"
--
-- Anyone who asks gets your summary unless you turn sharing off
-- (/ngu sharing). Friends you track are stored account-wide in
-- NumberGoUpDB.friends.

local _, ns = ...

local PREFIX = "NumberGoUp"
local CHUNK = 220
local SEND_GAP = 0.4        -- seconds between outgoing messages (stay under the throttle)
local POLL_SECONDS = 300    -- ask tracked friends again when their data is older than this
local PUSH_SECONDS = 120    -- at most this often, push changes to people watching you
local RUNS_SHARED = 10

local watchers = {}         -- key -> full name; asked for our data this session
local inbox = {}            -- sender key -> { id, n, parts }
local queue = {}
local recent = {}           -- key -> time we last whispered them (for the offline-error filter)
local lastPush, lastBody = 0, nil

---------------------------------------------------------------------------
-- names
---------------------------------------------------------------------------

local function fullName(name)
  if not name then return nil end
  if Ambiguate then
    local ok, n = pcall(Ambiguate, name, "none")
    if ok and type(n) == "string" then name = n end
  end
  return name
end

local function key(name)
  name = fullName(name)
  return name and name:lower()
end
ns.FriendKey = key

local function me() return ns.FullName("player") end

-- Forever names have a surname ("Vincas Kudirka"). Whispers and addon messages
-- use the full name, but UnitName() on group members gives only the first one,
-- so a friend added from the group list may be saved as just "Vincas".
local function firstWord(k) return k and k:match("^(%S+)") end

-- GetGuildRosterInfo returns 11+ values; ns.safe only passes 7 through
local function rosterInfo(i)
  local r = { pcall(GetGuildRosterInfo, i) }
  if not r[1] then return nil end
  for j = 2, 12 do if issecretvalue and r[j] ~= nil and issecretvalue(r[j]) then return nil end end
  return r[2], r[5], r[10], r[12] -- name, level, online, classFile
end

local function db()
  NumberGoUpDB.friends = NumberGoUpDB.friends or {}
  return NumberGoUpDB.friends
end

-- data saved from an older version may miss newer fields
local function fillDefaults(d)
  if type(d) ~= "table" then return end
  d.totals = d.totals or {}
  for _, k in ipairs({ "runs", "played", "xp", "kills", "quests", "deaths", "duelsWon", "duelsLost",
                       "since", "startLevel", "pvpKills", "pvpDeaths" }) do d.totals[k] = d.totals[k] or 0 end
  d.bests, d.runs = d.bests or {}, d.runs or {}
  for _, r in ipairs(d.runs) do
    for _, k in ipairs({ "playSeconds", "startLevel", "endLevel", "startPct", "endPct", "xpGained", "gold",
                         "kills", "quests", "deaths", "duelsWon", "duelsLost", "pvpKills", "pvpDeaths" }) do r[k] = r[k] or 0 end
  end
  d.level, d.xp, d.xpMax, d.money = d.level or 0, d.xp or 0, d.xpMax or 0, d.money or 0
end

function ns.GetFriends()
  if not NumberGoUpDB then return {} end
  local list = db()
  for _, f in pairs(list) do fillDefaults(f.data) end
  return list
end

local function sharingOn() return not (NumberGoUpDB and NumberGoUpDB.settings.shareOff) end
ns.SharingOn = sharingOn

---------------------------------------------------------------------------
-- outgoing queue
---------------------------------------------------------------------------

local function rawSend(msg, target)
  local fn = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
  if not fn then return true end
  local ok, res = pcall(fn, PREFIX, msg, "WHISPER", target)
  if not ok then return true end -- broken call; drop it rather than loop
  -- modern clients return a result code: 0 is success, others mean try later
  return res == nil or res == true or res == 0
end

local function enqueue(msg, target)
  queue[#queue + 1] = { msg = msg, target = target, tries = 0 }
end

local function pump()
  local item = queue[1]
  if not item then return end
  recent[key(item.target)] = time()
  if rawSend(item.msg, item.target) then
    table.remove(queue, 1)
  else
    item.tries = item.tries + 1
    if item.tries > 20 then table.remove(queue, 1) end -- e.g. comms blocked in an instance
  end
end

---------------------------------------------------------------------------
-- payload: header ~ totals ~ bests ~ runs
---------------------------------------------------------------------------

local function clean(s) return (tostring(s or ""):gsub("[;,~:|\n\r]", " ")) end
local function int(n) return tostring(math.floor((tonumber(n) or 0) + 0.5)) end

local function split(s, sep)
  local out, from = {}, 1
  while true do
    local i = s:find(sep, from, true)
    if not i then out[#out + 1] = s:sub(from); return out end
    out[#out + 1] = s:sub(from, i - 1)
    from = i + 1
  end
end

local function pct(xp, max) return (max and max > 0) and int((xp or 0) / max * 1000) or "0" end

function ns.BuildPayload()
  local c = ns.GetCharacter()
  if not c then return nil end
  local runs = ns.GetRuns(false, "char") -- friends see this character, whatever profile you view
  local last = runs[#runs]
  local lvl, xp, max = ns.safe(UnitLevel, "player"), ns.safe(UnitXP, "player"), ns.safe(UnitXPMax, "player")
  local head = table.concat({
    "v1", clean(c.fullName or c.name), clean(c.classFile), clean(c.class), clean(c.race),
    int(lvl or (last and last.endLevel)), int(xp), int(max), int(ns.safe(GetMoney) or 0),
    last and last.endIlvl and tostring(last.endIlvl) or "", clean(ns.VERSION),
  }, ";")

  local t = { runs = #runs, played = 0, xp = 0, kills = 0, quests = 0, deaths = 0, dw = 0, dl = 0, pk = 0, pd = 0 }
  for _, r in ipairs(runs) do
    t.played, t.xp, t.kills = t.played + r.playSeconds, t.xp + r.xpGained, t.kills + r.kills
    t.quests, t.deaths = t.quests + r.quests, t.deaths + r.deaths
    t.dw, t.dl = t.dw + r.duelsWon, t.dl + r.duelsLost
    t.pk, t.pd = t.pk + r.pvpKills, t.pd + r.pvpDeaths
  end
  local first = runs[1]
  local totals = table.concat({ t.runs, int(t.played), int(t.xp), t.kills, t.quests, t.deaths, t.dw, t.dl,
    first and int(first.start) or "0", first and int(first.startLevel) or "0", t.pk, t.pd }, ";")

  local b = ns.GetBests(runs)
  local bests = {}
  for _, def in ipairs(ns.BESTS) do
    local v = b[def.key]
    bests[#bests + 1] = v and (int(v.value) .. "," .. int(runs[v.index].start)) or "0,0"
  end

  local list = {}
  for i = #runs, math.max(1, #runs - RUNS_SHARED + 1), -1 do
    local r = runs[i]
    list[#list + 1] = table.concat({
      int(r.start), int(r.playSeconds), int(r.startLevel), pct(r.startXP, r.startXPMax),
      int(r.endLevel), pct(r.endXP, r.endXPMax), int(r.xpGained), int(r.endMoney - r.startMoney),
      r.kills, r.quests, r.deaths, r.duelsWon, r.duelsLost, r.live and "1" or "0", r.pvpKills, r.pvpDeaths,
    }, ",")
  end
  return table.concat({ head, totals, table.concat(bests, ";"), table.concat(list, ";") }, "~")
end

local function num(x) return tonumber(x) or 0 end

function ns.ParsePayload(text)
  local sec = split(text, "~")
  local h = split(sec[1] or "", ";")
  if h[1] ~= "v1" or #sec < 4 then return nil end
  local d = {
    name = h[2], classFile = h[3], class = h[4], race = h[5],
    level = num(h[6]), xp = num(h[7]), xpMax = num(h[8]), money = num(h[9]), ilvl = tonumber(h[10]),
    version = h[11] ~= "" and h[11] or nil,
  }
  local t = split(sec[2], ";")
  d.totals = { runs = num(t[1]), played = num(t[2]), xp = num(t[3]), kills = num(t[4]), quests = num(t[5]),
    deaths = num(t[6]), duelsWon = num(t[7]), duelsLost = num(t[8]), since = num(t[9]), startLevel = num(t[10]),
    pvpKills = num(t[11]), pvpDeaths = num(t[12]) }
  d.bests = {}
  for i, part in ipairs(split(sec[3], ";")) do
    local def = ns.BESTS[i]
    local v, at = part:match("^(-?%d+),(%d+)$")
    if def and v and tonumber(at) > 0 then d.bests[def.key] = { value = tonumber(v), start = tonumber(at) } end
  end
  d.runs = {}
  if sec[4] ~= "" then
    for _, r in ipairs(split(sec[4], ";")) do
      local f = split(r, ",")
      d.runs[#d.runs + 1] = {
        start = num(f[1]), playSeconds = num(f[2]), startLevel = num(f[3]), startPct = num(f[4]) / 1000,
        endLevel = num(f[5]), endPct = num(f[6]) / 1000, xpGained = num(f[7]), gold = num(f[8]),
        kills = num(f[9]), quests = num(f[10]), deaths = num(f[11]), duelsWon = num(f[12]), duelsLost = num(f[13]),
        live = f[14] == "1", pvpKills = num(f[15]), pvpDeaths = num(f[16]),
      }
    end
  end
  return d
end

local function sendData(target, body)
  body = body or ns.BuildPayload()
  if not body then return end
  local n = math.ceil(#body / CHUNK)
  local id = tostring(math.random(1000, 9999))
  for i = 1, n do
    enqueue("D:" .. id .. ":" .. i .. ":" .. n .. ":" .. body:sub((i - 1) * CHUNK + 1, i * CHUNK), target)
  end
end

---------------------------------------------------------------------------
-- tracking friends
---------------------------------------------------------------------------

local function request(f)
  f.asked = time()
  f.firstAsked = f.firstAsked or f.asked
  enqueue("R", f.name)
end

-- is this one of the friends you track in the addon?
function ns.IsTrackedFriend(name)
  if type(name) ~= "string" then return false end
  local f = NumberGoUpDB and NumberGoUpDB.friends
  if not f then return false end
  local k = name:lower()
  if f[k] then return true end
  for key, v in pairs(f) do
    if type(v) == "table" and type(v.name) == "string" and v.name:lower() == k then return true end
  end
  return false
end

-- the full name for "vincas" if friends/guild list exactly one "Vincas Something"
local function fullFromLists(short)
  local found
  for _, c in ipairs(ns.FriendCandidates()) do
    if c.key ~= short and firstWord(c.key) == short and c.key:find(" ") then
      if found then return nil end -- two people share the first name; can't tell
      found = c.name
    end
  end
  return found
end

-- move a friend saved under a first name to their full name
local function upgrade(oldKey, full)
  local list = db()
  local f = list[oldKey]
  local newKey = key(full)
  if not f or newKey == oldKey then return f end
  list[oldKey] = nil
  if list[newKey] then return list[newKey] end -- already tracked under the full name
  f.name, f.key = full, nil
  f.asked, f.firstAsked = nil, nil -- earlier requests went to the wrong name
  list[newKey] = f
  ns.Changed()
  return f
end

-- the tracked entry for a message sender, fixing first-name-only entries
local function findFriend(k, sender)
  local list = db()
  if list[k] then return list[k] end
  if k:find(" ") then
    local short = firstWord(k)
    if list[short] then return upgrade(short, fullName(sender)) end
  else
    local hit
    for fk, f in pairs(list) do
      if firstWord(fk) == k then
        if hit then return nil end
        hit = f
      end
    end
    return hit
  end
end

function ns.AddFriend(name)
  name = fullName((tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")))
  if not name or name == "" then return false, "type a name" end
  if not name:find(" ") then name = fullFromLists(key(name)) or name end
  if key(name) == key(me()) then return false, "that's you" end
  local list = db()
  local k = key(name)
  if not list[k] then list[k] = { name = name, added = time() } end
  request(list[k])
  ns.Changed()
  return true
end

function ns.RemoveFriend(k)
  db()[k] = nil
  ns.Changed()
end

-- online status from the friends list / guild roster / group, if we can see it
local function onlineMap()
  local on = {}
  if C_FriendList and C_FriendList.GetNumFriends then
    for i = 1, ns.safe(C_FriendList.GetNumFriends) or 0 do
      local info = ns.safe(C_FriendList.GetFriendInfoByIndex, i)
      if type(info) == "table" and info.name then on[key(info.name)] = info.connected and true or false end
    end
  end
  if IsInGuild and ns.safe(IsInGuild) and GetNumGuildMembers then
    for i = 1, ns.safe(GetNumGuildMembers) or 0 do
      local name, _, online = rosterInfo(i)
      if name then
        local k = key(name)
        if on[k] == nil or online then on[k] = online and true or false end
      end
    end
  end
  return on
end

local function poll(force)
  -- fix friends saved under just a first name, if we can find their full name
  for k in pairs(db()) do
    if not k:find(" ") then
      local full = fullFromLists(k)
      if full then upgrade(k, full) end
    end
  end
  local on = onlineMap()
  for _, f in pairs(db()) do
    local stale = not f.updated or time() - f.updated >= POLL_SECONDS
    local asked = f.asked and time() - f.asked < 60
    if (force or stale) and not asked and on[key(f.name)] ~= false then request(f) end
  end
end
ns.PollFriends = poll

-- people you can pick from: WoW friends, guild, group. Online first.
function ns.FriendCandidates()
  local seen, out = {}, {}
  local function add(name, online, source, classFile, level)
    if not name then return end
    name = fullName(name)
    local k = key(name)
    if seen[k] or k == key(me()) then return end
    seen[k] = true
    out[#out + 1] = { name = name, key = k, online = online, source = source, classFile = classFile, level = level }
  end
  if C_FriendList and C_FriendList.GetNumFriends then
    for i = 1, ns.safe(C_FriendList.GetNumFriends) or 0 do
      local info = ns.safe(C_FriendList.GetFriendInfoByIndex, i)
      if type(info) == "table" then
        add(info.name, info.connected, "friend", info.className and info.className:upper(), info.level)
      end
    end
  end
  if IsInGuild and ns.safe(IsInGuild) and GetNumGuildMembers then
    for i = 1, ns.safe(GetNumGuildMembers) or 0 do
      local name, level, online, classFile = rosterInfo(i)
      add(name, online, "guild", classFile, level)
    end
  end
  for i = 1, 4 do
    local name = ns.FullName("party" .. i)
    local short = name and key(name)
    local known
    for _, c in ipairs(out) do
      if firstWord(c.key) == short then known = c; break end
    end
    if known then known.online, known.source = true, "group"
    else add(name, true, "group", select(2, ns.safe(UnitClass, "party" .. i))) end
  end
  table.sort(out, function(a, b)
    if (a.online and 1 or 0) ~= (b.online and 1 or 0) then return a.online and true or false end
    return a.key < b.key
  end)
  return out
end

-- ask the game to refresh friend list and guild roster (they arrive as events)
function ns.RefreshCandidates()
  if C_FriendList and C_FriendList.ShowFriends then pcall(C_FriendList.ShowFriends) end
  if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster)
  elseif GuildRoster then pcall(GuildRoster) end
end

---------------------------------------------------------------------------
-- incoming
---------------------------------------------------------------------------

local function onMessage(msg, sender)
  local k = key(sender)
  if not k or k == key(me()) then return end
  ns.LearnName(fullName(sender))
  local f = findFriend(k, sender)

  if msg == "R" then
    if not sharingOn() then enqueue("N", sender); return end
    watchers[k] = sender
    sendData(sender)
    -- they're online; if we track them too and our copy is old, ask back
    if f and not (f.asked and time() - f.asked < 60) and (not f.updated or time() - f.updated > 60) then request(f) end
    return
  end

  if msg == "N" then
    if f then f.declined = true; ns.Changed() end
    return
  end

  local id, i, n, part = msg:match("^D:(%d+):(%d+):(%d+):(.*)$")
  if not id then return end
  i, n = tonumber(i), tonumber(n)
  local box = inbox[k]
  if not box or box.id ~= id then box = { id = id, n = n, parts = {}, got = 0 }; inbox[k] = box end
  if not box.parts[i] then box.parts[i] = part; box.got = box.got + 1 end
  if box.got < box.n then return end
  inbox[k] = nil
  if not f then return end -- not someone we track
  local data = ns.ParsePayload(table.concat(box.parts))
  if not data then return end
  f.data, f.updated, f.declined, f.firstAsked = data, time(), nil, nil
  f.name = fullName(sender)
  ns.Changed()
end

-- hide "No player named X is currently playing" for whispers we sent
local function errorFilter(_, _, msg, ...)
  if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return false end
  local fmt = _G.ERR_CHAT_PLAYER_NOT_FOUND_S
  if not fmt then return false end
  local pat = "^" .. fmt:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
  local who = msg:match(pat)
  local k = who and key(who)
  if k and recent[k] and time() - recent[k] < 15 then
    watchers[k] = nil
    -- drop anything else queued for them
    for j = #queue, 1, -1 do if key(queue[j].target) == k then table.remove(queue, j) end end
    return true
  end
  return false
end

---------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------

function ns.SetSharing(on)
  NumberGoUpDB.settings.shareOff = not on
  ns.Changed()
end

local frame = CreateFrame("Frame")
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON",
                    "FRIENDLIST_UPDATE", "GUILD_ROSTER_UPDATE", "GROUP_ROSTER_UPDATE" }) do
  pcall(frame.RegisterEvent, frame, e) -- unknown event names throw on some clients
end
frame:SetScript("OnEvent", function(_, event, a, b, c, d)
  local ok, err = pcall(function()
    if event == "ADDON_LOADED" then
      if a ~= "NumberGoUp" then return end
      db()
      if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end
      local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
      if addFilter then pcall(addFilter, "CHAT_MSG_SYSTEM", errorFilter) end
    elseif event == "PLAYER_ENTERING_WORLD" then
      if a or b then -- login or reload
        ns.RefreshCandidates()
        C_Timer.After(8, function() poll(true) end)
      end
    elseif event == "CHAT_MSG_ADDON" then
      if a ~= PREFIX or c ~= "WHISPER" then return end
      if (issecretvalue and (issecretvalue(b) or issecretvalue(d))) then return end
      onMessage(b, d)
    else
      ns.Changed() -- friend list / roster changed: picker and online dots
    end
  end)
  if not ok and NumberGoUpDB then NumberGoUpDB.lastError = tostring(err) .. " (sync " .. event .. ")" end
end)

if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(SEND_GAP, pump)
  C_Timer.NewTicker(60, function()
    if not NumberGoUpDB then return end
    poll(false)
    -- push our changes to whoever is watching
    if next(watchers) and sharingOn() and time() - lastPush >= PUSH_SECONDS then
      local body = ns.BuildPayload()
      if body and body ~= lastBody then
        lastPush, lastBody = time(), body
        for _, name in pairs(watchers) do sendData(name, body) end
      end
    end
  end)
end
