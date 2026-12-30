#if AXIS_TEST
import AppKit

/// All edits are made to private copies. Exercise cold/warm Finder delivery,
/// the normal command path, switching tabs and both forms of native updates.
func directOpenSmoke(_ book:DocumentBook,dir:URL,input:URL,desktop:String?,
                     capture:@escaping(Studio,URL,String)->Void){
    let fm=FileManager.default
    let launcher=AppDelegate()
    let sourcePlate=input.appendingPathComponent("01-Plate-80x40x10-SW24.SLDPRT")
    let sourceRing=input.appendingPathComponent("02-Washer-16x8x3.SLDPRT")
    let hashes=[sourcePlate,sourceRing].map { try! NativeRequest.hash($0) }
    let plate=dir.appendingPathComponent(sourcePlate.lastPathComponent)
    let ring=dir.appendingPathComponent(sourceRing.lastPathComponent)
    try! fm.copyItem(at:sourcePlate,to:plate)
    try! fm.copyItem(at:sourceRing,to:ring)
    var jobs=[()->Void]()
    func check(_ file:URL,_ volume:Double) {
        let s=book.current
        precondition(s.modeling && s.native == nil && s.nativeFileURL == file,s.native?.problem ?? s.problem)
        precondition(s.ownerWindow?.attachedSheet == nil && s.chooser == nil && s.savePanel == nil)
        precondition(s.treeVisible && s.manager==0 && !s.unsaved && s.parts.count==1)
        precondition(s.doc.features.map(\.kind)==["sketch","pad"])
        precondition(s.doc.features[1].sketchID==s.doc.features[0].id)
        precondition(s.expandedProfiles.contains(s.doc.features[1].id))
        let mass=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
        precondition(abs((mass["volume"] as! Double)-volume)<0.0001)
    }
    jobs.append{
        book.current.ownerWindow?.setContentSize(NSSize(width:1280,height:816))
        launcher.application(NSApp,open:[plate])
        precondition(launcher.pending == [plate])
        launcher.book=book
        launcher.deliverFiles()
        precondition(launcher.pending.isEmpty && book.tabs.count==1 && book.current.busy && book.current.native==nil)
    }
    jobs.append{
        check(plate,32000)
        let s=book.current
        capture(s,dir,"01-direct-plate")
        precondition(s.nativeTarget?.version==2024 && s.doc.features[0].p["w"]==80)
        launcher.application(NSApp,open:[plate])
        precondition(book.current===s && book.tabs.count==1)
        s.save()
        precondition((try! NativeRequest.hash(plate))==hashes[0] && !s.busy)
        s.editSketch(s.doc.features[1])
    }
    jobs.append{
        let s=book.current
        precondition(s.sketching && s.draft?.id==s.doc.features[0].id)
        capture(s,dir,"02-direct-sketch")
        s.draft?.p["w"]=96
        s.apply()
    }
    jobs.append{
        let s=book.current
        precondition(!s.sketching && s.unsaved && s.doc.features[1].p["w"]==96)
        s.edit(s.doc.features[1])
        precondition(s.draft?.kind=="pad")
        s.draft?.p["depth"]=12
        s.apply()
    }
    jobs.append{
        let s=book.current
        precondition(s.unsaved && s.doc.features[1].p["depth"]==12)
        capture(s,dir,"03-new-depth")
        s.save()
        precondition(s.busy && s.savePanel==nil)
    }
    jobs.append{
        check(plate,96*40*12)
        let p=try! MacSolidWorks.restore(plate)
        precondition(p.features[0].p["w"]==96 && p.features[1].p["depth"]==12)
        book.current.open(ring)
        precondition(book.tabs.count==2 && book.current.native==nil)
    }
    jobs.append{
        check(ring,144*Double.pi)
        let s=book.current
        precondition(s.doc.material?.name=="AISI 304" && s.nativeRing != nil)
        precondition(s.doc.features[0].p["d"]==16 && s.doc.features[0].contours?.first?.p["d"]==8)
        capture(s,dir,"04-direct-washer")
        s.editSketch(s.doc.features[1])
        s.draft?.p["d"]=18
        s.activateContour(0)
        precondition(s.draft?.p["d"]==8)
        s.draft?.p["d"]=9
    }
    jobs.append{
        let s=book.current
        capture(s,dir,"05-inner-circle")
        s.apply()
    }
    jobs.append{
        let s=book.current
        precondition(!s.sketching && s.unsaved)
        s.edit(s.doc.features[1])
        s.draft?.p["depth"]=4
        s.apply()
    }
    jobs.append{
        let s=book.current
        let dims=s.nativeRing!.dimensions(in:s.doc)
        precondition(dims==["diameter":18,"bore":9,"height":4],"Validation failed: \\(s.doc.features)")
        s.save()
        precondition(s.busy && s.savePanel==nil)
    }
    jobs.append{
        check(ring,243*Double.pi)
        let s=book.current
        precondition((try! NativeRequest.hash(ring)) != hashes[1])
        capture(s,dir,"06-washer-saved")
        book.close(s)
        book.close(book.current)
        launcher.application(NSApp,open:[plate,ring,plate])
        precondition(book.tabs.count==2 && book.current.openedFrom==plate)
    }
    jobs.append{
        check(plate,96*40*12)
        book.current.open(ring)
        precondition(book.tabs.count==2)
        check(ring,243*Double.pi)
        let s=book.current
        precondition(s.nativeRing?.values==["diameter":18,"bore":9,"height":4])
        var extra=s.doc
        extra.features.append(Feature("hole","新增孔",["through":1,"d":1,"x":6],s.parts.first!.id))
        precondition(s.nativeRing?.dimensions(in:extra)==nil)
        capture(s,dir,"07-reopened")
        book.open([ring],original:true)
        precondition(book.tabs.count==3)
    }
    jobs.append{
        let s=book.current
        guard let native=s.native, let display=native.display else{fatalError("Missing original editor")}
        precondition(display.file.visible==1 && native.source==ring)
        precondition(display.file.history?.contains(where:{$0.number=="71" && $0.type=="moProfileFeature_c"})==true)
        precondition(display.file.history?.contains(where:{$0.number=="81" && $0.type=="moExtrusion_c"})==true)
        s.open(ring)
        precondition(book.tabs.count==3 && book.current.native==nil)
        print("PASS direct open, edit sketch and depth, preserve native IDs and reopen both files")
    }
    if let desktop {
        let original=URL(fileURLWithPath:desktop)
        let file=dir.appendingPathComponent(original.lastPathComponent)
        let previous=try! NativeRequest.hash(original)
        try! fm.copyItem(at:original,to:file)
        jobs.append{launcher.application(NSApp,open:[file])}
        jobs.append{
            let s=book.current
            precondition(s.native==nil && s.modeling && !s.unsaved && s.doc.features.count==2)
            precondition(s.nativeTarget?.main==file && s.expandedProfiles.contains(s.doc.features[1].id))
            capture(s,dir,"08-my-part")
            s.editSketch(s.doc.features[1])
            s.draft?.p["w"]=(s.doc.features[0].p["w"] ?? 0)+1
            s.apply()
        }
        jobs.append{book.current.save()}
        jobs.append{
            let s=book.current
            precondition(!s.unsaved && s.doc.features == (try! MacSolidWorks.restore(file)).features)
            precondition((try! NativeRequest.hash(original))==previous)
            print("PASS edited a private copy of the desktop part")
        }
    }
    func next(){
        if !book.tabs.contains(where:{$0.working}){
            let s=book.current
            print("DIRECT",jobs.count,s.tabTitle,s.status,s.problem,s.native?.problem ?? "")
            fflush(stdout)
            if jobs.isEmpty {
                precondition([sourcePlate,sourceRing].map { try! NativeRequest.hash($0) }==hashes)
                print("DIRECT OPEN PASS")
                fflush(stdout)
                exit(0)
            }
            jobs.removeFirst()()
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.48){next()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+145){fatalError("Direct open timeout")}
    DispatchQueue.main.asyncAfter(deadline:.now()+0.7){next()}
}
#endif
