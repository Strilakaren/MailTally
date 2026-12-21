-- MailTally: UI.lua
-- The main window (three tabs + search), minimap button, mailbox button,
-- extra line in item tooltips, and slash commands.

local ADDON, ns = ...

local DAY   = ns.DAY
local ROW_H = 20
local ICON_MONEY = "Interface\\Icons\\INV_Misc_Coin_01"
local ICON_MAIL  = "Interface\\Icons\\INV_Letter_15"
local ICON_VALUE = "Interface\\Icons\\INV_Misc_Coin_02"

local frame, content, rows = nil, nil, {}
local tab, filter = "items", ""

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------
local GOLD   = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

-- Full money with coin icons, leaving out zero parts: "1g 15s 80c".
local function Money(c)
  c = math.floor((c or 0) + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local parts = {}
  if g > 0 then table.insert(parts, g .. GOLD) end
  if s > 0 then table.insert(parts, s .. SILVER) end
  if k > 0 or #parts == 0 then table.insert(parts, k .. COPPER) end
  return table.concat(parts, " ")
end

local function Ago(t)
  if not t then return "|cffff6060never|r" end
  local d = time() - t
  if d < 60 then return "just now" end
  if d < 3600 then return math.floor(d / 60) .. " min ago" end
  if d < DAY then return math.floor(d / 3600) .. " h ago" end
  return math.floor(d / DAY) .. " d ago"
end

-- Red X after the time = the letter is deleted (not returned) when it expires.
local DELETE_MARK = " |TInterface\\Buttons\\UI-GroupLoot-Pass-Up:12:12|t"

local function TimeLeft(exp, deletes)
  local d = (exp or 0) - time()
  local s
  if d <= 0 then s = "|cffff4040expired?|r"
  elseif d < DAY then s = "|cffff8000< 1 d|r"
  elseif d < 3 * DAY then s = "|cffffd000" .. math.floor(d / DAY) .. " d|r"
  else s = "|cffb0b0b0" .. math.floor(d / DAY) .. " d|r" end
  if deletes then s = s .. DELETE_MARK end
  return s
end

-- Character name in class color; full = with surname if MailTally has seen it.
local function ClassName(c, full)
  local name = (full and c.fullName) or c.name or "?"
  local col = c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]
  if not col then return name end
  return string.format("|cff%02x%02x%02x%s|r",
    math.floor(col.r * 255), math.floor(col.g * 255), math.floor(col.b * 255), name)
end

-- Compact money for the right-hand column, e.g. "12g 30s".
local function ShortMoney(c)
  c = math.floor(c + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  if g >= 100 then return g .. GOLD end
  if g > 0 then return g .. GOLD .. " " .. s .. SILVER end
  if s > 0 then return s .. SILVER .. " " .. k .. COPPER end
  return k .. COPPER
end

---------------------------------------------------------------------------
-- Prices: vendor price from the game, auction price from Auctionator or
-- TradeSkillMaster if one of them is installed (both are optional).
---------------------------------------------------------------------------
local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function VendorPrice(id)
  if not id or not GetInfo then return nil end
  local p = select(11, GetInfo(id))
  if p and p > 0 then return p end
end

local function AuctionPrice(id, link)
  if not id then return nil end
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if api and api.GetAuctionPriceByItemID then
    local ok, p = pcall(api.GetAuctionPriceByItemID, ADDON, id)
    if ok and p and p > 0 then return p, "Auctionator" end
  end
  if TSM_API and TSM_API.GetCustomPriceValue and TSM_API.ToItemString then
    local ok, s = pcall(TSM_API.ToItemString, link or ("item:" .. id))
    if ok and s then
      local ok2, p = pcall(TSM_API.GetCustomPriceValue, "DBMarket", s)
      if ok2 and p and p > 0 then return p, "TSM" end
    end
  end
end

-- Best unit price (auction first, then vendor) plus tooltip lines.
local function PriceInfo(id, link, count)
  local lines = {}
  local ah, src = AuctionPrice(id, link)
  local vendor = VendorPrice(id)
  if ah then
    table.insert(lines, string.format("Auction (%s): %s each, %s total", src, Money(ah), Money(ah * count)))
  end
  if vendor then
    table.insert(lines, string.format("Vendor: %s each, %s total", Money(vendor), Money(vendor * count)))
  end
  return ah or vendor, lines
end

---------------------------------------------------------------------------
-- Item type filter. Uses the game's item class / subclass IDs:
--   0 = Consumable, 2 = Weapon, 4 = Armor, 9 = Recipe,
--   7 = Trade goods (5 Cloth, 6 Leather, 7 Metal & stone, 8 Cooking,
--       9 Herb, 10 Elemental, 12 Enchanting).
---------------------------------------------------------------------------
local TRADE_SUBS = { [5] = true, [6] = true, [7] = true, [8] = true, [9] = true, [10] = true, [12] = true }

local CATEGORIES = {
  { key = "all",     label = "All types" },
  { key = "cloth",   label = "Cloth",             test = function(c, s) return c == 7 and s == 5 end },
  { key = "leather", label = "Leather & skins",   test = function(c, s) return c == 7 and s == 6 end },
  { key = "mining",  label = "Metal & stone",     test = function(c, s) return c == 7 and s == 7 end },
  { key = "herb",    label = "Herbs",             test = function(c, s) return c == 7 and s == 9 end },
  { key = "cooking", label = "Cooking",           test = function(c, s) return c == 7 and s == 8 end },
  { key = "element", label = "Elemental",         test = function(c, s) return c == 7 and s == 10 end },
  { key = "enchant", label = "Enchanting",        test = function(c, s) return c == 7 and s == 12 end },
  { key = "trade",   label = "Other trade goods", test = function(c, s) return c == 7 and not TRADE_SUBS[s] end },
  { key = "consume", label = "Consumables",       test = function(c) return c == 0 end },
  { key = "gear",    label = "Weapons & armor",   test = function(c) return c == 2 or c == 4 end },
  { key = "recipe",  label = "Recipes",           test = function(c) return c == 9 end },
  { key = "other",   label = "Other",
    test = function(c) return c ~= 0 and c ~= 2 and c ~= 4 and c ~= 7 and c ~= 9 end },
}

local GetInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local classCache = {}

-- Item class and subclass for an item ID (cached; works without item cache).
local function ItemClass(id)
  if not id or not GetInstant then return nil end
  local cached = classCache[id]
  if cached then return cached[1], cached[2] end
  local _, _, _, _, _, classID, subClassID = GetInstant(id)
  classCache[id] = { classID, subClassID }
  return classID, subClassID
end

local function CurrentCategory()
  local key = MailTallyDB.ui.category or "all"
  for _, cat in ipairs(CATEGORIES) do
    if cat.key == key then return cat end
  end
  return CATEGORIES[1]
end

-- True if the item passes the chosen type filter.
local function TypeOK(id)
  local cat = CurrentCategory()
  if not cat.test then return true end
  return cat.test(ItemClass(id)) and true or false
end

-- Character shown on the By character tab: a character key, or nil for all.
-- A character that was deleted from MailTally counts as "all".
local function CurrentCharFilter()
  local key = MailTallyDB.ui.charFilter
  if key and MailTallyDB.chars[key] then return key end
  return nil
end

local function CharFilterLabel()
  local key = CurrentCharFilter()
  if not key then return "Char: All" end
  local c = MailTallyDB.chars[key]
  return "Char: |cffffffff" .. (c.name or key) .. "|r"
end

-- Gold is only shown when no type filter is chosen.
local function ShowGold()
  return CurrentCategory().key == "all"
end

-- Choices for the expiry warning (days ahead; 0 = off).
local function WarnLabel(d)
  if d <= 0 then return "off" end
  return d == 1 and "1 day" or (d .. " days")
end

---------------------------------------------------------------------------
-- Small popup menu (used by the Type button)
---------------------------------------------------------------------------
local menu
local function HideMenu()
  if menu then menu:Hide() end
end

-- options: { { key = ..., label = "..." }, ... }; current: selected key.
-- An option with header = true is a grey section title.
local function ShowMenu(anchor, options, current, onSelect)
  if not menu then
    menu = CreateFrame("Frame", "MailTallyMenu", UIParent,
      BackdropTemplateMixin and "BackdropTemplate" or nil)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    if menu.SetBackdrop then
      menu:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
      })
      menu:SetBackdropColor(0, 0, 0, 0.95)
    end
    menu.buttons = {}
    tinsert(UISpecialFrames, "MailTallyMenu") -- Esc closes the menu
  end
  -- Clicking the same button again closes the menu.
  if menu:IsShown() and menu.anchor == anchor then menu:Hide(); return end

  for i, o in ipairs(options) do
    local b = menu.buttons[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b:SetHeight(18)
      b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * 18)
      b:SetPoint("RIGHT", -6, 0)
      b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      b.text:SetPoint("LEFT", 4, 0)
      local hl = b:CreateTexture(nil, "HIGHLIGHT")
      hl:SetAllPoints()
      hl:SetColorTexture(1, 1, 1, 0.15)
      menu.buttons[i] = b
    end
    if o.header then
      b.text:SetText("|cff909090" .. o.label .. "|r")   -- section title, not clickable
    elseif o.key == current then
      b.text:SetText("|cffffd100» " .. o.label .. "|r")
    else
      b.text:SetText("   " .. o.label)
    end
    b:EnableMouse(not o.header)
    b:SetScript("OnClick", function() menu:Hide(); onSelect(o.key) end)
    b:Show()
  end
  for i = #options + 1, #menu.buttons do menu.buttons[i]:Hide() end

  menu:SetSize(math.max(170, anchor:GetWidth()), #options * 18 + 12)
  menu:ClearAllPoints()
  menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
  menu.anchor = anchor
  menu:Show()
end

-- True if the search text is empty or found in any of the given values.
local function Match(...)
  if filter == "" then return true end
  for i = 1, select("#", ...) do
    local s = select(i, ...)
    if s and tostring(s):lower():find(filter, 1, true) then return true end
  end
  return false
end

---------------------------------------------------------------------------
-- Build the rows for each tab
---------------------------------------------------------------------------
-- Sum all items across all characters: one entry per item type.
local function Aggregate()
  local agg, order, gold = {}, {}, 0
  for _, c in ipairs(ns.SortedChars()) do
    for _, m in ipairs(ns.AllMails(c)) do
      if ShowGold() then gold = gold + (m.money or 0) end
      for _, it in ipairs(m.items or {}) do
        if TypeOK(it.id) then
          local k = it.id or it.name
          local a = agg[k]
          if not a then
            a = { name = it.name, link = it.link, id = it.id, icon = it.icon, count = 0, per = {}, perOrder = {} }
            agg[k] = a
            table.insert(order, a)
          end
          a.count = a.count + (it.count or 1)
          if not a.per[c.name] then table.insert(a.perOrder, c) end
          a.per[c.name] = (a.per[c.name] or 0) + (it.count or 1)
        end
      end
    end
  end
  table.sort(order, function(x, y) return (x.name or "") < (y.name or "") end)
  return order, gold
end

-- One display row for an item entry { name, link, id, icon, count }.
-- Adds price lines to the tooltip and the total value to the right column.
-- Returns the row and its estimated total value in copper.
local function ItemRow(a, text, rightExtra, extra)
  extra = extra or {}
  local unit, priceLines = PriceInfo(a.id, a.link, a.count)
  if #priceLines > 0 then
    if #extra > 0 then table.insert(extra, " ") end
    for _, l in ipairs(priceLines) do table.insert(extra, l) end
  end
  local right = "×" .. a.count
  if unit then right = right .. "   |cffffffff" .. ShortMoney(unit * a.count) .. "|r" end
  if rightExtra then right = right .. "   " .. rightExtra end
  return {
    icon = a.icon, link = a.link, id = a.id, extra = extra, text = text, right = right,
  }, unit and unit * a.count or 0
end

-- Mark a row so it gets a "Take" button while this character's mailbox is open.
local function MarkTake(row, a)
  row.takeKey = a.id or a.name
  row.takeName = a.name
  return row
end

-- Warning lines on top when letters with items/gold expire soon. Split in
-- two, because what happens on expiry differs:
--   red    = already returned once, or cannot be returned: it is DELETED
--   orange = other mail: it is sent BACK to the sender (nothing is lost)
local function AddWarning(lines)
  local days = ns.WarnDays()
  if days <= 0 or filter ~= "" then return end
  local soon = ns.ExpiringSoon(days)
  if #soon == 0 then return end

  local del, firstDel, ret, firstRet = 0, nil, 0, nil
  local delExtra = { "|cffff4040Will be DELETED when they expire:|r" }
  local retExtra = { "|cffff9060Will be sent back to the sender:|r" }
  for _, s in ipairs(soon) do
    if s.del > 0 then
      del = del + s.del
      if not firstDel or s.firstDel < firstDel then firstDel = s.firstDel end
      table.insert(delExtra, ClassName(s.char) .. ": " .. s.del .. " letter(s), first in " .. TimeLeft(s.firstDel))
    end
    if s.ret > 0 then
      ret = ret + s.ret
      if not firstRet or s.firstRet < firstRet then firstRet = s.firstRet end
      table.insert(retExtra, ClassName(s.char) .. ": " .. s.ret .. " letter(s), first in " .. TimeLeft(s.firstRet))
    end
  end

  if del > 0 then
    table.insert(delExtra, " ")
    table.insert(delExtra, "They were already returned once, or cannot be returned (auction mail).")
    table.insert(delExtra, "Take the items out before they expire, or they are lost.")
    table.insert(delExtra, "Returned letters can be resent for a new 30 days: open one at the")
    table.insert(delExtra, "mailbox and click Resend.")
    table.insert(lines, {
      icon = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew",
      text = string.format("|cffff4040%d letter(s) will be DELETED within %d days|r", del, days),
      right = "first: " .. TimeLeft(firstDel), extra = delExtra,
    })
  end
  if ret > 0 then
    table.insert(retExtra, " ")
    table.insert(retExtra, "Nothing is lost: the items go back to whoever sent them.")
    table.insert(lines, {
      icon = ICON_MAIL,
      text = string.format("|cffff9060%d letter(s) will be returned within %d days|r", ret, days),
      right = "first: " .. TimeLeft(firstRet), extra = retExtra,
    })
  end
end

-- One line per character whose mailbox holds more letters than the game shows.
-- Also shown while searching, since the totals are incomplete then too.
-- only: character key to limit it to (nil = all characters).
local function AddFullMailbox(lines, only)
  for _, c in ipairs(ns.SortedChars()) do
    local hidden = ns.HiddenLetters(c)
    if hidden > 0 and (not only or c.key == only) then
      table.insert(lines, {
        icon = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew",
        text = "|cffff8000Mailbox full:|r " .. ClassName(c),
        right = string.format("|cffff8000%d letter(s) not shown|r", hidden),
        extra = {
          "|cffff8000Mailbox full|r",
          string.format("%s's mailbox: the game shows %d of %d letters.", ClassName(c), c.mailCount or 0, c.mailTotal or 0),
          string.format("The other %d wait until there is room, so more items may", hidden),
          "appear as you empty letters.",
          " ",
          "MailTally cannot see what is in them: they are missing from the",
          "totals, and you get no expiry warning for them.",
        },
      })
    end
  end
end

local function BuildItems(lines)
  local me = ns.MyKey()
  local order, gold = Aggregate()
  local itemRows, value = {}, 0
  for _, a in ipairs(order) do
    local who, extra, mine = {}, { "|cffffd100In the mail of:|r" }, false
    for _, c in ipairs(a.perOrder) do
      table.insert(who, c.name .. " " .. a.per[c.name])
      table.insert(extra, ClassName(c) .. ": " .. a.per[c.name])
      if c.key == me then mine = true end
    end
    local whoText = table.concat(who, ", ")
    if Match(a.name, whoText) then
      local row, v = ItemRow(a, (a.link or a.name) .. "  |cff909090" .. whoText .. "|r", nil, extra)
      if mine then MarkTake(row, a) end
      table.insert(itemRows, row)
      value = value + v
    end
  end

  AddWarning(lines)
  AddFullMailbox(lines)
  if gold > 0 and filter == "" then
    table.insert(lines, { icon = ICON_MONEY, text = "Gold in mail (all characters)", right = Money(gold),
                          takeGold = true })
  end
  if value > 0 then
    table.insert(lines, {
      icon = ICON_VALUE, right = Money(value),
      text = filter == "" and "Estimated value of items" or "Estimated value of matches",
    })
  end
  for _, r in ipairs(itemRows) do table.insert(lines, r) end
  if #itemRows == 0 and gold == 0 then
    table.insert(lines, { header = true, text = (filter == "" and ShowGold()) and
      "Nothing recorded yet. Open a mailbox to get started." or "No matches." })
  end
end

local function MailTag(m)
  if m.pending then return "|cff66ccff(in transit)|r " end
  if m.returned then return "|cffff9060(returned)|r " end
  return ""
end

-- Ungrouped: one row per attachment slot in each letter.
local function CharRowsDetailed(c, sub)
  local isMe = c.key == ns.MyKey()
  for _, m in ipairs(ns.AllMails(c)) do
    local tag = MailTag(m)
    local from = "from " .. (m.sender or "?")
    for _, it in ipairs(m.items or {}) do
      if Match(it.name, m.sender, c.name) and TypeOK(it.id) then
        local extra = { from }
        if m.subject and m.subject ~= "" then table.insert(extra, "Subject: " .. m.subject) end
        local a = { name = it.name, link = it.link, id = it.id, icon = it.icon, count = it.count or 1 }
        local row = ItemRow(a,
          tag .. (it.link or it.name) .. "  |cff909090" .. from .. "|r",
          TimeLeft(m.expires, ns.Deletes(m)), extra)
        if isMe and not m.pending then MarkTake(row, a) end
        if isMe and m.returned and not m.pending then row.resend = m end
        table.insert(sub, row)
      end
    end
    if (m.money or 0) > 0 and ShowGold() and Match("gold", m.sender, c.name) then
      table.insert(sub, {
        icon = ICON_MONEY,
        text = tag .. "Gold  |cff909090" .. from .. "|r",
        right = Money(m.money) .. "   " .. TimeLeft(m.expires, ns.Deletes(m)),
        takeGold = isMe and not m.pending,
        resend = (isMe and m.returned and not m.pending) and m or nil,
      })
    end
  end
end

-- Grouped: one row per item type with the total count, how many letters it
-- is spread over, and the earliest expiry among those letters.
local function CharRowsGrouped(c, sub)
  local agg, order = {}, {}
  local gold, goldExpires = 0, nil
  for _, m in ipairs(ns.AllMails(c)) do
    for _, it in ipairs(m.items or {}) do
      if Match(it.name, m.sender, c.name) and TypeOK(it.id) then
        local k = it.id or it.name
        local a = agg[k]
        if not a then
          a = { name = it.name, link = it.link, id = it.id, icon = it.icon, count = 0,
                letters = 0, expires = m.expires, expDeletes = ns.Deletes(m),
                senders = {}, senderOrder = {} }
          agg[k] = a
          table.insert(order, a)
        end
        a.count = a.count + (it.count or 1)
        if a.lastMail ~= m then a.letters = a.letters + 1; a.lastMail = m end
        -- Keep the earliest expiry and whether that letter gets deleted.
        if (m.expires or 0) < (a.expires or 0) then
          a.expires = m.expires
          a.expDeletes = ns.Deletes(m)
        end
        local s = m.sender or "?"
        if not a.senders[s] then a.senders[s] = 0; table.insert(a.senderOrder, s) end
        a.senders[s] = a.senders[s] + (it.count or 1)
        a.pending = a.pending or m.pending
        a.returned = a.returned or m.returned
      end
    end
    if (m.money or 0) > 0 and ShowGold() and Match("gold", m.sender, c.name) then
      gold = gold + m.money
      if not goldExpires or m.expires < goldExpires then goldExpires = m.expires end
    end
  end
  table.sort(order, function(x, y) return (x.name or "") < (y.name or "") end)

  for _, a in ipairs(order) do
    a.lastMail = nil
    local extra = { "|cffffd100From:|r" }
    for _, s in ipairs(a.senderOrder) do table.insert(extra, s .. ": " .. a.senders[s]) end
    local where = a.letters > 1 and ("in " .. a.letters .. " letters") or ("from " .. a.senderOrder[1])
    local tag = MailTag(a)
    local row = ItemRow(a,
      tag .. (a.link or a.name) .. "  |cff909090" .. where .. "|r",
      TimeLeft(a.expires, a.expDeletes), extra)
    if c.key == ns.MyKey() and not a.pending then MarkTake(row, a) end
    table.insert(sub, row)
  end
  if gold > 0 then
    table.insert(sub, { icon = ICON_MONEY, text = "Gold", right = Money(gold) .. "   " .. TimeLeft(goldExpires),
                        takeGold = c.key == ns.MyKey() })
  end
end

local function BuildChars(lines)
  AddWarning(lines)
  AddFullMailbox(lines, CurrentCharFilter())
  -- While searching or filtering by type: totals across all characters on top
  -- (not when only one character is shown).
  if (filter ~= "" or not ShowGold()) and not CurrentCharFilter() then
    local first = true
    for _, a in ipairs((Aggregate())) do
      if Match(a.name) then
        if first then
          table.insert(lines, { header = true, text = "Total – all characters" })
          first = false
        end
        table.insert(lines, (ItemRow(a, a.link or a.name)))
      end
    end
  end

  local grouped = not MailTallyDB.ui.ungrouped
  local only = CurrentCharFilter()
  for _, c in ipairs(ns.SortedChars()) do
    if not only or c.key == only then
      local sub = {}
      if grouped then CharRowsGrouped(c, sub) else CharRowsDetailed(c, sub) end

      if #sub > 0 or (Match(c.name) and ShowGold()) or only then
        local info
        if c.lastScan then
          info = (c.mailCount or 0) .. " letters · checked " .. Ago(c.lastScan)
          local hidden = ns.HiddenLetters(c)
          if hidden > 0 then
            info = "|cffff8000Full: " .. hidden .. " not shown|r · " .. info
          end
        else
          info = "|cffff6060not checked yet|r"
        end
        local realm = (c.realm and c.realm ~= "") and (" |cff909090– " .. c.realm .. "|r") or ""
        table.insert(lines, { header = true, text = ClassName(c) .. realm, right = info })
        for _, l in ipairs(sub) do table.insert(lines, l) end
        if #sub == 0 then
          table.insert(lines, { text = filter == "" and ShowGold() and "|cff909090  (empty mailbox)|r"
                                      or "|cff909090  No matches.|r" })
        end
      end
    end
  end
end

local function BuildLog(lines)
  local log = MailTallyDB.log
  for i = #log, 1, -1 do
    local e = log[i]
    local what = e.money and Money(e.money) or ((e.link or e.name or "?") .. " ×" .. (e.count or 1))
    local text
    if e.kind == "out" then
      text = "|cffff9060Sent|r " .. what .. " → " .. (e.to or "?")
    elseif e.kind == "sale" then
      text = "|cffffd100Sold|r " .. (e.name or "?") .. " ×" .. (e.count or 1) .. ": " .. Money(e.money)
        .. " |cff909090(" .. (e.to or "?") .. ")|r"
    else
      text = "|cff60ff60Taken|r " .. what .. " from " .. (e.from or "?") .. " (" .. (e.to or "?") .. ")"
    end
    local typeOK
    if e.money then typeOK = ShowGold() else typeOK = TypeOK(e.id) end
    if typeOK and Match(e.name, e.from, e.to, e.money and "gold") then
      table.insert(lines, {
        icon = e.money and ICON_MONEY or e.icon, link = e.link, id = e.id,
        text = text, right = "|cffb0b0b0" .. date("%d.%m %H:%M", e.t) .. "|r",
      })
    end
  end
  if #lines == 0 then
    table.insert(lines, { header = true, text = filter == "" and "The log is empty." or "No matches." })
  end
end

-- Sales tab: gold collected from auctions you sold. A sale is recorded when
-- you take its gold out of the mailbox (by hand, Take or Collect gold).
local function BuildSales(lines)
  local now = time()
  local t = date("*t", now)
  local today = time({ year = t.year, month = t.month, day = t.day, hour = 0, min = 0, sec = 0 })
  local periods = {
    { label = "Today",        from = today },
    { label = "Last 7 days",  from = now - 7 * DAY },
    { label = "Last 30 days", from = now - 30 * DAY },
    { label = "All recorded", from = 0 },
  }
  local sums = { 0, 0, 0, 0 }
  local byItem, order = {}, {}
  for _, e in ipairs(MailTallyDB.log) do
    if e.kind == "sale" and e.money then
      for p, period in ipairs(periods) do
        if e.t >= period.from then sums[p] = sums[p] + e.money end
      end
      if e.t >= now - 30 * DAY and Match(e.name, e.to) then
        local k = e.name or "?"
        local s = byItem[k]
        if not s then
          s = { name = k, count = 0, money = 0, sales = 0 }
          byItem[k] = s
          table.insert(order, s)
        end
        -- Sales logged by an earlier version could have count 0: count as 1.
        s.count = s.count + math.max(1, e.count or 1)
        s.money = s.money + e.money
        s.sales = s.sales + 1
      end
    end
  end

  table.insert(lines, { header = true, text = "Auction income" })
  for p, period in ipairs(periods) do
    table.insert(lines, { icon = ICON_MONEY, text = period.label, right = Money(sums[p]) })
  end

  table.sort(order, function(a, b) return a.money > b.money end)
  table.insert(lines, { header = true, text = "Sold items – last 30 days", right = "by income" })
  for _, s in ipairs(order) do
    local icon = GetInfo and select(10, GetInfo(s.name))
    table.insert(lines, {
      icon = icon or ICON_VALUE,
      text = s.name .. "  |cff909090" .. s.sales .. " sale(s)|r",
      right = "×" .. s.count .. "   " .. Money(s.money),
      extra = { "Average per item: " .. Money(s.money / math.max(1, s.count)) },
    })
  end
  if #order == 0 then
    table.insert(lines, { text = "|cff909090  No sales recorded yet. Sales are recorded when you take|r" })
    table.insert(lines, { text = "|cff909090  the gold from \"Auction successful\" mail.|r" })
  end
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function RowEnter(self)
  local d = self.data
  if not d or (not d.link and not d.id and not d.extra) then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if d.link then
    GameTooltip:SetHyperlink(d.link)
  elseif d.id then
    GameTooltip:SetItemByID(d.id)
  end
  if d.extra then
    GameTooltip:AddLine(" ")
    for _, l in ipairs(d.extra) do GameTooltip:AddLine(l, 1, 1, 1) end
  end
  GameTooltip:Show()
end

-- Rows are created on demand and reused between refreshes.
-- "Take how many?" dialog for right-click on a Take button.
local function PopupEditBox(popup)
  return popup.editBox or popup.EditBox or (popup.GetEditBox and popup:GetEditBox())
end

local function AcceptTakeAmount(popup, data)
  local box = PopupEditBox(popup)
  local n = box and tonumber(box:GetText())
  if data and n and n >= 1 then ns.TakeAmount(data.key, data.name, n) end
end

StaticPopupDialogs["MAILTALLY_TAKE_AMOUNT"] = {
  text = "Take how many %s?\n|cff999999Stacks can't be split: you may get a few more.|r",
  button1 = ACCEPT or "Accept",
  button2 = CANCEL or "Cancel",
  hasEditBox = true,
  maxLetters = 6,
  OnShow = function(self)
    local box = PopupEditBox(self)
    if box then
      box:SetNumeric(true)
      box:SetText("")
      box:SetFocus()
    end
  end,
  OnAccept = AcceptTakeAmount,
  EditBoxOnEnterPressed = function(self, data)
    local popup = self:GetParent()
    AcceptTakeAmount(popup, data or popup.data)
    popup:Hide()
  end,
  EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
  preferredIndex = 3,
}

local function AskTakeAmount(key, name)
  StaticPopup_Show("MAILTALLY_TAKE_AMOUNT", name or "?", nil, { key = key, name = name })
end

---------------------------------------------------------------------------
-- "Send to..." dialog: amount + recipient, from a row's right-click menu
---------------------------------------------------------------------------
local sendDialog

local function MakeBox(parent, width, numeric)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(width, 20)
  e:SetAutoFocus(false)
  if numeric then e:SetNumeric(true); e:SetMaxLetters(6) else e:SetMaxLetters(48) end
  e:SetScript("OnEscapePressed", function() parent:Hide() end)
  return e
end

-- Choices for the Pick button, in sections. Each name appears once.
local RECENT_MAX, FRIENDS_MAX = 8, 15

local function RecipientOptions()
  local options, seen = {}, {}
  local myName = (UnitName("player") or ""):lower()
  local function add(section, name, label)
    if not name or name == "" then return end
    local k = name:lower()
    if seen[k] or k == myName or k:match("^(%S+)") == myName then return end
    seen[k] = true
    if not section.added then
      table.insert(options, { header = true, label = section.title })
      section.added = true
    end
    table.insert(options, { key = name, label = label or name })
  end

  -- Your other characters, with surname when MailTally has seen it.
  local alts = { title = "Your characters" }
  for _, c in ipairs(ns.SortedChars()) do
    if c.key ~= ns.MyKey() then add(alts, c.fullName or c.name, ClassName(c, true)) end
    seen[(c.name or ""):lower()] = true   -- don't list an alt again by first name
  end

  -- People you sent mail to, newest first (from the log).
  local recent, n = { title = "Recently mailed" }, 0
  local log = MailTallyDB.log
  for i = #log, 1, -1 do
    local e = log[i]
    if e.kind == "out" and e.to and not seen[e.to:lower()] then
      add(recent, e.to)
      n = n + 1
      if n >= RECENT_MAX then break end
    end
  end

  -- Friends list.
  local friends, fl = { title = "Friends" }, C_FriendList
  if fl and fl.GetNumFriends and fl.GetFriendInfoByIndex then
    for i = 1, math.min(fl.GetNumFriends() or 0, FRIENDS_MAX) do
      local info = fl.GetFriendInfoByIndex(i)
      if info and info.name then add(friends, info.name) end
    end
  end

  if #options == 0 then
    table.insert(options, { header = true, label = "Nobody yet – type a name" })
  end
  return options
end

-- Names for autocomplete in the To field, best guesses first: your alts,
-- everyone you mailed (newest first), friends, then your guild.
local function CompletionNames()
  local list, seen = {}, {}
  local function add(name)
    if name and name ~= "" and not seen[name:lower()] then
      seen[name:lower()] = true
      table.insert(list, name)
    end
  end
  local me = ns.MyKey()
  for _, c in ipairs(ns.SortedChars()) do
    if c.key ~= me then add(c.fullName or c.name) end
  end
  local log = MailTallyDB.log
  for i = #log, 1, -1 do
    if log[i].kind == "out" then add(log[i].to) end
  end
  local fl = C_FriendList
  if fl and fl.GetNumFriends and fl.GetFriendInfoByIndex then
    for i = 1, (fl.GetNumFriends() or 0) do
      local info = fl.GetFriendInfoByIndex(i)
      if info then add(info.name) end
    end
  end
  if IsInGuild and IsInGuild() and GetNumGuildMembers and GetGuildRosterInfo then
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    for i = 1, (GetNumGuildMembers() or 0) do
      local name = GetGuildRosterInfo(i)
      -- Same realm: drop the "-Realm" part, like the game's own mail does.
      if name and realm then name = name:gsub("%-" .. realm:gsub("%p", "%%%0") .. "$", "") end
      add(name)
    end
  end
  return list
end

-- As you type in an edit box, fill in the rest of the first matching name
-- (highlighted, so typing on replaces it; Enter or Tab accepts it).
local function AttachAutoComplete(box, getNames)
  local typedLen = 0
  box:SetScript("OnTextChanged", function(self, userInput)
    if not userInput then return end
    local text = self:GetText() or ""
    local grew = #text > typedLen
    typedLen = #text
    if not grew or text == "" then return end
    local low = text:lower()
    for _, name in ipairs(getNames()) do
      if #name > #text and name:sub(1, #text):lower() == low then
        self:SetText(text .. name:sub(#text + 1))
        self:HighlightText(#text, #name)
        self:SetCursorPosition(#text)
        return
      end
    end
  end)
  box:HookScript("OnEditFocusGained", function(self) typedLen = #(self:GetText() or "") end)
end

local function CreateSendDialog()
  local f = CreateFrame("Frame", "MailTallySendDialog", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(300, 160)
  f:SetPoint("CENTER", 0, 120)
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  tinsert(UISpecialFrames, "MailTallySendDialog")

  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.title:SetPoint("TOP", 0, -5)
  f.title:SetWidth(260)
  f.title:SetWordWrap(false)

  f.info = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.info:SetPoint("TOPLEFT", 16, -32)

  local l1 = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  l1:SetPoint("TOPLEFT", 16, -56)
  l1:SetText("Amount:")
  f.amount = MakeBox(f, 70, true)
  f.amount:SetPoint("LEFT", l1, "LEFT", 70, 0)

  local l2 = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  l2:SetPoint("TOPLEFT", 16, -84)
  l2:SetText("To:")
  f.to = MakeBox(f, 130, false)
  f.to:SetPoint("LEFT", l2, "LEFT", 70, 0)

  -- Pick a recipient: your alts, people you recently mailed, or friends.
  -- Anyone else (e.g. a guildie): just type the name.
  local pick = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  pick:SetSize(64, 20)
  pick:SetPoint("LEFT", f.to, "RIGHT", 6, 0)
  pick:SetText("Pick")
  pick:SetNormalFontObject("GameFontNormalSmall")
  pick:SetScript("OnClick", function(self)
    ShowMenu(self, RecipientOptions(), f.to:GetText(), function(name) f.to:SetText(name) end)
  end)
  pick:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Pick a recipient")
    GameTooltip:AddLine("Your alts, people you mailed recently, and friends.", 1, 1, 1)
    GameTooltip:AddLine("For anyone else, type the name in the To field.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  pick:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function Go()
    local n = tonumber(f.amount:GetText())
    local to = f.to:GetText()
    if not n or n < 1 then f.amount:SetFocus(); return end
    if not to or to:match("^%s*$") then f.to:SetFocus(); return end
    f:Hide()
    ns.SendAmount(f.key, f.name, n, to)
  end

  local ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  ok:SetSize(100, 22)
  ok:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -4, 12)
  ok:SetText("Send")
  ok:SetScript("OnClick", Go)
  local cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  cancel:SetSize(100, 22)
  cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 4, 12)
  cancel:SetText(CANCEL or "Cancel")
  cancel:SetScript("OnClick", function() f:Hide() end)

  f.amount:SetScript("OnEnterPressed", function() f.to:SetFocus() end)
  f.amount:SetScript("OnTabPressed", function() f.to:SetFocus() end)
  f.to:SetScript("OnEnterPressed", Go)
  f.to:SetScript("OnTabPressed", function(self)
    -- Tab with a suggestion showing: accept it (cursor to the end).
    local len = #(self:GetText() or "")
    if self:GetCursorPosition() < len then
      self:SetCursorPosition(len)
      self:HighlightText(0, 0)
    else
      f.amount:SetFocus()
    end
  end)
  AttachAutoComplete(f.to, CompletionNames)
  f:SetScript("OnHide", HideMenu)
  return f
end

local function AskSendAmount(key, name)
  sendDialog = sendDialog or CreateSendDialog()
  local total, sender = ns.MailItemInfo(key)
  sendDialog.key, sendDialog.name = key, name
  sendDialog.title:SetText("Send " .. (name or "?"))
  sendDialog.info:SetText(total .. " in this mailbox · postage is paid as usual")
  sendDialog.amount:SetText(total > 0 and tostring(total) or "")
  sendDialog.to:SetText(sender or "")
  -- Ask the server for a fresh guild list, used by autocomplete.
  if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() end
  sendDialog:Show()
  sendDialog.amount:SetFocus()
  sendDialog.amount:HighlightText()
end

-- Right-click on a row's Take button: more choices.
local function ShowRowMenu(anchor, d)
  local options = {}
  if d.takeKey then
    table.insert(options, { key = "amount", label = "Take an amount..." })
    table.insert(options, { key = "send",   label = "Send to..." })
  end
  local i = d.resend and ns.FindReturnedLetter(d.resend)
  if i and ns.CanResend(i) then
    table.insert(options, { key = "resend", label = "Resend letter to " .. (d.resend.sender or "?") })
  end
  if #options == 0 then return end
  ShowMenu(anchor, options, nil, function(key)
    if key == "amount" then AskTakeAmount(d.takeKey, d.takeName)
    elseif key == "send" then AskSendAmount(d.takeKey, d.takeName)
    elseif key == "resend" then
      -- Look it up again: the inbox may have changed since the menu opened.
      local k = ns.FindReturnedLetter(d.resend)
      if k then ns.ResendLetter(k) end
    end
  end)
end

local function GetRow(i)
  local r = rows[i]
  if r then return r end
  r = CreateFrame("Button", nil, content)
  r:SetHeight(ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r:SetPoint("RIGHT", content, "RIGHT")

  r.bg = r:CreateTexture(nil, "BACKGROUND")
  r.bg:SetAllPoints()
  r.bg:SetColorTexture(1, 0.82, 0, 0.10)

  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.08)

  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(16, 16)
  r.icon:SetPoint("LEFT", 4, 0)

  r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.right:SetPoint("RIGHT", -4, 0)
  r.right:SetJustifyH("RIGHT")

  r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.text:SetPoint("LEFT", 24, 0)
  r.text:SetPoint("RIGHT", r.right, "LEFT", -8, 0)
  r.text:SetJustifyH("LEFT")
  r.text:SetWordWrap(false)

  -- "Take" button: shown only on your own items while the mailbox is open.
  r.take = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
  r.take:SetSize(48, 18)
  r.take:SetPoint("RIGHT", -2, 0)
  r.take:SetText("Take")
  r.take:SetNormalFontObject("GameFontNormalSmall")
  r.take:SetHighlightFontObject("GameFontHighlightSmall")
  r.take:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.take:SetScript("OnClick", function(self, button)
    local d = self:GetParent().data
    if not d then return end
    if button == "RightButton" then ShowRowMenu(self, d)
    elseif d.takeGold then ns.TakeGold()
    elseif d.takeKey then ns.TakeAll(d.takeKey, d.takeName) end
  end)
  r.take:SetScript("OnEnter", function(self)
    local d = self:GetParent().data
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if d and d.takeGold then
      GameTooltip:AddLine("Collect gold")
      GameTooltip:AddLine("Takes the gold from every letter in the open mailbox.", 1, 1, 1)
    else
      GameTooltip:AddLine("Take all")
      GameTooltip:AddLine("Takes every stack of this item from all letters", 1, 1, 1)
      GameTooltip:AddLine("in the open mailbox.", 1, 1, 1)
      GameTooltip:AddLine("Right-click: take an amount, or send to someone.", 0.4, 1, 0.4)
    end
    if d and d.resend then
      GameTooltip:AddLine("Right-click: resend this returned letter.", 0.4, 1, 0.4)
    end
    GameTooltip:AddLine("COD mail is skipped.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  r.take:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r.take:Hide()

  r:SetScript("OnEnter", RowEnter)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- Shift-click inserts the item link into chat.
  r:SetScript("OnClick", function(self)
    if self.data and self.data.link and IsModifiedClick("CHATLINK") then
      ChatEdit_InsertLink(self.data.link)
    end
  end)
  rows[i] = r
  return r
end

function ns.Refresh()
  if not frame or not frame:IsShown() then return end
  for _, b in ipairs(frame.tabs) do
    if b.key == tab then b:LockHighlight() else b:UnlockHighlight() end
  end
  frame.group:SetShown(tab == "chars")
  frame.group:SetChecked(not MailTallyDB.ui.ungrouped)
  frame.chatWarn:SetChecked(MailTallyDB.ui.chatWarn ~= false)
  local cat = CurrentCategory()
  frame.typeBtn:SetText("Type: " .. (cat.key == "all" and cat.label or ("|cffffffff" .. cat.label .. "|r")))
  frame.warnSlider:SetValue(ns.WarnDays())
  frame.warnValue:SetText(WarnLabel(ns.WarnDays()))

  -- The type filter does not apply to the Sales tab (sales are recorded by
  -- item name only), so hide the Type controls there.
  local onSales = tab == "sales"
  frame.typeBtn:SetShown(not onSales)
  if onSales then HideMenu() end

  local onChars = tab == "chars"
  frame.charBtn:SetShown(onChars)
  frame.charBtn:SetText(CharFilterLabel())
  if not onChars and menu and menu.anchor == frame.charBtn then HideMenu() end
  frame.takeCat:ClearAllPoints()
  frame.takeCat:SetPoint("LEFT", onChars and frame.charBtn or frame.typeBtn, "RIGHT", 6, 0)

  -- "Take <category>" button: only at a mailbox with a type filter chosen.
  local canTakeCat = not onSales and cat.key ~= "all" and ns.IsMailOpen() and not ns.IsTaking()
  frame.takeCat:SetShown(canTakeCat and true or false)
  frame.takeCat:SetText("Take all " .. cat.label)

  local lines = {}
  if tab == "items" then BuildItems(lines)
  elseif tab == "chars" then BuildChars(lines)
  elseif tab == "sales" then BuildSales(lines)
  else BuildLog(lines) end

  content:SetWidth(frame.scroll:GetWidth())
  for i, d in ipairs(lines) do
    local r = GetRow(i)
    r.data = d
    r.bg:SetShown(d.header and true or false)
    r.text:SetFontObject(d.header and "GameFontNormal" or "GameFontHighlight")
    r.text:SetText(d.text or "")
    r.right:SetText(d.right or "")
    if d.icon then r.icon:SetTexture(d.icon); r.icon:Show() else r.icon:Hide() end
    r.text:SetPoint("LEFT", d.icon and 24 or 6, 0)
    local canTake = ns.IsMailOpen() and not ns.IsTaking()
      and (d.takeKey or (d.takeGold and ns.HasGoldToTake()))
    r.take:SetShown(canTake and true or false)
    r.right:ClearAllPoints()
    r.right:SetPoint("RIGHT", canTake and -54 or -4, 0)
    r:Show()
  end
  for i = #lines + 1, #rows do rows[i]:Hide(); rows[i].data = nil end
  content:SetHeight(math.max(1, #lines * ROW_H))

  local chars, scanned = 0, 0
  for _, c in pairs(MailTallyDB.chars) do
    chars = chars + 1
    if c.lastScan then scanned = scanned + 1 end
  end
  frame.status:SetText(string.format(
    "%d characters (%d checked) · Open a mailbox on a character to update it", chars, scanned))
end

---------------------------------------------------------------------------
-- Main window
---------------------------------------------------------------------------
local function CreateMainFrame()
  local f = CreateFrame("Frame", "MailTallyFrame", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(700, 490)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()
  tinsert(UISpecialFrames, "MailTallyFrame") -- Esc closes the window

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOP", 0, -5)
  title:SetText("MailTally – mail across all characters")

  f.tabs = {}
  local tabs = { { "items", "All items" }, { "chars", "By character" }, { "sales", "Sales" }, { "log", "Log" } }
  for i, t in ipairs(tabs) do
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(92, 22)
    b:SetPoint("TOPLEFT", 12 + (i - 1) * 96, -30)
    b:SetText(t[2])
    b.key = t[1]
    b:SetScript("OnClick", function()
      tab = t[1]
      MailTallyDB.ui.tab = tab
      f.scroll:SetVerticalScroll(0)
      ns.Refresh()
    end)
    f.tabs[i] = b
  end

  -- "Group" checkbox (By character tab only): one row per item type
  -- instead of one row per attachment slot.
  local group = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
  group:SetSize(24, 24)
  group:SetPoint("LEFT", f.tabs[#f.tabs], "RIGHT", 8, 0)
  local label = group:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("LEFT", group, "RIGHT", 0, 1)
  label:SetText("Group")
  group:SetScript("OnClick", function(self)
    MailTallyDB.ui.ungrouped = not self:GetChecked()
    ns.Refresh()
  end)
  group:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Group")
    GameTooltip:AddLine("Ticked: one row per item, with the total and how", 1, 1, 1)
    GameTooltip:AddLine("many letters it is in.", 1, 1, 1)
    GameTooltip:AddLine("Unticked: one row per stack in each letter.", 1, 1, 1)
    GameTooltip:Show()
  end)
  group:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.group = group

  -- "Chat" checkbox: turn the expiry warning in chat on login on or off.
  -- The window and the minimap badge still follow the Warn slider.
  local chat = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
  chat:SetSize(24, 24)
  local chatLabel = chat:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  chatLabel:SetPoint("LEFT", chat, "RIGHT", 0, 1)
  chatLabel:SetText("Chat")
  chat:SetScript("OnClick", function(self)
    MailTallyDB.ui.chatWarn = self:GetChecked() and true or false
  end)
  chat:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Chat warning")
    GameTooltip:AddLine("On login, warn in chat about letters with items or", 1, 1, 1)
    GameTooltip:AddLine("gold that will be DELETED within 24 hours.", 1, 1, 1)
    GameTooltip:AddLine("/mtl warn lists everything within the Warn days.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  chat:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.chatWarn = chat

  local search = CreateFrame("EditBox", nil, f, "SearchBoxTemplate")
  search:SetSize(128, 20)
  search:SetPoint("TOPRIGHT", -14, -31)
  chat:SetPoint("RIGHT", search, "LEFT", -40, 0)
  search:SetAutoFocus(false)
  search:HookScript("OnTextChanged", function(self)
    filter = (self:GetText() or ""):lower()
    ns.Refresh()
  end)
  f.search = search

  -- Shift-click an item (bags, chat link, ...) while the search box has focus
  -- to search for it, like the Auction House search. The game's link code is
  -- only hooked, never replaced, so linking in chat works as before.
  local searchedAt
  local function SearchLink(link)
    if not (search:IsVisible() and search:HasFocus()) then return end
    if type(link) ~= "string" or not link:find("|Hitem:") then return end
    local name = (GetInfo and GetInfo(link)) or link:match("|h%[(.-)%]|h")
    if not name then return end
    searchedAt = GetTime()
    if search:GetText() ~= name then search:SetText(name) end
    search:SetCursorPosition(#name)
  end
  if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", SearchLink) end
  if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", SearchLink)
  end
  if HandleModifiedItemClick then
    hooksecurefunc("HandleModifiedItemClick", function(link)
      if IsModifiedClick("CHATLINK") then SearchLink(link) end
    end)
  end
  -- A shift-click on a bag stack also opens the split dialog in the same
  -- click, right after the hooks above; close it again.
  if StackSplitFrame then
    StackSplitFrame:HookScript("OnShow", function(self)
      if searchedAt == GetTime() then self:Hide() end
    end)
  end
  local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 12, -88)
  sf:SetPoint("BOTTOMRIGHT", -32, 30)
  content = CreateFrame("Frame", nil, sf)
  content:SetSize(1, 1)
  sf:SetScrollChild(content)
  f.scroll = sf

  -- Second toolbar row: item type filter (left) and expiry warning (right).
  local typeBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  typeBtn:SetSize(150, 22)
  typeBtn:SetPoint("TOPLEFT", 12, -58)
  typeBtn:SetScript("OnClick", function(self)
    ShowMenu(self, CATEGORIES, MailTallyDB.ui.category or "all", function(key)
      MailTallyDB.ui.category = key
      f.scroll:SetVerticalScroll(0)
      ns.Refresh()
    end)
  end)
  f.typeBtn = typeBtn

  -- Character picker (By character tab only): all characters or just one.
  local charBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  charBtn:SetSize(130, 22)
  charBtn:SetPoint("LEFT", typeBtn, "RIGHT", 6, 0)
  charBtn:SetScript("OnClick", function(self)
    local options = { { key = "all", label = "All" } }
    for _, c in ipairs(ns.SortedChars()) do
      table.insert(options, { key = c.key, label = ClassName(c) })
    end
    ShowMenu(self, options, CurrentCharFilter() or "all", function(key)
      MailTallyDB.ui.charFilter = key ~= "all" and key or nil
      -- A new character is a new lookup: drop the type filter and search
      -- so the list is not hidden by filters chosen for the last one.
      MailTallyDB.ui.category = nil
      filter = ""
      f.search:SetText("")
      f.search:ClearFocus()
      f.scroll:SetVerticalScroll(0)
      ns.Refresh()
    end)
  end)
  f.charBtn = charBtn

  -- "Take all <category>": takes every item of the chosen type from the
  -- open mailbox, e.g. all herbs for an alchemist or a herb bank.
  local takeCat = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  takeCat:SetSize(150, 22)
  takeCat:SetNormalFontObject("GameFontNormalSmall")
  takeCat:SetHighlightFontObject("GameFontHighlightSmall")
  takeCat:SetScript("OnClick", function()
    local cat = CurrentCategory()
    if not cat.test then return end
    ns.TakeMatching(function(itemID) return cat.test(ItemClass(itemID)) end, cat.label)
  end)
  takeCat:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Take all " .. CurrentCategory().label)
    GameTooltip:AddLine("Takes every item of this type from all letters", 1, 1, 1)
    GameTooltip:AddLine("in the open mailbox. COD mail is skipped.", 1, 1, 1)
    GameTooltip:Show()
  end)
  takeCat:SetScript("OnLeave", function() GameTooltip:Hide() end)
  takeCat:Hide()
  f.takeCat = takeCat

  -- Expiry warning slider: 0 (off) to 30 days. Drag, click, or use the
  -- mouse wheel. Built without templates so it works on any client.
  local warnValue = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  warnValue:SetPoint("TOPRIGHT", -20, -63)
  warnValue:SetWidth(58)
  warnValue:SetJustifyH("RIGHT")

  local slider = CreateFrame("Slider", nil, f)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(120, 16)
  slider:SetPoint("RIGHT", warnValue, "LEFT", -8, 0)
  slider:SetMinMaxValues(0, 30)
  slider:SetValueStep(1)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:EnableMouseWheel(true)
  slider:SetHitRectInsets(0, 0, -6, -6)

  local track = slider:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT", 0, 0)
  track:SetPoint("RIGHT", 0, 0)
  track:SetHeight(6)
  track:SetColorTexture(0.25, 0.25, 0.25, 0.9)
  slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")

  local warnLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  warnLabel:SetPoint("RIGHT", slider, "LEFT", -8, 0)
  warnLabel:SetText("Warn:")

  slider:SetScript("OnValueChanged", function(self, value)
    value = math.floor(value + 0.5)
    warnValue:SetText(WarnLabel(value))
    if value ~= ns.WarnDays() then
      MailTallyDB.ui.warnDays = value
      ns.Refresh()
      ns.UpdateBadge()
    end
  end)
  slider:SetScript("OnMouseWheel", function(self, delta)
    self:SetValue(math.max(0, math.min(30, ns.WarnDays() + delta)))
  end)
  slider:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Expiry warning")
    GameTooltip:AddLine("Warn in this window and on the minimap button when", 1, 1, 1)
    GameTooltip:AddLine("letters with items or gold expire within this many days.", 1, 1, 1)
    GameTooltip:AddLine("Drag or use the mouse wheel. All the way left = off.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  slider:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.warnSlider = slider
  f.warnValue = warnValue

  -- "?" button in the title bar: show/hide the tips window.
  local help = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  help:SetSize(22, 18)
  help:SetPoint("TOPLEFT", 6, -2)
  help:SetText("?")
  help:SetScript("OnClick", function() ns.ToggleHelp() end)
  help:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Show/hide tips and instructions")
    GameTooltip:Show()
  end)
  help:SetScript("OnLeave", function() GameTooltip:Hide() end)

  f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.status:SetPoint("BOTTOMLEFT", 14, 10)

  f:SetScript("OnShow", ns.Refresh)
  f:SetScript("OnHide", HideMenu)
  frame = f
end

function ns.Toggle()
  if not frame then CreateMainFrame() end
  frame:SetShown(not frame:IsShown())
end

---------------------------------------------------------------------------
-- Minimap button (drag to move)
---------------------------------------------------------------------------
local function CreateMinimapButton()
  local b = CreateFrame("Button", "MailTallyMinimapButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local icon = b:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture(ICON_MAIL)
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER", 0, 1)
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  -- Place the button on the minimap edge at the saved angle.
  local function Place()
    local a = math.rad(MailTallyDB.ui.angle or 200)
    local r = (Minimap:GetWidth() / 2) + 5
    b:ClearAllPoints()
    b:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
  end
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local s = Minimap:GetEffectiveScale()
      MailTallyDB.ui.angle = math.deg(math.atan2(cy / s - my, cx / s - mx))
      Place()
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", ns.Toggle)
  -- Badge: number of letters expiring soon (red = will be deleted).
  local count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
  count:SetPoint("BOTTOMRIGHT", -3, 4)
  b.icon, b.count = icon, count

  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("MailTally")
    local days = ns.WarnDays()
    if days > 0 then
      local del, ret = 0, 0
      for _, s in ipairs(ns.ExpiringSoon(days)) do del = del + s.del; ret = ret + s.ret end
      if del > 0 then
        GameTooltip:AddLine(del .. " letter(s) will be DELETED within " .. WarnLabel(days), 1, 0.25, 0.25)
      end
      if ret > 0 then
        GameTooltip:AddLine(ret .. " letter(s) will be returned within " .. WarnLabel(days), 1, 0.6, 0.4)
      end
    end
    GameTooltip:AddLine("Click: show/hide overview", 1, 1, 1)
    GameTooltip:AddLine("Drag: move this button", 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  b:SetShown(not MailTallyDB.ui.hideMinimap)
  Place()
  ns.minimapButton = b
end

---------------------------------------------------------------------------
-- Buttons next to the mailbox: open MailTally, and collect all gold
---------------------------------------------------------------------------
local goldButton, resendButton
local function CreateMailButton()
  if not MailFrame then return end
  local b = CreateFrame("Button", nil, MailFrame, "UIPanelButtonTemplate")
  b:SetSize(100, 22)
  b:SetText("MailTally")
  -- Next to the inbox, or next to an opened letter, which covers that spot.
  local function PlaceButtons()
    b:ClearAllPoints()
    local open = OpenMailFrame and OpenMailFrame:IsShown()
    b:SetPoint("TOPLEFT", open and OpenMailFrame or MailFrame, "TOPRIGHT", 4, -30)
  end
  PlaceButtons()
  b:SetScript("OnClick", ns.Toggle)

  goldButton = CreateFrame("Button", nil, MailFrame, "UIPanelButtonTemplate")
  goldButton:SetSize(100, 22)
  goldButton:SetPoint("TOP", b, "BOTTOM", 0, -4)
  goldButton:SetText("Collect gold")
  goldButton:SetScript("OnClick", function() ns.TakeGold() end)
  goldButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Collect gold")
    GameTooltip:AddLine("Takes the gold from every letter in this mailbox.", 1, 1, 1)
    if not self:IsEnabled() then
      GameTooltip:AddLine("No gold to collect right now.", 1, 0.6, 0.4)
    end
    GameTooltip:AddLine("COD mail is skipped.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  goldButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- Disabled buttons get no mouse events by default; keep the tooltip working.
  if goldButton.SetMotionScriptsWhileDisabled then goldButton:SetMotionScriptsWhileDisabled(true) end
  goldButton:Disable()

  -- "Resend" next to an opened letter that was returned to you. The game
  -- only offers Delete for those; this takes everything out and sends it
  -- back in a new letter, which starts a new 30-day timer.
  if OpenMailFrame then
    local r = CreateFrame("Button", "MailTallyResendButton", OpenMailFrame, "UIPanelButtonTemplate")
    r:SetSize(100, 22)
    r:SetPoint("TOP", goldButton, "BOTTOM", 0, -4)
    r:SetText("Resend")
    r:SetScript("OnClick", function()
      local id = InboxFrame and InboxFrame.openMailID
      if id then ns.ResendLetter(id) end
    end)
    r:SetScript("OnEnter", function(self)
      local id = InboxFrame and InboxFrame.openMailID
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine("Resend to " .. tostring(id and ns.ResendTarget(id) or "?"))
      GameTooltip:AddLine("Takes everything out of this returned letter and", 1, 1, 1)
      GameTooltip:AddLine("sends it back in a new letter, with a new 30-day timer.", 1, 1, 1)
      GameTooltip:AddLine("Needs bag space; postage is paid as usual.", 0.7, 0.7, 0.7)
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:Hide()
    resendButton = r
    -- The game can switch letters without hiding the frame or calling the
    -- hooked update function, so watch the open letter's id while shown
    -- (a cheap compare each frame, only while a letter is open).
    local lastId
    OpenMailFrame:HookScript("OnShow", function() PlaceButtons(); lastId = nil end)
    OpenMailFrame:HookScript("OnHide", function() PlaceButtons(); r:Hide(); lastId = nil end)
    OpenMailFrame:HookScript("OnUpdate", function()
      local id = InboxFrame and InboxFrame.openMailID
      if id ~= lastId then lastId = id; ns.UpdateBadge() end
    end)
    if OpenMail_Update then hooksecurefunc("OpenMail_Update", function() ns.UpdateBadge() end) end
  end
end

local function UpdateResendButton()
  if not resendButton then return end
  local id = InboxFrame and InboxFrame.openMailID
  local show = id and OpenMailFrame:IsShown() and ns.CanResend(id)
  resendButton:SetShown(show and true or false)
  resendButton:SetEnabled(not ns.IsTaking())
end

-- Called whenever data changes: update the minimap badge and the
-- Collect gold button.
function ns.UpdateBadge()
  -- Always visible at the mailbox; greyed out when there is no gold to take.
  if goldButton then
    goldButton:SetEnabled((ns.HasGoldToTake() and not ns.IsTaking()) and true or false)
  end
  UpdateResendButton()
  local b = ns.minimapButton
  if not b then return end
  local days = ns.WarnDays()
  local del, ret = 0, 0
  if days > 0 then
    for _, s in ipairs(ns.ExpiringSoon(days)) do del = del + s.del; ret = ret + s.ret end
  end
  if del > 0 then
    b.icon:SetVertexColor(1, 0.35, 0.35)
    b.count:SetText("|cffff4040" .. del .. "|r")
  elseif ret > 0 then
    b.icon:SetVertexColor(1, 1, 1)
    b.count:SetText("|cffff9060" .. ret .. "|r")
  else
    b.icon:SetVertexColor(1, 1, 1)
    b.count:SetText("")
  end
end

---------------------------------------------------------------------------
-- Extra line in item tooltips: "In mail: Bob 20, Alice 5"
---------------------------------------------------------------------------
local function HookTooltips()
  if not (TooltipDataProcessor and Enum and Enum.TooltipDataType) then return end
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
    if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
    local per = data and data.id and ns.ItemIndex()[data.id]
    if not per then return end
    local parts = {}
    for name, n in pairs(per) do table.insert(parts, name .. " " .. n) end
    table.sort(parts)
    tt:AddLine("|cffffd100MailTally – in mail:|r " .. table.concat(parts, ", "), 1, 1, 1, true)
  end)
end

local PREFIX = "|cffffd100MailTally:|r "

---------------------------------------------------------------------------
-- Expiry warning in chat
---------------------------------------------------------------------------
-- On login: only letters that will be DELETED within 24 hours (mail that goes
-- back to the sender is not lost, so it does not nag), and only if the chat
-- warning is on (the "Chat" checkbox) and the Warn slider is not off.
-- /mtl warn: everything within the Warn slider's days.
local function CheckExpiring(always)
  local days = ns.WarnDays()
  if days <= 0 then
    if always then print(PREFIX .. "expiry warning is off. Turn it on with the Warn slider in the window") end
    return
  end
  if not always then
    if MailTallyDB.ui.chatWarn == false then return end
    days = 1
  end
  local soon = {}
  for _, s in ipairs(ns.ExpiringSoon(days)) do
    if always or s.del > 0 then table.insert(soon, s) end
  end
  if #soon == 0 then
    if always then print(PREFIX .. "no letters with items expire within " .. days .. " days.") end
    return
  end
  local within = days == 1 and "24 hours" or (days .. " days")
  -- Red only if something will be deleted; returned mail is not lost.
  local anyDel = false
  for _, s in ipairs(soon) do if s.del > 0 then anyDel = true end end
  print(PREFIX .. (anyDel and "|cffff4040" or "|cffff9060")
    .. "letters with items or gold expiring within " .. within .. ":|r")
  for _, s in ipairs(soon) do
    if s.del > 0 then
      print(string.format("  %s: |cffff4040%d will be DELETED|r, first in %s", ClassName(s.char), s.del, TimeLeft(s.firstDel)))
    end
    if always and s.ret > 0 then
      print(string.format("  %s: |cffff9060%d will be returned|r, first in %s", ClassName(s.char), s.ret, TimeLeft(s.firstRet)))
    end
  end
end

---------------------------------------------------------------------------
-- Welcome / usage window, shown once on first load (and with /mtl help)
---------------------------------------------------------------------------
local WELCOME_TEXT = table.concat({
  "|cffffd100Welcome to MailTally!|r",
  "MailTally keeps track of the mail on all your characters.",
  " ",
  "|cffffd1001. Record your mailboxes|r",
  "Log in on each character and open a mailbox once. From then on you",
  "can see its last recorded mail from anywhere.",
  " ",
  "|cffffd1002. Open the overview|r",
  "Click the envelope on the minimap, the MailTally button next to the",
  "mailbox, or type |cffffffff/mtl|r.",
  " ",
  "|cffffd1003. Tabs|r",
  "|cffffffffAll items|r – everything summed across characters, with value.",
  "|cffffffffBy character|r – each mailbox; tick |cffffffffGroup|r for one row per item,",
  "or pick one character with the |cffffffffChar|r button.",
  "|cffffffffLog|r – what you have sent and taken out.",
  "Use the search box or the |cffffffffType|r button (cloth, herbs, ...) to filter.",
  "Click in the search box and shift-click an item in your bags to search for it.",
  "Shift-click a row to link the item.",
  " ",
  "|cffffd1004. Take all|r",
  "At a mailbox, click |cffffffffTake|r on a row to take every stack of",
  "that item from all letters. Choose a |cffffffffType|r (e.g. Herbs) and click",
  "|cffffffffTake all Herbs|r to take every item of that type. Use",
  "|cffffffffCollect gold|r next to the mailbox for all the gold.",
  "Right-click |cffffffffTake|r to take at least a set amount, e.g. 200 Runecloth,",
  "or |cffffffffSend to...|r: MailTally takes it out and mails exactly that many.",
  "The To field fills in names as you type (Tab or Enter to accept).",
  "COD mail is always skipped.",
  " ",
  "|cffffd100Resend|r – open a letter that was returned to you and click",
  "|cffffffffResend|r next to it: everything goes back in a new letter, with a",
  "new 30-day timer, instead of being deleted.",
  " ",
  "|cffffd100Sales tab|r – gold from auctions you sold, today, this week and",
  "this month, and which items earned the most.",
  " ",
  "|cffffd1005. Expiry warning|r",
  "The window and the minimap button warn about letters with items that",
  "expire within 3 days. Change it with the |cffffffffWarn|r slider (0–30 days,",
  "far left = off). On login you are also warned in chat about letters",
  "that will be deleted within 24 hours; untick |cffffffffChat|r to turn it off.",
  "|cffff4040Red|r = already returned once, or auction mail: DELETED on expiry.",
  "|cffff9060Orange|r = other mail: it goes back to the sender.",
  "A red X next to the days means that letter will be deleted.",
  " ",
  "Auction prices come from Auctionator or TSM if installed.",
  "Click |cffffffff?|r in the MailTally window to show or hide these tips.",
}, "\n")

local welcome
local function ShowWelcome()
  if not welcome then
    local f = CreateFrame("Frame", "MailTallyWelcome", UIParent, "BasicFrameTemplateWithInset")
    f:SetWidth(460)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "MailTallyWelcome")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 0, -5)
    title:SetText("MailTally – how to use")

    local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 18, -36)
    text:SetWidth(424)   -- fixed width so the height can be measured right away
    text:SetJustifyH("LEFT")
    text:SetSpacing(2)
    text:SetText(WELCOME_TEXT)

    local ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ok:SetSize(110, 24)
    ok:SetPoint("BOTTOM", 0, 14)
    ok:SetText("Got it")
    ok:SetScript("OnClick", function() f:Hide() end)

    f:SetHeight(text:GetStringHeight() + 90)
    f:SetScript("OnHide", function() MailTallyDB.ui.welcomed = true end)
    welcome = f
  end
  welcome:Show()
end

-- Used by the "?" button in the main window.
function ns.ToggleHelp()
  if welcome and welcome:IsShown() then welcome:Hide() else ShowWelcome() end
end

---------------------------------------------------------------------------
-- Startup and slash commands
---------------------------------------------------------------------------
function ns.InitUI()
  tab = MailTallyDB.ui.tab or "items"
  -- Filters are per session: start each login (and character switch) with
  -- no type filter, all characters and an empty search. MailTallyDB is
  -- account-wide, so saved filters would otherwise follow you to the next alt.
  MailTallyDB.ui.category = nil
  MailTallyDB.ui.charFilter = nil
  filter = ""
  CreateMinimapButton()
  CreateMailButton()
  HookTooltips()
  C_Timer.After(5, function()
    if not MailTallyDB.ui.welcomed then ShowWelcome() end
    CheckExpiring(false)
  end)
  -- Keep the minimap badge current as time passes (no chat message).
  if C_Timer.NewTicker then
    C_Timer.NewTicker(3600, function() ns.UpdateBadge() end)
  end
  ns.UpdateBadge()
end

-- Note: /mt is taken by the game itself (set main tank), so we use /mtl.
SLASH_MAILTALLY1 = "/mtl"
SLASH_MAILTALLY2 = "/mailtally"
SLASH_MAILTALLY3 = "/mtally"
SlashCmdList.MAILTALLY = function(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = (cmd or ""):lower()
  if cmd == "" then
    ns.Toggle()
  elseif cmd == "minimap" then
    MailTallyDB.ui.hideMinimap = not MailTallyDB.ui.hideMinimap
    if ns.minimapButton then ns.minimapButton:SetShown(not MailTallyDB.ui.hideMinimap) end
  elseif cmd == "delete" and rest ~= "" then
    if ns.DeleteChar(rest) then
      print(PREFIX .. "deleted " .. rest)
    else
      print(PREFIX .. "no character named " .. rest)
    end
  elseif cmd == "clearlog" then
    wipe(MailTallyDB.log)
    ns.Changed()
    print(PREFIX .. "log cleared")
  elseif cmd == "help" then
    ShowWelcome()
  elseif cmd == "warn" then
    local n = tonumber(rest)
    if n and n >= 0 then
      MailTallyDB.ui.warnDays = math.min(30, math.floor(n))
      ns.Changed()
    end
    CheckExpiring(true)
  else
    print(PREFIX .. "/mtl – open/close the window")
    print("  /mtl help – show the usage window")
    print("  /mtl warn <days> – warn about mail expiring within <days> (0 = off)")
    print("  /mtl minimap – show/hide the minimap button")
    print("  /mtl delete Name[-Realm] – remove a character")
    print("  /mtl clearlog – clear the log")
  end
end
