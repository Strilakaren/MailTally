-- MailTally: Core.lua
-- Reads the inbox while you stand at a mailbox, stores what was there (per
-- character), and logs mail you send and items you take out. Everything is
-- saved in MailTallyDB, which is shared by all characters on the account.

local ADDON, ns = ...

local DAY         = 86400
local MAX_RECEIVE = ATTACHMENTS_MAX_RECEIVE or 16
local MAX_SEND    = ATTACHMENTS_MAX_SEND or 12
local LOG_MAX     = 2000
local MAIL_DAYS   = 30   -- mail sent to your own characters normally lasts 30 days

ns.DAY = DAY

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Realm()
  return (GetNormalizedRealmName and GetNormalizedRealmName())
      or (GetRealmName() or ""):gsub("[%s%-]", "")
end

local function MyKey()
  return (UnitName("player")) .. "-" .. Realm()
end

-- Text written by other players (sender names, subjects) is shown as plain
-- text: "|" starts a formatting code in WoW, so it is doubled to "||".
-- That way nobody can send a letter whose subject fakes colors, links or
-- icons in MailTally's window.
local function Plain(s)
  return (tostring(s or ""):gsub("|", "||"))
end

-- Find a stored character from what was typed in the "To" field.
-- "Name" means same realm, "Name-Realm" is used as given.
function ns.FindChar(recipient)
  if not recipient or recipient == "" then return nil end
  recipient = recipient:gsub("^%s+", ""):gsub("%s+$", "")
  if not recipient:find("-", 1, true) then
    recipient = recipient .. "-" .. Realm()
  end
  local want = recipient:gsub("%s", ""):lower()
  for key, c in pairs(MailTallyDB.chars) do
    if key:lower() == want then return c, key end
  end
  -- Forever shows full names like "Bente Blå" while UnitName gives "Bente":
  -- fall back to matching on the first word only.
  local first = recipient:match("^(%S+)%s")
  if first then return ns.FindChar(first) end
end

function ns.Me()
  local db = MailTallyDB
  local key = MyKey()
  local c = db.chars[key]
  if not c then
    c = { mails = {}, incoming = {} }
    db.chars[key] = c
  end
  c.name  = UnitName("player")
  c.realm = GetRealmName()
  c.class = select(2, UnitClass("player"))
  c.key   = key
  return c
end

local function AddLog(e)
  local log = MailTallyDB.log
  e.t = e.t or time()
  table.insert(log, e)
  while #log > LOG_MAX do table.remove(log, 1) end
end

-- Prevents logging the same take twice (e.g. when "open all" retries
-- before the server has answered).
local recent = {}
local function Seen(key)
  local now = GetTime()
  for k, t in pairs(recent) do
    if now - t > 5 then recent[k] = nil end
  end
  if recent[key] then return true end
  recent[key] = now
end

---------------------------------------------------------------------------
-- Inbox scanning
---------------------------------------------------------------------------
local mailOpen = false
local scanQueued = false

-- The game gives addons only the first name of your own character, but mail
-- shows the full name ("Bente Blå"). When one of your characters shows up as
-- a sender, remember the full name so it can be used as a recipient.
local function LearnFullName(sender)
  local first = sender and sender:match("^(%S+)%s+%S")
  if not first then return end
  local c = MailTallyDB.chars[first .. "-" .. Realm()]
  if c then c.fullName = sender end
end

local function ScanInbox()
  scanQueued = false
  if not mailOpen then return end

  local c = ns.Me()
  local num, total = GetInboxNumItems()
  local now = time()
  local mails = {}

  for i = 1, num do
    local _, _, sender, subject, money, cod, daysLeft, itemCount, _, wasReturned =
      GetInboxHeaderInfo(i)
    LearnFullName(sender)
    local m = {
      sender   = sender and Plain(sender) or "?",
      subject  = Plain(subject),
      money    = money or 0,
      cod      = cod or 0,
      expires  = now + math.floor((daysLeft or 0) * DAY),
      returned = wasReturned and true or nil,
      -- The game's own test for "deleted on expiry": already returned, or
      -- cannot be returned at all (e.g. mail from the auction house).
      deletes  = (wasReturned or (InboxItemCanDelete and InboxItemCanDelete(i))) and true or nil,
      items    = {},
    }
    if itemCount and itemCount > 0 then
      for j = 1, MAX_RECEIVE do
        local name, itemID, icon, count, quality = GetInboxItem(i, j)
        if name then
          table.insert(m.items, {
            link = GetInboxItemLink(i, j), name = name, id = itemID,
            icon = icon, count = count or 1, quality = quality,
          })
        end
      end
    end
    table.insert(mails, m)
  end

  c.mails     = mails
  c.mailCount = num
  c.mailTotal = total or num
  c.lastScan  = now
  c.incoming  = {}   -- we now see the mailbox itself, so "in transit" mail is included
  ns.Changed()
end

-- The mailbox fires many updates in a row; wait a moment and scan once.
local function QueueScan()
  if scanQueued then return end
  scanQueued = true
  C_Timer.After(0.5, ScanInbox)
end

---------------------------------------------------------------------------
-- Logging items taken
---------------------------------------------------------------------------
local function LogTake(i, j)
  local _, _, sender = GetInboxHeaderInfo(i)
  local name, itemID, icon, count = GetInboxItem(i, j)
  if not name then return end
  local link = GetInboxItemLink(i, j)
  if Seen(table.concat({ "item", i, j, sender or "", link or name, count or 1 }, "|")) then return end
  AddLog({
    kind = "in", from = Plain(sender), to = ns.Me().name,
    link = link, name = name, id = itemID, icon = icon, count = count or 1,
  })
end

-- Is letter i the gold from an auction you sold? Returns item name, buyer
-- and quantity if so. Uses the game's invoice data; falls back to the
-- English subject "Auction successful: <item>".
local function SaleInfo(i)
  if GetInboxInvoiceInfo then
    -- Returns: invoiceType, itemName, playerName, bid, buyout, deposit,
    -- consignment, moneyDelay, etaHour, etaMin, count, ...
    local invoiceType, itemName, buyer, _, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
    if invoiceType == "seller" and itemName then
      count = tonumber(count)
      if not count or count < 1 then count = 1 end
      return itemName, buyer, count
    end
  end
  local _, _, _, subject = GetInboxHeaderInfo(i)
  local item = subject and subject:match("^Auction successful: (.+)$")
  if item then return item, nil, 1 end
end

local function LogTakeMoney(i)
  local _, _, sender, _, money = GetInboxHeaderInfo(i)
  if not money or money <= 0 then return end
  if Seen(table.concat({ "money", i, sender or "", money }, "|")) then return end
  local itemName, buyer, count = SaleInfo(i)
  if itemName then
    AddLog({ kind = "sale", from = buyer and Plain(buyer), to = ns.Me().name,
             name = Plain(itemName), count = count, money = money })
  else
    AddLog({ kind = "in", from = Plain(sender), to = ns.Me().name, money = money })
  end
end

---------------------------------------------------------------------------
-- Logging sent mail
---------------------------------------------------------------------------
local pending

local function CaptureSend(recipient, subject)
  local items = {}
  for j = 1, MAX_SEND do
    local name, itemID, icon, count, quality = GetSendMailItem(j)
    if name then
      table.insert(items, {
        link = GetSendMailItemLink(j), name = name, id = itemID,
        icon = icon, count = count or 1, quality = quality,
      })
    end
  end
  pending = {
    to = recipient, subject = subject or "",
    money = GetSendMailMoney() or 0,
    items = items,
  }
end

local function CommitSend()
  local p = pending
  pending = nil
  if not p then return end
  local me = ns.Me()
  local target, targetKey = ns.FindChar(p.to)
  local toName = target and (target.fullName or target.name) or p.to

  for _, it in ipairs(p.items) do
    AddLog({ kind = "out", from = me.name, to = toName,
             link = it.link, name = it.name, id = it.id, icon = it.icon, count = it.count })
  end
  if p.money > 0 then
    AddLog({ kind = "out", from = me.name, to = toName, money = p.money })
  end

  -- Sent to one of your own characters? Then record it as "in transit" on
  -- the recipient until that character opens its mailbox.
  if target and targetKey ~= me.key and (#p.items > 0 or p.money > 0) then
    target.incoming = target.incoming or {}
    table.insert(target.incoming, {
      sender = me.name, subject = p.subject, money = p.money, cod = 0,
      expires = time() + MAIL_DAYS * DAY, items = p.items, pending = true,
    })
  end
  ns.Changed()
end

---------------------------------------------------------------------------
-- Take from the open mailbox, across all letters: every stack matching a
-- test (one item, or a whole category like Herbs), or all the gold.
-- Takes one thing at a time and waits for the server before the next one.
-- Mail with cash on delivery (COD) is skipped so nothing is paid by accident.
---------------------------------------------------------------------------
local PREFIX = "|cffffd100MailTally:|r "
-- While running: { match = fn(itemID, name, count) or nil for gold, label,
-- taken, waiting, and for "take an amount": amount, onTake }
local take
local send   -- the send queue, see "Send from the mailbox" below

function ns.IsMailOpen() return mailOpen end
ns.MyKey = MyKey

local function FreeBagSlots()
  local numFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  if not numFree then return 99 end
  local free = 0
  for bag = 0, (NUM_BAG_SLOTS or 4) do free = free + (numFree(bag) or 0) end
  return free
end

-- Next thing to take for t = { match, letter, money }:
--   match(itemID, name, count): attachments to take (nil = gold only)
--   letter(i): only look in letters it accepts (nil = all letters)
--   money: also take the gold (always true when match is nil)
-- Returns letter i and slot j for an attachment, or i alone for gold.
local function FindNext(t)
  for i = 1, (GetInboxNumItems()) do
    local _, _, _, _, money, cod, _, itemCount = GetInboxHeaderInfo(i)
    if (cod or 0) == 0 and (not t.letter or t.letter(i)) then
      if (not t.match or t.money) and (money or 0) > 0 then return i end
      if t.match and itemCount and itemCount > 0 then
        for j = 1, MAX_RECEIVE do
          local name, itemID, _, count = GetInboxItem(i, j)
          if name and t.match(itemID, name, count or 1) then return i, j end
        end
      end
    end
  end
end

-- Ends the take. take.onDone (if set) runs afterwards, e.g. to send on.
local function StopTake(msg)
  local t = take
  if t and msg then print(PREFIX .. msg) end
  take = nil
  ns.Changed()
  if t and t.onDone then t.onDone() end
end

local function TakeStep()
  if not take then return end
  if not mailOpen then return StopTake("stopped – the mailbox was closed.") end
  local i, j = FindNext(take)
  if not i then
    if take.quiet then return StopTake() end
    -- Full mailbox: explain why more of the same may turn up afterwards.
    local num, total = GetInboxNumItems()
    local hidden = (total or num) - num
    local more = hidden > 0 and string.format(
      " |cffff8000Mailbox full: %d more letter(s) not shown yet, so more may appear.|r", hidden) or ""
    if take.amount then
      return StopTake(string.format("took %d of %s (asked for %d).",
        take.amount.got, take.label, take.amount.target) .. more)
    end
    if take.match then
      return StopTake(string.format("took %d stack(s) of %s.", take.taken, take.label) .. more)
    end
    return StopTake(string.format("collected gold from %d letter(s).", take.taken) .. more)
  end
  if j and FreeBagSlots() == 0 then return StopTake("stopped – your bags are full.") end
  take.waiting = true
  take.taken = take.taken + 1
  if take.onTake then take.onTake(i, j) end
  if j then TakeInboxItem(i, j) else TakeInboxMoney(i) end
  -- Fallback in case the server never sends an inbox update.
  local token = take.taken
  C_Timer.After(2, function()
    if take and take.waiting and take.taken == token then
      take.waiting = false
      TakeStep()
    end
  end)
end

-- extra: optional fields for the take, e.g. amount and onTake(i, j), which
-- runs just before each attachment is taken.
local function StartTake(match, label, extra)
  if not mailOpen or take or send then return end
  take = { match = match, label = label or "?", taken = 0 }
  for k, v in pairs(extra or {}) do take[k] = v end
  ns.Changed()
  TakeStep()
end

-- Take every stack of one item (key = item ID, or name if there is no ID).
function ns.TakeAll(key, name)
  if not key then return end
  StartTake(function(itemID, itemName) return (itemID or itemName) == key end, name)
end

-- Pick which stack sizes to take: the smallest sum that is at least the
-- target (subset sum). Never less, since the amount is usually needed for a
-- craft or a split. Only called when the stacks add up to more than target.
-- Returns a table { [stackSize] = howMany } and the sum it adds up to.
local function PickStacks(counts, target)
  local cap = target
  for _, c in ipairs(counts) do cap = math.max(cap, target + c) end
  -- via[s] = index of the stack that first reached sum s (0 = start).
  local via = { [0] = 0 }
  for k, c in ipairs(counts) do
    for s = cap, c, -1 do
      if via[s] == nil and via[s - c] ~= nil then via[s] = k end
    end
  end
  -- cap = target + largest stack is enough: the smallest sum >= target
  -- minus any one of its stacks is below target.
  local best
  for s = target, cap do
    if via[s] ~= nil then best = s; break end
  end
  local need, s = {}, best or 0
  while s > 0 do
    local c = counts[via[s]]
    need[c] = (need[c] or 0) + 1
    s = s - c
  end
  return need, best or 0
end

-- Take settings for "at least `target` of one item, as little over as
-- possible" (mail stacks cannot be split). Returns match, extra for
-- StartTake, or nil if the mailbox has none of the item.
local function AmountTake(key, target)
  local counts, total = {}, 0
  for i = 1, (GetInboxNumItems()) do
    local _, _, _, _, _, cod = GetInboxHeaderInfo(i)
    if (cod or 0) == 0 then
      for j = 1, MAX_RECEIVE do
        local itemName, itemID, _, count = GetInboxItem(i, j)
        if itemName and (itemID or itemName) == key then
          counts[#counts + 1] = count or 1
          total = total + (count or 1)
        end
      end
    end
  end
  if #counts == 0 then return end
  -- need = nil means "everything" (there is not more than asked for).
  local need = total > target and PickStacks(counts, target) or nil
  local amount = { target = target, got = 0 }
  return function(itemID, itemName, count)
    return (itemID or itemName) == key and (not need or (need[count] or 0) > 0)
  end, {
    amount = amount,
    onTake = function(i, j)
      local _, _, _, count = GetInboxItem(i, j)
      count = count or 1
      amount.got = amount.got + count
      if need then need[count] = (need[count] or 1) - 1 end
    end,
  }
end

-- Take at least `target` of one item, as little over as possible.
function ns.TakeAmount(key, name, target)
  target = math.floor(tonumber(target) or 0)
  if not key or target < 1 or not mailOpen or take then return end
  local match, extra = AmountTake(key, target)
  if match then StartTake(match, name, extra) end
end

-- Take every stack the test accepts, e.g. all items of a category.
function ns.TakeMatching(match, label)
  if match then StartTake(match, label) end
end

-- Collect the gold from every letter.
function ns.TakeGold()
  StartTake(nil, "gold")
end

-- True if the open mailbox has gold that can be collected (not COD).
local GOLD_ONLY = {}
function ns.HasGoldToTake()
  return mailOpen and FindNext(GOLD_ONLY) ~= nil
end

---------------------------------------------------------------------------
-- Send from the mailbox: take items out, attach them to new mail and send.
-- Used for "Send to..." (an amount of one item) and "Resend" (everything in
-- a returned letter, so it starts a new 30-day timer).
--
-- Works like doing it by hand: one attachment at a time from the bags
-- (splitting a stack for an exact amount), up to 12 per letter, then send
-- and wait for the server before the next letter. If the game refuses to
-- let an addon press Send, the attachments stay in the Send Mail form so
-- you can click Send yourself.
---------------------------------------------------------------------------
-- While running: { to, subject, items = { { key, name, left, sent } },
--                  money, mails, waiting, short }
local Box = C_Container

function ns.IsTaking() return take ~= nil or send ~= nil end

local function BagRange()
  return 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4)
end

-- The best unlocked bag stack of the item for sending `want` more:
-- exactly `want` if there is one, else the largest that fits (no split
-- needed), else the smallest bigger one (to split). Returns bag, slot, count.
local function FindBagStack(key, want)
  local first, last = BagRange()
  local fitB, fitS, fitC, bigB, bigS, bigC
  for bag = first, last do
    for slot = 1, (Box.GetContainerNumSlots(bag) or 0) do
      local info = Box.GetContainerItemInfo(bag, slot)
      if info and not info.isLocked then
        local hit = info.itemID == key
        if not hit and type(key) == "string" and info.itemID then
          hit = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(info.itemID)) == key
        end
        if hit then
          local c = info.stackCount or 1
          if c == want then return bag, slot, c end
          if c < want then
            if not fitC or c > fitC then fitB, fitS, fitC = bag, slot, c end
          elseif not bigC or c < bigC then
            bigB, bigS, bigC = bag, slot, c
          end
        end
      end
    end
  end
  if fitB then return fitB, fitS, fitC end
  return bigB, bigS, bigC
end

-- An empty slot in an ordinary bag, to put a split-off part of a stack in.
-- (The game attaches the whole original stack if you attach a split part
-- straight from the cursor, so the part has to go into the bags first.)
local function EmptyBagSlot()
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    local free, family = Box.GetContainerNumFreeSlots(bag)
    if (free or 0) > 0 and (family or 0) == 0 then
      for slot = 1, (Box.GetContainerNumSlots(bag) or 0) do
        if not Box.GetContainerItemInfo(bag, slot) then return bag, slot end
      end
    end
  end
end

local function SendFormEmpty()
  for j = 1, MAX_SEND do
    if GetSendMailItem(j) then return false end
  end
  return (GetSendMailMoney() or 0) == 0
end

local function FreeSendSlot()
  for j = 1, MAX_SEND do
    if not GetSendMailItem(j) then return j end
  end
end

local function ShowMailTab(n)
  local t = _G["MailFrameTab" .. n]
  if t and t:IsShown() and t.Click then t:Click() end
end

local function StopSend(msg)
  if send and msg then print(PREFIX .. msg) end
  send = nil
  ns.Changed()
end

local function SendDone()
  local parts = {}
  for _, it in ipairs(send.items) do
    if it.sent > 0 then table.insert(parts, it.sent .. " " .. it.name) end
  end
  local what = #parts > 0 and table.concat(parts, ", ") or "gold"
  local msg = string.format("sent %s to %s (%d letter(s)).", what, send.to, send.mails)
  if send.short then msg = msg .. " Some of it was not in your bags, or could not be mailed." end
  ShowMailTab(1)
  StopSend(msg)
end

local SendStep

local function SendLetter()
  if FreeSendSlot() == 1 and (send.money or 0) == 0 then return SendDone() end
  if (send.money or 0) > 0 then
    SetSendMailMoney(send.money)
    send.money = 0
  end
  local cost = (GetSendMailPrice and GetSendMailPrice() or 0) + (GetSendMailMoney() or 0)
  if GetMoney() < cost then
    return StopSend("stopped – not enough gold for postage. The rest is in the Send Mail form.")
  end
  if SendMailNameEditBox then SendMailNameEditBox:SetText(send.to) end
  if SendMailSubjectEditBox then SendMailSubjectEditBox:SetText(send.subject) end
  send.waiting = true
  send.mails = send.mails + 1
  local token = send.mails
  SendMail(send.to, send.subject, "")
  -- No answer from the server: most likely the game did not let the addon
  -- press Send. Everything is still attached, so the player can send it.
  C_Timer.After(10, function()
    if send and send.waiting and send.mails == token then
      StopSend("the letter was not sent. The items are in the Send Mail form – click Send to send them.")
    end
  end)
end

-- Attach one stack, then come back; send when the letter is full or done.
SendStep = function()
  if not send or send.waiting then return end
  if not mailOpen then return StopSend("stopped – the mailbox was closed.") end
  local it
  for _, x in ipairs(send.items) do
    if x.left > 0 then it = x; break end
  end
  local slot = FreeSendSlot()
  if not it or not slot then return SendLetter() end

  -- Step 2 of a split: once the split-off part is in its own bag slot,
  -- attach that.
  local sp = send.split
  if sp then
    local info = Box.GetContainerItemInfo(sp.bag, sp.slot)
    if info and not info.isLocked and (info.stackCount or 1) == sp.n then
      send.split = nil
      ClearCursor()
      Box.PickupContainerItem(sp.bag, sp.slot)
      ClickSendMailItemButton(slot)
      if CursorHasItem() then
        ClearCursor()
        it.left = 0
        send.short = true
      else
        it.left = it.left - sp.n
        it.sent = it.sent + sp.n
      end
      return C_Timer.After(0.3, SendStep)
    end
    sp.tries = sp.tries + 1
    if sp.tries > 15 then
      return StopSend("stopped – could not split the stack. The split-off part is in your bags.")
    end
    return C_Timer.After(0.2, SendStep)
  end

  local bag, bslot, count = FindBagStack(it.key, it.left)
  if not bag then
    -- Nothing (unlocked) left in the bags: wait a moment once, then give up.
    if not it.retried then
      it.retried = true
      return C_Timer.After(0.5, SendStep)
    end
    it.left = 0
    send.short = true
    return C_Timer.After(0, SendStep)
  end
  it.retried = nil
  ClearCursor()
  local n = math.min(count, it.left)
  if n < count then
    -- Step 1 of a split: move n of the stack into an empty bag slot.
    local eb, es = EmptyBagSlot()
    if not eb then
      return StopSend("stopped – need one free bag slot to split a stack for the exact amount.")
    end
    Box.SplitContainerItem(bag, bslot, n)
    Box.PickupContainerItem(eb, es)
    if CursorHasItem() then
      ClearCursor()
      return StopSend("stopped – could not split the stack.")
    end
    send.split = { bag = eb, slot = es, n = n, tries = 0 }
    return C_Timer.After(0.3, SendStep)
  end
  Box.PickupContainerItem(bag, bslot)
  ClickSendMailItemButton(slot)
  if CursorHasItem() then
    -- The game refused the attachment (e.g. soulbound): skip this item.
    ClearCursor()
    it.left = 0
    send.short = true
  else
    it.left = it.left - n
    it.sent = it.sent + n
  end
  C_Timer.After(0.3, SendStep)
end

-- items: { { key, name, count } }; money in copper (optional).
local function StartSend(to, subject, items, money)
  if not mailOpen or take or send then return end
  local list = {}
  for _, x in ipairs(items) do
    if x.count > 0 then
      table.insert(list, { key = x.key, name = x.name or "?", left = x.count, sent = 0 })
    end
  end
  if #list == 0 and (money or 0) == 0 then return end
  send = { to = to, subject = (subject and subject ~= "") and subject or "Items",
           items = list, money = money or 0, mails = 0 }
  ns.Changed()
  ShowMailTab(2)
  -- Give the bags a moment to receive what was just taken from the mail.
  C_Timer.After(0.6, SendStep)
end

-- Checks shared by both ways of sending. Returns an error text or nil.
local function SendProblem(to)
  if not mailOpen then return "open a mailbox first." end
  if take or send then return "busy – wait for the current take or send to finish." end
  if not Box or not Box.GetContainerItemInfo then return "sending is not supported on this game version." end
  if not to or to == "" then return "no recipient." end
  local me = (UnitName("player") or ""):lower()
  if to:lower() == me or to:lower():match("^([^%-]+)") == me then
    return "you can't send mail to yourself – pick another character."
  end
  if not SendFormEmpty() then return "clear the Send Mail form first (it already has attachments or gold)." end
end

-- Send `target` of one item (key = item ID or name) to `to`: takes at least
-- that many from the mail, then sends exactly that many (or what was there).
function ns.SendAmount(key, name, target, to)
  target = math.floor(tonumber(target) or 0)
  to = (to or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local problem = SendProblem(to)
  if problem then return print(PREFIX .. problem) end
  if not key or target < 1 then return end
  local match, extra = AmountTake(key, target)
  if not match then return print(PREFIX .. "there is no " .. tostring(name) .. " in this mailbox.") end
  extra.quiet = true
  extra.onDone = function()
    local n = math.min(target, extra.amount.got)
    if mailOpen and n > 0 then
      StartSend(to, name .. (n > 1 and (" x" .. n) or ""), { { key = key, name = name, count = n } })
    end
  end
  StartTake(match, name, extra)
end

-- For the Send dialog: how many of the item the open mailbox has (not COD),
-- and the first player who sent it (auction and system mail are skipped).
function ns.MailItemInfo(key)
  local total, sender = 0, nil
  if not mailOpen then return 0 end
  for i = 1, (GetInboxNumItems()) do
    local _, _, from, _, _, cod, _, _, _, _, _, canReply = GetInboxHeaderInfo(i)
    if (cod or 0) == 0 then
      for j = 1, MAX_RECEIVE do
        local name, itemID, _, count = GetInboxItem(i, j)
        if name and (itemID or name) == key then
          total = total + (count or 1)
          if not sender and canReply and from then sender = from end
        end
      end
    end
  end
  return total, sender
end

-- Inbox index of a returned letter, matched on sender, subject and expiry
-- (from a stored scan, so the MailTally window can point at it).
function ns.FindReturnedLetter(m)
  if not mailOpen or not m then return nil end
  local now = time()
  for i = 1, (GetInboxNumItems()) do
    local _, _, sender, subject, _, _, daysLeft, _, _, wasReturned = GetInboxHeaderInfo(i)
    if wasReturned and Plain(sender) == m.sender and Plain(subject) == (m.subject or "")
       and math.abs(now + (daysLeft or 0) * DAY - (m.expires or 0)) < 3600 then
      return i
    end
  end
end

-- True if letter i can be resent: returned, not COD, with items or gold.
function ns.CanResend(i)
  if not mailOpen or not i then return false end
  local _, _, sender, _, money, cod, _, itemCount, _, wasReturned = GetInboxHeaderInfo(i)
  return wasReturned and sender ~= nil and (cod or 0) == 0
     and ((itemCount or 0) > 0 or (money or 0) > 0) and true or false
end

function ns.ResendTarget(i)
  local _, _, sender = GetInboxHeaderInfo(i)
  return sender
end

-- Resend a returned letter: take everything out and send it to whoever it
-- came back from, in a new letter with a fresh 30-day timer.
function ns.ResendLetter(i)
  if not ns.CanResend(i) then return print(PREFIX .. "that letter can't be resent.") end
  local _, _, sender, subject, _, _, daysLeft = GetInboxHeaderInfo(i)
  local problem = SendProblem(sender)
  if problem then return print(PREFIX .. problem) end

  -- Recognise the letter by its header, since inbox positions shift.
  local function sameLetter(k)
    local _, _, s, sub, _, _, d, _, _, ret = GetInboxHeaderInfo(k)
    return ret and s == sender and sub == subject and math.abs((d or 0) - (daysLeft or 0)) < 0.01
  end
  local got, order, money = {}, {}, 0
  StartTake(function() return true end, "letter", {
    letter = sameLetter,
    money = true,
    quiet = true,
    onTake = function(k, j)
      if j then
        local name, itemID, _, count = GetInboxItem(k, j)
        local key = itemID or name
        if key then
          if not got[key] then
            got[key] = { key = key, name = name, count = 0 }
            table.insert(order, got[key])
          end
          got[key].count = got[key].count + (count or 1)
        end
      else
        local _, _, _, _, m = GetInboxHeaderInfo(k)
        money = money + (m or 0)
      end
    end,
    onDone = function()
      if mailOpen then StartSend(sender, subject, order, money) end
    end,
  })
end

---------------------------------------------------------------------------
-- Letters with items or gold that expire soon
---------------------------------------------------------------------------
-- Is the letter deleted on expiry (rather than sent back)? Letters recorded
-- before 1.2.5 only have the returned flag until the mailbox is opened again.
function ns.Deletes(m) return m.deletes or m.returned end

-- Returns one entry per character with letters expiring within `days`:
--   { char, count, first,          -- all expiring letters, earliest expiry
--     del, firstDel,               -- letters that are DELETED on expiry
--     ret, firstRet }              -- other letters: sent BACK to the sender
function ns.ExpiringSoon(days)
  local limit = time() + days * DAY
  local out = {}
  for _, c in ipairs(ns.SortedChars()) do
    local e = { char = c, count = 0, del = 0, ret = 0 }
    for _, m in ipairs(ns.AllMails(c)) do
      local valuable = #(m.items or {}) > 0 or (m.money or 0) > 0
      if valuable and m.expires and m.expires <= limit then
        e.count = e.count + 1
        if not e.first or m.expires < e.first then e.first = m.expires end
        if ns.Deletes(m) then
          e.del = e.del + 1
          if not e.firstDel or m.expires < e.firstDel then e.firstDel = m.expires end
        else
          e.ret = e.ret + 1
          if not e.firstRet or m.expires < e.firstRet then e.firstRet = m.expires end
        end
      end
    end
    if e.count > 0 then table.insert(out, e) end
  end
  return out
end

-- The game only lists about 100 letters at a time; the rest wait on the server
-- until there is room. Addons can see how many there are, but not what is in
-- them. Returns that number as of the character's last mailbox visit.
function ns.HiddenLetters(c)
  return math.max(0, (c.mailTotal or 0) - (c.mailCount or 0))
end

-- Days ahead to warn about; 0 turns the warning off.
function ns.WarnDays()
  local d = MailTallyDB.ui.warnDays
  if d == nil then return 3 end
  return d
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("MAIL_SHOW")
ev:RegisterEvent("MAIL_CLOSED")
ev:RegisterEvent("MAIL_INBOX_UPDATE")
ev:RegisterEvent("MAIL_SEND_SUCCESS")
ev:RegisterEvent("MAIL_FAILED")
ev:RegisterEvent("UI_ERROR_MESSAGE")

ev:SetScript("OnEvent", function(_, event, arg1, arg2)
  if event == "ADDON_LOADED" and arg1 == ADDON then
    MailTallyDB = MailTallyDB or {}
    MailTallyDB.chars = MailTallyDB.chars or {}
    MailTallyDB.log = MailTallyDB.log or {}
    MailTallyDB.ui = MailTallyDB.ui or {}
  elseif event == "PLAYER_LOGIN" then
    ns.Me()
    if hooksecurefunc then
      if SendMail then hooksecurefunc("SendMail", CaptureSend) end
      if TakeInboxItem then hooksecurefunc("TakeInboxItem", LogTake) end
      if TakeInboxMoney then hooksecurefunc("TakeInboxMoney", LogTakeMoney) end
      if AutoLootMailItem then
        hooksecurefunc("AutoLootMailItem", function(i)
          for j = 1, MAX_RECEIVE do LogTake(i, j) end
          LogTakeMoney(i)
        end)
      end
    end
    if ns.InitUI then ns.InitUI() end
  elseif event == "MAIL_SHOW" then
    mailOpen = true
    QueueScan()
  elseif event == "MAIL_INBOX_UPDATE" then
    QueueScan()
    -- The server has answered the last take: continue with the next stack.
    if take and take.waiting then
      take.waiting = false
      C_Timer.After(0.3, TakeStep)
    end
  elseif event == "MAIL_CLOSED" then
    if mailOpen then ScanInbox() end
    mailOpen = false
    if take then StopTake("stopped – the mailbox was closed.") end
    if send then StopSend("stopped – the mailbox was closed.") end
    ns.Changed()   -- hide the Take buttons
  elseif event == "MAIL_SEND_SUCCESS" then
    CommitSend()
    -- Our letter went through: attach the next one.
    if send and send.waiting then
      send.waiting = false
      C_Timer.After(0.5, SendStep)
    end
  elseif event == "MAIL_FAILED" then
    pending = nil
    if send and send.waiting then StopSend("the letter could not be sent.") end
  elseif event == "UI_ERROR_MESSAGE" then
    -- e.g. "Inventory is full": stop a running take-all.
    if take then StopTake("stopped – " .. tostring(arg2 or arg1)) end
  end
end)

---------------------------------------------------------------------------
-- Data for the window
---------------------------------------------------------------------------
-- All mail for a character: last scan + anything "in transit".
function ns.AllMails(c)
  local out = {}
  for _, m in ipairs(c.mails or {}) do table.insert(out, m) end
  for _, m in ipairs(c.incoming or {}) do table.insert(out, m) end
  return out
end

-- Characters sorted: yourself first, then alphabetically.
function ns.SortedChars()
  local me = MyKey()
  local list = {}
  for key, c in pairs(MailTallyDB.chars) do
    c.key = key
    table.insert(list, c)
  end
  table.sort(list, function(a, b)
    if a.key == me then return true end
    if b.key == me then return false end
    return a.key < b.key
  end)
  return list
end

-- Index: item ID -> { [character name] = count }, used in tooltips.
local index
function ns.ItemIndex()
  if index then return index end
  index = {}
  for _, c in ipairs(ns.SortedChars()) do
    for _, m in ipairs(ns.AllMails(c)) do
      for _, it in ipairs(m.items or {}) do
        if it.id then
          index[it.id] = index[it.id] or {}
          index[it.id][c.name] = (index[it.id][c.name] or 0) + (it.count or 1)
        end
      end
    end
  end
  return index
end

function ns.Changed()
  index = nil
  if ns.Refresh then ns.Refresh() end
  if ns.UpdateBadge then ns.UpdateBadge() end
end

function ns.DeleteChar(name)
  local c, key = ns.FindChar(name)
  if not c then return false end
  MailTallyDB.chars[key] = nil
  ns.Changed()
  return true
end
