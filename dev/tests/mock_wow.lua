-- Minimal fake WoW API so Number Go Up can run outside the game.
-- The simulator drives it by changing STATE and calling Fire(event, ...).

STATE = {
  now = 1764000000, name = "Balys Sruoga", realm = "Forever-EU",
  level = 42, xp = 1200, xpMax = 61000, rested = 20000, money = 312345,
  zone = "Stranglethorn Vale", gear = {}, profs = {},
  questTitles = {}, secretChat = false,
}

local tickers = {}

function time() return STATE.now end
function GetTime() return STATE.now end
PRINTED, SENT = {}, {}
function print(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  PRINTED[#PRINTED + 1] = table.concat(parts, " ")
end
function SendChatMessage(msg, ch) SENT[#SENT + 1] = ch .. ": " .. msg end
function IsInGuild() return true end
function IsInGroup() return STATE.inGroup == true end
function IsInRaid() return false end
function issecretvalue(v) return type(v) == "table" and v.__secret == true end

-- target, or other units the test puts in STATE.units (nameplate1, mouseover...)
local function T(unit)
  if unit == "target" then return STATE.target end
  return STATE.units and STATE.units[unit] or nil
end
UNIT_T = T

function UnitName(unit)
  if unit == nil or unit == "player" then return STATE.name end
  if T(unit) then return T(unit).name end
  local i = tonumber((unit or ""):match("^party(%d)$") or (unit or ""):match("^raid(%d+)$"))
  return i and STATE.party and STATE.party[i] or nil
end
function UnitIsUnit(a, b) return a == b end
function UnitGUID(unit) local n = UnitName(unit) return n and ("Player-" .. n) or nil end
function GetNumGroupMembers() return (STATE.party and #STATE.party > 0) and (#STATE.party + 1) or 0 end
function IsInInstance() if STATE.instance then return true, STATE.instance end return false, "none" end
function Ambiguate(name) return name end
ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
RAID_CLASS_COLORS = { SHAMAN = { colorStr = "ff0070dd" }, ROGUE = { colorStr = "fffff569" }, WARRIOR = { colorStr = "ffc69b6d" } }
ADDON_OUT, CHAT_FILTERS = {}, {}
C_ChatInfo = {
  RegisterAddonMessagePrefix = function() return true end,
  SendAddonMessage = function(prefix, msg, ch, target)
    assert(#msg <= 255, "addon message too long: " .. #msg)
    ADDON_OUT[#ADDON_OUT + 1] = { prefix = prefix, msg = msg, ch = ch, target = target }
    return 0
  end,
}
function ChatFrame_AddMessageEventFilter(event, fn) CHAT_FILTERS[#CHAT_FILTERS + 1] = fn end
C_FriendList = {
  GetNumFriends = function() return #(STATE.friends or {}) end,
  GetFriendInfoByIndex = function(i)
    local f = (STATE.friends or {})[i]
    if f then return { name = f[1], connected = f[2], className = f[3], level = f[4] } end
  end,
  ShowFriends = function() end,
}
function GetNumGuildMembers() return #(STATE.guildRoster or {}) end
function GetGuildRosterInfo(i)
  local g = STATE.guildRoster[i]
  if g then return g[1], "Member", 1, g[4], g[3], "", "", "", g[2], 0, g[3]:upper(), 0, 0, false, false, 0, g[5] end
end
C_GuildInfo = { GuildRoster = function() end }
function GetRealmName() return STATE.realm end
function UnitClass(u) local t = UNIT_T(u) if t then return t.class, t.class and t.class:upper() end return "Shaman", "SHAMAN" end
function UnitRace(u) local t = UNIT_T(u) if t then return t.race end return "Troll" end
function UnitFactionGroup() return "Horde" end
function UnitLevel(u) local t = UNIT_T(u) if t then return t.level end return STATE.level end
function UnitXP() return STATE.atLogout and 0 or STATE.xp end
function UnitXPMax() return STATE.atLogout and 0 or STATE.xpMax end
function GetXPExhaustion() return STATE.rested end
function GetMoney() return STATE.atLogout and 0 or STATE.money end
function GetRealZoneText() return STATE.zone end
function GetGuildInfo(u) local t = UNIT_T(u) if t then return t.guild end return "Misguided" end
function GetAverageItemLevel() return STATE.ilvl or 38.4, STATE.ilvl or 38.4 end
function GetInventoryItemLink(_, slot) return STATE.gear[slot] end
function GetProfessions() return 1, 2 end
function GetProfessionInfo(i)
  local p = STATE.profs[i]
  if p then return p[1], 0, p[2], p[3] end
end
function GetMoneyString(c) return tostring(c) .. "c" end

C_QuestLog = { GetTitleForQuestID = function(id) return STATE.questTitles[id] end }
C_Item = { GetItemQualityByID = function() return nil end } -- force link parsing
C_Timer = {
  NewTicker = function(_, fn) tickers[#tickers + 1] = fn end,
  After = function(_, fn) fn() end,
}

COMBATLOG_XPGAIN_FIRSTPERSON = "%s dies, you gain %d experience."
COMBATLOG_HONORGAIN = "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)"
function GetPVPLifetimeStats() return STATE.hk or 0, 0, 0 end
-- STATE.target = { name =, enemy =, player =, dead = }
function UnitExists(unit) if unit == "player" then return true end return T(unit) ~= nil end
function UnitIsPlayer(unit) if unit == "player" then return true end local t = T(unit) return t and t.player or false end
function UnitCanAttack(a, b) local t = T(b) return t and t.enemy or false end
function UnitIsDeadOrGhost(unit) local t = T(unit) return t and t.dead or false end
function UnitIsAFK(unit) if unit == "player" then return STATE.afk == true end return false end
COMBATLOG_XPGAIN_EXHAUSTION1 = "%s dies, you gain %d experience. (%s exp %s bonus)"
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
LOOT_ITEM_PUSHED_SELF = "You receive item: %s."
LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %sx%d."
LOOT_ITEM_CREATED_SELF = "You create: %s."
LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create: %sx%d."
FACTION_STANDING_INCREASED = "Reputation with %s increased by %d."
FACTION_STANDING_DECREASED = "Reputation with %s decreased by %d."
GOLD_AMOUNT = "%d Gold"
SILVER_AMOUNT = "%d Silver"
COPPER_AMOUNT = "%d Copper"

DUEL_WINNER_KNOCKOUT = "%1$s has defeated %2$s in a duel"
DUEL_WINNER_RETREAT = "%2$s has fled from %1$s in a duel"

SlashCmdList = {}
UISpecialFrames = {}
tinsert = table.insert
function date(fmt, t) return os.date(fmt, t) end
function GetCursorPosition() return 0, 0 end
function Mixin(o, ...) for _, m in ipairs({ ... }) do for k, v in pairs(m) do o[k] = v end end return o end
BackdropTemplateMixin = {}

-- Generic UI object: remembers what matters for tests (text, shown state,
-- scripts, children) and accepts every other method as a no-op.
local Object = {}
local ALL = {}
Object.__index = function(self, k)
  local v = rawget(Object, k)
  if v ~= nil then return v end
  return function() end
end
local function new(kind, parent, name)
  local o = setmetatable({ kind = kind, parent = parent, shown = true, children = {}, scripts = {}, events = {}, w = 0, h = 0, enabled = true }, Object)
  if parent then table.insert(parent.children, o) end
  if name then _G[name] = o end
  ALL[#ALL + 1] = o
  return o
end
function Object:SetText(t) self.text = t ~= nil and tostring(t) or nil end
function Object:GetText() return self.text end
function Object:Show() self.shown = true end
function Object:Hide() self.shown = false end
function Object:SetShown(v) self.shown = not not v end
function Object:IsShown() return self.shown end
function Object:IsVisible()
  local o = self
  while o do if not o.shown then return false end o = rawget(o, "parent") end
  return true
end
function Object:SetScript(k, fn) self.scripts[k] = fn end
function Object:GetScript(k) return self.scripts[k] end
function Object:RegisterEvent(e) self.events[e] = true end
function Object:SetSize(w, h) self.w, self.h = w, h end
function Object:SetWidth(w) self.w = w end
function Object:SetHeight(h) self.h = h end
function Object:GetWidth() return self.w end
function Object:GetHeight() return self.h end
function Object:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
function Object:GetCenter() return 0, 0 end
function Object:GetEffectiveScale() return 1 end
function Object:Enable() self.enabled = true end
function Object:Disable() self.enabled = false end
function Object:IsEnabled() return self.enabled end
function Object:CreateFontString() return new("FontString", self) end
function Object:CreateTexture() return new("Texture", self) end
function Object:GetFont() return "Fonts\\FRIZQT__.TTF", 14, "" end

function CreateFrame(kind, name, parent) return new(kind, parent, name) end
function CreateFont(name) local f = new("Font", nil, name); return f end
UIParent = new("Frame")
Minimap = new("Frame"); Minimap.w = 140
GameTooltip = new("GameTooltip")
GameFontHighlightLarge = new("Font")

function Fire(event, ...)
  for _, f in ipairs(ALL) do
    if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
  end
end

-- click the first visible button whose label is `label`
function Click(label)
  for _, o in ipairs(ALL) do
    local l = rawget(o, "label")
    if o.kind == "Button" and l and l.text == label and o:IsVisible() then
      return o.scripts.OnClick(o)
    end
  end
  error("no button " .. label)
end

-- text of everything visible inside `root`, in creation order, one line per widget
function Dump(root)
  local out = {}
  local function walk(o)
    if not o.shown then return end
    local text = rawget(o, "text")
    if o.kind == "FontString" and text and text ~= "" then
      local t = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|r", "")
        :gsub("|H.-|h(.-)|h", "%1"):gsub("|T[^|]-GoldIcon[^|]-|t", "g"):gsub("|T[^|]-SilverIcon[^|]-|t", "s"):gsub("|T[^|]-CopperIcon[^|]-|t", "c"):gsub("|T[^|]-RaidTargetingIcon[^|]-|t", "*")
      out[#out + 1] = t
    end
    for _, c in ipairs(o.children) do walk(c) end
  end
  walk(root)
  return table.concat(out, " | ")
end

function Tick()
  for _, fn in ipairs(tickers) do fn() end
  for _, o in ipairs(ALL) do
    if o.scripts.OnUpdate and o:IsVisible() then o.scripts.OnUpdate(o, 1) end
  end
end

function Secret(v) return { __secret = true, v = v } end

-- Writes a table the way WoW writes SavedVariables files.
local function ser(v, indent, out)
  local t = type(v)
  if t == "string" then
    out[#out + 1] = string.format("%q", v):gsub("\\\n", "\\n")
  elseif t == "number" or t == "boolean" then
    out[#out + 1] = tostring(v)
  elseif t == "table" then
    out[#out + 1] = "{\n"
    local pad = string.rep("\t", indent + 1)
    local n = #v
    for i = 1, n do
      out[#out + 1] = pad
      ser(v[i], indent + 1, out)
      out[#out + 1] = ", -- [" .. i .. "]\n"
    end
    local keys = {}
    for k in pairs(v) do
      if not (type(k) == "number" and k >= 1 and k <= n and k % 1 == 0) then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      out[#out + 1] = pad .. "[" .. (type(k) == "string" and string.format("%q", k) or tostring(k)) .. "] = "
      ser(v[k], indent + 1, out)
      out[#out + 1] = ",\n"
    end
    out[#out + 1] = string.rep("\t", indent) .. "}"
  else
    out[#out + 1] = "nil"
  end
end

function SerializeSV(name, value)
  local out = { "\n", name, " = " }
  ser(value, 0, out)
  out[#out + 1] = "\n"
  return table.concat(out)
end

C_AddOns = C_AddOns or {}
C_AddOns.GetAddOnMetadata = function(name, key) if key == "Version" then return "__TOC_VERSION__" end end

-- items: class 7 = trade goods; prices in STATE.itemSell / STATE.ahPrice
local function linkID(link) return tonumber(tostring(link):match("item:(%d+)")) end
function GetItemInfoInstant(link)
  local id = linkID(link)
  if not id then return nil end
  return id, "", "", "", 0, (STATE.itemClass or {})[id] or 4, 0
end
C_Item.GetItemInfoInstant = GetItemInfoInstant
function GetItemInfo(link)
  local id = linkID(link)
  return "Item", link, 1, 1, 1, "", "", 1, "", 0, (STATE.itemSell or {})[id] or 0
end
Auctionator = { API = { v1 = { GetAuctionPriceByItemLink = function(_, link) return (STATE.ahPrice or {})[linkID(link)] end } } }

-- secure hooks: run after the original
function hooksecurefunc(name, fn)
  local orig = _G[name]
  _G[name] = function(...) local r = { orig(...) } fn(...) return unpack(r) end
end
function RepairAllItems()
  STATE.money = STATE.money - (STATE.repairCost or 0)
  Fire("PLAYER_MONEY")
  Fire("UPDATE_INVENTORY_DURABILITY")
end

-- mailbox: STATE.inbox = { { sender, subject, money, invoice, item } }
function GetInboxNumItems() return #(STATE.inbox or {}) end
function GetInboxHeaderInfo(i)
  local m = STATE.inbox[i]
  if m then return nil, nil, m.sender, m.subject, m.money end
end
-- taking money only asks the server; the sim helpers play its answer
TAKEN = {}
function TakeInboxMoney(i) TAKEN[#TAKEN + 1] = i end
function AutoLootMailItem(i) TAKEN[#TAKEN + 1] = i end
function GetInboxInvoiceInfo(i)
  local m = STATE.inbox[i]
  if m and m.invoice then return m.invoice, m.item, "Buyer", m.money, m.money, 0, 0 end
end

-- bags: STATE.bagItems = { { id, link, quality, n } }, all in bag 0
C_Container = {
  GetContainerNumSlots = function(bag) return bag == 0 and #(STATE.bagItems or {}) or 0 end,
  GetContainerItemInfo = function(bag, slot)
    local it = bag == 0 and (STATE.bagItems or {})[slot]
    if it then return { itemID = it[1], hyperlink = it[2], quality = it[3], stackCount = it[4] } end
  end,
}

SOUNDS_PLAYED = {}
-- sound 8213 "doesn't exist" here, to test falling back to the next candidate
function PlaySound(id, channel)
  if id == 8213 then return false end
  SOUNDS_PLAYED[#SOUNDS_PLAYED + 1] = id
  return true
end
SOUNDKIT = { RAID_WARNING = 8959 }
function UnitFactionGroup() return "Horde", "Horde" end
