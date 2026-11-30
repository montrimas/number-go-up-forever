-- Helpers that act like the game: they change STATE and fire the events the
-- real client would fire, in the same order.

local function xpToLevel(level) return math.floor(1000 + level * level * 32) end

function Login(reload)
  STATE.xpMax = xpToLevel(STATE.level)
  Fire("ADDON_LOADED", "ForeverRunLog")
  Fire("PLAYER_ENTERING_WORLD", not reload, reload and true or false)
end

function Logout()
  Fire("PLAYER_LOGOUT")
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
