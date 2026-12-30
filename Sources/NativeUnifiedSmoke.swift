#if AXIS_TEST
import AppKit
import SceneKit

// Input contains an unmodified set of Windows documents. All writes, including
// the failure-injection cases, are confined to a new temporary test directory.
private func checkMemberRollback(_ root:URL)throws{
    let fm=FileManager.default
    let other=root.appendingPathComponent("stage")
    try fm.createDirectory(at:other,withIntermediateDirectories:true)
    let file=root.appendingPathComponent("test.SLDASM"),part=root.appendingPathComponent("component.SLDPRT")
    let staged=other.appendingPathComponent(file.lastPathComponent)
    let old=Data("before".utf8),new=Data("after".utf8)
    for item in [file,part]{
        try old.write(to:item)
        try new.write(to:other.appendingPathComponent(item.lastPathComponent))
    }
    let hashes=try [file.path:NativeRequest.hash(file),part.path:NativeRequest.hash(part)]
    var exchanged=0
    do{
        _=try NativeCommit.publish(source:file,staged:staged,baseline:hashes,protected:[],workspace:root){i in
            exchanged+=1
            if exchanged==2{throw SWFailure("Injected failure")}
        }
        preconditionFailure("Failure injection ignored")
    }catch{precondition(exchanged==2,error.localizedDescription)}
    for item in [file,part]{let data=try Data(contentsOf:item);precondition(data==old)}
    try Data("conflict".utf8).write(to:part)
    do{
        _=try NativeCommit.publish(source:file,staged:staged,baseline:hashes,protected:[],workspace:root)
        preconditionFailure("Concurrent changes overwritten")
    }catch{
        let a=try Data(contentsOf:file),b=try Data(contentsOf:part)
        precondition(a==old && b==Data("conflict".utf8))
    }
}

func nativeUnifiedSmoke(_ book:DocumentBook,_ dir:URL,_ base:URL,capture:@escaping (Studio,URL,String)->Void){
    Task{@MainActor in
        let fm=FileManager.default
        let root=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let project="MiniRocket-V3.0-White-Bolt/"
        let part=project+"Parts/CF Parts/6S/MiniRocket V3.0 Battery Holder.SLDPRT"
        let assembly=project+"MiniRocket V3.0 Assemble 6S Version.SLDASM"
        let slot=root.appendingPathComponent(part),asmFile=root.appendingPathComponent(assembly)
        let testFeature=root.appendingPathComponent("feature.SLDPRT")
        try! fm.copyItem(at:base,to:root)
        try! checkMemberRollback(root.appendingPathComponent("rollback"))
        print("PASS rollback and conflict",root.path);fflush(stdout)
        let window=book.current.ownerWindow!
        window.setContentSize(NSSize(width:1380,height:850))
        @MainActor func wait(_ delay:UInt64=400)async{
            try? await Task.sleep(nanoseconds:delay*1_000_000)
            for _ in 0..<1800 where book.current.working{try? await Task.sleep(nanoseconds:50_000_000)}
            try? await Task.sleep(nanoseconds:130_000_000)
            let s=book.current
            precondition(!s.working && s.problem.isEmpty,s.problem)
            if let model=s.native{precondition(model.problem.isEmpty,model.problem)}
            precondition(s.savePanel==nil && window.attachedSheet==nil)
        }
        @MainActor func open(_ file:URL)async->NativeDocument {
            book.open([file])
            await wait()
            let s=book.current
            guard let model=s.native,model.source.path==file.path,model.display != nil else{preconditionFailure(s.tabTitle+" "+s.status)}
            window.makeFirstResponder(model.mouseView)
            return model
        }
        @MainActor func shot(_ name:String){capture(book.current,dir,name)}
        @MainActor func key(_ value:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[]){
            let ev=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:value,charactersIgnoringModifiers:value,isARepeat:false,keyCode:code)!
            precondition(book.current.handleKey(ev,window:window),"Missing key "+value)
        }
        @MainActor func doubleClick(_ name:String,component:Int?=nil)async{
            @MainActor func locate(_ view:NSView)->NSView?{
                if view.identifier?.rawValue=="row."+name && !view.visibleRect.isEmpty{return view}
                for sub in view.subviews{if let result=locate(sub){return result}}
                return nil
            }
            guard let view=locate(window.contentView!) else{preconditionFailure("Missing row "+name)}
            let point=view.convert(CGPoint(x:65,y:view.bounds.midY),to:nil)
            for count in 1...2{
                for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                    let event=NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:count,clickCount:count,pressure:1)!
                    guard let target=view as? NativeRowClick.Target else{preconditionFailure(name)}
                    if kind == .leftMouseDown{target.mouseDown(with:event)}else{target.mouseUp(with:event)}
                }
                try? await Task.sleep(nanoseconds:40_000_000)
            }
            await wait()
            if let component{precondition(book.current.native?.treeInstance==component)}
            else{precondition(book.current.native?.editor?.title==name,"Double click "+name)}
            print("PASS double click",name);fflush(stdout)
        }
        @MainActor func field(_ model:NativeDocument,_ id:String,_ value:String){
            guard let edit=model.editor,let field=edit.values.first(where:{$0.id==id || $0.name==id}) else{preconditionFailure("Missing field "+id+" "+model.problem)}
            model.setInput(field,value,edit:edit)
            precondition(book.current.unsaved)
        }
        @MainActor func save(_ model:NativeDocument)async{
            key("s",1,.control);await wait()
            precondition(!book.current.unsaved && model.editor==nil,model.status)
            book.close(book.current);await wait()
        }
        let currentD=UserDefaults.standard.bool(forKey:"AxisDirectD")
        let plate=await open(testFeature)
        shot("part")
        key("s",1);await wait()
        precondition(book.current.commandStrip?.visibleIDs.contains("dim")==true)
        shot("shortcuts")
        key("\u{1b}",53)
        window.makeFirstResponder(plate.mouseView)
        key(" ",49);await wait()
        precondition(plate.mouseView?.selector != nil)
        shot("orientation");key("\u{1b}",53)
        precondition(plate.mouseView?.selector==nil)
        key("q",12);precondition(book.current.peekPlanes);key("q",12)
        key("m",46);precondition(plate.measuring);key("\u{1b}",53);precondition(!plate.measuring)
        key("",101);precondition(!book.current.treeVisible);key("",101)
        key("",109);precondition(!book.current.ribbonVisible);key("",109)
        await wait()
        let fillet=plate.activeRows.first{$0.number=="92"}!
        plate.selectRecord(fillet)
        key("d",2,currentD ? []:.shift)
        await wait()
        precondition(plate.editor?.title==fillet.name)
        field(plate,"fillet","1.3")
        key("\u{1b}",53)
        precondition(!book.current.unsaved)
        await wait()
        await doubleClick(fillet.name)
        field(plate,"fillet","1.4")
        shot("feature-edit")
        key("b",11,.control)
        await wait()
        precondition(plate.previewDisplay != nil && book.current.unsaved)
        key("z",6,.control);precondition(!book.current.unsaved)
        key("y",16,.control);precondition(book.current.unsaved)
        await save(plate)
        let changed=await open(testFeature)
        let radius=changed.selectedDepth!.fields!.first{$0.key=="fillet"}!.mm
        precondition(abs(radius-1.4)<0.0001)
        book.close(book.current)
        print("PASS feature, S, Space, D, Esc, Ctrl+B/Z/Y/S, reopen",radius);fflush(stdout)

        let holder=await open(slot)
        await doubleClick(holder.activeRows.first{$0.number=="74"}!.name)
        field(holder,"D13","3.1")
        shot("sketch-edit")
        await save(holder)
        let reloaded=await open(slot)
        reloaded.scanParameters();await wait()
        precondition(abs(reloaded.parameters!.profiles[0].fields.first{$0.name=="D13"}!.mm-3.1)<0.0001)
        book.close(book.current)
        print("PASS slot changed and reopened");fflush(stdout)

        // Use a fresh, internally consistent set for the assembly test.
        let separate=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try! fm.copyItem(at:base,to:separate)
        let primary=separate.appendingPathComponent(assembly)
        precondition(try! NativeRequest.hash(primary)==NativeRequest.hash(asmFile))
        let model=await open(primary)
        let index=model.display!.file.items.firstIndex{$0.label.contains("Battery Holder")}!
        shot("assembly")
        await doubleClick(model.display!.file.items[index].title,component:index)
        let row=model.activeRows.first{$0.number=="74"}!
        await doubleClick(row.name)
        precondition(model.editor?.title==row.name)
        field(model,"D13","3.1")
        await save(model)
        let mates=await open(primary)
        mates.scanParameters();await wait()
        precondition(abs(mates.parameters!.profiles[0].fields.first{$0.name=="D13"}!.mm-3.1)<0.0001)
        print("PASS assembly component and dependent cache saved and reopened");fflush(stdout)
        key("j",38);await wait()
        precondition(mates.pane==1)
        mates.mateFilter="重合73";await wait()
        shot("mates")
        await doubleClick("重合73")
        field(mates,"mate:966","1.25")
        shot("mate-edit")
        await save(mates)
        let verify=await open(primary)
        verify.scanParameters();await wait()
        let slide=verify.parameters!.slides.first{$0.name=="重合73"}!
        precondition(abs(slide.gap-1.25)<0.00001 && slide.released)
        precondition(UserDefaults.standard.bool(forKey:"AxisDirectD")==currentD)
        print("PASS mate saved and reopened",slide.name,slide.gap,slide.released)
        print("NATIVE UNIFIED PASS");fflush(stdout);exit(0)
    }
}
#endif
