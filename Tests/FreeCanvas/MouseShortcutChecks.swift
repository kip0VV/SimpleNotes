import Cocoa
import CoreGraphics

func checkCanvasMouseShortcut(board: NSView, surface: NSView, defaults: UserDefaults) {
  func mouse(_ index: UInt32) -> NSEvent {
    let cg = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
      mouseCursorPosition: .zero, mouseButton: CGMouseButton(rawValue: index)!)!
    cg.setIntegerValueField(.mouseEventButtonNumber, value: Int64(index))
    return NSEvent(cgEvent: cg)!
  }
  func button(_ view: NSView, _ id: String) -> NSButton? {
    if let button = view as? NSButton, button.identifier?.rawValue == id { return button }
    return view.subviews.lazy.compactMap { button($0, id) }.first
  }

  let sideClick = mouse(3)
  precondition(sideClick.buttonNumber == 3)
  precondition(FreeCanvasShortcut.mouseBinding(for: mouse(2)) == nil, "Middle click never becomes an app binding.")
  precondition(FreeCanvasShortcut.mouseButton(in: "v") == nil, "Existing letter settings remain keyboard bindings.")
  precondition(FreeCanvasShortcut.bindingLabel("mouse:3") == "Мышь 4")

  let recorder = CanvasSideButtonRecorder(binding: nil)
  var captured: String?
  recorder.onCapture = { captured = $0 }
  recorder.otherMouseDown(with: sideClick)
  precondition(captured == "mouse:3" && recorder.mouseBinding == captured)

  let tool = FreeCanvasShortcut.pen
  let old = defaults.object(forKey: tool.key)
  defer {
    defaults.set(old, forKey: tool.key)
    button(board, FreeCanvasShortcut.select.rawValue)!.performClick(nil)
  }
  defaults.set(recorder.mouseBinding, forKey: tool.key)
  precondition(tool.binding(defaults) == "mouse:3")
  surface.otherMouseDown(with: mouse(4))
  precondition(button(board, tool.rawValue)!.accessibilityValue() as? String == "Не выбран")
  surface.otherMouseDown(with: sideClick)
  precondition(button(board, tool.rawValue)!.accessibilityValue() as? String == "Выбран",
    "The configured side button selects its tool through the real AppKit responder.")
}
