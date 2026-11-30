-- Minimal fake WoW API so ForeverRunLog.lua can run outside the game.
-- The simulator drives it by changing STATE and calling Fire(event, ...).

STATE = {
  now = 1764000000, name = "Balys Sruoga", realm = "Forever-EU",
  level = 42, xp = 1200, xpMax = 61000, rested = 20000, money = 312345,
  zone = "Stranglethorn Vale", gear = {}, profs = {},
  questTitles = {}, secretChat = false,
}

local frames = {}
local tickers = {}

function time() return STATE.now end
function print(...) end
function issecretvalue(v) return type(v) == "table" and v.__secret == true end

function UnitName() return STATE.name end
function GetRealmName() return STATE.realm end
function UnitClass() return "Shaman", "SHAMAN" end
function UnitRace() return "Troll" end
function UnitFactionGroup() return "Horde" end
function UnitLevel() return STATE.level end
function UnitXP() return STATE.xp end
function UnitXPMax() return STATE.xpMax end
function GetXPExhaustion() return STATE.rested end
function GetMoney() return STATE.money end
function GetRealZoneText() return STATE.zone end
function GetGuildInfo() return "Misguided" end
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
C_Timer = { NewTicker = function(_, fn) tickers[#tickers + 1] = fn end }

COMBATLOG_XPGAIN_FIRSTPERSON = "%s dies, you gain %d experience."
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

SlashCmdList = {}

function CreateFrame()
  local f = { events = {} }
  function f:RegisterEvent(e) self.events[e] = true end
  function f:SetScript(_, fn) self.handler = fn end
  frames[#frames + 1] = f
  return f
end

function Fire(event, ...)
  for _, f in ipairs(frames) do
    if f.events[event] and f.handler then f.handler(f, event, ...) end
  end
end

function Tick()
  for _, fn in ipairs(tickers) do fn() end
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
