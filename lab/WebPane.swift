// The main app's pane protocol (shape given by the lead, 14.12.2026), declared here only so
// the lab compiles the CEF adapter; the main app keeps its own declaration and drops this one.
import AppKit

protocol WebPane: AnyObject {
    var view: NSView { get }
    func load(url: URL)
    /// completion: JSON text of the result (JSON.stringify of the value), nil on error.
    func evaluate(js: String, completion: @escaping (String?) -> Void)
}

/// CEF behind WebPane. One line in the main app: `let pane: WebPane = CEFWebPane()`.
final class CEFWebPane: NSObject, WebPane {
    let web = CEFWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    var view: NSView { web }

    func load(url: URL) { web.load(url.absoluteString) }

    func evaluate(js: String, completion: @escaping (String?) -> Void) {
        web.evaluateJavaScript(js) { json in completion(json) }
    }

    /// The decoded value (String, NSNumber, [String: Any], [Any], NSNull), like WKWebView gives.
    func evaluateValue(js: String, completion: @escaping (Any?, String?) -> Void) {
        web.evaluateJavaScript(js, detailedCompletion: { json, error in
            guard let json = json, let d = json.data(using: .utf8) else { completion(nil, error); return }
            completion(try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]), nil)
        })
    }
}
