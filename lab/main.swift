// SGD CEF Lab: an embedded Chromium (CEF) window on suno.com, the test bench for
// Suno Groq Desk's Suno pane. Built only by GitHub Actions (build_cef_app.sh).
import AppKit

let VERSION = 2

let app = CEFApplication.shared
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
// The same profile folder the main app will use, so a sign-in here carries over.
let cefProfile = support.appendingPathComponent("Suno Groq Desk/CEF").path
guard CEFRuntime.start(withCachePath: cefProfile, userAgent: nil) else {
    let a = NSAlert()
    a.messageText = "Chromium could not start"
    a.informativeText = "Is another copy already open on the same profile?\n\(cefProfile)"
    a.runModal()
    exit(1)
}
let labDelegate = LabDelegate()
app.delegate = labDelegate
CEFRuntime.runMessageLoop()
CEFRuntime.shutdown()
exit(0)
