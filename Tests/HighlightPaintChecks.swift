import Cocoa
import WebKit

func runHighlightPaintChecks() throws {
  let notes = NotesApp()
  notes.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
  notes.window.isReleasedWhenClosed = false
  defer { notes.window.orderOut(nil) }
  notes.window.contentView!.addSubview(notes.previewContainer)
  notes.previewContainer.isHidden = false
  notes.previewContainer.frame = notes.window.contentView!.bounds
  notes.editor.string = "Найти слово и найти слово."
  notes.mode.selectedSegment = 1
  // An unordered/offscreen WKWebView can return a blank snapshot on CI even
  // though its DOM has loaded. Exercise painting with a visible, laid-out window.
  notes.window.center()
  notes.window.orderFrontRegardless()
  notes.renderMarkdown()
  notes.window.contentView!.layoutSubtreeIfNeeded()
  func wait(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(6)
    while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    precondition(condition(), "Highlight paint timeout")
  }
  wait { notes.previewReady && notes.previewStatus.isHidden }
  precondition(notes.window.isVisible && notes.preview!.bounds.width > 500 &&
    notes.preview!.bounds.height > 200, "Paint fixture must have a visible viewport")
  func js(_ script: String) -> Any? {
    var done = false
    var result: Any?
    notes.preview!.evaluateJavaScript(script) { value, error in
      precondition(error == nil, "Highlight fixture JS: \(String(describing: error))")
      result = value; done = true
    }
    wait { done }
    return result
  }
  _ = js("window.paintOriginal = document.querySelector('#body p').firstChild; window.paintHTML = document.getElementById('body').innerHTML; window.paintHeight = document.scrollingElement.scrollHeight; true")
  func find(_ query: String, expectedCount: Int) {
    var done = false
    let data = try! JSONSerialization.data(withJSONObject: [query, 0, false])
    notes.preview!.evaluateJavaScript("window.findInNote(..." + String(decoding: data, as: UTF8.self) + ")") { result, error in
      precondition(error == nil)
      precondition(((result as? [String: Any])?["count"] as? Int) == expectedCount,
        "Expected actual search matches before reading pixels")
      done = true
    }
    wait { done }
    precondition(js("document.querySelector('#body p').firstChild === window.paintOriginal && document.getElementById('body').innerHTML === window.paintHTML && document.scrollingElement.scrollHeight === window.paintHeight") as? Bool == true,
      "Active and cleared search preserve DOM identity, text and document height")
    let overlayIsValid = expectedCount > 0
      ? "(() => { const layer = document.querySelector('[data-note-find]'); return !!layer && !document.getElementById('body').contains(layer) && layer.getAttribute('aria-hidden') === 'true' && getComputedStyle(layer).pointerEvents === 'none'; })()"
      : "!document.querySelector('[data-note-find]')"
    precondition(js(overlayIsValid) as? Bool == true, "Paint layer is outside Markdown, noninteractive and removed on clear")
    // Let WebKit commit layout and raster updates before requesting a snapshot.
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
  }
  func coloredPixels(_ name: String) throws -> Int {
    var done = false
    var snapshot: NSImage?
    let configuration = WKSnapshotConfiguration()
    configuration.afterScreenUpdates = true
    notes.preview!.takeSnapshot(with: configuration) { image, error in
      precondition(error == nil, "WebKit paint snapshot failed: \(String(describing: error))")
      snapshot = image; done = true
    }
    wait { done }
    let bitmap = NSBitmapImageRep(data: snapshot!.tiffRepresentation!)!
    let png = bitmap.representation(using: .png, properties: [:])!
    try png.write(to: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("highlight-\(name).png"))
    var colored = 0
    var ink = 0
    let background = bitmap.colorAt(x: 0, y: 0)!.usingColorSpace(.deviceRGB)!
    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
        if color.redComponent > color.blueComponent + 0.12 && color.greenComponent > color.blueComponent + 0.06 { colored += 1 }
        if abs(color.redComponent - background.redComponent) + abs(color.greenComponent - background.greenComponent) + abs(color.blueComponent - background.blueComponent) > 0.25 { ink += 1 }
      }
    }
    precondition(ink > 100, "Blank or unpainted WebKit snapshot: \(name), ink=\(ink)")
    return colored
  }
  find("", expectedCount: 0)
  let baseline = try coloredPixels("baseline")
  find("найти слово", expectedCount: 2)
  let active = try coloredPixels("active")
  find("нет совпадений", expectedCount: 0)
  let noMatch = try coloredPixels("no-match")
  find("найти слово", expectedCount: 2)
  find("", expectedCount: 0)
  let cleared = try coloredPixels("cleared")
  let report = "Highlight pixels: baseline=\(baseline), active=\(active), noMatch=\(noMatch), cleared=\(cleared)"
  try report.write(to: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("highlight-paint-results.txt"), atomically: true, encoding: .utf8)
  print(report)
  precondition(active > baseline + 100, "Positive control: search highlight is actually painted")
  precondition(noMatch <= baseline + 10 && cleared <= baseline + 10, "No-match and clear must remove PAINTED highlight, not just registry entries")
}
