-- Forever Run Log: economy
-- Sorts every gold change by the window you had open when it happened:
--   vendor (sold / bought / repairs), trainer, auction house, mailbox
--   (auction sales vs other mail), trade, flight master.
-- Looted gold and quest rewards are already counted by Core (moneyLooted,
-- moneyFromQuests). Whatever is left over shows as "Other", so the totals
-- always add up to the real change in gold.
-- Also counts trade goods you loot (herbs, ore, leather, cloth...).

local _, ns = ...
local safe = ns.safe

local GRACE = 3 -- seconds a window still counts after closing (trades and flights charge as it closes)

-- money categories: key -> label, and which side they normally land on
ns.ECON_IN = {
  { "loot", "Looted gold" },
  { "quests", "Quest rewards" },
  { "vendorSell", "Sold to vendors" },
  { "ahSales", "Auction sales" },
  { "ahRefund", "Auction refunds" },
  { "mailIn", "Mail" },
  { "tradeIn", "Trades" },
}
ns.ECON_OUT = {
  { "vendorBuy", "Bought from vendors" },
  { "repairs", "Repairs" },
  { "training", "Training" },
  { "ahOut", "Auction buys & fees" },
  { "flights", "Flights" },
  { "mailOut", "Mail & postage" },
  { "tradeOut", "Trades" },
}

local function now() return time() end
local function inc(t, k, n) t[k] = (t[k] or 0) + (n or 1) end

local function session() return ns.GetSession and ns.GetSession() end

local function econ(s)
  s.econ = s.econ or {}
  return s.econ
end

local function add(cat, amount)
  local s = session()
  if not s or amount <= 0 then return end
  inc(econ(s), cat, amount)
  ns.Changed()
end

---------------------------------------------------------------------------
-- which window is open
---------------------------------------------------------------------------

local open, closedAt = {}, {}

local function setOpen(kind, isOpen)
  open[kind] = isOpen or nil
  if not isOpen then closedAt[kind] = now() end
end

local function active(kind)
  return open[kind] or (closedAt[kind] and now() - closedAt[kind] <= GRACE)
end

local function context()
  -- open windows win over recently closed ones
  for _, k in ipairs({ "merchant", "trainer", "auction", "mail", "trade", "taxi" }) do
    if open[k] then return k end
  end
  for _, k in ipairs({ "trade", "taxi", "merchant", "mail", "auction", "trainer" }) do
    if active(k) then return k end
  end
end

---------------------------------------------------------------------------
-- repairs: Repair All, or durability changing right as gold drops
---------------------------------------------------------------------------

local repairAt, durabilityAt = 0, 0
local lastBuy -- { amount, t } last vendor spend, in case durability updates just after

if hooksecurefunc then
  pcall(hooksecurefunc, "RepairAllItems", function() repairAt = now() end)
end

---------------------------------------------------------------------------
-- mailbox: remember what each mail holds, so taking money can be matched
-- to "Auction successful" mails
---------------------------------------------------------------------------

local inbox = {}

local function readInbox()
  inbox = {}
  local n = safe(GetInboxNumItems) or 0
  for i = 1, n do
    local ok, _, _, sender, subject, money = pcall(GetInboxHeaderInfo, i)
    if ok and type(money) == "number" and money > 0 then
      local okI, invoiceType, itemName = pcall(GetInboxInvoiceInfo, i)
      inbox[#inbox + 1] = {
        money = money, sender = sender, subject = subject,
        invoiceType = okI and invoiceType or nil, itemName = okI and itemName or nil,
      }
    end
  end
end

local function isAuctionHouse(m)
  if m.invoiceType then return true end
  local ah = _G.BUTTON_LAG_AUCTIONHOUSE or "Auction House"
  return type(m.sender) == "string" and m.sender:find(ah, 1, true) ~= nil
end

local function mailIncome(amount)
  for i, m in ipairs(inbox) do
    if m.money == amount then
      table.remove(inbox, i)
      if m.invoiceType == "seller" then
        add("ahSales", amount)
        local s = session()
        if s then
          s.ahSold = s.ahSold or {}
          s.ahSold[#s.ahSold + 1] = { item = m.itemName, money = amount, t = now() }
        end
        return
      elseif isAuctionHouse(m) then
        return add("ahRefund", amount)
      end
      return add("mailIn", amount)
    end
  end
  add("mailIn", amount)
end

---------------------------------------------------------------------------
-- gold changes
---------------------------------------------------------------------------

local lastMoney

local function onMoney()
  local s = session()
  local money = safe(GetMoney)
  -- the client reports 0 while logging out; ignore it
  if not s or type(money) ~= "number" or money == 0 then return end
  if not lastMoney then lastMoney = money; return end
  local delta = money - lastMoney
  lastMoney = money
  if delta == 0 then return end
  local dg = ns.CurrentDungeon and ns.CurrentDungeon()
  if dg then dg.money = (dg.money or 0) + delta end
  local ctx = context()
  if delta > 0 then
    if ctx == "merchant" then add("vendorSell", delta)
    elseif ctx == "mail" then mailIncome(delta)
    elseif ctx == "trade" then add("tradeIn", delta)
    elseif ctx == "auction" then add("ahRefund", delta)
    end
    -- no window: looted gold and quest rewards, already counted by Core
  else
    local spent = -delta
    if ctx == "merchant" then
      if now() - repairAt <= 2 or now() - durabilityAt <= 2 then
        add("repairs", spent)
      else
        add("vendorBuy", spent)
        lastBuy = { amount = spent, t = now() }
      end
    elseif ctx == "trainer" then add("training", spent)
    elseif ctx == "auction" then add("ahOut", spent)
    elseif ctx == "mail" then add("mailOut", spent)
    elseif ctx == "trade" then add("tradeOut", spent)
    elseif ctx == "taxi" then add("flights", spent)
    end
  end
end

-- durability went up right after a vendor spend: that spend was a repair
local function onDurability()
  durabilityAt = now()
  local s = session()
  if s and lastBuy and now() - lastBuy.t <= 2 then
    local e = econ(s)
    e.vendorBuy = math.max(0, (e.vendorBuy or 0) - lastBuy.amount)
    inc(e, "repairs", lastBuy.amount)
    lastBuy = nil
    ns.Changed()
  end
end

---------------------------------------------------------------------------
-- gathered trade goods
---------------------------------------------------------------------------

local LOOT = {}
for _, name in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF" }) do
  local fmt = _G[name]
  if type(fmt) == "string" then
    -- escape magic characters, then turn %s / %d into captures
    local p = fmt:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    LOOT[#LOOT + 1] = "^" .. p .. "$"
  end
end
if #LOOT == 0 then
  LOOT = { "^You receive loot: (.+)x(%d+)%.$", "^You receive loot: (.+)%.$" }
end

local TRADE_GOODS = (Enum and Enum.ItemClass and Enum.ItemClass.Tradegoods) or 7

local function itemInfo(link)
  local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not get then return nil end
  local ok, id, _, _, _, _, classID = pcall(get, link)
  if ok then return id, classID end
end

local function onLoot(msg)
  local s = session()
  if not s or type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return end
  local link, count
  for _, p in ipairs(LOOT) do
    link, count = msg:match(p)
    if link then break end
  end
  if not link or not link:find("|Hitem:", 1, true) then return end
  local id, classID = itemInfo(link)
  if not id or classID ~= TRADE_GOODS then return end
  s.gathered = s.gathered or {}
  local g = s.gathered[id] or { link = link, n = 0 }
  g.n = g.n + (tonumber(count) or 1)
  g.link = link
  s.gathered[id] = g
  ns.Changed()
end

---------------------------------------------------------------------------
-- prices: Auctionator if installed, else the vendor price
---------------------------------------------------------------------------

function ns.ItemValue(link)
  local ah
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if api and api.GetAuctionPriceByItemLink then
    local ok, p = pcall(api.GetAuctionPriceByItemLink, "ForeverRunLog", link)
    if ok and type(p) == "number" and p > 0 then ah = p end
  end
  local vendor
  local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if get then
    local ok, r = pcall(function() return select(11, get(link)) end)
    if ok and type(r) == "number" then vendor = r end
  end
  return ah, vendor
end

---------------------------------------------------------------------------
-- runs: add up each session's economy
---------------------------------------------------------------------------

function ns.MergeExtra(r, s)
  r.econ = r.econ or {}
  r.gathered = r.gathered or {}
  r.ahSold = r.ahSold or {}
  r.econTracked = r.econTracked or (s.econ ~= nil)
  for k, v in pairs(s.econ or {}) do inc(r.econ, k, v) end
  for id, g in pairs(s.gathered or {}) do
    local t = r.gathered[id] or { link = g.link, n = 0 }
    t.n = t.n + g.n
    r.gathered[id] = t
  end
  for _, a in ipairs(s.ahSold or {}) do r.ahSold[#r.ahSold + 1] = a end
end

-- totals for a run: in, out, and the "other" that makes it add up
function ns.EconSummary(r)
  local e = r.econ or {}
  local ins, outs = {}, {}
  local totalIn, totalOut = 0, 0
  local function put(list, key, label, v)
    if v and v > 0 then list[#list + 1] = { key = key, label = label, value = v } end
  end
  for _, c in ipairs(ns.ECON_IN) do
    local v = c[1] == "loot" and r.moneyLooted or c[1] == "quests" and r.moneyFromQuests or e[c[1]]
    put(ins, c[1], c[2], v); totalIn = totalIn + (v or 0)
  end
  for _, c in ipairs(ns.ECON_OUT) do
    put(outs, c[1], c[2], e[c[1]]); totalOut = totalOut + (e[c[1]] or 0)
  end
  local net = (r.endMoney or 0) - (r.startMoney or 0)
  local other = net - (totalIn - totalOut)
  if other > 0 then put(ins, "other", "Other", other); totalIn = totalIn + other
  elseif other < 0 then put(outs, "other", "Other", -other); totalOut = totalOut - other end
  table.sort(ins, function(a, b) return a.value > b.value end)
  table.sort(outs, function(a, b) return a.value > b.value end)
  return { ins = ins, outs = outs, totalIn = totalIn, totalOut = totalOut, net = net }
end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------

local OPENERS = {
  MERCHANT_SHOW = { "merchant", true }, MERCHANT_CLOSED = { "merchant", false },
  TRAINER_SHOW = { "trainer", true }, TRAINER_CLOSED = { "trainer", false },
  AUCTION_HOUSE_SHOW = { "auction", true }, AUCTION_HOUSE_CLOSED = { "auction", false },
  MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false },
  TRADE_SHOW = { "trade", true }, TRADE_CLOSED = { "trade", false },
  TAXIMAP_OPENED = { "taxi", true }, TAXIMAP_CLOSED = { "taxi", false },
}

-- newer clients announce windows through one event with a type
local INTERACTION = {}
do
  local T = Enum and Enum.PlayerInteractionType
  if T then
    for name, kind in pairs({ Merchant = "merchant", Trainer = "trainer", Auctioneer = "auction",
                              MailInfo = "mail", TradePartner = "trade", TaxiNode = "taxi" }) do
      if T[name] then INTERACTION[T[name]] = kind end
    end
  end
end

local frame = CreateFrame("Frame")
for e in pairs(OPENERS) do pcall(frame.RegisterEvent, frame, e) end
for _, e in ipairs({ "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
                     "PLAYER_MONEY", "UPDATE_INVENTORY_DURABILITY", "MAIL_INBOX_UPDATE", "CHAT_MSG_LOOT",
                     "PLAYER_ENTERING_WORLD" }) do
  pcall(frame.RegisterEvent, frame, e)
end

frame:SetScript("OnEvent", function(_, event, a)
  local ok, err = pcall(function()
    local o = OPENERS[event]
    if o then
      setOpen(o[1], o[2])
      if o[1] == "mail" and o[2] then readInbox() end
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
      local kind = INTERACTION[a]
      if kind then
        setOpen(kind, event:sub(-4) == "SHOW")
        if kind == "mail" and open.mail then readInbox() end
      end
    elseif event == "PLAYER_MONEY" then
      onMoney()
    elseif event == "UPDATE_INVENTORY_DURABILITY" then
      onDurability()
    elseif event == "MAIL_INBOX_UPDATE" then
      readInbox()
    elseif event == "CHAT_MSG_LOOT" then
      onLoot(a)
    elseif event == "PLAYER_ENTERING_WORLD" then
      lastMoney = safe(GetMoney)
      if lastMoney == 0 then lastMoney = nil end
    end
  end)
  if not ok and ForeverRunLogDB then ForeverRunLogDB.lastError = tostring(err) .. " (economy " .. event .. ")" end
end)
