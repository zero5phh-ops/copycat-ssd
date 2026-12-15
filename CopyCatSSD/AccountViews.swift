import SwiftUI

/// New account, or sign this phone in to one that is already on the SSD.
struct AccountSetupView: View {
    enum Mode: String, CaseIterable { case login = "登入已有账号", create = "新建账号" }

    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    var startCreating = false
    @State private var mode = Mode.create
    @State private var name = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var pickedID: String?
    @State private var thisPhone = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if !accounts.accounts.isEmpty {
                    Picker("", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                if mode == .create { createFields } else { loginFields }
                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle(mode == .create ? "新建账号" : "登入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { submit() }.bold() }
            }
        }
        .tint(Theme.orange)
        .onAppear {
            mode = (accounts.accounts.isEmpty || startCreating) ? .create : .login
            pickedID = accounts.accounts.first { $0.id != accounts.myID }?.id ?? accounts.accounts.first?.id
            // A phone that already belongs to someone: don't take it over by default.
            thisPhone = accounts.myID == nil
        }
    }

    @ViewBuilder
    private var createFields: some View {
        Section {
            TextField("名字（例如 Lonny）", text: $name)
                .textInputAutocapitalization(.words)
            SecureField("密码（至少 4 个字）", text: $password)
            SecureField("再输入一次密码", text: $password2)
        } footer: {
            Text("在别人的手机打开你的相簿时要用这个密码。忘了密码也不会丢照片：SSD 插电脑就能看到 Accounts/你的名字/ 里的档案。")
        }
        Section {
            Toggle("这台手机的备份存进这个账号", isOn: $thisPhone)
        } footer: {
            if accounts.accounts.isEmpty && accounts.legacyItems > 0 {
                Text("SSD 上已经备份的 \(accounts.legacyItems) 个档案会归到这个账号。")
            } else if thisPhone && accounts.biometryAvailable {
                Text("这台手机以后用\(accounts.biometryName)打开这个账号的相簿。")
            }
        }
    }

    @ViewBuilder
    private var loginFields: some View {
        Section {
            Picker("账号", selection: $pickedID) {
                ForEach(accounts.accounts) { Text($0.name).tag(Optional($0.id)) }
            }
            SecureField("密码", text: $password)
        }
        Section {
            Toggle("设为这台手机的账号（备份存进去）", isOn: $thisPhone)
        } footer: {
            Text(thisPhone ? "这台手机以后用\(accounts.biometryName)打开这个账号。在别人的手机上请关掉这个。"
                           : "只是在这台手机看一下，不会记住。")
        }
    }

    private func submit() {
        error = nil
        do {
            switch mode {
            case .create:
                guard password == password2 else { throw SimpleError("两次密码不一样") }
                try accounts.create(name: name, password: password, thisPhone: thisPhone)
            case .login:
                guard let id = pickedID else { throw SimpleError("请选择账号") }
                guard accounts.unlock(id, password: password, rememberFace: thisPhone) else { throw SimpleError("密码不对") }
                if thisPhone { accounts.setMine(id) }
                accounts.view(id)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Shown in the album until the account is opened.
struct LockView: View {
    let account: Account
    @EnvironmentObject private var accounts: AccountStore
    @State private var password = ""
    @State private var rememberFace = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var faceOn: Bool { accounts.faceIDEnabled(account.id) && accounts.biometryAvailable }
    private var isMine: Bool { account.id == accounts.myID }

    var body: some View {
        VStack(spacing: 18) {
            LogoMark(size: 72).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            VStack(spacing: 4) {
                Text("\(account.name) 的相簿").font(.title2.bold())
                Text(isMine ? "这台手机的账号" : "输入 \(account.name) 的密码才能打开")
                    .font(.footnote).foregroundStyle(Theme.sub)
            }
            if faceOn {
                Button { Task { await face() } } label: {
                    Label("用\(accounts.biometryName)打开", systemImage: "faceid")
                }
                .buttonStyle(PillButtonStyle())
                Text("或输入密码").font(.caption).foregroundStyle(Theme.sub)
            }
            SecureField("密码", text: $password)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(unlock)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
            if !faceOn && accounts.biometryAvailable {
                Toggle("以后在这台手机用\(accounts.biometryName)", isOn: $rememberFace)
                    .font(.subheadline)
                    .tint(Theme.orange)
            }
            Button("打开", action: unlock)
                .buttonStyle(PillButtonStyle(filled: !faceOn))
                .disabled(password.isEmpty)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 28)
        .padding(.top, 40)
        .onAppear { rememberFace = isMine }
        .task(id: account.id) {
            password = ""
            error = nil
            if faceOn { await face() }
        }
    }

    private func face() async {
        if let why = await accounts.unlockWithFace(account.id) {
            if !why.isEmpty { error = why }
            focused = true
        }
    }

    private func unlock() {
        if accounts.unlock(account.id, password: password, rememberFace: rememberFace) {
            password = ""
            error = nil
        } else {
            error = String(localized: "密码不对")
            password = ""
        }
    }
}

/// "Lonny ▾" — switch whose album is shown.
struct AccountMenu: View {
    @EnvironmentObject private var accounts: AccountStore
    @Binding var showSetup: Bool

    var body: some View {
        Menu {
            ForEach(accounts.accounts) { a in
                Button {
                    accounts.view(a.id)
                } label: {
                    if a.id == accounts.viewingID {
                        Label(title(a), systemImage: "checkmark")
                    } else {
                        Text(title(a))
                    }
                }
            }
            Divider()
            Button { showSetup = true } label: { Label("新建 / 登入账号", systemImage: "person.badge.plus") }
            if !accounts.unlocked.isEmpty {
                Button { accounts.lockAll() } label: { Label("锁上", systemImage: "lock") }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: accounts.viewingFolder == nil ? "lock.fill" : "person.crop.circle.fill")
                Text(accounts.viewing?.name ?? String(localized: "账号")).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.orange)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Theme.orangeTint))
        }
    }

    private func title(_ a: Account) -> String {
        a.id == accounts.myID ? String(localized: "\(a.name)（这台手机）") : a.name
    }
}
