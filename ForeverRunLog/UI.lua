-- Forever Run Log: in-game window
-- /runlog or the minimap button opens it. Three tabs:
--   This run  - live numbers for the current run (or a past one picked in History)
--   History   - every run, newest first
--   Progress  - totals and XP per run

local _, ns = ...

local W, H = 580, 610
local PAD = 14
local ACCENT = { 0.20, 0.55, 0.93 }
local BG = { 0.07, 0.07, 0.08, 0.96 }
local PANEL = { 0.11, 0.11, 0.12, 1 }
local LINE = { 0.22, 0.22, 0.24, 1 }
local GREY = "|cff9c9c9c"
local DIM = "|cff6f6f6f"
local RED = "|cffeb6263"

local SLOT_NAMES = { "Head", "Neck", "Shoulder", "Shirt", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands",
  "Ring", "Ring", "Trinket", "Trinket", "Back", "Main hand", "Off hand", "Ranged", "Tabard" }

local frame, pages, tabs = nil, {}, {}
local state = { tab = "run", viewIndex = nil, historyPage = 1 }

---------------------------------------------------------------------------
-- formatting
---------------------------------------------------------------------------

local function comma(n)
  n = math.floor((n or 0) + 0.5)
  local s = tostring(math.abs(n))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (n < 0 and "-" or "") .. out
end

local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

local function coins(c, signed)
  c = math.floor((c or 0) + 0.5)
  local neg = c < 0
  c = math.abs(c)
  local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = comma(g) .. GOLD end
  if s > 0 then parts[#parts + 1] = s .. SILVER end
  if g == 0 and (cp > 0 or s == 0) then parts[#parts + 1] = cp .. COPPER end
  local sign = neg and "-" or (signed and c > 0 and "+" or "")
  local text = sign .. table.concat(parts, " ")
  return neg and (RED .. text .. "|r") or text
end

local function duration(sec)
  sec = math.max(0, math.floor(sec or 0))
  local h, m = math.floor(sec / 3600), math.floor(sec / 60) % 60
  if h > 0 then return string.format("%dh %02dm", h, m) end
  return string.format("%dm", m)
end

local function day(t) return date("%a %d %b", t) end
local function clock(t) return date("%H:%M", t) end

local function levelFrac(lvl, xp, max)
  return (lvl or 0) + ((max and max > 0) and (xp or 0) / max or 0)
end

---------------------------------------------------------------------------
-- widget helpers
---------------------------------------------------------------------------

local function backdrop(f, bg, border)
  if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  f:SetBackdropColor(unpack(bg))
  f:SetBackdropBorderColor(unpack(border or LINE))
end

local function text(parent, font, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  fs:SetJustifyH(justify or "LEFT")
  fs:SetWordWrap(false)
  return fs
end

local function solid(parent, r, g, b, a, layer)
  local t = parent:CreateTexture(nil, layer or "ARTWORK")
  t:SetColorTexture(r, g, b, a or 1)
  return t
end

local function button(parent, label, w, h)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h)
  backdrop(b, PANEL)
  b.label = text(b, "GameFontHighlightSmall", "CENTER")
  b.label:SetPoint("CENTER")
  b.label:SetText(label)
  b:SetScript("OnEnter", function(self) if self:IsEnabled() then self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1) end end)
  b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)) end)
  return b
end

local function setEnabled(b, on)
  if on then b:Enable(); b.label:SetAlpha(1) else b:Disable(); b.label:SetAlpha(0.35) end
end

local function itemTooltip(owner, link)
  if not link then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  pcall(GameTooltip.SetHyperlink, GameTooltip, link)
  GameTooltip:Show()
end

local function textTooltip(owner, lines)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  for i, l in ipairs(lines) do
    if i == 1 then GameTooltip:SetText(l) else GameTooltip:AddLine(l, 0.8, 0.8, 0.8) end
  end
  GameTooltip:Show()
end

-- a stat tile: small label, big value, small note
local function tile(parent, w, h)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetSize(w, h)
  backdrop(f, PANEL)
  f.label = text(f, "GameFontDisableSmall")
  f.label:SetPoint("TOPLEFT", 10, -8)
  f.value = text(f, "ForeverRunLogBig")
  f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -3)
  f.value:SetPoint("RIGHT", -8, 0)
  f.note = text(f, "GameFontDisableSmall")
  f.note:SetPoint("TOPLEFT", f.value, "BOTTOMLEFT", 0, -3)
  f.note:SetPoint("RIGHT", -8, 0)
  function f:Set(l, v, n) self.label:SetText(l); self.value:SetText(v); self.note:SetText(n or "") end
  return f
end

-- a titled box with a fixed number of two-column rows
local function listBox(parent, w, h, rowsN)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetSize(w, h)
  backdrop(f, PANEL)
  f.title = text(f, "GameFontNormalSmall")
  f.title:SetPoint("TOPLEFT", 10, -8)
  f.rows = {}
  for i = 1, rowsN do
    local r = CreateFrame("Button", nil, f)
    r:SetSize(w - 20, 17)
    r:SetPoint("TOPLEFT", 10, -10 - i * 18)
    r.left = text(r, "GameFontHighlightSmall")
    r.left:SetPoint("LEFT")
    r.right = text(r, "GameFontHighlightSmall", "RIGHT")
    r.right:SetPoint("RIGHT")
    r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
    r:SetScript("OnEnter", function(self)
      if self.link then itemTooltip(self, self.link) elseif self.tip then textTooltip(self, self.tip) end
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.rows[i] = r
  end
  function f:Fill(title, items, emptyText)
    self.title:SetText(title)
    for i, r in ipairs(self.rows) do
      local it = items[i]
      if i == #self.rows and #items > #self.rows then
        it = { left = DIM .. "+" .. (#items - #self.rows + 1) .. " more|r" }
      end
      if it then
        r.left:SetText(it.left or ""); r.right:SetText(it.right or "")
        r.link, r.tip = it.link, it.tip
        r:Show()
      elseif i == 1 and emptyText then
        r.left:SetText(DIM .. emptyText .. "|r"); r.right:SetText("")
        r.link, r.tip = nil, nil
        r:Show()
      else
        r:Hide()
      end
    end
  end
  return f
end

---------------------------------------------------------------------------
-- "This run" page
---------------------------------------------------------------------------

local function buildRunPage(p)
  p.back = button(p, "< History", 76, 20)
  p.back:SetPoint("TOPLEFT", 0, 0)
  p.back:SetScript("OnClick", function() ns.ShowTab("history") end)

  p.head = text(p, "GameFontHighlightLarge")
  p.sub = text(p, "GameFontDisableSmall")

  p.level = text(p, "ForeverRunLogBig")
  p.level:SetPoint("TOPLEFT", 0, -46)
  p.levelNote = text(p, "GameFontHighlightSmall")
  p.levelNote:SetPoint("LEFT", p.level, "RIGHT", 10, -1)

  local barW = W - 2 * PAD
  p.barBg = solid(p, 0.16, 0.16, 0.18, 1, "BACKGROUND")
  p.barBg:SetPoint("TOPLEFT", 0, -74)
  p.barBg:SetSize(barW, 12)
  p.barBefore = solid(p, 0.32, 0.32, 0.35, 1, "BORDER")
  p.barBefore:SetPoint("TOPLEFT", p.barBg, "TOPLEFT")
  p.barBefore:SetHeight(12)
  p.barGain = solid(p, ACCENT[1], ACCENT[2], ACCENT[3], 1, "ARTWORK")
  p.barGain:SetHeight(12)
  p.barW = barW
  p.barLeft = text(p, "GameFontDisableSmall")
  p.barLeft:SetPoint("TOPLEFT", p.barBg, "BOTTOMLEFT", 0, -4)
  p.barRight = text(p, "GameFontDisableSmall", "RIGHT")
  p.barRight:SetPoint("TOPRIGHT", p.barBg, "BOTTOMRIGHT", 0, -4)

  local gap = 8
  local tw = (barW - 2 * gap) / 3
  p.tiles = {}
  for i = 1, 6 do
    local t = tile(p, tw, 62)
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    t:SetPoint("TOPLEFT", col * (tw + gap), -112 - row * (62 + gap))
    p.tiles[i] = t
  end

  local bw = (barW - gap) / 2
  local top = -112 - 2 * (62 + gap) - 2
  local bh = 126
  p.gear = listBox(p, bw, bh, 5)
  p.gear:SetPoint("TOPLEFT", 0, top)
  p.prof = listBox(p, bw, bh, 5)
  p.prof:SetPoint("TOPLEFT", bw + gap, top)
  p.kills = listBox(p, bw, bh, 5)
  p.kills:SetPoint("TOPLEFT", 0, top - bh - gap)
  p.duels = listBox(p, bw, bh, 5)
  p.duels:SetPoint("TOPLEFT", bw + gap, top - bh - gap)
end

local function gearRows(r)
  -- net change per slot over the whole run
  local net, order = {}, {}
  for _, g in ipairs(r.gearChanges) do
    if not net[g.slot] then net[g.slot] = { old = g.old }; order[#order + 1] = g.slot end
    net[g.slot].new = g.new
  end
  local rows = {}
  for _, slot in ipairs(order) do
    local v = net[slot]
    if v.old ~= v.new then
      rows[#rows + 1] = {
        left = v.new or (DIM .. "removed|r"),
        right = GREY .. (SLOT_NAMES[slot] or slot) .. "|r",
        link = v.new,
      }
    end
  end
  return rows
end

local function profRows(r)
  local names = {}
  for n in pairs(r.profStart) do names[n] = true end
  for n in pairs(r.profEnd) do names[n] = true end
  local rows = {}
  for n in pairs(names) do
    local a, b = r.profStart[n] or r.profEnd[n], r.profEnd[n] or r.profStart[n]
    local gain = (b[1] or 0) - (a[1] or 0)
    rows[#rows + 1] = {
      left = n,
      right = (gain > 0 and ("|cff66dd66+" .. gain .. "|r  ") or "") .. GREY .. (b[1] or 0) .. "/" .. (b[2] or "?") .. "|r",
      gain = gain, name = n,
    }
  end
  table.sort(rows, function(x, y) if x.gain ~= y.gain then return x.gain > y.gain end return x.name < y.name end)
  return rows
end

local function killRows(r)
  local rows = {}
  for mob, n in pairs(r.mobs) do rows[#rows + 1] = { left = mob, right = GREY .. n .. "|r", n = n } end
  table.sort(rows, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.left < b.left end)
  return rows
end

local function duelRows(r)
  local by, order = {}, {}
  for _, d in ipairs(r.duels) do
    local o = d.opp or "?"
    if not by[o] then by[o] = { w = 0, l = 0 }; order[#order + 1] = o end
    if d.won then by[o].w = by[o].w + 1 else by[o].l = by[o].l + 1 end
  end
  local rows = {}
  for _, o in ipairs(order) do
    local v = by[o]
    rows[#rows + 1] = { left = o, right = "|cff66dd66" .. v.w .. "W|r " .. GREY .. "/|r " .. RED .. v.l .. "L|r" }
  end
  return rows
end

local function renderRun(p, r, isPast)
  p.back:SetShown(isPast)
  p.head:ClearAllPoints()
  p.head:SetPoint("TOPLEFT", isPast and 86 or 0, -1)
  p.sub:ClearAllPoints()
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)

  if not r then
    p.head:SetText("No run yet")
    p.sub:SetText("Play a bit and it shows up here.")
    return
  end

  local when = day(r.start) .. ", " .. clock(r.start) .. (r.live and "" or ("-" .. clock(r.finish)))
  local extra = {}
  if r.logins > 1 then extra[#extra + 1] = r.logins .. " logins" end
  if r.reloads > 0 then extra[#extra + 1] = r.reloads .. (r.reloads == 1 and " reload" or " reloads") end
  if r.crashed then extra[#extra + 1] = "ended without logout" end
  p.head:SetText(r.live and "This run" or "Run from " .. day(r.start))
  p.sub:SetText(when .. "  ·  " .. duration(r.playSeconds) .. " played" ..
    (#extra > 0 and ("  ·  " .. table.concat(extra, ", ")) or ""))

  -- level + bar
  local levels = (r.endLevel or 0) - (r.startLevel or 0)
  local pctStart = (r.startXPMax and r.startXPMax > 0) and r.startXP / r.startXPMax or 0
  local pctEnd = (r.endXPMax and r.endXPMax > 0) and r.endXP / r.endXPMax or 0
  if levels > 0 then
    p.level:SetText("Level " .. r.startLevel .. " -> " .. r.endLevel)
    p.levelNote:SetText(GREY .. "+" .. levels .. (levels == 1 and " level" or " levels") .. ", " ..
      math.floor(pctEnd * 100) .. "% into " .. r.endLevel .. "|r")
  else
    p.level:SetText("Level " .. (r.endLevel or "?"))
    p.levelNote:SetText(GREY .. "+" .. math.floor((pctEnd - pctStart) * 100 + 0.5) .. "% of a level (" ..
      math.floor(pctStart * 100) .. "% -> " .. math.floor(pctEnd * 100) .. "%)|r")
  end
  local before = levels > 0 and 0 or pctStart
  p.barBefore:SetWidth(math.max(0.01, before * p.barW))
  p.barBefore:SetShown(before > 0)
  p.barGain:ClearAllPoints()
  p.barGain:SetPoint("TOPLEFT", p.barBg, "TOPLEFT", before * p.barW, 0)
  p.barGain:SetWidth(math.max(0.01, (pctEnd - before) * p.barW))
  p.barLeft:SetText(comma(r.endXP) .. " / " .. comma(r.endXPMax) .. " XP")
  p.barRight:SetText(comma((r.endXPMax or 0) - (r.endXP or 0)) .. " XP to " .. ((r.endLevel or 0) + 1) ..
    (r.endRested > 0 and ("  ·  " .. comma(r.endRested) .. " rested") or ""))

  -- tiles
  local hours = math.max(r.playSeconds, 60) / 3600
  local other = math.max(0, r.xpGained - r.xpFromKills - r.xpFromQuests)
  local t = p.tiles
  t[1]:Set("XP gained", comma(r.xpGained), comma(r.xpGained / hours) .. " per hour")
  t[2]:Set("Gold", coins(r.endMoney - r.startMoney, true),
    coins(r.moneyLooted) .. " looted  ·  " .. coins(r.moneyFromQuests) .. " quests")
  t[3]:Set("Kills", comma(r.kills), comma(r.xpFromKills) .. " XP" .. (other > 0 and ("  ·  " .. comma(other) .. " other XP") or ""))
  local duels = r.duelsWon + r.duelsLost
  t[4]:Set("Duels won", duels > 0 and (r.duelsWon .. " / " .. duels) or "0",
    duels > 0 and (r.duelsLost .. " lost") or "no duels")
  t[5]:Set("Quests", r.quests, comma(r.xpFromQuests) .. " XP")
  local ilvl = (r.startIlvl and r.endIlvl and r.endIlvl ~= r.startIlvl)
    and ("item level " .. r.startIlvl .. " -> " .. r.endIlvl) or (r.endIlvl and ("item level " .. r.endIlvl) or "")
  t[6]:Set("Deaths", (r.deaths > 0 and RED or "") .. r.deaths .. (r.deaths > 0 and "|r" or ""), ilvl)

  p.gear:Fill("Gear changes", gearRows(r), "No gear swapped.")
  p.prof:Fill("Professions", profRows(r), "No professions found.")
  p.kills:Fill("Top kills", killRows(r), "No XP kills yet.")
  p.duels:Fill("Duels", duelRows(r), "No duels this run.")
end

---------------------------------------------------------------------------
-- History page
---------------------------------------------------------------------------

local HISTORY_ROWS = 19
local COLS = { -- header, x offset, width, justify
  { "Started", 0, 120, "LEFT" }, { "Played", 120, 60, "RIGHT" }, { "Level", 180, 70, "RIGHT" },
  { "XP", 250, 70, "RIGHT" }, { "Gold", 320, 100, "RIGHT" }, { "Kills", 420, 46, "RIGHT" }, { "Duels", 466, 86, "RIGHT" },
}

local function buildHistoryPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  for _, c in ipairs(COLS) do
    local h = text(p, "GameFontDisableSmall", c[4])
    h:SetPoint("TOPLEFT", c[2] + 6, -50)
    h:SetWidth(c[3])
    h:SetText(c[1])
  end
  local line = solid(p, unpack(LINE))
  line:SetPoint("TOPLEFT", 0, -64)
  line:SetSize(W - 2 * PAD, 1)
  p.rows = {}
  for i = 1, HISTORY_ROWS do
    local r = CreateFrame("Button", nil, p)
    r:SetSize(W - 2 * PAD, 21)
    r:SetPoint("TOPLEFT", 0, -66 - (i - 1) * 22)
    r.hl = solid(r, 1, 1, 1, 0.06, "BACKGROUND")
    r.hl:SetAllPoints()
    r.hl:Hide()
    r.cells = {}
    for j, c in ipairs(COLS) do
      local fs = text(r, "GameFontHighlightSmall", c[4])
      fs:SetPoint("LEFT", c[2] + 6, 0)
      fs:SetWidth(c[3])
      r.cells[j] = fs
    end
    r:SetScript("OnEnter", function(self) self.hl:Show() end)
    r:SetScript("OnLeave", function(self) self.hl:Hide() end)
    r:SetScript("OnClick", function(self)
      state.viewIndex = self.index
      ns.ShowTab("run")
    end)
    p.rows[i] = r
  end
  p.prev = button(p, "< Newer", 70, 20)
  p.prev:SetPoint("BOTTOMLEFT", 0, 0)
  p.prev:SetScript("OnClick", function() state.historyPage = state.historyPage - 1; ns.Refresh() end)
  p.next = button(p, "Older >", 70, 20)
  p.next:SetPoint("BOTTOMRIGHT", 0, 0)
  p.next:SetScript("OnClick", function() state.historyPage = state.historyPage + 1; ns.Refresh() end)
  p.pageText = text(p, "GameFontDisableSmall", "CENTER")
  p.pageText:SetPoint("BOTTOM", 0, 4)
end

local function renderHistory(p, runs)
  local total = 0
  for _, r in ipairs(runs) do total = total + r.playSeconds end
  p.head:SetText("All runs")
  p.sub:SetText(#runs .. " runs  ·  " .. duration(total) .. " played  ·  click a run to open it")
  local pagesN = math.max(1, math.ceil(#runs / HISTORY_ROWS))
  state.historyPage = math.min(math.max(1, state.historyPage), pagesN)
  local first = #runs - (state.historyPage - 1) * HISTORY_ROWS -- newest first
  for i, row in ipairs(p.rows) do
    local idx = first - i + 1
    local r = runs[idx]
    if r then
      local lv = levelFrac(r.endLevel, r.endXP, r.endXPMax) - levelFrac(r.startLevel, r.startXP, r.startXPMax)
      local duels = r.duelsWon + r.duelsLost
      local c = row.cells
      c[1]:SetText((r.live and "|cff66bbff" or "") .. day(r.start) .. " " .. clock(r.start) .. (r.live and "|r" or ""))
      c[2]:SetText(duration(r.playSeconds))
      c[3]:SetText(r.startLevel == r.endLevel and (r.endLevel .. GREY .. string.format(" (+%.2f)", lv) .. "|r")
        or (r.startLevel .. " -> " .. r.endLevel))
      c[4]:SetText(comma(r.xpGained))
      c[5]:SetText(coins(r.endMoney - r.startMoney, true))
      c[6]:SetText(comma(r.kills))
      c[7]:SetText(duels > 0 and (r.duelsWon .. "W " .. r.duelsLost .. "L") or (DIM .. "-|r"))
      row.index = idx
      row:Show()
    else
      row:Hide()
    end
  end
  p.pageText:SetText("Page " .. state.historyPage .. " of " .. pagesN)
  setEnabled(p.prev, state.historyPage > 1)
  setEnabled(p.next, state.historyPage < pagesN)
end

---------------------------------------------------------------------------
-- Progress page
---------------------------------------------------------------------------

local BARS = 30

local function buildProgressPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  local gap = 8
  local tw = (W - 2 * PAD - 2 * gap) / 3
  p.tiles = {}
  for i = 1, 6 do
    local t = tile(p, tw, 62)
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    t:SetPoint("TOPLEFT", col * (tw + gap), -46 - row * (62 + gap))
    p.tiles[i] = t
  end

  local chart = CreateFrame("Frame", nil, p, "BackdropTemplate")
  backdrop(chart, PANEL)
  chart:SetPoint("TOPLEFT", 0, -190)
  chart:SetSize(W - 2 * PAD, 300)
  p.chartTitle = text(chart, "GameFontNormalSmall")
  p.chartTitle:SetPoint("TOPLEFT", 10, -8)
  p.chartMax = text(chart, "GameFontDisableSmall", "RIGHT")
  p.chartMax:SetPoint("TOPRIGHT", -10, -8)
  local plotW, plotH = W - 2 * PAD - 20, 240
  p.plotH = plotH
  local base = solid(chart, unpack(LINE))
  base:SetPoint("BOTTOMLEFT", 10, 26)
  base:SetSize(plotW, 1)
  p.bars = {}
  local slot = plotW / BARS
  for i = 1, BARS do
    local b = CreateFrame("Button", nil, chart)
    b:SetSize(slot, plotH)
    b:SetPoint("BOTTOMLEFT", 10 + (i - 1) * slot, 27)
    b.fill = solid(b, ACCENT[1], ACCENT[2], ACCENT[3], 1)
    b.fill:SetPoint("BOTTOMLEFT", 1, 0)
    b.fill:SetWidth(math.max(2, slot - 3))
    b.label = text(chart, "GameFontDisableSmall", "CENTER")
    b.label:SetPoint("TOP", b, "BOTTOM", 0, -4)
    b:SetScript("OnEnter", function(self)
      self.fill:SetAlpha(0.75)
      if self.tip then textTooltip(self, self.tip) end
    end)
    b:SetScript("OnLeave", function(self) self.fill:SetAlpha(1); GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self)
      if self.index then state.viewIndex = self.index; ns.ShowTab("run") end
    end)
    p.bars[i] = b
  end
end

local function renderProgress(p, runs)
  local c = ns.GetCharacter()
  p.head:SetText("Progress")
  if #runs == 0 then
    p.sub:SetText("No runs yet.")
    return
  end
  local first, last = runs[1], runs[#runs]
  local played, xp, kills, won, lost, quests, deaths = 0, 0, 0, 0, 0, 0, 0
  for _, r in ipairs(runs) do
    played, xp, kills = played + r.playSeconds, xp + r.xpGained, kills + r.kills
    won, lost, quests, deaths = won + r.duelsWon, lost + r.duelsLost, quests + r.quests, deaths + r.deaths
  end
  p.sub:SetText(((c and c.name) or "") .. "  ·  since " .. day(first.start) .. " " .. date("%Y", first.start))
  local t = p.tiles
  t[1]:Set("Level", first.startLevel .. " -> " .. last.endLevel,
    string.format("%.2f levels gained", levelFrac(last.endLevel, last.endXP, last.endXPMax) - levelFrac(first.startLevel, first.startXP, first.startXPMax)))
  t[2]:Set("Played", duration(played), #runs .. " runs, " .. duration(played / #runs) .. " average")
  t[3]:Set("XP gained", comma(xp), comma(xp / math.max(played / 3600, 1 / 60)) .. " per hour")
  t[4]:Set("Gold", coins(last.endMoney - first.startMoney, true), "now " .. coins(last.endMoney))
  t[5]:Set("Kills", comma(kills), quests .. " quests  ·  " .. deaths .. " deaths")
  t[6]:Set("Duels won", (won + lost) > 0 and (won .. " / " .. (won + lost)) or "0", lost .. " lost")

  -- XP per run, last BARS runs
  local from = math.max(1, #runs - BARS + 1)
  local maxXP = 1
  for i = from, #runs do maxXP = math.max(maxXP, runs[i].xpGained) end
  p.chartTitle:SetText("XP per run" .. (#runs > BARS and (" (last " .. BARS .. ")") or ""))
  p.chartMax:SetText("max " .. comma(maxXP))
  local labelEvery = math.ceil((#runs - from + 1) / 8)
  for i, b in ipairs(p.bars) do
    local idx = from + i - 1
    local r = runs[idx]
    if r then
      b.fill:SetHeight(math.max(1, r.xpGained / maxXP * (p.plotH - 4)))
      b.fill:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], r.live and 0.65 or 1)
      b.index = idx
      b.tip = {
        day(r.start) .. ", " .. clock(r.start) .. (r.live and "  (now)" or ""),
        comma(r.xpGained) .. " XP in " .. duration(r.playSeconds),
        "Level " .. r.startLevel .. " -> " .. r.endLevel .. "  ·  " .. r.kills .. " kills  ·  " .. r.quests .. " quests",
        "Click to open",
      }
      b.label:SetText(((i - 1) % labelEvery == 0) and date("%d/%m", r.start) or "")
      b:Show(); b.label:Show()
    else
      b:Hide(); b.label:Hide()
    end
  end
end

---------------------------------------------------------------------------
-- window
---------------------------------------------------------------------------

local function savePosition()
  local point, _, rel, x, y = frame:GetPoint()
  ForeverRunLogDB.settings.window = { point, rel, x, y }
end

local function build()
  local big = CreateFont("ForeverRunLogBig")
  big:SetFontObject(GameFontHighlightLarge)
  local path, _, flags = GameFontHighlightLarge:GetFont()
  if path then big:SetFont(path, 20, flags or "") end

  frame = CreateFrame("Frame", "ForeverRunLogFrame", UIParent, "BackdropTemplate")
  frame:SetSize(W, H)
  frame:SetFrameStrata("HIGH")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePosition() end)
  backdrop(frame, BG, { 0.25, 0.25, 0.28, 1 })
  local pos = ForeverRunLogDB.settings.window
  if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("CENTER") end
  frame:Hide()
  tinsert(UISpecialFrames, "ForeverRunLogFrame") -- Esc closes it

  local title = text(frame, "GameFontNormal")
  title:SetPoint("TOPLEFT", PAD, -12)
  title:SetText("Forever Run Log")
  frame.charText = text(frame, "GameFontDisableSmall")
  frame.charText:SetPoint("LEFT", title, "RIGHT", 10, -1)

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  local names = { { "run", "This run" }, { "history", "History" }, { "progress", "Progress" } }
  for i, n in ipairs(names) do
    local b = button(frame, n[2], 96, 22)
    b:SetPoint("TOPLEFT", PAD + (i - 1) * 100, -36)
    b:SetScript("OnClick", function()
      if n[1] == "run" then state.viewIndex = nil end
      ns.ShowTab(n[1])
    end)
    tabs[n[1]] = b
  end
  local sep = solid(frame, unpack(LINE))
  sep:SetPoint("TOPLEFT", PAD, -64)
  sep:SetSize(W - 2 * PAD, 1)

  for _, key in ipairs({ "run", "history", "progress" }) do
    local p = CreateFrame("Frame", nil, frame)
    p:SetPoint("TOPLEFT", PAD, -74)
    p:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    p:Hide()
    pages[key] = p
  end
  buildRunPage(pages.run)
  buildHistoryPage(pages.history)
  buildProgressPage(pages.progress)

  -- keep the live run ticking while the window is open
  local elapsed = 0
  frame:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed >= 1 then
      elapsed = 0
      if state.tab == "run" and not state.viewIndex then ns.Refresh() end
    end
  end)
end

function ns.Refresh()
  if not frame or not frame:IsShown() then return end
  local c = ns.GetCharacter()
  frame.charText:SetText(c and ((c.name or "") .. (c.class and ("  ·  " .. c.class) or "")) or "")
  for key, b in pairs(tabs) do
    local on = key == state.tab
    b:SetBackdropColor(on and 0.16 or PANEL[1], on and 0.24 or PANEL[2], on and 0.34 or PANEL[3], 1)
  end
  if state.tab == "run" then
    if state.viewIndex then
      local runs = ns.GetRuns()
      local r = runs[state.viewIndex]
      renderRun(pages.run, r, r and not r.live)
    else
      local runs = ns.GetRuns(true)
      renderRun(pages.run, runs[#runs], false)
    end
  elseif state.tab == "history" then
    renderHistory(pages.history, ns.GetRuns())
  else
    renderProgress(pages.progress, ns.GetRuns())
  end
end

function ns.ShowTab(key)
  if not frame then build() end
  state.tab = key
  for k, p in pairs(pages) do p:SetShown(k == key) end
  frame:Show()
  ns.Refresh()
end

function ns.Toggle()
  if frame and frame:IsShown() then frame:Hide() else ns.ShowTab(state.tab or "run") end
end

-- addon compartment (the addons button by the minimap) calls this
function ForeverRunLog_OnAddonCompartmentClick() ns.Toggle() end

local pending = false
ns.OnChange(function()
  if pending or not frame or not frame:IsShown() then return end
  pending = true
  C_Timer.After(0.25, function() pending = false; ns.Refresh() end)
end)

---------------------------------------------------------------------------
-- minimap button
---------------------------------------------------------------------------

local mini

local function placeMini()
  local angle = math.rad(ForeverRunLogDB.settings.minimapAngle or 205)
  local r = (Minimap:GetWidth() / 2) + 6
  mini:ClearAllPoints()
  mini:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function buildMini()
  if mini or not Minimap then return end
  mini = CreateFrame("Button", "ForeverRunLogMinimapButton", Minimap)
  mini:SetSize(31, 31)
  mini:SetFrameStrata("MEDIUM")
  mini:SetFrameLevel(8)
  mini:RegisterForClicks("AnyUp")
  mini:RegisterForDrag("LeftButton")
  local icon = mini:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER")
  local border = mini:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  mini:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  mini:SetScript("OnClick", function() ns.Toggle() end)
  mini:SetScript("OnEnter", function(self)
    local runs = ns.GetRuns(true)
    local r = runs[#runs]
    local lines = { "Forever Run Log" }
    if r then
      lines[#lines + 1] = duration(r.playSeconds) .. " this run  ·  " .. comma(r.xpGained) .. " XP  ·  " .. r.kills .. " kills"
    end
    lines[#lines + 1] = "Click to open, drag to move"
    textTooltip(self, lines)
  end)
  mini:SetScript("OnLeave", function() GameTooltip:Hide() end)
  mini:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      ForeverRunLogDB.settings.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
      placeMini()
    end)
  end)
  mini:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  placeMini()
  mini:SetShown(not ForeverRunLogDB.settings.hideMinimap)
end

function ns.OnLoaded()
  buildMini()
end

---------------------------------------------------------------------------
-- slash command
---------------------------------------------------------------------------

SLASH_FOREVERRUNLOG1 = "/runlog"
SlashCmdList.FOREVERRUNLOG = function(arg)
  arg = (arg or ""):lower():match("^%s*(.-)%s*$")
  if arg == "new" then
    ns.NewRun()
    print("|cff66bbffRunLog|r: started a new run.")
  elseif arg == "minimap" then
    local s = ForeverRunLogDB.settings
    s.hideMinimap = not s.hideMinimap
    if mini then mini:SetShown(not s.hideMinimap) end
    print("|cff66bbffRunLog|r: minimap button " .. (s.hideMinimap and "hidden" or "shown") .. ".")
  elseif arg == "help" then
    print("|cff66bbffRunLog|r: /runlog opens the window, /runlog new starts a new run, /runlog minimap shows/hides the button.")
  else
    ns.Toggle()
  end
end
