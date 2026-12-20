import Cocoa

func checkCanvasKeyboardInput(in window: NSWindow, on surface: NSView) {
  let editor = surface.subviews.compactMap { $0 as? NSTextView }.first!
  precondition(window.firstResponder === editor, "The canvas text box owns keyboard focus")
  precondition(editor.undoManager !== surface.undoManager && editor.undoManager?.groupsByEvent == true,
               "Native text edits cannot register against the canvas's manually grouped undo manager")

  func press(_ character: String, keyCode: UInt16) {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: 0, windowNumber: window.windowNumber, context: nil,
      characters: character, charactersIgnoringModifiers: character,
      isARepeat: false, keyCode: keyCode)!
    window.sendEvent(event)
  }
  // Even the physical keys used by canvas tools and pan are plain text
  // while editing. Send keyboard events instead of setting .string.
  press("p", keyCode: 35)
  press(" ", keyCode: 49)
  press("т", keyCode: 17)
  precondition(editor.string == "p т" && window.firstResponder === editor,
               "Typing on both layouts and pressing Space stay in the text editor")
  editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
  // Match the existing canvas persistence and clipboard checks.
  for character in "Подпись к схеме" { press(String(character), keyCode: character == " " ? 49 : 0) }
  precondition(editor.string == "Подпись к схеме", "Typed canvas text replaces the selected content")
}
