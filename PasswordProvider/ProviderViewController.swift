import AuthenticationServices
import UIKit

/// Only here so that CopyCat SSD is offered by the Passwords app's "Export Data to Another App":
/// iOS reads that ability from a credential provider extension's Info.plist. The passwords
/// live encrypted on the SSD, so this never fills anything in; the import itself is in the app
/// (PasswordTransfer.swift).
final class ProviderViewController: ASCredentialProviderViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = String(localized: "CopyCat SSD 只备份密码，不会自动填充。要备份：打开「密码」App，选「导出到另一个 App」，再选 CopyCat SSD。")
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        let button = UIButton(configuration: .borderedProminent(), primaryAction: UIAction(title: String(localized: "好")) { [weak self] _ in self?.close() })
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -12),
        ])
    }

    private func close() {
        extensionContext.cancelRequest(withError: ASExtensionError(.userCanceled))
    }

    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: ASExtensionError(.credentialIdentityNotFound))
    }
}
