# Changelog

## 1.2.5

- The Mailbox full tooltip says whose mailbox the numbers are for.
- The chat warning on login is now only about mail that will be **deleted** within
  24 hours. Mail that goes back to the sender is not lost; it still shows in the
  window, on the minimap badge and with `/mtl warn`.
- Fix: mail that cannot be returned, such as auction mail, was listed as going back
  to the sender. It is now marked as deleted on expiry, after your next mailbox visit.

## 1.2.4

- **Mailbox full** notice: when a character has more letters than the game shows
  at once, the window says how many are not shown yet. The message after Take and
  Collect gold mentions it too, since more items may appear as you make room.

## 1.2.3

- Less chat spam: the expiry warning in chat now comes only on login, and only
  for mail that expires within 24 hours (no more hourly repeats). The window and
  the minimap badge still follow the Warn slider; `/mtl warn` lists everything.
- New **Chat** checkbox in the window to turn the chat warning off.
- Tooltip on the **Group** checkbox.

## 1.2.2

- Shift-click search: click in the search box, then shift-click an item (in your
  bags, a chat link, ...) to search for it, like the Auction House search.
- The MailTally and Collect gold buttons move next to an opened letter instead
  of being hidden behind it. Resend is shown under them.
- Fix: Resend did not appear when you switched to a returned letter while
  another letter was open.

## 1.2.1

- The Type and Char: filters and the search box are reset when you log in or
  switch character, instead of following you to the next character.
- Picking a character with the Char: button clears the Type filter and the
  search box, so the new character's mail is not hidden by old filters.

## 1.2.0

- By character tab: pick one character or all (the "Char:" button).
- Send to...: right-click Take on an item, choose an amount and a recipient. MailTally
  takes the items out, splits a stack if needed and mails exactly that many.
  Splitting needs one free bag slot.
- Resend: open a returned letter at the mailbox and click Resend to send everything
  back in a new letter with a fresh 30-day timer, instead of letting it be deleted.
  Also in the right-click menu of returned letters (By character, Group off).
- The window is a bit wider to fit the new button.
- Pick button in the Send dialog: your alts (with surname once seen on a letter),
  recently mailed and friends. Any other name can be typed.
- Autocomplete in the To field: alts, everyone you have mailed, friends and guild.

## 1.1.0

- Take a set amount: right-click Take on an item and enter a number (e.g. 200
  Runecloth). Never takes less: picks the stacks that go over by as little as
  possible, since the amount is usually needed for a craft or a split.
- The minimap badge now updates as soon as the Warn slider is moved.

## 1.0.0 – first release

- Account-wide record of every character's mailbox, updated when you open a mailbox.
- Tabs: All items, By character (grouped or per slot), Sales and Log.
- Search, item type filter and totals across characters.
- Auction prices (Auctionator / TSM) and vendor prices.
- Take all for one item or a whole item type, and Collect gold. COD mail is skipped.
- Expiry warnings split into deleted and returned mail, in the window, in chat and on
  the minimap button; threshold slider 0–30 days.
- Auction sales income: today, 7 days, 30 days and per item.
- "In transit" tracking for mail sent to your own characters.
- Item tooltips show which characters have the item in mail.
- Tips window on first load.
