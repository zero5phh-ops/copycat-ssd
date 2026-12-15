import Photos
import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var engine: BackupEngine
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var accounts: AccountStore
    @State private var showSetup = false
    @State private var picking = false
    @State private var pickError: String?
    @State private var extrasBusy = false
    @State private var extrasLines: [String] = []
    @State private var showExtras = false
    @ObservedObject private var files = FilesBackup.shared

    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        ScrollView {
            Group {
                if hSize == .regular {
                    // iPad / unfolded iPhone Duo: where it goes and what goes on the left,
                    // the numbers and the start button on the right.
                    VStack(spacing: 18) {
                        header
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 14) {
                                driveCard
                                photoAuthNotice
                                extrasCard
                            }
                            .frame(maxWidth: .infinity)
                            VStack(spacing: 14) {
                                runSection
                                footer
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: 1100)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: 14) {
                        header
                        driveCard
                        photoAuthNotice
                        runSection
                        extrasCard
                        footer
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .onAppear { engine.refreshCounts(root: accounts.myFolder) }
        .sheet(isPresented: $showSetup) { AccountSetupView() }
        .sheet(isPresented: $showExtras) { ExtrasPicker().presentationDetents([.medium, .large]) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do {
                    try drive.choose(url)
                    pickError = nil
                    accounts.load(root: drive.availableURL)
                    engine.refreshCounts(root: accounts.myFolder)
                    Task { await library.reload(root: accounts.viewingFolder) }
                } catch {
                    pickError = String(localized: "记不住这个资料夹：\(error.localizedDescription)")
                }
            case .failure(let error):
                pickError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var runSection: some View {
        statsCard
        if files.phase != .idle { filesProgressCard }
        if engine.phase != .idle { progressCard }
        if engine.phase == .idle && files.phase == .idle { startButton }
        if let message = engine.message {
            Text(message).font(.subheadline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
        }
        if !engine.errors.isEmpty { errorsCard }
    }

    @ViewBuilder
    private var footer: some View {
        Label("在手机删掉的照片，SSD 里永远保留", systemImage: "lock.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.sub)
            .padding(.top, 4)
        Text("备份时请留在这个画面，屏幕不会自动锁。原画质原档；放在 iCloud 的会先下载原档。")
            .font(.caption)
            .foregroundStyle(Theme.sub)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            LogoMark(size: 46)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("CopyCat SSD").font(.system(size: 22, weight: .bold))
                Text("插上就备份，只复制新的").font(.footnote).foregroundStyle(Theme.sub)
            }
            Spacer()
        }
        .padding(.top, 12)
    }

    // MARK: Drive

    private var driveCard: some View {
        CardBox {
            HStack(spacing: 12) {
                Image(systemName: drive.isAvailable ? "externaldrive.fill.badge.checkmark" : "externaldrive")
                    .font(.system(size: 20))
                    .foregroundStyle(drive.isAvailable ? Theme.green : Theme.sub)
                    .frame(width: 42, height: 42)
                    .background(RoundedRectangle(cornerRadius: 12).fill(drive.isAvailable ? Theme.green.opacity(0.12) : Theme.track))
                VStack(alignment: .leading, spacing: 3) {
                    if let name = drive.folderName {
                        Text([drive.volumeName, name].compactMap { $0 }.joined(separator: " › "))
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Circle().fill(drive.isAvailable ? Theme.green : Theme.sub.opacity(0.5)).frame(width: 7, height: 7)
                            Text(drive.isAvailable ? "已连接\(freeText)" : "没插上（插上会自动认到）")
                                .font(.footnote).foregroundStyle(Theme.sub)
                        }
                    } else {
                        Text("还没选备份位置").font(.system(size: 16, weight: .semibold))
                        Text("插上 SSD，再选一个资料夹").font(.footnote).foregroundStyle(Theme.sub)
                    }
                }
            }
            if drive.isAvailable, let used = usedFraction {
                ProgressTrack(value: used, height: 8)
            }
            if drive.isAvailable { accountRow }
            Button(drive.hasChosenFolder ? "换一个资料夹" : "选择 SSD 上的资料夹") { picking = true }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.orange)
                .disabled(engine.phase != .idle)
            if let pickError {
                Text(pickError).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var accountRow: some View {
        Divider()
        if let me = accounts.me {
            HStack {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(Theme.orange)
                Text("备份到「\(me.name)」的账号").font(.system(size: 14, weight: .medium))
                Spacer()
                Button("换账号") { showSetup = true }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.orange)
                    .disabled(engine.phase != .idle)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(accounts.accounts.isEmpty ? "先建一个账号：SSD 可以给几台手机共用，每个人的照片分开放。"
                                               : "这台手机还没选账号。")
                    .font(.footnote).foregroundStyle(Theme.sub)
                Button(accounts.accounts.isEmpty ? "新建账号" : "新建 / 登入账号") { showSetup = true }
                    .buttonStyle(PillButtonStyle())
            }
        }
    }

    private var freeText: String {
        guard let free = drive.freeBytes else { return "" }
        if let total = drive.totalBytes { return String(localized: " · 剩余 \(formatBytes(free)) / \(formatBytes(total))") }
        return String(localized: " · 剩余 \(formatBytes(free))")
    }

    private var usedFraction: Double? {
        guard let free = drive.freeBytes, let total = drive.totalBytes, total > 0 else { return nil }
        return Double(total - free) / Double(total)
    }

    // MARK: Photos

    @ViewBuilder
    private var photoAuthNotice: some View {
        switch engine.photoAuth {
        case .notDetermined:
            Button("允许读取照片") {
                Task { await engine.requestPhotoAccess(); engine.refreshCounts(root: accounts.myFolder) }
            }
            .buttonStyle(PillButtonStyle(filled: false))
        case .denied, .restricted:
            notice("没有照片权限。到 设置 → CopyCat SSD → 照片，选「完全访问」。", .red)
        case .limited:
            notice("⚠️ 目前只允许访问「部分照片」，只会备份你选过的。要全部备份：设置 → CopyCat SSD → 照片 → 完全访问。", .orange)
        default:
            EmptyView()
        }
    }

    private func notice(_ text: LocalizedStringKey, _ color: Color) -> some View {
        Text(text).font(.footnote).foregroundStyle(color).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }

    private var statsCard: some View {
        CardBox {
            HStack(spacing: 0) {
                stat("手机里", engine.libraryCount, false)
                Divider().frame(height: 46)
                stat("已备份", engine.backedUpCount, false)
                Divider().frame(height: 46)
                stat("待备份", engine.pendingCount, true)
            }
        }
    }

    private func stat(_ title: LocalizedStringKey, _ value: Int?, _ accent: Bool) -> some View {
        VStack(spacing: 6) {
            Text(value.map { $0.formatted() } ?? "—")
                .font(.system(size: 24, weight: .bold).monospacedDigit())
                .foregroundStyle(accent && (value ?? 0) > 0 ? Theme.orange : Theme.ink)
            Text(title).font(.caption).foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity)
    }

    private var progressCard: some View {
        CardBox {
            if engine.phase == .scanning {
                HStack { ProgressView(); Text("正在对照 SSD 上的记录…").font(.subheadline) }
            } else {
                HStack {
                    Text(engine.phase == .stopping ? "正在停止…" : "正在备份").font(.system(size: 16, weight: .bold))
                    Spacer()
                    Text("\(engine.sessionDone + engine.sessionFailed) / \(engine.sessionTotal)")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.sub)
                }
                ProgressTrack(value: Double(engine.sessionDone + engine.sessionFailed) / Double(max(engine.sessionTotal, 1)))
                Text(engine.currentName).font(.system(size: 13, weight: .medium)).lineLimit(1)
                HStack {
                    Text("已写入 \(formatBytes(engine.bytesThisRun))")
                    Spacer()
                    Text("\(formatBytes(Int64(engine.bytesPerSecond)))/秒")
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.sub)
                Button { engine.stop() } label: { Label("停止", systemImage: "stop.fill") }
                    .buttonStyle(PillButtonStyle(filled: false))
                    .disabled(engine.phase == .stopping)
            }
        }
    }

    private var startButton: some View {
        Button {
            guard let url = accounts.myFolder else { return }
            extrasBusy = true
            Task {
                // Contacts / calendar / reminders first (a few seconds), then the photos.
                extrasLines = await ExtrasExporter.runSelected(root: url)
                extrasBusy = false
                // Encrypted folders need the vault open: ask Face ID once, before copying.
                if files.hasEncrypted, Vault.shared.exists(url), !Vault.shared.isUnlocked(url) {
                    _ = await Vault.shared.unlockWithFace(url)
                }
                extrasLines += await files.run(root: url)
                engine.start(root: url)
            }
        } label: {
            if extrasBusy { HStack { ProgressView().tint(.white); Text("正在备份联系人、日历…") } } else { Text("开始备份") }
        }
        .buttonStyle(PillButtonStyle())
        .disabled(accounts.myFolder == nil || !engine.canUseLibrary || extrasBusy)
        .opacity(accounts.myFolder == nil || !engine.canUseLibrary ? 0.45 : 1)
    }

    // MARK: Extras

    private var extrasCard: some View {
        CardBox {
            Button { showExtras = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "tray.full").foregroundStyle(Theme.orange).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一起备份").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
                        Text(extrasSummary).font(.footnote).foregroundStyle(Theme.sub).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.sub)
                }
            }
            ForEach(Array(extrasLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .disabled(engine.phase != .idle || extrasBusy)
    }

    private var filesProgressCard: some View {
        CardBox {
            if files.phase == .scanning {
                HStack { ProgressView(); Text("正在对照文件「\(files.current)」…").font(.subheadline).lineLimit(1) }
            } else {
                HStack {
                    Text(files.phase == .stopping ? "正在停止…" : "正在备份文件").font(.system(size: 16, weight: .bold))
                    Spacer()
                    Text("\(files.done) / \(files.total)").font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.sub)
                }
                ProgressTrack(value: Double(files.done) / Double(max(files.total, 1)))
                Text(files.current).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text("已写入 \(formatBytes(files.bytes))").font(.footnote.monospacedDigit()).foregroundStyle(Theme.sub)
                Button { files.stop() } label: { Label("停止", systemImage: "stop.fill") }
                    .buttonStyle(PillButtonStyle(filled: false))
                    .disabled(files.phase == .stopping)
            }
        }
    }

    private var extrasSummary: String {
        _ = showExtras   // re-read after the picker closes
        var on = ExtrasExporter.Extra.allCases.filter(\.isOn).map(\.title)
        if !files.sources.isEmpty { on.append(String(localized: "文件 \(files.sources.count) 个资料夹")) }
        return on.isEmpty ? String(localized: "只有照片和视频")
                          : String(localized: "照片和视频 + \(on.joined(separator: "、"))")
    }

    private var errorsCard: some View {
        CardBox {
            Text("失败的项目（\(engine.errors.count)）").font(.system(size: 15, weight: .bold))
            ForEach(Array(engine.errors.suffix(30).enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption).foregroundStyle(Theme.sub)
            }
        }
    }
}

/// Tick what goes along with "Start Backup".
struct ExtrasPicker: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("alsoBackup.contacts") private var contacts = false
    @AppStorage("alsoBackup.calendar") private var calendar = false
    @AppStorage("alsoBackup.reminders") private var reminders = false
    @State private var denied: String?
    @ObservedObject private var files = FilesBackup.shared
    @EnvironmentObject private var accounts: AccountStore
    @State private var pickingFolder = false
    @State private var folderError: String?
    @State private var needVault = false

    private func toggleLock(_ s: FilesBackup.Source) {
        if s.isEncrypted { files.setEncrypted(s, false); return }
        guard let root = accounts.myFolder, Vault.shared.exists(root) else { needVault = true; return }
        files.setEncrypted(s, true)
    }

    private func binding(_ e: ExtrasExporter.Extra) -> Binding<Bool> {
        switch e {
        case .contacts: return $contacts
        case .calendar: return $calendar
        case .reminders: return $reminders
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ExtrasExporter.Extra.allCases) { e in
                        let on = binding(e)
                        Button {
                            if on.wrappedValue { on.wrappedValue = false; return }
                            Task {
                                if await e.requestAccess() { on.wrappedValue = true; denied = nil }
                                else { denied = String(localized: "没有权限：到 设置 → CopyCat SSD 打开「\(e.title)」") }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: e.icon).foregroundStyle(Theme.orange).frame(width: 24)
                                Text(e.title).foregroundStyle(Theme.ink)
                                Spacer()
                                Image(systemName: on.wrappedValue ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22))
                                    .foregroundStyle(on.wrappedValue ? Theme.orange : Theme.sub.opacity(0.5))
                            }
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let denied { Text(denied).foregroundStyle(.red) }
                        Text("勾选的会在按「开始备份」时一起存进 SSD；没有改动就不会多存一份。要看或恢复回手机：到「资料」。")
                    }
                }
                Section {
                    ForEach(files.sources) { s in
                        HStack(spacing: 12) {
                            Image(systemName: s.place == "iCloud Drive" ? "icloud" : "folder").foregroundStyle(Theme.orange).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).foregroundStyle(Theme.ink)
                                Text(s.place).font(.caption).foregroundStyle(Theme.sub)
                            }
                            Spacer()
                            Button { toggleLock(s) } label: {
                                Image(systemName: s.isEncrypted ? "lock.fill" : "lock.open")
                                    .font(.system(size: 18))
                                    .foregroundStyle(s.isEncrypted ? Theme.orange : Theme.sub.opacity(0.6))
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(.borderless)
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.orange)
                        }
                        .swipeActions {
                            Button(role: .destructive) { files.remove(s) } label: { Text("不再备份") }
                        }
                    }
                    Button { pickingFolder = true } label: {
                        Label("添加资料夹", systemImage: "plus.circle.fill").foregroundStyle(Theme.orange)
                    }
                } header: {
                    Text("「文件」App 里的资料夹")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let folderError { Text(folderError).foregroundStyle(.red) }
                        Text("按 🔒 = 这个资料夹加密存进「保险箱」，只有输入保险箱密码（或面容 ID）才看得到；之前已经存成普通文件的不会删。")
                        Text("可以选「我的 iPhone」里的资料夹（例如 Downloads），也可以选整个 iCloud 云盘。只复制新的和改过的；手机上删掉的文件，SSD 上照样保留。iCloud 里还没下载的文件会先下载，最好连着 Wi-Fi。往左滑可以不再备份某个资料夹（SSD 上已有的不会删）。")
                    }
                }
            }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    folderError = nil
                    for u in urls {
                        do { try files.add(u) } catch { folderError = error.localizedDescription }
                    }
                case .failure(let error):
                    folderError = error.localizedDescription
                }
            }
            .alert(Text("还没有保险箱"), isPresented: $needVault) {
                Button("好") {}
            } message: {
                Text("先到「资料」→「保险箱」设一个保险箱密码，再回来把资料夹锁上。")
            }
            .navigationTitle(Text("一起备份"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
