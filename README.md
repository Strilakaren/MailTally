# MailTally

**Know what is in the mailbox on every character – without logging in to each one.**

MailTally is a World of Warcraft: Forever addon that keeps an account-wide record of
the mail on all your characters: items, gold, who sent it and when it expires. It
remembers the last state of every mailbox, so you can search your alts' mail from
anywhere, see what your stock is worth, collect items by type in one click, and get
warned before mail is deleted.

![All items: everything in mail across characters, with estimated value](media/search-totals.png)

## Features

- **All items** – everything in mail across all characters, summed per item, with who
  holds how many and an estimated value.
- **By character** – each character's mailbox and when it was last checked. Group by
  item type (one row per item with total, letter count and earliest expiry) or show
  every attachment slot, for all characters or just one.
- **Search and type filter** – filter by name, sender or character, and by type:
  cloth, leather & skins, metal & stone, herbs, cooking, elemental, enchanting,
  consumables, gear, recipes and more. Totals across all characters are shown on top.
  Click in the search box and shift-click an item to search for it.
- **Prices** – auction prices from [Auctionator](https://www.curseforge.com/wow/addons/auctionator)
  or TradeSkillMaster if installed, otherwise vendor prices.
- **Take all / Collect gold** – at a mailbox, take every stack of one item, every item
  of a type (e.g. all herbs for an alchemist or a herb bank), or all the gold.
  Right-click Take to take at least a set amount (e.g. 200 Runecloth): since mail
  stacks can't be split, it picks the stacks that go over by as little as possible.
  COD mail is always skipped.
- **Send to...** – right-click Take, choose an amount and a recipient (pre-filled
  with the sender; type any name, or use **Pick** for your alts, people you mailed
  recently and friends). MailTally takes the items out, splits a stack if needed
  and mails exactly that many, 12 attachments per letter.
- **Resend returned mail** – a letter that was already returned is deleted when it
  expires. Open it at the mailbox and click **Resend**: everything goes back to the
  other character in a new letter with a fresh 30-day timer.
- **Expiry warnings** – split by what actually happens when mail expires:
  **red** = will be **deleted** (already returned once, or auction mail), **orange** = will be sent
  back to the sender. Shown in the window and as a badge on the minimap button
  (threshold adjustable from 0 to 30 days). On login, chat warns once about mail
  that will be deleted within 24 hours; untick **Chat** in the window to turn that off.
- **Full mailbox notice** – the game only shows about 100 letters at a time. If a
  character has more, MailTally shows how many are not shown yet. Their contents
  are missing from the totals and expiry warnings until you make room.
- **Sales** – gold from auctions you sold, today / 7 days / 30 days, and which items
  earned the most.
- **In transit** – mail sent to your own alts shows up on them right away.
- **Log** – everything sent, taken and sold.
- **Item tooltips** – any item tooltip shows which characters have it in mail.

![Expiry warnings split into deleted and returned mail](media/expiry-warning.png)

![Sales tab with auction income](media/sales.png)

![By character tab with the Char: picker](media/char-filter.png)

![Take an amount: type how many you need](media/take-amount.png)

![Send to... dialog with the Pick menu for recipients](media/send-dialog.png)

![Resend button next to a returned letter](media/resend.png)

## Installation

1. Download the latest release zip (or clone this repository).
2. Put the `MailTally` folder in `World of Warcraft\_forever_\Interface\AddOns\`
   so that `MailTally.toc` is directly inside it.
3. Start the game and open a mailbox once on each character.

If the addon is listed as *out of date*, tick **Load out of date AddOns** on the
character select screen.

## Usage

Open the window with the envelope on the minimap, the **MailTally** button next to
the mailbox, or `/mtl` (also `/mtally`, `/mailtally`). Click **?** in the window for
a short guide.

| Command | Effect |
|---|---|
| `/mtl` | Open/close the window |
| `/mtl help` | Show the tips window |
| `/mtl warn <days>` | Expiry warning threshold, 0–30 (`0` = off) |
| `/mtl minimap` | Show/hide the minimap button |
| `/mtl delete Name[-Realm]` | Remove a character from the data |
| `/mtl clearlog` | Clear the log |

## How it works

- **Observing, not polling.** The game only exposes a mailbox while you stand at it.
  MailTally listens for `MAIL_SHOW` / `MAIL_INBOX_UPDATE`, debounces the burst of
  updates, and snapshots the inbox into account-wide `SavedVariables`. Everything else
  is built from those snapshots.
- **Logging without taint.** Sending and taking are observed with `hooksecurefunc`
  on `SendMail`, `TakeInboxItem`, `TakeInboxMoney` and `AutoLootMailItem`, so the
  game's own functions are never replaced.
- **Taking safely.** Take all works as a queue: one stack at a time, waiting for the
  server's inbox update (with a timeout fallback) before the next. It stops on full
  bags, a closed mailbox or a game error, and never opens COD mail.
- **Sending.** Send to... and Resend run the same queue, then attach one stack at a
  time from the bags (for an exact amount, the split-off part is put in an empty bag slot first, since
  the game attaches the whole stack if a split part is attached from the cursor), send, and
  wait for `MAIL_SEND_SUCCESS` before the next letter. If the game ever blocks the
  addon from pressing Send, the attachments stay in the Send Mail form for you.
- **Expiry rules.** Each letter's expiry is stored as an absolute time. Letters that
  were already returned, or cannot be returned (`InboxItemCanDelete`), are flagged,
  because those are deleted instead of returned.
- **Item types** come from `GetItemInfoInstant` class/subclass IDs, so filtering works
  without the item cache.

## Security and privacy

- No network or addon-to-addon communication: all data stays in your own
  `SavedVariables` file.
- Text written by other players (sender names, subjects) is shown as plain text, so a
  letter cannot inject colors, links or icons into the window.
- COD mail is never opened automatically, so nobody can make the addon pay for mail.
- The log is capped, and the game only lists about 100 letters at a time, so mail spam
  cannot grow the data without bound.

## Project structure

| File | Contents |
|---|---|
| `MailTally.toc` | Addon metadata and load order |
| `Core.lua` | Data storage, inbox scanning, send/take/sale logging, take queue, expiry data |
| `UI.lua` | Window, tabs, filters, prices, minimap button, mailbox buttons, tooltips, slash commands |
| `.github/workflows/release.yml` | Builds a release zip when a version tag is pushed |

## Releasing

Push a tag like `v1.1.0`. The GitHub Action packages the addon with the
[BigWigs packager](https://github.com/BigWigsMods/packager) and attaches the zip to a
GitHub release. To also upload to CurseForge, add `## X-Curse-Project-ID: <id>` to
`MailTally.toc` and a `CF_API_KEY` repository secret.

## About this project

MailTally was built by me with the help of Claude (Anthropic's AI assistant) as a
pair-programmer. I defined the features, tested every version in game, and drove the
design from real use (for example, splitting expiry warnings into "deleted" and
"returned" after noticing the original warning was misleading).

## License

[MIT](LICENSE)
