import Cocoa
import WebKit
setbuf(stdout,nil)
let application=NSApplication.shared
let domain="io.github.kip0vv.SimpleNotes.reading-library-resize-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults=UserDefaults.standard, manager=FileManager.default
let fixture=manager.temporaryDirectory.appendingPathComponent("ReadingLibraryResize-"+UUID().uuidString)
try manager.createDirectory(at:fixture,withIntermediateDirectories:true)
defaults.removePersistentDomain(forName:domain)
defer { defaults.removePersistentDomain(forName:domain); try? manager.removeItem(at:fixture) }
let note=fixture.appendingPathComponent("Длинный учебный роадмап.md")
let content=(0..<35).map { i in "## Этап \(i)\n\n" + (0..<3).map { j in "- Пункт \(i).\(j): длинное описание учебного материала, повторение теории, практические задания и условия самостоятельного выполнения проекта в конце этапа. Содержимое переносится на несколько строк при уменьшении доступной ширины." }.joined(separator:"\n") + "\n\n| Тема | Практика |\n| --- | --- |\n| Функции | Повторение и самостоятельные задачи |\n\n```python\nfor i in range(10):\n    print(i)\n```\n" }.joined(separator:"\n")
try content.write(to:note,atomically:true,encoding:.utf8)
defaults.set(fixture.path,forKey:"notesDirectory"); defaults.set(false,forKey:"startupShowHome"); defaults.set(false,forKey:"notificationsEnabled");defaults.set(true,forKey:"noteReadableWidth")
let app=NotesApp();app.pendingRegularWindow=true;app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
func spin(_ t:Double=0.1){RunLoop.current.run(until:Date().addingTimeInterval(t))}
let deadline=Date().addingTimeInterval(8)
while app.findNode(note,in:app.allNotes)==nil && Date()<deadline{spin()}
app.openNote(note); app.setNoteReading(true)
let ready=Date().addingTimeInterval(8)
while (!app.previewReady || app.lastPreviewPayload==nil) && Date()<ready {spin()}
let window=app.window!,ws=app.floatingWorkspace!,preview=app.preview!
func eval(_ script:String)->Any?{
 var done=false; var value:Any?; var failure:Error?
 preview.evaluateJavaScript(script){ v,e in value=v; failure=e; done=true }
 let until=Date().addingTimeInterval(4)
 while !done && Date()<until {spin(0.02)}
 precondition(done && failure==nil,"JS error: \(String(describing:failure))")
 return value
}
func descend(_ v:NSView)->[NSView]{[v]+v.subviews.flatMap(descend)}
let toggle=window.titlebarAccessoryViewControllers.flatMap{descend($0.view)}.compactMap{$0 as? NSButton}.first{$0.identifier?.rawValue=="standardListToggle"}!
var checks=0
func check(_ value: @autoclosure ()->Bool,_ label:String){precondition(value(), "FAIL: "+label);checks+=1;print("PASS: "+label)}
func geometry()->[Double]{
  eval("(()=>{const b=document.body.getBoundingClientRect(),h=document.querySelectorAll('#body h2')[18];return [innerWidth,b.width,b.left,scrollY,h.getBoundingClientRect().top]})()") as! [Double]
}
for (width,readable,zoom) in [(1300.0,true,1.0),(960.0,true,1.0),(960.0,false,1.0),(1300.0,true,1.5)]{
 window.setContentSize(NSSize(width:width,height:750)); spin();ws.setSidebarVisible(true);spin()
 if app.readableNoteWidth != readable {app.toggleReadableNoteWidth();spin(0.6)}
 app.setNoteZoom(zoom);spin(0.6)
 _=eval("document.querySelectorAll('#body h2')[18].scrollIntoView({block:'start'});window.scrollBy(0,35);true");spin(0.3)
 let original=geometry(), initialFrame=window.frame, initialPanel=ws.main.frame, generation=app.previewRenderGeneration
 check(original[3]>2000 && abs(original[4])<100,"Fixture is scrolled to the requested internal section")
 for n in 1...3 {
   toggle.performClick(nil);spin(0.35)
   let hidden=geometry()
   print("CASE \(width) \(readable) \(zoom) HIDE \(n): \(original) -> \(hidden)")
   check(hidden[0]>original[0] && ws.sidebar.isHidden && window.frame==initialFrame,"Hide expands only reading viewport")
   check(abs(hidden[4]-original[4])<3,"Hide retains section in original scroll neighborhood")
   if abs(hidden[1]-original[1])<1 {check(abs(hidden[3]-original[3])<3,"Constant reading width keeps exact scroll offset")}
   toggle.performClick(nil);spin(0.35)
   let shown=geometry()
   print("CASE \(width) \(readable) \(zoom) SHOW \(n): \(shown)")
   check(abs(shown[0]-original[0])<1 && ws.main.frame==initialPanel && window.frame==initialFrame,"Show restores viewport geometry")
   check(abs(shown[4]-original[4])<3,"Repeated hide/show preserves section without cumulative drift")
   check(app.preview===preview && app.previewRenderGeneration==generation && app.mode.selectedSegment==1 && app.currentURL==note,"Same live Markdown preview, no rerender or navigation")
 }
}
// A body-only reflow after a viewport event must preserve position even when
// WebKit emits no second window.resize; exercise the observer at fixed width.
window.setContentSize(NSSize(width:1300,height:750));spin();ws.setSidebarVisible(false);spin()
app.setNoteZoom(1);spin(0.35)
_=eval("document.querySelectorAll('#body h2')[18].scrollIntoView({block:'start'});window.scrollBy(0,35);true");spin(0.3)
let beforeBody=geometry()
_=eval("document.body.style.maxWidth='580px';true");spin(0.35)
let afterBody=geometry()
check(abs(afterBody[1]-beforeBody[1])>100 && abs(afterBody[0]-beforeBody[0])<1,"Body reflow changes wrapping without changing native viewport")
check(abs(afterBody[4]-beforeBody[4])<3,"Body ResizeObserver preserves section when window resize is absent")
_=eval("document.body.style.maxWidth='';true");spin(0.35)
check(abs(geometry()[4]-beforeBody[4])<3,"Late body reflow restores the same section without cumulative drift")
// Specifically anchor a line within a wrapped paragraph/list, not just a
// section heading. After user scroll, a second toggle must track the new line.
window.setContentSize(NSSize(width:930,height:750)); spin(); ws.setSidebarVisible(true); spin()
app.setNoteZoom(1); spin(0.35)
_=eval("document.querySelectorAll('#body li')[55].scrollIntoView({block:'start'});window.scrollBy(0,22);true");spin(0.25)
let anchorOffset=eval("window.__checkedRange=captureNoteReadingAnchor().range;window.__checkedRange?.getBoundingClientRect().top??null") as? Double
check(anchorOffset != nil,"Actual wrapped text range is available")
toggle.performClick(nil);spin(0.3)
let offsetAfter=eval("window.__checkedRange.getBoundingClientRect().top") as! Double
check(abs(offsetAfter-anchorOffset!)<3,"Same wrapped text character stays on the same screen line")
_=eval("document.querySelectorAll('#body h2')[4].scrollIntoView({block:'start'});window.scrollBy(0,18);true");spin(0.25)
let newSection=eval("document.querySelectorAll('#body h2')[4].getBoundingClientRect().top") as! Double
let newScrollY=eval("scrollY") as! Double
print("SCROLL ELSEWHERE before: section=\(newSection), y=\(newScrollY)")
check(abs(newSection)<100,"Scroll elsewhere reaches requested section before another resize")
toggle.performClick(nil);spin(0.35)
let newSectionAfter=eval("document.querySelectorAll('#body h2')[4].getBoundingClientRect().top") as! Double
print("SCROLL ELSEWHERE after: section=\(newSectionAfter), y=\(eval("scrollY") ?? "nil")")
check(abs(newSectionAfter-newSection)<3,"Scrolling elsewhere establishes a new anchor; no snap to previous section")
// Force a body reflow and a distinct scroll in the same JavaScript turn,
// before the pending verification frame or scroll event can be delivered.
let pendingJump=eval("(() => {document.body.style.maxWidth='480px';noteReadingDidResize();const pending=noteReadingResizeFrame!==0;document.querySelectorAll('#body h2')[8].scrollIntoView({block:'start'});window.scrollBy(0,18);return [pending,document.querySelectorAll('#body h2')[8].getBoundingClientRect().top];})()") as! [Any]
check(pendingJump[0] as? Bool == true,"Geometry change has a pending resize verification before next scroll")
spin(0.35)
let jumpAfter=eval("document.querySelectorAll('#body h2')[8].getBoundingClientRect().top") as! Double
print("SCROLL DURING VERIFY: initial=\(pendingJump[1]), settled=\(jumpAfter)")
check(abs(jumpAfter-(pendingJump[1] as! Double))<3,"New programmatic scroll during pending verification retains its own section")
_=eval("document.body.style.maxWidth='';true");spin(0.35)
check(abs((eval("document.querySelectorAll('#body h2')[8].getBoundingClientRect().top") as! Double)-jumpAfter)<3,"Subsequent reflow anchors the newly requested section")
_=eval("window.scrollTo(0,0);true");spin(0.25);toggle.performClick(nil);spin(0.35)
check(abs(eval("scrollY") as! Double)<1,"At top, hiding library keeps reading at top")
// With the library overlay on narrow windows, viewport width never changes.
window.setContentSize(NSSize(width:640,height:650));spin();ws.setSidebarVisible(false);spin()
let before=geometry();toggle.performClick(nil);spin();toggle.performClick(nil);spin();let after=geometry()
check(abs(before[0]-after[0])<1 && abs(before[3]-after[3])<2,"Narrow library overlay does not resize or jump the preview")
check((try? String(contentsOf:note,encoding:.utf8))==content,"Markdown source remains unchanged")
window.orderOut(nil)
print("PASS ReadingLibraryResize: \(checks) focused checks")
