-- Minimal fake WoW API so ForeverRunLog.lua can run outside the game.
-- The simulator drives it by changing STATE and calling Fire(event, ...).

STATE = {
  now = 1764000000, name = "Balys Sruoga", realm = "Forever-EU",
  level = 42, xp = 1200, xpMax = 61000, rested = 20000, money = 312345,
  zone = "Stranglethorn Vale", gear = {}, profs = {},
  questTitles = {}, secretChat = false,
}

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
C_Timer = {
  NewTicker = function(_, fn) tickers[#tickers + 1] = fn end,
  After = function(_, fn) fn() end,
}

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
    if o.kind == "FontString" and o.text and o.text ~= "" then
      local t = o.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|r", "")
        :gsub("|H.-|h(.-)|h", "%1"):gsub("|T[^|]-GoldIcon[^|]-|t", "g"):gsub("|T[^|]-SilverIcon[^|]-|t", "s"):gsub("|T[^|]-CopperIcon[^|]-|t", "c")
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
