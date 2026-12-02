import UIKit

@MainActor
final class BrowserTabViewModel {
    let identifier: String
    var requestURL: String
    var previousURL: String
    var title: String
    var urlString: String
    var snapshotImage: UIImage?
    var savedScrollOffset: CGPoint
    var hasSavedScrollOffset: Bool
    var needsScrollRestore: Bool

    init(
        identifier: String = UUID().uuidString,
        requestURL: String = "",
        previousURL: String = "",
        title: String = "New Tab",
        urlString: String = "",
        savedScrollOffset: CGPoint = .zero,
        hasSavedScrollOffset: Bool = false,
        needsScrollRestore: Bool = false
    ) {
        self.identifier = identifier
        self.requestURL = requestURL
        self.previousURL = previousURL
        self.title = title.isEmpty ? "New Tab" : title
        self.urlString = urlString
        self.savedScrollOffset = savedScrollOffset
        self.hasSavedScrollOffset = hasSavedScrollOffset
        self.needsScrollRestore = needsScrollRestore
    }

    convenience init(sessionRepresentation: [String: Any]) {
        let requestURL = sessionRepresentation["requestURL"] as? String ?? ""
        let previousURL = sessionRepresentation["previousURL"] as? String ?? ""
        let rawTitle = sessionRepresentation["title"] as? String ?? "New Tab"
        let urlString = sessionRepresentation["URLString"] as? String ?? ""
        let offsetX = (sessionRepresentation["scrollOffsetX"] as? NSNumber)?.doubleValue
        let offsetY = (sessionRepresentation["scrollOffsetY"] as? NSNumber)?.doubleValue

        let hasOffset = (offsetX != nil && offsetY != nil)
        let scrollOffset = hasOffset ? CGPoint(x: offsetX ?? 0, y: offsetY ?? 0) : .zero

        self.init(
            requestURL: requestURL,
            previousURL: previousURL,
            title: rawTitle.isEmpty ? "New Tab" : rawTitle,
            urlString: urlString,
            savedScrollOffset: scrollOffset,
            hasSavedScrollOffset: hasOffset,
            needsScrollRestore: hasOffset
        )
    }

    var sessionRepresentation: [String: Any] {
        var dict: [String: Any] = [
            "requestURL": requestURL,
            "previousURL": previousURL,
            "title": title,
            "URLString": urlString,
        ]
        if hasSavedScrollOffset {
            dict["scrollOffsetX"] = Double(savedScrollOffset.x)
            dict["scrollOffsetY"] = Double(savedScrollOffset.y)
        }
        return dict
    }
}
