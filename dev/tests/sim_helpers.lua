-- Helpers that act like the game: they change STATE and fire the events the
-- real client would fire, in the same order.

local function xpToLevel(level) return math.floor(1000 + level * level * 32) end

function Login(reload)
  STATE.xpMax = xpToLevel(STATE.level)
  Fire("ADDON_LOADED", "NumberGoUp")
  Fire("PLAYER_ENTERING_WORLD", not reload, reload and true or false)
end

function Logout()
  -- the real client reports 0 XP/money while logging out
  STATE.atLogout = true
  Fire("PLAYER_LOGOUT")
  STATE.atLogout = nil
end

function Wait(sec)
  while sec > 0 do
    local step = math.min(30, sec)
    STATE.now = STATE.now + step
    sec = sec - step
    Tick()
  end
end

function GainXP(n)
  STATE.xp = STATE.xp + n
  while STATE.xp >= STATE.xpMax and STATE.level < 60 do
    STATE.xp = STATE.xp - STATE.xpMax
    STATE.level = STATE.level + 1
    STATE.xpMax = xpToLevel(STATE.level)
    Fire("PLAYER_LEVEL_UP", STATE.level)
  end
  Fire("PLAYER_XP_UPDATE", "player")
end

function Kill(mob, xp, secretChat)
  GainXP(xp)
  local msg = string.format("%s dies, you gain %d experience.", mob, xp)
  if STATE.rested > 0 then
    msg = string.format("%s dies, you gain %d experience. (+%d exp Rested bonus)", mob, xp, math.floor(xp / 2))
    STATE.rested = math.max(0, STATE.rested - math.floor(xp / 2))
  end
  Fire("CHAT_MSG_COMBAT_XP_GAIN", secretChat and Secret(msg) or msg)
end

function AcceptQuest(id, title)
  STATE.questTitles[id] = title
  Fire("QUEST_ACCEPTED", id)
end

function TurnIn(id, xp, money)
  GainXP(xp)
  STATE.money = STATE.money + money
  Fire("PLAYER_MONEY")
  Fire("QUEST_TURNED_IN", id, xp, money)
  STATE.questTitles[id] = nil -- like the real log: title gone after turn-in
end

function Loot(link, n)
  if n and n > 1 then
    Fire("CHAT_MSG_LOOT", string.format("You receive loot: %sx%d.", link, n))
  else
    Fire("CHAT_MSG_LOOT", string.format("You receive loot: %s.", link))
  end
end

function Receive(link)
  Fire("CHAT_MSG_LOOT", string.format("You receive item: %s.", link))
end

function LootMoney(copper)
  STATE.money = STATE.money + copper
  local parts = {}
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then parts[#parts + 1] = g .. " Gold" end
  if s > 0 then parts[#parts + 1] = s .. " Silver" end
  if c > 0 then parts[#parts + 1] = c .. " Copper" end
  Fire("CHAT_MSG_MONEY", "You loot " .. table.concat(parts, ", "))
  Fire("PLAYER_MONEY")
end

function Spend(copper)
  STATE.money = STATE.money - copper
  Fire("PLAYER_MONEY")
end

function Zone(z)
  STATE.zone = z
  Fire("ZONE_CHANGED_NEW_AREA")
end

function Die()
  Fire("PLAYER_DEAD")
end

function Equip(slot, link)
  STATE.gear[slot] = link
  Fire("PLAYER_EQUIPMENT_CHANGED", slot, true)
end

function Rep(faction, n)
  Fire("CHAT_MSG_COMBAT_FACTION_CHANGE", string.format("Reputation with %s increased by %d.", faction, n))
end

function SkillUp(i, n)
  STATE.profs[i][2] = math.min(STATE.profs[i][3], STATE.profs[i][2] + (n or 1))
  Fire("SKILL_LINES_CHANGED")
end

function Item(id, q, name, modern)
  if modern then
    return string.format("|cnIQ%d:|Hitem:%d::::::::42:::::::::|h[%s]|h|r", q, id, name)
  end
  local colors = { [0] = "ff9d9d9d", "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee" }
  return string.format("|c%s|Hitem:%d::::::::42:::::::::|h[%s]|h|r", colors[q], id, name)
end

function Duel(opponent, won, fled)
  local me = STATE.name
  local msg
  if fled then
    -- loser fled: "%2$s has fled from %1$s in a duel"
    msg = won and string.format("%s has fled from %s in a duel", opponent, me)
              or string.format("%s has fled from %s in a duel", me, opponent)
  else
    msg = won and string.format("%s has defeated %s in a duel", me, opponent)
              or string.format("%s has defeated %s in a duel", opponent, me)
  end
  Fire("CHAT_MSG_SYSTEM", msg)
end

function OtherDuel(a, b)
  Fire("CHAT_MSG_SYSTEM", string.format("%s has defeated %s in a duel", a, b))
end

function Group(names)
  STATE.party = names
  Fire("GROUP_ROSTER_UPDATE")
end

function Dungeon(z)
  STATE.instance = "party"
  STATE.zone = z
  Fire("PLAYER_ENTERING_WORLD", false, false)
  Fire("ZONE_CHANGED_NEW_AREA")
end

function LeaveDungeon(z)
  STATE.instance = nil
  STATE.zone = z
  Fire("PLAYER_ENTERING_WORLD", false, false)
  Fire("ZONE_CHANGED_NEW_AREA")
end

-- PvP
function HonorKill(name, hidden, class, level)
  STATE.hk = (STATE.hk or 0) + 1
  -- hidden: battleground, chat hidden and you're not targeting the corpse
  STATE.target = not hidden and { name = name, enemy = true, player = true, dead = true,
    class = class or "Rogue", level = level or 45, race = "Human", guild = "Stormwind Gankers" } or nil
  if not hidden then Fire("CHAT_MSG_COMBAT_HONOR_GAIN", name .. " dies, honorable kill Rank: Scout (Estimated Honor Points: 12)") end
  Fire("PLAYER_PVP_KILLS_CHANGED")
  Fire("PLAYER_REGEN_ENABLED")
  STATE.target = nil
end

function GreyKill(name, class, level)
  STATE.target = { name = name, enemy = true, player = true, dead = true, class = class or "Paladin", level = level or 30, race = "Dwarf" }
  Fire("PLAYER_REGEN_ENABLED")
  STATE.target = nil
end

function DieTo(name, class, level)
  STATE.target = { name = name, enemy = true, player = true, dead = false, class = class or "Rogue", level = level or 47, race = "Gnome" }
  Die()
  STATE.target = nil
end

-- economy
local function money(d) STATE.money = STATE.money + d; Fire("PLAYER_MONEY") end
function AtVendor(fn) Fire("MERCHANT_SHOW"); fn(); Fire("MERCHANT_CLOSED") end
function SellToVendor(c) money(c) end
function BuyFromVendor(c) money(-c) end
function RepairAll(c) STATE.repairCost = c; RepairAllItems() end
function Train(c) Fire("TRAINER_SHOW"); money(-c); Fire("TRAINER_CLOSED") end
function Fly(c) Fire("TAXIMAP_OPENED"); Fire("TAXIMAP_CLOSED"); money(-c) end
function AuctionSaleMail(item, c)
  STATE.inbox = { { sender = "Auction House", subject = "Auction successful: " .. item, money = c, invoice = "seller", item = item },
                  { sender = "Vincas Kudirka", subject = "for you", money = 5000 } }
  Fire("MAIL_SHOW")
  -- take the auction money first, then the friend's gift
  STATE.inbox[1].taken = true
  money(c)
  money(5000)
  Fire("MAIL_CLOSED")
  STATE.inbox = {}
end

-- collect mail like the real client does. mode:
--   "click"   click each mail's money; the inbox refreshes before the gold arrives
--   "openall" Open All: every mail looted, then one gold update for all of them
--   "silent"  something we can't see takes them; inbox refresh, then gold per mail
function CollectMail(mails, mode)
  STATE.inbox = mails
  Fire("MAIL_SHOW")
  Fire("MAIL_INBOX_UPDATE")
  if mode == "openall" then
    local total = 0
    for i = 1, #mails do AutoLootMailItem(1); total = total + STATE.inbox[1].money; table.remove(STATE.inbox, 1) end
    Wait(1)
    Fire("MAIL_INBOX_UPDATE")
    money(total)
  else
    while #STATE.inbox > 0 do
      local m = STATE.inbox[1]
      if mode == "click" then TakeInboxMoney(1) end
      table.remove(STATE.inbox, 1)
      Fire("MAIL_INBOX_UPDATE")
      money(m.money)
      Wait(1)
    end
  end
  Fire("MAIL_CLOSED")
  STATE.inbox = {}
end

function Boss(name) Fire("ENCOUNTER_END", 1, name, 1, 5, 1) end
function BagAdd(id, link, quality, n)
  STATE.bagItems = STATE.bagItems or {}
  table.insert(STATE.bagItems, { id, link, quality, n or 1 })
  Fire("BAG_UPDATE", 0)
end
