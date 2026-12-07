import Cocoa

struct LibraryExpansionGesture {
  static let overshoot: CGFloat = 80
  static func isArmed(requestedWidth: CGFloat, maximumWidth: CGFloat) -> Bool {
    requestedWidth >= maximumWidth + overshoot
  }
}

extension NotesApp {
  @objc func showNotesLibrary() { presentNotesLibrary(fullScreen: false) }
  func presentNotesLibrary(fullScreen: Bool) {
    hoverTimer?.invalidate()
    if libraryController == nil { libraryController = NotesLibraryController(app: self) }
    libraryController?.reload(nodes: allNotes, root: root)
    libraryController?.showWindow(nil)
    libraryController?.window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    refreshTree()
    if fullScreen, let libraryWindow = libraryController?.window, !libraryWindow.styleMask.contains(.fullScreen) {
      libraryWindow.toggleFullScreen(nil)
    }
  }
}
