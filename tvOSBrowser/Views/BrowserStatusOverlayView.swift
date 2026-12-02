import UIKit

/// Floating HUD overlay providing:
/// 1. Brief translucent toast pills for mode switches ("D-Pad Navigation", "Cursor Mode", etc.).
/// 2. Safari-style bottom-left status preview showing the focused link URL or element label in D-pad mode.
@MainActor
final class BrowserStatusOverlayView: UIView {
    private let toastEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let toastLabel = UILabel()
    private var toastHideWorkItem: DispatchWorkItem?

    private let linkPreviewEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let linkPreviewLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        setupToast()
        setupLinkPreview()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupToast() {
        toastEffectView.translatesAutoresizingMaskIntoConstraints = false
        toastEffectView.layer.cornerRadius = 26
        toastEffectView.clipsToBounds = true
        toastEffectView.layer.borderWidth = 1.0
        toastEffectView.layer.borderColor = UIColor(white: 1.0, alpha: 0.20).cgColor
        toastEffectView.alpha = 0.0
        addSubview(toastEffectView)

        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.textAlignment = .center
        toastEffectView.contentView.addSubview(toastLabel)

        NSLayoutConstraint.activate([
            toastEffectView.centerXAnchor.constraint(equalTo: centerXAnchor),
            toastEffectView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -46),
            toastEffectView.heightAnchor.constraint(equalToConstant: 52),

            toastLabel.leadingAnchor.constraint(equalTo: toastEffectView.contentView.leadingAnchor, constant: 26),
            toastLabel.trailingAnchor.constraint(equalTo: toastEffectView.contentView.trailingAnchor, constant: -26),
            toastLabel.centerYAnchor.constraint(equalTo: toastEffectView.contentView.centerYAnchor),
        ])
    }

    private func setupLinkPreview() {
        linkPreviewEffectView.translatesAutoresizingMaskIntoConstraints = false
        linkPreviewEffectView.layer.cornerRadius = 16
        linkPreviewEffectView.clipsToBounds = true
        linkPreviewEffectView.layer.borderWidth = 1.0
        linkPreviewEffectView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        linkPreviewEffectView.alpha = 0.0
        addSubview(linkPreviewEffectView)

        linkPreviewLabel.translatesAutoresizingMaskIntoConstraints = false
        linkPreviewLabel.font = .systemFont(ofSize: 20, weight: .medium)
        linkPreviewLabel.textColor = UIColor(white: 1.0, alpha: 0.90)
        linkPreviewLabel.lineBreakMode = .byTruncatingMiddle
        linkPreviewEffectView.contentView.addSubview(linkPreviewLabel)

        NSLayoutConstraint.activate([
            linkPreviewEffectView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 40),
            linkPreviewEffectView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -28),
            linkPreviewEffectView.widthAnchor.constraint(lessThanOrEqualToConstant: 820),
            linkPreviewEffectView.heightAnchor.constraint(equalToConstant: 40),

            linkPreviewLabel.leadingAnchor.constraint(equalTo: linkPreviewEffectView.contentView.leadingAnchor, constant: 16),
            linkPreviewLabel.trailingAnchor.constraint(equalTo: linkPreviewEffectView.contentView.trailingAnchor, constant: -16),
            linkPreviewLabel.centerYAnchor.constraint(equalTo: linkPreviewEffectView.contentView.centerYAnchor),
        ])
    }

    func showToast(_ message: String, duration: TimeInterval = 1.6) {
        toastHideWorkItem?.cancel()
        toastLabel.text = message

        toastEffectView.transform = CGAffineTransform(translationX: 0, y: 12)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.toastEffectView.alpha = 1.0
            self.toastEffectView.transform = .identity
        }

        let workItem = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
                self?.toastEffectView.alpha = 0.0
            }
        }
        toastHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    func updateLinkPreview(_ text: String?) {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            guard linkPreviewEffectView.alpha > 0.01 else { return }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState]) {
                self.linkPreviewEffectView.alpha = 0.0
            }
            return
        }

        linkPreviewLabel.text = trimmed
        guard linkPreviewEffectView.alpha < 0.99 else { return }
        UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState]) {
            self.linkPreviewEffectView.alpha = 1.0
        }
    }
}
