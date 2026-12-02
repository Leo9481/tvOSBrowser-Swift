import UIKit

@MainActor
protocol BrowserPageActionCoordinatorHost: AnyObject {
    func browserPageActionCoordinatorPresentViewController(_ viewController: UIViewController)
    @discardableResult
    func browserPageActionCoordinatorCreateNewTab(with request: URLRequest) -> Bool
}

@MainActor
final class BrowserPageActionCoordinator {
    private static let editableFieldTypes: Set<String> = [
        "date", "datetime", "datetime-local", "email", "month",
        "number", "password", "search", "tel", "text", "time", "url", "week",
    ]

    private weak var host: BrowserPageActionCoordinatorHost?
    private let domInteractionService: BrowserDOMInteractionService
    private let navigationService: BrowserNavigationService
    private let videoPlaybackCoordinator: BrowserVideoPlaybackCoordinator

    init(
        host: BrowserPageActionCoordinatorHost,
        domInteractionService: BrowserDOMInteractionService,
        navigationService: BrowserNavigationService,
        videoPlaybackCoordinator: BrowserVideoPlaybackCoordinator
    ) {
        self.host = host
        self.domInteractionService = domInteractionService
        self.navigationService = navigationService
        self.videoPlaybackCoordinator = videoPlaybackCoordinator
    }

    func hoverState(atDOMPoint point: CGPoint, webView: BrowserWebView) async -> Bool {
        await domInteractionService.hoverState(atDOMPoint: point, webView: webView)
    }

    @discardableResult
    func handlePageSelection(atDOMPoint point: CGPoint, preferNavElement: Bool, webView: BrowserWebView) async -> Bool {
        if await videoPlaybackCoordinator.handleSelectPressForVideoAtCursor() {
            return true
        }

        let activation = await domInteractionService.activateElement(
            atDOMPoint: point,
            preferNavElement: preferNavElement,
            webView: webView
        )

        if !activation.href.isEmpty && activation.target == "_blank" {
            if let request = navigationService.request(forURLString: activation.href),
               host?.browserPageActionCoordinatorCreateNewTab(with: request) == true {
                return true
            }
        }

        if Self.editableFieldTypes.contains(activation.fieldType) {
            await presentEditableFieldPrompt(forFieldType: activation.fieldType, point: point, webView: webView)
        }
        return activation.clicked
    }

    private func presentEditableFieldPrompt(forFieldType fieldType: String, point: CGPoint, webView: BrowserWebView) async {
        let metadata = await domInteractionService.editableFieldMetadata(atDOMPoint: point, webView: webView)
        let fieldTitle = metadata.title.isEmpty ? fieldType : metadata.title
        let placeholder: String
        if !metadata.placeholder.isEmpty {
            placeholder = metadata.placeholder
        } else {
            placeholder = fieldTitle == fieldType ? "Text Input" : "\(fieldTitle) Input"
        }

        let alert = UIAlertController(
            title: "Input Text",
            message: fieldTitle.capitalized,
            preferredStyle: .alert
        )

        alert.addTextField { textField in
            switch fieldType {
            case "url": textField.keyboardType = .URL
            case "email": textField.keyboardType = .emailAddress
            case "tel", "number", "date", "datetime", "datetime-local": textField.keyboardType = .numbersAndPunctuation
            default: textField.keyboardType = .default
            }
            textField.placeholder = placeholder.capitalized
            textField.isSecureTextEntry = (fieldType == "password")
            textField.text = metadata.currentValue
            textField.textColor = .label
            textField.returnKeyType = .done
        }

        let doneAction = UIAlertAction(title: "Done", style: .default) { [weak self, weak alert] _ in
            guard let self, let value = alert?.textFields?.first?.text else { return }
            Task { @MainActor in
                await self.domInteractionService.setEditableFieldValue(value, submit: false, atDOMPoint: point, webView: webView)
            }
        }
        alert.addAction(doneAction)

        if metadata.hasOnSubmitForm {
            let submitAction = UIAlertAction(title: "Submit", style: .default) { [weak self, weak alert] _ in
                guard let self, let value = alert?.textFields?.first?.text else { return }
                Task { @MainActor in
                    await self.domInteractionService.setEditableFieldValue(value, submit: true, atDOMPoint: point, webView: webView)
                }
            }
            alert.addAction(submitAction)
        }

        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        host?.browserPageActionCoordinatorPresentViewController(alert)

        if let textField = alert.textFields?.first,
           (textField.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            textField.becomeFirstResponder()
        }
    }
}
