import Foundation
import CoreGraphics

@main
struct ConnectionsMapModelChecks {
  static func main() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("SimpleNotes-map-model-"+UUID().uuidString)
    let root = base.appendingPathComponent("Library")
    try fm.createDirectory(at:root,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:base)}
    var count=0
    func check(_ condition:Bool,_ message:String) {
      guard condition else {print("FAIL: "+message);exit(1)};count += 1
    }
    func rejects(_ message:String,_ body:()throws->Void) {
      do {try body();print("FAIL: "+message);exit(1)}catch{count += 1}
    }
    let store=ConnectionsMapStore(root:root)
    check(try store.load().catalog.maps.isEmpty && !fm.fileExists(atPath:store.folder.path),"Read creates nothing")
    let alpha=try store.create(name:"Альфа"),beta=try store.create(name:"Бета")
    let id=UUID()
    let a=try ConnectionsMapSession(root:root,mapID:alpha.id)
    let b=try ConnectionsMapSession(root:root,mapID:beta.id)
    let ca=try a.add(noteID:id,at:.zero),cb=try b.add(noteID:id,at:.zero)
    let stale=try ConnectionsMapSession(root:root,mapID:alpha.id)
    try a.move(ca,to:CGPoint(x:10,y:15))
    rejects("Stale same-map revision") {try stale.move(ca,to:CGPoint(x:100,y:100))}
    try stale.reload();check(stale.document.cards.first?.position==CGPoint(x:10,y:15),"Explicit reload")
    let errors=NSLock()
    var failures:[String]=[]
    DispatchQueue.concurrentPerform(iterations:2){ branch in
      do {
        let session=branch==0 ? a : b
        let cardID=branch==0 ? ca : cb
        for i in 1...8 {try session.move(cardID,to:CGPoint(x:CGFloat(i),y:CGFloat(branch*100+i)))}
      }catch{errors.lock();failures.append(error.localizedDescription);errors.unlock()}
    }
    check(failures.isEmpty,"No lost independent map updates under flock")
    let latest=try store.load().catalog
    check(latest.maps.count==2 && latest.maps[0].document.cards.first?.position.y==8 && latest.maps[1].document.cards.first?.position.y==108,"Both maps preserved")
    check(ca != cb && a.document.cards.first?.noteID==b.document.cards.first?.noteID,"Shared identity, distinct card")
    let target=try a.add(noteID:UUID(),at:CGPoint(x:50,y:60))
    let edge=try a.connect(from:ca,to:target)
    check(edge != nil && a.document.edges.count==1,"Directed edge")
    try a.remove(card:target);check(a.document.edges.isEmpty,"Incident edge removed")
    try a.undo();check(a.document.edges.count==1 && a.document.cards.count==2,"Undo deletion")
    try a.redo();check(a.document.edges.isEmpty,"Redo deletion")
    try a.setViewport(.init(offset:CGPoint(x:90,y:15),zoom:1.75))
    try a.undo();check(a.document.viewport.zoom==1.75 && a.document.cards.count==2,"Undo preserves viewport")
    let exact=try store.load().catalog
    let raw=try Data(contentsOf:store.file)
    var corrupt=exact;corrupt.maps[0].document.viewport.zoom=0
    rejects("Invalid viewport rejected"){_=try store.save(corrupt,expected:raw)}
    check(try Data(contentsOf:store.file)==raw,"Invalid candidate leaves bytes")
    let alias=base.appendingPathComponent("Alias")
    try fm.createSymbolicLink(at:alias,withDestinationURL:root)
    check(try ConnectionsMapStore(root:alias).load().catalog==exact,"Canonical aliased root reads same catalog")
    let unsafe=base.appendingPathComponent("Unsafe")
    try fm.createDirectory(at:unsafe,withIntermediateDirectories:true)
    try fm.createSymbolicLink(at:unsafe.appendingPathComponent(".simplenotes"),withDestinationURL:store.folder)
    rejects("Hidden folder symlink refused"){_=try ConnectionsMapStore(root:unsafe).create(name:"Unsafe")}
    check(try Data(contentsOf:store.file)==raw,"Symlink target untouched")
    let broken=base.appendingPathComponent("Broken")
    try fm.createDirectory(at:broken.appendingPathComponent(".simplenotes"),withIntermediateDirectories:true)
    let brokenStore=ConnectionsMapStore(root:broken),bad=Data("broken".utf8)
    try bad.write(to:brokenStore.file)
    rejects("Corrupt catalog refused"){_=try brokenStore.create(name:"Never overwrite")}
    check(try Data(contentsOf:brokenStore.file)==bad,"Corruption remains available for recovery")
    print("ConnectionsMap model checks passed: \(count)")
  }
}
