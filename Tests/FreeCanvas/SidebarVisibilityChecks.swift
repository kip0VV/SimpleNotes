import Cocoa

func checkExplicitCanvasSidebarClose(
  _ notes: NotesApp, workspace: FloatingWorkspace, sidebarMenuItem: NSMenuItem, edge: NSPoint
) throws {
  let previousAutohide = notes.autoHide.state
  defer {
    notes.autoHide.state = previousAutohide
    notes.defaults.set(previousAutohide == .on, forKey: "autoHideSidebar")
  }
  // The actual View menu closes Library after the canvas has already opened.
  precondition(NSApp.sendAction(sidebarMenuItem.action!, to: sidebarMenuItem.target, from: sidebarMenuItem))
  precondition(!workspace.isVisible("sidebar") && notes.defaults.bool(forKey: "sidebarHidden"))
  notes.autoHide.state = .on
  notes.toggleAutoHide()
  precondition(notes.autoHide.state == .off, "The preference must still change")
  notes.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: notes.window))
  notes.handleHover(edge, in: notes.window.contentView!)
  RunLoop.current.run(until: Date().addingTimeInterval(0.65))
  precondition(!workspace.isVisible("sidebar") && workspace.sidebar.isHidden &&
    notes.defaults.bool(forKey: "sidebarHidden"), "Canvas dismissal survives preferences, relayout and edge hover")

  let shortcut = NSMenuItem()
  shortcut.representedObject = "sidebar"
  notes.performNoteAction(shortcut)
  precondition(workspace.isVisible("sidebar"), "The explicit Library shortcut remains available on the canvas")
}
