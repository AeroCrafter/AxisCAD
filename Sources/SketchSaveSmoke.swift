#if AXIS_TEST
import AppKit

func sketchSaveSmoke(_ s:Studio,_ out:URL,input:@escaping(NSView)->SketchPointerView?,capture:@escaping(URL,String)->Void){
    let dir=out.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try! FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    let file=dir.appendingPathComponent("尺寸修改.axis")
    let part=dir.appendingPathComponent("矩形体.SLDPRT")
    let assembly=dir.appendingPathComponent("定位装配")
    var step=0
    var oldData=Data()
    var catchup=0
    func run(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.42){
            if s.busy || (s.savePanel != nil && [9,15].contains(step)){
                catchup+=1;precondition(catchup<100,"Save did not finish");run();return
            }
            guard let window=s.ownerWindow ?? NSApp.mainWindow,let root=window.contentView,let stage=s.orbit else{preconditionFailure("No canvas")}
            root.layoutSubtreeIfNeeded()
            print("SKETCH SAVE",step,s.status,s.problem);fflush(stdout)
            precondition(s.problem.isEmpty)
            func click(_ view:NSView,_ p:CGPoint,count:Int=1){
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                    let e=NSEvent.mouseEvent(with:type,location:view.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:count,pressure:1)!
                    window.sendEvent(e)
                }
            }
            func key(_ c:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[]){
                let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!
                precondition(s.handleKey(e,window:window))
            }
            switch step{
            case 0:
                s.tab=6;s.trigger("sketch")
            case 1:
                precondition(s.choosingPlane && s.manager==1)
                capture(out,"01-planes")
                let plane=stage.referencePlanes.first{$0.id == .top}!
                click(stage,CGPoint(x:plane.label.midX,y:plane.label.midY))
            case 2:
                precondition(s.sketching && s.manager==0 && s.draft?.planeTitle=="上视基准面")
                capture(out,"02-sketch")
                key("s",1)
            case 3:
                guard let bar=s.commandStrip else{preconditionFailure("No S bar")}
                precondition(bar.visibleIDs.contains("centerRect"))
                capture(out,"03-shortcuts")
                key("",53)
                precondition(s.commandStrip==nil && s.sketching)
                key("s",1)
            case 4:
                key("",124);key("",124);key("\r",36)
                precondition(s.sketchTool=="rect" && s.commandStrip==nil)
                step=40;run();return
            case 40:
                step=4
                let surface=input(root)!
                for p in [CGPoint(x:-40,y:-20),CGPoint(x:40,y:20)]{click(surface,s.sketchCamera.projection.screen(p))}
            case 5:
                precondition(s.draft?.p["w"]==80 && s.draft?.p["h"]==40 && s.editingEntity)
                capture(out,"04-confirm")
                key("\r",36)
                precondition(!s.editingEntity && s.sketching && s.manager==0)
                key("c",8)
            case 6:
                let surface=input(root)!
                for p in [CGPoint.zero,CGPoint(x:6,y:0)]{click(surface,s.sketchCamera.projection.screen(p))}
                precondition(s.draft?.p["d"]==12 && s.draft?.contours?.count==1)
                s.confirmOperation()
                precondition(s.sketching && !s.editingEntity)
                s.save()
            case 7:
                precondition(s.savePanel?.nameFieldStringValue.hasSuffix(".axis")==true)
                s.savePanel?.cancel(nil)
            case 8:
                precondition(s.url==nil && s.unsaved)
                try! s.saveProject(file,project:s.projectForSave())
            case 9:
                let saved=try! Project.readProject(file)
                precondition(saved.features[0].p["d"]==12 && !s.unsaved && s.sketching)
                s.draft?.p["d"]=16;precondition(s.unsaved)
                key("s",1,.command)
                precondition(s.savePanel==nil && !s.unsaved)
                let changed=try! Project.readProject(file)
                precondition(changed.features.first?.p["d"]==16)
                print("PASS S at pointer, arrow selection, Enter confirms tool, two profiles, disk save and Command-S in sketch")
                let kept=s.draft
                key("",53)
                precondition(s.sketching && s.draft==kept)
                let canvas=input(root)!
                let p=CGPoint(x:canvas.bounds.width*0.17,y:canvas.bounds.height*0.66)
                click(canvas,p)
                click(canvas,p,count:2)
            case 10:
                precondition(!s.sketching && s.selectedSketch != nil)
                print("PASS Escape keeps the sketch, double clicking empty canvas exits")
                s.trigger("pad");s.draft?.p["depth"]=8;s.apply()
            case 11:
                let actual=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as! Double
                precondition(abs(actual-(3200-64 * .pi)*8)<0.001)
                s.save();precondition(!s.unsaved && s.savePanel==nil)
                capture(out,"05-solid")
                s.open(file)
            case 12:
                precondition(s.parts.count==1 && s.doc.features.count==2 && s.doc.features.last?.p["depth"]==8)
                print("PASS exit sketch, extrude, update same project and reopen solid")
                let stock=Feature("pad","板",["w":80,"h":40,"depth":8],"","plate")
                s.rebuild(Project(features:[stock]),mode:3,fit:true){s.url=nil;s.name="矩形体"}
            case 13:
                s.auditDestination=part;s.save()
            case 14:
                precondition(s.savePanel?.nameFieldStringValue==part.lastPathComponent)
                s.savePanel?.cancel(nil)
                s.writeLocal2025(to:part,strict:true)
            case 15:
                s.auditDestination=nil
                precondition(!s.unsaved && s.nativeTarget?.main.lastPathComponent==part.lastPathComponent)
                oldData=try! Data(contentsOf:part)
                var model=s.doc;model.features[0].p["w"]=100;s.rebuild(model)
            case 16:
                precondition(s.dirty)
                key("s",1,.command)
                precondition(s.busy && s.savePanel==nil)
            case 17:
                let fresh=try! Data(contentsOf:part)
                let model=try! MacSolidWorks.restore(part)
                precondition(model.features[0].p["w"]==100 && fresh != oldData && !s.unsaved)
                key("S",1,[.command,.shift]);precondition(s.savePanel != nil);s.savePanel?.cancel(nil)
                print("PASS native first save, modify 80 to 100, Command-S overwrites, history reopens, Save As still prompts")
            case 18:
                var model=s.doc;model.assembly=true
                model.features.append(Feature("pad","支架",["w":22,"h":30,"x":100,"depth":14],"","second"))
                s.rebuild(model,mode:3,fit:true)
            case 19:
                s.writeLocal2025(to:assembly)
            case 20:
                precondition(s.nativeTarget != nil)
                var project=s.doc;project.features[1].p["depth"]=19;s.rebuild(project)
            case 21:
                s.save();precondition(s.busy && s.savePanel==nil)
            case 22:
                let main=s.nativeTarget!.main
                let checked=try! MacSolidWorks.restore(main)
                precondition(checked.features[1].p["depth"]==19)
                print("PASS updated native assembly and both part references")
                let extra=assembly.appendingPathComponent("keep.txt")
                try! Data("keep".utf8).write(to:extra)
                let before=try! Data(contentsOf:main)
                s.writeLocal2025(to:assembly,previous:s.nativeTarget){result in
                    if case .success=result{preconditionFailure("Replaced unrelated file")}
                    let after=try! Data(contentsOf:main),kept=try! Data(contentsOf:extra)
                    precondition(before==after && kept==Data("keep".utf8))
                    print("PASS refused to replace a changed folder, contents unchanged")
                    checkSaveSelection(dir:dir)
                }
                return
            default:preconditionFailure()
            }
            step+=1;run()
        }
    }
    s.rebuild(Project(),mode:3,fit:true){run()}
}

/// Exercise real tab activation and document destinations without system dialogs.
private func checkSaveSelection(dir:URL) {
    let book=DocumentBook()
    let first=book.current
    first.atStart=false
    let a=dir.appendingPathComponent("左板.axis"),b=dir.appendingPathComponent("右板.axis")
    let template=Feature("pad","板",["w":50,"h":30,"depth":8],"","plate")
    first.doc=Project(features:[template])
    try! first.saveProject(a,project:first.doc)
    book.newModel(false)
    let second=book.current
    func check(){
        if second.working {DispatchQueue.main.asyncAfter(deadline:.now()+0.1){check()};return}
        second.doc=first.doc
        try! second.saveProject(b,project:second.doc)
        first.doc.features[0].p["w"]=75;first.dirty=true
        second.doc.features[0].p["w"]=90;second.dirty=true
        func width(_ url:URL)->Double{(try! Project.readProject(url)).features[0].p["w"]!}
        precondition(width(a)==50 && width(b)==50)
        book.saveSelected([first])
        precondition(book.current===second && !first.unsaved && second.unsaved && width(a)==75 && width(b)==50)
        first.doc.features[0].p["w"]=110;first.dirty=true
        book.saveSelected([first,second])
        precondition(!book.canSaveAll && !book.savingAll && width(a)==110 && width(b)==90)
        second.doc.features[0].p["w"]=95;second.dirty=true
        precondition(!second.resolveClose(.alertThirdButtonReturn,close:true) && second.unsaved)
        precondition(second.resolveClose(.alertSecondButtonReturn,close:true) && width(b)==90)
        precondition(second.resolveClose(.alertFirstButtonReturn,close:true) && !second.unsaved && width(b)==95)
        print("PASS close choices cancel, discard without writing, and save current document")
        try! first.doc.archiveData().write(to:b,options:.atomic)
        do{
            try second.saveProject(b,project:second.doc)
            preconditionFailure("Overwrote an externally changed document")
        } catch {precondition(width(b)==110)}
        print("PASS no automatic writes, selected and all tabs, keep original focus, changed file protected")
        print("SKETCH SAVE PASS");fflush(stdout);exit(0)
    }
    check()
}
#endif
