# CopyCat SSD

Back up your iPhone to a USB SSD: photos and videos at full quality, plus contacts,
calendar, reminders, shared notes, WhatsApp and LINE chats. Plug in, tap one button; next time it only copies
what is new. Everything lands as **plain files**, so you can open the drive later in the
Files app, on a Mac or on Windows, without this app.

把 iPhone 备份到 USB SSD：原画质照片和视频，还有联系人、日历、提醒事项、分享进来的备忘录、WhatsApp 和 LINE 聊天。
插上按一下，下次只备份新的。备份出来都是普通档案，以后插上用「文件」App 或电脑就能直接看。

Free, no ads, no account, no tracking, nothing leaves your phone except to your own drive.
免费、无广告、不用注册、不追踪；资料只会写进你自己的 SSD。

**Download / 下载:** https://apps.apple.com/app/id6847020165

[![Download on the App Store](https://img.shields.io/badge/App%20Store-Download-0D96F6?style=flat&logo=apple&logoColor=white)](https://apps.apple.com/app/id6847020165)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-%E2%98%95-FFDD00?style=flat&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/lonnypang)

## Features

- **Back up** photos & videos (originals, Live Photos, edited versions; iCloud originals are downloaded first),
  contacts (`.vcf`), calendar (`.ics`), reminders (`.ics` + Excel-friendly `.csv`).
- **Notes**: Apple gives apps no access to Notes, so share a note to **CopyCat SSD** from the share sheet.
  Text becomes a `.txt`; a note with pictures becomes a folder with `note.txt` and the pictures.
- **Never deletes by itself**: deleting a photo on the phone never removes it from the SSD. To remove one from the SSD, use
  Delete in the album: it moves to `Recently Deleted/` on the SSD, where you can put it back or delete it permanently.
- **Album**: browse the SSD by month, pinch to change the grid like Photos, full-screen viewer with pinch zoom.
- **Restore** chosen photos/videos, a whole month or everything into the Photos app (anything already on the phone is skipped),
  **duplicate**, simple **colour adjust** (saved as a new file).
- **WhatsApp chats**: in WhatsApp open a chat → tap its name → **Export Chat** → share to **CopyCat SSD**. The export is
  unzipped into `Accounts/<name>/WhatsApp/<chat>/` (`_chat.txt` + photos, voice messages, videos, documents). The **Chats**
  tab searches every saved chat by word or name and opens the chat at that message; photos, videos and voice messages open in the app.
  Exporting the same chat again adds to it: new media is added, the older `_chat.txt` is kept in `Earlier exports/`, and the app
  shows all exports joined into one conversation with each message once (messages since cleared in WhatsApp stay visible).
  Limits (WhatsApp's): one chat per export, done by hand in WhatsApp; WhatsApp caps an export at about 10,000 messages with media
  (about 40,000 without); so export a long chat again before it grows past that, and the exports join up.
- **LINE chats**: in LINE open a chat → menu → **Settings** → **Export chat history** → share to **CopyCat SSD**. Saved as LINE wrote it
  in `Accounts/<name>/LINE/<chat>/_chat.txt`, shown, searched and joined like WhatsApp chats. LINE exports text only: photos,
  stickers and voice messages are just words like `[Photo]`, and the text can't be restored into LINE.
- **WeChat**: not possible, WeChat lets no other app read its chats. The Chats tab's **?** page explains WeChat's own (encrypted)
  backup, which can be saved to the same SSD.
- **iPad and iPhone Duo (unfolded)**: works in portrait and landscape and in resizable windows. On a wide screen,
  Backup shows two columns, the album adds columns instead of enlarging tiles, and Data and Chats use a two-pane
  layout (list on the left, contents on the right, like Notes). A narrow window or the folded Duo gets the phone layout.
- **Also back up**: tick contacts, calendar and/or reminders once; every Start Backup then saves them too (.vcf / .ics / .csv).
  If nothing changed since last time, no new file is written.
- **Files app folders**: under Also Back Up → Add Folder, pick folders from On My iPhone (e.g. Downloads), iCloud Drive or another
  provider; each Start Backup copies what is new or changed into `Files/<folder>/` (iCloud files are downloaded first).
  Nothing is deleted on the SSD; a changed file keeps its older copy in `Files/_Earlier versions/`. Browse, open, share or save
  a copy back to the phone from Data → Files.
- **Vault (encrypted)**: Data → Vault, with its own password (separate from the account password, Face ID optional).
  Everything inside is AES-256-GCM encrypted, file names included (`Vault/blobs/*.ccv` + an encrypted index); without the
  password nobody can open it — there is no recovery. It holds:
  - **Passwords** — on iOS 26 or later: Passwords app → ⋯ → Export Data to Another App → **CopyCat SSD**. Passwords,
    verification codes and passkeys go straight into the vault, encrypted, with no CSV in between (passkeys can't be restored
    to Passwords yet). iOS lets no app read them by itself, so export again after changes. A CSV from a Mac or another password
    manager can be imported too. Browse, search and copy entries, or export a CSV to import back on a Mac.
  - **Encrypted folders** — tap 🔒 on a Files-app folder under Also Back Up and it is backed up into the vault instead of
    as plain files.
- **Restore back**: from the Data tab, restore everything or a single item (new phone, or after a mistake).
  Anything already on the phone is skipped, so restoring twice is safe. Notes can't be written back directly: iOS doesn't let apps write to Notes.
- **Data tab**: open the contacts (A–Z index), calendar (month / 7-day / list), reminders and notes on the SSD right in the app — search them, switch to an older backup, and share or restore any single item (a note goes back to Notes through the share sheet).
- **English and Chinese**: follows the phone's language.
- **Several phones, one SSD**: each person gets their own folder, opened with Face ID or a password;
  on someone else's phone you can open your album with your password and copy photos into their Photos app.
  The password only locks the app, the files themselves are not encrypted.

## What ends up on the drive

```
<your folder>/
  Accounts/Lonny/
    Photos/2026/12/IMG_1234.HEIC
    Photos/2026/12/IMG_1234.MOV          ← Live Photo video
    Photos/2026/12/IMG_1234_edited.JPG   ← edited version (original kept too)
    Contacts/contacts-2026-12-14_1530.vcf
    Calendar/calendar-2026-12-14_1530.ics
    Reminders/reminders-2026-12-14_1530.ics / .csv
    Notes/2026-12-14 1530 Shopping list.txt
    WhatsApp/Mum/_chat.txt                ← one folder per exported chat, with its media
    LINE/Alice/_chat.txt                  ← the same for LINE, text only
    .ssd-backup/done.tsv                 ← what is already backed up
  .ssd-backup/accounts.json              ← names + salted password hashes
```

- The record of what is backed up lives **on the drive**, so a reinstall or a new phone never copies twice.
- Interrupted (unplugged, app closed)? Tap Start again; it resumes. Files are written as `.part` and renamed
  only when complete, so an unplugged drive never holds a half-written photo.

## Limits (iOS rules)

- Cannot start by itself when the drive is plugged in; open the app and tap Start, and stay in the app while it runs.
- Cannot read WhatsApp, LINE, WeChat, Messages or other apps' data by itself; WhatsApp and LINE chats come in one at a time through those apps' own chat export.
- Notes can only be added one at a time through the share sheet.

## Support

Questions, bugs, ideas: [open an issue](https://github.com/zero5phh-ops/copycat-ssd/issues).
Privacy: see [PRIVACY.md](PRIVACY.md) (short version: the app collects nothing).

If CopyCat SSD saved your photos, you can [buy me a coffee ☕](https://buymeacoffee.com/lonnypang).
觉得好用的话，可以[请我喝杯咖啡 ☕](https://buymeacoffee.com/lonnypang)。App 里永远不会有付费或广告。

## Build

Xcode 16+ (synchronized folders), iOS 17+. Open `CopyCatSSD.xcodeproj`, set your own team and an app group
(`group.<your bundle id>` in both `.entitlements` files and `SharedInbox.swift` / `ShareViewController.swift`), run.
Format the SSD as exFAT to share it between Windows and Mac.

Icon: drawn in code (`CopyCatSSD/LogoMark.swift`), rendered by `tools/render_icon.sh`.
Design mockups: `design/` (FigCraft file + `build.sh`).

## License

MIT
