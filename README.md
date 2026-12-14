# SSD Backup (working name)

A tiny iOS app that backs up your iPhone's photos and videos — plus contacts and
calendar — to a USB SSD. Plug in, tap one button; next time it only copies
what is new. Everything lands as plain files, so you can open the drive later
in the Files app, on a Mac or on Windows without this app.

一个小小的 iOS app：把照片、视频（还有联系人、日历）备份到 USB SSD。插上按一下，
下次只备份新的。备份出来都是普通档案，以后插上用「文件」App 或电脑就能直接看。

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

Xcode 16+ (uses synchronized folders), iOS 17+. Open `SSDBackup.xcodeproj`, set
your own team, run. Format the SSD as exFAT to share it with Windows and Mac.

## License

MIT
