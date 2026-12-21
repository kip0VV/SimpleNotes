import Cocoa

func runReminderPanelChecks(notes: NotesApp) throws {
  let records = NSDictionary(dictionary: notes.reminderRecords)
  let notifications = notes.notificationsEnabled
  notes.showAllReminders()
  guard let manager = notes.remindersController, let window = manager.window else {
    preconditionFailure("Standalone reminders window missing")
  }
  precondition(window.isVisible && manager.table.window === window && window !== notes.window,
               "Reminders content lives in its own window")
  manager.close()
  notes.reminderListTimer?.invalidate()
  precondition(!window.isVisible && notifications == notes.notificationsEnabled && records == NSDictionary(dictionary: notes.reminderRecords),
               "Closing reminders never changes schedules or settings")
  print("Standalone reminder window checks passed")
}
