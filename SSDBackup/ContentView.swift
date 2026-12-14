import Photos
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var drive = DriveFolder()
    @StateObject private var engine = BackupEngine()
    @State private var picking = false
    @State private var pickError: String?
    @State private var extrasBusy = false
    @State private var extrasLines: [String] = []
    @Environment(\.scenePhase) private var scenePhase

    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            List {
                driveSection
                photoSection
                extrasSection
                if !engine.errors.isEmpty {
                    Section("失败的项目（\(engine.errors.count)）") {
                        ForEach(Array(engine.errors.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("SSD 备份")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do {
                    try drive.choose(url)
                    pickError = nil
                    engine.refreshCounts(root: drive.availableURL)
                } catch {
                    pickError = "记不住这个资料夹：\(error.localizedDescription)"
                }
            case .failure(let error):
                pickError = error.localizedDescription
            }
        }
        .onReceive(poll) { _ in
            guard engine.phase == .idle, !extrasBusy else { return }
            let was = drive.isAvailable
            drive.refresh()
            if was != drive.isAvailable { engine.refreshCounts(root: drive.availableURL) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, engine.phase == .idle {
                drive.refresh()
                engine.refreshCounts(root: drive.availableURL)
            }
        }
        .task {
            engine.refreshCounts(root: drive.availableURL)
        }
    }

    // MARK: Sections

    private var driveSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: drive.isAvailable ? "externaldrive.fill.badge.checkmark" : "externaldrive")
                    .font(.title2)
                    .foregroundStyle(drive.isAvailable ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    if let name = drive.folderName {
                        Text([drive.volumeName, name].compactMap { $0 }.joined(separator: " › "))
                            .font(.headline)
                        Text(drive.isAvailable ? "已连接" + freeText : "没插上（插上就会自动认到）")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("还没选备份位置").font(.headline)
                        Text("插上 SSD，再按下面的按钮选一个资料夹").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Button(drive.hasChosenFolder ? "换一个资料夹" : "选择 SSD 上的资料夹") { picking = true }
                .disabled(engine.phase != .idle)
            if let pickError {
                Text(pickError).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("备份位置")
        } footer: {
            Text("照片放在 Photos/年/月/，联系人在 Contacts/，日历在 Calendar/。以后插上 SSD，用「文件」App 或电脑就能直接打开。")
        }
    }

    private var freeText: String {
        guard let free = drive.freeBytes else { return "" }
        return " · 剩余 " + ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
    }

    @ViewBuilder
    private var photoSection: some View {
        Section {
            switch engine.photoAuth {
            case .notDetermined:
                Button("允许读取照片") { Task { await engine.requestPhotoAccess(); engine.refreshCounts(root: drive.availableURL) } }
            case .denied, .restricted:
                Text("没有照片权限。到 设置 → SSD 备份 → 照片，选「完全访问」。")
                    .foregroundStyle(.red)
            default:
                if engine.photoAuth == .limited {
                    Text("⚠️ 目前只允许访问「部分照片」，只会备份你选过的那些。要全部备份：设置 → SSD 备份 → 照片 → 完全访问。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                summaryRow
                if engine.phase == .idle {
                    Button {
                        if let url = drive.availableURL { engine.start(root: url) }
                    } label: {
                        Label("开始备份", systemImage: "arrow.down.to.line")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(drive.availableURL == nil)
                } else {
                    progressRows
                    Button(role: .destructive) { engine.stop() } label: {
                        Label(engine.phase == .stopping ? "正在停止…" : "停止", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(engine.phase == .stopping)
                }
                if let message = engine.message {
                    Text(message).font(.subheadline)
                }
            }
        } header: {
            Text("照片和视频")
        } footer: {
            Text("只备份还没备份过的，原画质原档（含 Live Photo 的视频、编辑前后两个版本）。放在 iCloud 的会先下载原档。备份时请留在这个画面，屏幕不会自动锁。")
        }
    }

    private var summaryRow: some View {
        HStack {
            stat("手机里", engine.libraryCount)
            Divider()
            stat("已备份", engine.backedUpCount)
            Divider()
            stat("待备份", engine.pendingCount)
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ title: String, _ value: Int?) -> some View {
        VStack {
            Text(value.map { "\($0)" } ?? "—").font(.title3.monospacedDigit().bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var progressRows: some View {
        if engine.phase == .scanning {
            HStack { ProgressView(); Text("正在对照 SSD 上的记录…") }
        } else {
            let total = max(engine.sessionTotal, 1)
            ProgressView(value: Double(engine.sessionDone + engine.sessionFailed), total: Double(total)) {
                Text("\(engine.sessionDone + engine.sessionFailed) / \(engine.sessionTotal)")
                    .font(.subheadline.monospacedDigit())
            } currentValueLabel: {
                Text(engine.currentName).lineLimit(1)
            }
            HStack {
                Text("已写入 " + ByteCountFormatter.string(fromByteCount: engine.bytesThisRun, countStyle: .file))
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(engine.bytesPerSecond), countStyle: .file) + "/秒")
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var extrasSection: some View {
        Section {
            Button("导出联系人（.vcf）") { runExtra { try await ExtrasExporter.exportContacts(to: $0) } }
            Button("导出日历（.ics）") { runExtra { try await ExtrasExporter.exportCalendar(to: $0) } }
            if extrasBusy { HStack { ProgressView(); Text("导出中…") } }
            ForEach(Array(extrasLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote)
            }
        } header: {
            Text("其他资料")
        } footer: {
            Text("每次导出都是一个新档（带日期），旧的不会被覆盖。WhatsApp、讯息、其他 app 的资料 iOS 不让 app 读，要用电脑做完整备份。")
        }
        .disabled(drive.availableURL == nil || engine.phase != .idle || extrasBusy)
    }

    private func runExtra(_ job: @escaping (URL) async throws -> String) {
        guard let root = drive.availableURL else { return }
        extrasBusy = true
        Task {
            do {
                extrasLines.append("✅ " + (try await job(root)))
            } catch {
                extrasLines.append("❌ " + error.localizedDescription)
            }
            extrasBusy = false
        }
    }
}
