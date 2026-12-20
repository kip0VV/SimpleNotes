import Cocoa
import CoreGraphics

func checkCanvasMouseShortcut(board: NSView, surface: NSView, defaults: UserDefaults) {
  func mouse(_ index: UInt32, type: CGEventType = .otherMouseDown) -> NSEvent {
    let cg = CGEvent(mouseEventSource: nil, mouseType: type,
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

  let oldMode = defaults.object(forKey: FreeCanvasShortcutMode.key)
  defer { defaults.set(oldMode, forKey: FreeCanvasShortcutMode.key) }
  precondition(FreeCanvasShortcutMode.current(defaults) == .toggle,
    "Press-to-switch remains the default.")
  surface.otherMouseUp(with: mouse(3, type: .otherMouseUp))
  precondition(button(board, tool.rawValue)!.accessibilityValue() as? String == "Выбран")

  defaults.set(FreeCanvasShortcutMode.hold.rawValue, forKey: FreeCanvasShortcutMode.key)
  func selected(_ tool: FreeCanvasShortcut) -> Bool {
    button(board, tool.rawValue)!.accessibilityValue() as? String == "Выбран"
  }
  button(board, FreeCanvasShortcut.select.rawValue)!.performClick(nil)
  surface.otherMouseDown(with: sideClick)
  precondition(selected(.pen))
  surface.otherMouseUp(with: mouse(4, type: .otherMouseUp))
  precondition(selected(.pen), "Releasing another button cannot end a hold.")
  surface.otherMouseUp(with: mouse(3, type: .otherMouseUp))
  precondition(selected(.select), "Releasing a side button restores the former tool.")

  func key(_ type: NSEvent.EventType, _ code: UInt16 = 14, repeating: Bool = false,
           modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
      windowNumber: surface.window?.windowNumber ?? 0, context: nil, characters: "e",
      charactersIgnoringModifiers: "e", isARepeat: repeating, keyCode: code)!
  }
  surface.keyDown(with: key(.keyDown))
  precondition(selected(.eraser))
  surface.keyDown(with: key(.keyDown, repeating: true))
  surface.keyUp(with: key(.keyUp, 15))
  precondition(selected(.eraser))
  surface.keyUp(with: key(.keyUp, modifiers: .shift))
  precondition(selected(.select), "Release matches the physical key even if modifiers change.")

  surface.keyDown(with: key(.keyDown))
  precondition(selected(.eraser))
  if let window = surface.window {
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    precondition(selected(.select), "A missing key-up after switching windows cannot leave the tool stuck.")
  } else {
    surface.keyUp(with: key(.keyUp))
  }

  if let window = surface.window {
    let point = surface.convert(NSPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
    func click(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    func letter(_ type: NSEvent.EventType, _ character: String, _ keyCode: UInt16) -> NSEvent {
      NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: character,
        charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode)!
    }

    surface.keyDown(with: letter(.keyDown, "h", 4))
    surface.mouseDown(with: click(.leftMouseDown))
    surface.keyUp(with: letter(.keyUp, "h", 4))
    precondition(!selected(.select), "Releasing while dragging defers tool restore until mouseUp.")
    surface.mouseUp(with: click(.leftMouseUp))
    precondition(selected(.select))

    surface.keyDown(with: letter(.keyDown, "t", 17))
    precondition(selected(.text))
    surface.mouseDown(with: click(.leftMouseDown))
    surface.mouseUp(with: click(.leftMouseUp))
    guard let editor = window.firstResponder as? NSTextView, editor.superview === surface else {
      preconditionFailure("Holding text must open and focus the real inline editor.")
    }
    precondition(selected(.select), "Transferring focus restores the previously selected tool.")
    surface.keyUp(with: letter(.keyUp, "t", 17))
    editor.insertText("текст", replacementRange: NSRange(location: 0, length: 0))
    precondition(editor.string == "текст" && window.firstResponder === editor,
      "Ending a temporary text tool must not commit, dismiss or steal focus from its editor.")
    editor.string = ""
    button(board, FreeCanvasShortcut.select.rawValue)!.performClick(nil)
  }
}
