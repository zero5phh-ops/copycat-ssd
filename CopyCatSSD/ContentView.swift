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
    @State private var importKind: ExtrasImporter.Kind?
    @State private var importLines: [String] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                driveCard
                photoAuthNotice
                statsCard
                if engine.phase != .idle { progressCard }
                if engine.phase == .idle { startButton }
                if let message = engine.message {
                    Text(message).font(.subheadline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
                extrasCard
                importCard
                if !engine.errors.isEmpty { errorsCard }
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
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .onAppear { engine.refreshCounts(root: accounts.myFolder) }
        .sheet(isPresented: $showSetup) { AccountSetupView() }
        .sheet(item: $importKind) { kind in
            if let root = accounts.myFolder {
                ImportSheet(kind: kind, root: root) { line in importLines.append(line) }
            }
        }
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
            if let url = accounts.myFolder { engine.start(root: url) }
        } label: {
            Text("开始备份")
        }
        .buttonStyle(PillButtonStyle())
        .disabled(accounts.myFolder == nil || !engine.canUseLibrary)
        .opacity(accounts.myFolder == nil || !engine.canUseLibrary ? 0.45 : 1)
    }

    // MARK: Extras

    private var extrasCard: some View {
        CardBox {
            extraRow("person.crop.circle", "导出联系人", ".vcf") { try await ExtrasExporter.exportContacts(to: $0) }
            Divider()
            extraRow("calendar", "导出日历", ".ics") { try await ExtrasExporter.exportCalendar(to: $0) }
            Divider()
            extraRow("checklist", "导出提醒事项", ".ics .csv") { try await ExtrasExporter.exportReminders(to: $0) }
            if extrasBusy { HStack { ProgressView(); Text("导出中…").font(.footnote) } }
            ForEach(Array(extrasLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .disabled(accounts.myFolder == nil || engine.phase != .idle || extrasBusy)
    }

    private var importCard: some View {
        CardBox {
            Text("从 SSD 导入回手机").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink)
            importRow("person.crop.circle", "导入联系人", .contacts)
            Divider()
            importRow("calendar", "导入日历", .calendar)
            Divider()
            importRow("checklist", "导入提醒事项", .reminders)
            ForEach(Array(importLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote).foregroundStyle(Theme.sub)
            }
            Text("照片和视频：到「相簿」→ 右上角 ⋯ → 恢复到手机相簿。备忘录没法导入：iPhone 不允许 app 写进备忘录。手机上已经有的都会自动跳过，SSD 上的档案不会被改动。")
                .font(.caption).foregroundStyle(Theme.sub)
        }
        .disabled(accounts.myFolder == nil || engine.phase != .idle || extrasBusy)
    }

    private func importRow(_ icon: String, _ title: LocalizedStringKey, _ kind: ExtrasImporter.Kind) -> some View {
        Button { importKind = kind } label: {
            HStack {
                Image(systemName: icon).foregroundStyle(Theme.orange).frame(width: 24)
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.sub)
            }
        }
    }

    private func extraRow(_ icon: String, _ title: LocalizedStringKey, _ ext: String, job: @escaping (URL) async throws -> String) -> some View {
        Button {
            guard let root = accounts.myFolder else { return }
            extrasBusy = true
            Task {
                do { extrasLines.append("✅ " + (try await job(root))) } catch { extrasLines.append("❌ " + error.localizedDescription) }
                extrasBusy = false
            }
        } label: {
            HStack {
                Image(systemName: icon).foregroundStyle(Theme.orange).frame(width: 24)
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                Text(ext).font(.footnote).foregroundStyle(Theme.sub)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.sub)
            }
        }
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
