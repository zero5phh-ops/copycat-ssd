# CopyCat SSD — Privacy Policy

_Last updated: 16 December 2026_

**CopyCat SSD collects no data.** It has no servers, no analytics, no ads, no tracking and no account with us.

- **What the app reads, and only after you allow it:** your photos and videos, contacts, calendars and reminders.
  It reads them only to copy them, as files, to the folder you choose on your own drive (usually a USB SSD).
- **Where your data goes:** only to that folder. Nothing is sent over the internet. (Photos kept only in iCloud are
  downloaded by iOS onto your phone first, through Apple's own Photos service.)
- **Notes you share to the app** are saved into the same folder. If the drive is not reachable at that moment, the note
  waits inside the app on your phone until the drive is plugged in, then it is moved there.
- **Accounts and passwords** stay on your drive and phone. Passwords are stored only as salted hashes (PBKDF2), never
  in plain text. Face ID is handled by iOS; the app never sees your face data. The password only locks the app: the
  backed-up files are ordinary files that anyone holding the drive can open, so keep the drive somewhere safe.
- **The vault:** passwords, passkeys and verification codes you choose to export from the Passwords app, and folders you
  choose to encrypt, are saved only in the vault on your drive, encrypted (AES-256-GCM) with your vault password. The app
  receives them only when you pick CopyCat SSD in the Passwords app's export. They are never sent anywhere, and nobody,
  including the developer, can open the vault without that password.
- **Restore** puts photos you choose back into the Photos app on the phone you are using.
- **Deleting:** the app never deletes anything from your drive by itself. Photos and videos are removed only when you
  delete them in the album and then choose Delete Permanently in Recently Deleted. Uninstalling the app removes its settings from the phone.
- **Children:** the app is not aimed at children and collects nothing from anyone.

Questions: [open an issue on GitHub](https://github.com/zero5phh-ops/copycat-ssd/issues).

---

# 隐私政策（中文）

**CopyCat SSD 不收集任何资料。** 没有服务器、没有分析、没有广告、不追踪，也不需要注册。

- 在你允许之后，app 才会读取你的照片和视频、联系人、日历和提醒事项，而且只是把它们复制成档案，存到你选的硬盘资料夹（通常是 USB SSD）。
- 资料只会去那个资料夹，不会经网络送到任何地方。只存在 iCloud 的照片，会由 iOS 先下载到手机。
- 分享进来的备忘录也存进那个资料夹。当下连不上硬盘时，会先暂存在手机里的 app 中，插上硬盘后再搬过去。
- 账号和密码只存在你的硬盘和手机上。密码只存加盐哈希（PBKDF2），不存原文。Face ID 由 iOS 处理，app 看不到你的脸部资料。
- 密码只锁 app：备份出来的是普通档案，拿到硬盘的人就能打开，请把硬盘放在安全的地方。
- 保险箱：你从「密码」App 导出的密码、通行密钥和验证码，以及你选择加密的资料夹，只存在你硬盘上的保险箱里，用你的保险箱密码加密（AES-256-GCM）。只有你自己在「密码」App 选择导出到 CopyCat SSD，app 才会收到它们；不会送到任何地方，没有保险箱密码谁都打不开，包括开发者。
- app 不会自己删除硬盘上的任何东西。只有你在相簿里按删除，再到「最近删除」按永久删除，照片和视频才会从硬盘上删掉。删掉 app 只会清掉手机上的设定。

有问题请到 [GitHub 开 issue](https://github.com/zero5phh-ops/copycat-ssd/issues)。
