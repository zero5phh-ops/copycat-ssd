# CopyCat SSD

A tiny iOS app that backs up your iPhone's photos and videos — plus contacts and
calendar — to a USB SSD. Plug in, tap one button; next time it only copies
what is new. Everything lands as plain files, so you can open the drive later
in the Files app, on a Mac or on Windows without this app.

一个小小的 iOS app：把照片、视频（还有联系人、日历）备份到 USB SSD。插上按一下，
下次只备份新的。备份出来都是普通档案，以后插上用「文件」App 或电脑就能直接看。

## Features

- **Back up**: photos & videos (originals, Live Photos, edited versions), contacts (.vcf), calendar (.ics).
- **Album**: browse what is on the SSD by month, full-screen photos and videos, share.
- **Adjust**: brightness / contrast / saturation / warmth + presets; saved as a new `_adj.HEIC`, the original is never touched.
- **Duplicate**: `_copy` next to the original.
- **Restore**: pick photos/videos and put them back into the phone's Photos app.
- **Never deletes**: deleting on the phone never removes anything from the SSD, and a
  restored photo is recognised on the next backup instead of being copied twice.

## What ends up on the drive

```
<your folder>/
  Photos/2026/12/IMG_1234.HEIC
  Photos/2026/12/IMG_1234.MOV          ← Live Photo video
  Photos/2026/12/IMG_1234_edited.JPG   ← edited version (original kept too)
  Contacts/contacts-2026-12-14_1530.vcf
  Calendar/calendar-2026-12-14_1530.ics
  .ssd-backup/done.tsv                 ← what is already backed up
```

- Originals at full quality (HEIC/ProRAW/DNG/4K video), pulled from iCloud if the
  phone only keeps a thumbnail.
- The record of what is backed up lives **on the drive**, so a reinstall, a new
  phone or several phones sharing one drive never copy twice.
- Interrupted (unplugged, app closed)? Tap Start again — it resumes.

## Limits (iOS rules, not ours)

- Cannot start by itself when the drive is plugged in; open the app and tap Start.
  Stay in the app while it runs (the screen will not auto-lock).
- Cannot read WhatsApp, Messages or other apps' data — use a computer backup.

## Build

Xcode 16+ (uses synchronized folders), iOS 17+. Open `CopyCatSSD.xcodeproj`, set
your own team, run. Format the SSD as exFAT to share it with Windows and Mac.

Icon: drawn in code (`CopyCatSSD/LogoMark.swift`), rendered by `tools/render_icon.sh`.
Design mockups: `design/` (FigCraft file + `build.sh` that regenerates it).

## License

MIT

## Accounts (several phones, one SSD)

- Each person has a folder `Accounts/<name>/` (Photos, Contacts, Calendar and its own backup record).
  The list of accounts with salted PBKDF2 password hashes is in `.ssd-backup/accounts.json` on the drive.
- Each phone remembers which account is "this phone's"; backups go only there.
- The album opens with Face ID (on the phone that owns the account) or the account password (on any phone),
  and locks again whenever the app goes to the background. From there you can restore photos into that phone's Photos.
- The password only locks the app. Files stay ordinary files, so a computer can open them, and a forgotten password never loses photos.
- Backups made before accounts existed are moved (not copied, not deleted) into the first account created.

## Reminders and Notes

- **Reminders**: 「导出提醒事项」 writes every list (done and not done) to `Accounts/<name>/Reminders/` as `.ics` (VTODO, opens in calendar/to-do apps) and `.csv` (opens in Excel; UTF-8 with BOM).
- **Notes**: Apple gives apps no access to Notes, so there is no automatic backup. Instead, the share sheet has a
  **CopyCat SSD** entry (extension `ShareToSSD`). Text only becomes `Notes/<date> <first line>.txt`; a note with
  pictures or files becomes a folder holding `note.txt` and them. If the extension can't reach the SSD, the note waits
  in the app group's Inbox and the app moves it onto the SSD the next time it opens with the drive plugged in.
  App group: `group.com.lonnypang.ssdbackup`.
