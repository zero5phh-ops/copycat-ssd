import SwiftUI

/// Pick which backup file to bring back (newest first), confirm, import.
struct ImportSheet: View {
    let kind: ExtrasImporter.Kind
    let root: URL
    let report: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var picked: URL?
    @State private var working = false
    @State private var result: String?

    private var title: LocalizedStringKey {
        switch kind {
        case .contacts: return "导入联系人"
        case .calendar: return "导入日历"
        case .reminders: return "导入提醒事项"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let result {
                    Section { Text(result).font(.subheadline) }
                }
                Section {
                    if files.isEmpty {
                        Text("SSD 上还没有这类备份。先在上面按「导出」做一次。").foregroundStyle(Theme.sub)
                    }
                    ForEach(files, id: \.self) { f in
                        Button { picked = f } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.lastPathComponent).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
                                Text(detail(f)).font(.caption).foregroundStyle(Theme.sub)
                            }
                        }
                    }
                } header: {
                    Text("选一份备份（最新的在最上面）")
                } footer: {
                    Text("手机上已经有的会自动跳过，可以放心重复导入。SSD 上的档案不会被改动。")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .overlay {
                if working {
                    VStack(spacing: 12) { ProgressView(); Text("导入中…").font(.subheadline) }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .disabled(working)
            .confirmationDialog(title, isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                                titleVisibility: .visible, presenting: picked) { f in
                Button("导入「\(f.lastPathComponent)」") { Task { await run(f) } }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("把这份备份写回手机。手机上已经有的会跳过。")
            }
        }
        .task { files = ExtrasImporter.files(kind, in: root) }
    }

    private func detail(_ f: URL) -> String {
        let date = ExtrasImporter.modified(f).formatted(date: .abbreviated, time: .shortened)
        let size = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        return "\(date) · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
    }

    private func run(_ f: URL) async {
        working = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false; working = false }
        do {
            let line = try await ExtrasImporter.run(kind, from: f)
            result = "✅ " + line
            report("✅ " + line)
        } catch {
            result = "❌ " + error.localizedDescription
            report("❌ " + error.localizedDescription)
        }
    }
}
