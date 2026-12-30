#if AXIS_TEST
import AppKit
import simd
private func findView(_ v:NSView)->OrbitView? {
    if let n=v as? OrbitView{return n}
    for c in v.subviews{if let n=findView(c){return n}}
    return nil
}
func findSketchInput(_ v:NSView)->SketchPointerView?{
    if let target=v as? SketchPointerView{return target}
    for child in v.subviews{if let found=findSketchInput(child){return found}}
    return nil
}
// Exercise only the folder protocol. No real Windows application is invoked here.
private func checkHandoff(_ root:URL)throws{
    let marker=root.appendingPathComponent("AxisHost.txt")
    let sid=String(repeating:"a",count:32)
    defer{try? FileManager.default.removeItem(at:marker)}
    for (protocolID,revision,folder) in [("AXIS24","32.5.0","Native2024"),("AXIS25","33.5.0","Native2025")]{
        let header="\(protocolID) \(revision) \(sid)"
        try header.write(to:marker,atomically:true,encoding:.ascii)
        let req=try NativeRequest(root,assembly:false)
        defer{try? FileManager.default.removeItem(at:req.job)}
        let part="P00001"
        try Data("test input".utf8).write(to:req.job.appendingPathComponent(part+".STEP"))
        try req.publish([1])
        let ready=try String(contentsOf:req.job.appendingPathComponent("ready.txt"),encoding:.ascii)
        precondition(ready.hasPrefix("\(protocolID) \(sid) PART\n"))
        let target=req.job.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at:target,withIntermediateDirectories:false)
        let name=part+".SLDPRT",dummy=target.appendingPathComponent(name)
        try Data(repeating:0x5a,count:2048).write(to:dummy)
        let token=try NativeRequest.hash(dummy)
        let response=req.job.appendingPathComponent("complete.txt")
        try "\(header)\n\(name)\t\(token)".write(to:response,atomically:true,encoding:.ascii)
        let result=try req.read(1)
        precondition(result?.path==target.path)
        let out=root.appendingPathComponent(folder+".SLDPRT")
        let shipped=try req.read(1,deliverTo:out)
        let savedHash=try NativeRequest.hash(out)
        precondition(shipped==out && savedHash==token)
        try Data(repeating:0x11,count:2048).write(to:dummy)
        do{_=try req.read(1);preconditionFailure("changed response accepted")}catch is StatusError{}
    }
    // Synthetic receipt and opaque test data. These only test the delivery protocol.
    let batch=try NativeRequest(root,assembly:true)
    let output=batch.job.appendingPathComponent(batch.host.folder)
    let dest=root.appendingPathComponent("定位轴")
    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:false)
    var receipt=batch.host.header
    for file in ["P00001.SLDPRT","P00002.SLDPRT","Axis_Set.SLDASM"] {
        let url=output.appendingPathComponent(file)
        try Data(repeating:UInt8(receipt.count%256),count:2048).write(to:url)
        receipt+="\n"+file+"\t"+(try NativeRequest.hash(url))
    }
    try receipt.write(to:batch.job.appendingPathComponent("complete.txt"),atomically:true,encoding:.utf8)
    let main=try batch.read(2,deliverTo:dest)
    let delivered=try FileManager.default.contentsOfDirectory(atPath:dest.path).sorted()
    precondition(main?.lastPathComponent=="定位轴.SLDASM" && delivered==["P00001.SLDPRT","P00002.SLDPRT","定位轴.SLDASM"])
    do{_=try batch.read(2,deliverTo:dest);preconditionFailure("existing assembly overwritten")}catch{}
    try FileManager.default.removeItem(at:output.appendingPathComponent("P00002.SLDPRT"))
    let broken=root.appendingPathComponent("broken")
    do{_=try batch.read(2,deliverTo:broken);preconditionFailure("missing part accepted")}catch{}
    precondition(!FileManager.default.fileExists(atPath:broken.path))
    print("PASS verified part copy, atomic assembly delivery, missing reference and overwrite refusal")
    try "AXIS24 33.5.0 \(sid)".write(to:marker,atomically:true,encoding:.ascii)
    do{_=try NativeRequest.endpoint(root);preconditionFailure("wrong host accepted")}catch is StatusError{}
    print("PASS 2024/2025 handoff protocol fixtures, mixed version and changed files rejected")
}
private func saveTemplate(_ s:Studio,_ path:URL) {
    let v=OrbitView(frame:NSRect(x:0,y:0,width:525,height:375))
    let old=s.orbit
    v.update(s)
    s.orbit=old
    v.scene?.background.contents=NSColor.white
    v.backgroundColor = .white
    v.eye=0.58;v.lift=0.60;v.locate()
    v.cameraNode.camera?.orthographicScale=v.radius*0.87
    if let pin=v.partNodes["pin"]{
        pin.position.z += 13
        for n in v.partNodes.values{n.position.z -= 1}
    }
    let picture=v.snapshot()
    let bit=NSBitmapImageRep(data:picture.tiffRepresentation!)!
    try! bit.representation(using:.png,properties:[:])!.write(to:path)
}
private func panelSnapshot(_ win:NSWindow,_ destination:URL) {
    guard let view=win.contentView else{preconditionFailure("Missing panel content")}
    view.layoutSubtreeIfNeeded()
    let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
    view.cacheDisplay(in:view.bounds,to:rep)
    try! rep.representation(using:.png,properties:[:])!.write(to:destination)
}

private func record(_ dir:URL,_ key:String){
    guard let w=NSApp.windows.first(where:{$0.contentView != nil && $0.isVisible && $0.frame.width>800}),let v=w.contentView?.superview ?? w.contentView else{print("no window");return}
    v.layoutSubtreeIfNeeded()
    // SCNView renders into a Metal layer. Freeze only that layer for the
    // offscreen window capture, so SwiftUI controls and AppKit guides stay on top.
    let snapshot=NSImageView()
    if let stage=findView(v){
        snapshot.frame=stage.bounds
        snapshot.imageScaling = .scaleAxesIndependently
        snapshot.image=stage.snapshot()
        stage.addSubview(snapshot,positioned:.below,relativeTo:stage.guides)
    }
    defer{snapshot.removeFromSuperview()}
    if let r=v.bitmapImageRepForCachingDisplay(in:v.bounds){
        v.cacheDisplay(in:v.bounds,to:r)
        let pic=NSImage(size:v.bounds.size)
        pic.lockFocus()
        // Provide an opaque background when the window is inactive.
        NSColor(calibratedRed:0.90,green:0.94,blue:0.96,alpha:1).setFill();v.bounds.fill()
        NSImage(cgImage:r.cgImage!,size:v.bounds.size).draw(in:v.bounds,from:.zero,operation:.sourceOver,fraction:1)
        pic.unlockFocus()
        if let data=pic.tiffRepresentation,let bit=NSBitmapImageRep(data:data){
            try? bit.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(key+".png"))
        }
    }
}
// Test-only harness for Tests/Agent.py. No socket is opened in a normal build
// until the user enables control on an existing modeling document.
private func agentSmoke(_ s:Studio,_ dir:URL) {
    let fm=FileManager.default
    func mark(_ name:String){try! Data().write(to:dir.appendingPathComponent(name))}
    s.rebuild(Project(),mode:3){
        s.taskPane="Agent"
        s.agent.enable(true,in:s)
        precondition(s.agent.listener != nil,s.agent.issue)
        mark("ready")
    }
    _ = Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){_ in
        let command=dir.appendingPathComponent("control")
        guard !s.busy,let action=try? String(contentsOf:command,encoding:.utf8) else{return}
        try! fm.removeItem(at:command)
        switch action {
        case "compact":s.ownerWindow?.setContentSize(NSSize(width:940,height:650))
        case "wide":s.ownerWindow?.setContentSize(NSSize(width:1360,height:862))
        case "capture","failure","empty","narrow":
            precondition(s.taskPane=="Agent" && s.agent.steps.allSatisfy(\.finished))
            if action=="failure"{precondition(s.agent.steps.first?.error != nil)}
            record(dir,action)
        case "example":s.taskPane="Agent";s.agent.example(in:s)
        case "exampleResult":
            guard s.doc.features.count==10 else{
                try! action.write(to:command,atomically:true,encoding:.utf8)
                return
            }
            precondition(s.agent.steps.count==10 && s.history.count==10 && s.parts.count==1)
            record(dir,"example")
        case "pause":s.agent.enable(false,in:s)
        case "resume":s.agent.enable(true,in:s)
        case "draft":s.trigger("sphere")
        case "cancel":s.cancel()
        case "manual":s.historyStep(false)
        case "replace":
            s.rebuild(Project(),mode:3){
                precondition(s.agent.listener==nil && s.agent.steps.isEmpty)
                mark("replace.done")
            }
            return
        case "exit":
            s.agent.reset();try? fm.removeItem(at:s.temp);exit(0)
        default:preconditionFailure()
        }
        mark(action+".done")
    }
}

func smoke(_ s:Studio,folder:String){
    let dir=URL(fileURLWithPath:folder,isDirectory:true)
    verifyStartup(dir)
    if ProcessInfo.processInfo.environment["AXIS_FLOW_TEST"]==folder{partFlowSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_PLANEREGION_TEST"]==folder{planeRegionSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_SKIN_TEST"]==folder{surfaceSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_WIZARD_TEST"]==folder{wizardSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_ARRAY_TEST"]==folder{arraySmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_MIRROR_TEST"]==folder{mirrorSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_SHELL_TEST"]==folder{shellSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_BOUNDARY_TEST"]==folder{boundarySmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_PARTUI_TEST"]==folder{partToolsSmoke(s,dir,capture:record);return}
    if ProcessInfo.processInfo.environment["AXIS_TOOLBAR_TEST"]==folder{
        let simulated=[[["pad"],["sweep","loft"]],[["hole"]]]
        let widths:[String:CGFloat]=["pad":65,"sweep":156,"loft":156,"hole":222]
        let reduced=CommandLayout.fit(simulated,ends:widths,available:170)
        precondition(reduced.width==66 && reduced.hidden==[[["sweep","loft"]],[["hole"]]])
        precondition(CommandLayout.fit(simulated,ends:widths,available:228).hidden.isEmpty)
        let store=CommandLayout.preferences
        var test=CommandLayout()
        precondition(test.visible==tabOrder && test.groups(0)==CommandLayout.standardGroups(0))
        precondition(CommandLayout.decode(Data([78]))==test)
        precondition(test.adjacent(to:0,back:true,sketch:false)==5)
        var malformed=CommandLayout()
        malformed.order=[-3,0,0,6,85];malformed.hidden=Set(tabOrder)
        malformed.custom=[0:["pad","pad","unknown"]];malformed.size=40
        let checked=CommandLayout.decode(malformed.encoded)
        precondition(checked.visible==[0] && checked.commands(0)==["pad"] && checked.size==2)
        test.move(4,by:-1);test.show(6,false)
        precondition(!test.visible.contains(6) && test.available(sketch:true).contains(6))
        test.put("equations",on:0,at:0);test.put("equations",on:0,at:1)
        test.remove("loft",on:0);test.size=2
        precondition(CommandLayout.decode(test.encoded)==test)
        precondition(test.commands(0).filter{$0=="equations"}.count==1 && !test.commands(0).contains("loft"))
        precondition(test.groups(0).flatMap{$0.flatMap{$0}}==test.commands(0))
        precondition(test.adjacent(to:0,back:false,sketch:false)==1)
        store.set(test.encoded,forKey:CommandLayout.storage)
        store.set(false,forKey:"AxisCompactCommands")
        precondition(CommandLayout.current==test)
        s.rebuild(Project.returnBend(),mode:3,fit:true){
            Task{@MainActor in
                let window=s.ownerWindow ?? NSApp.windows.first{$0.isVisible && $0.frame.width>800}!
                let originalFrame=window.frame
                window.setContentSize(NSSize(width:960,height:665))
                try? await Task.sleep(nanoseconds:500_000_000)
                record(dir,"narrow")
                let down=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.control,
                    timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",
                    isARepeat:false,keyCode:121)!
                window.makeFirstResponder(nil)
                precondition(s.handleKey(down,window:window) && s.tab==1)
                s.tab=0;s.panel="customize"
                try? await Task.sleep(nanoseconds:500_000_000)
                panelSnapshot(window.attachedSheet!,dir.appendingPathComponent("customize.png"))
                s.panel=""
                try? await Task.sleep(nanoseconds:350_000_000)
                s.panelData=["commands":true];s.panel="customize"
                try? await Task.sleep(nanoseconds:500_000_000)
                panelSnapshot(window.attachedSheet!,dir.appendingPathComponent("commands.png"))
                s.panel="";store.set(true,forKey:"AxisCompactCommands")
                try? await Task.sleep(nanoseconds:500_000_000)
                record(dir,"compact")
                precondition(s.doc.features.count==6 && !s.dirty && s.history.isEmpty)
                window.setFrame(originalFrame,display:false)
                store.removePersistentDomain(forName:CommandLayout.testDomain)
                print("PASS command layout validation and round trip, hidden tabs, grouping, page shortcut, narrow window, no document mutations")
                fflush(stdout);exit(0)
            }
        }
        return
    }
    if ProcessInfo.processInfo.environment["AXIS_ART_TEST"]==folder{
        Task{@MainActor in
            var catalog=Set<Data>()
            let docs=s.recentFiles
            let examples:[Project]=[.roundedFrame(),.coupling(),.demo(),.fixture(),.strip()]
            for (file,project) in zip(docs,examples){
                if !FileManager.default.fileExists(atPath:file.path){try! project.archiveData().write(to:file,options:.withoutOverwriting)}
                let image=await ModelArtwork.shared.image(file,sample:nil)
                precondition(image != nil && image!.size.width>120)
                let dest=RecentModels.thumbnail(file)
                let bytes=try! Data(contentsOf:dest)
                precondition(bytes.count>2000 && catalog.insert(bytes).inserted)
            }
            let native=dir.appendingPathComponent("Cached.SLDPRT")
            let cached=NSImage(contentsOf:RecentModels.thumbnail(docs[0]))!
            let first=await ModelArtwork.shared.image(native,sample:nil,provided:cached)
            let saved=await ModelArtwork.shared.image(native,sample:nil)
            precondition(first != nil && saved != nil && FileManager.default.fileExists(atPath:RecentModels.thumbnail(native).path))
            let bad=dir.appendingPathComponent("Unknown.axis")
            if !FileManager.default.fileExists(atPath:bad.path){try! Data("unreadable".utf8).write(to:bad,options:.withoutOverwriting)}
            let unavailable=await ModelArtwork.shared.image(bad,sample:nil)
            precondition(unavailable==nil)
            let waiting=Task{await ModelArtwork.shared.image(nil,sample:7)}
            waiting.cancel()
            _=await waiting.value
            s.presentHome(0)
            try? await Task.sleep(nanoseconds:450_000_000)
            record(dir,"welcome")
            let original=s.doc
            var images=Set<Data>()
            for i in Studio.samples.indices where i != 4{
                let image=await ModelArtwork.shared.image(nil,sample:i)
                precondition(image != nil,"No thumbnail for "+Studio.samples[i].name)
                let dest=ModelArtwork.samplePath(i)
                let bytes=try! Data(contentsOf:dest)
                precondition(bytes.count>2000 && images.insert(bytes).inserted,Studio.samples[i].name)
            }
            s.presentHome(2)
            try? await Task.sleep(nanoseconds:450_000_000)
            record(dir,"learn")
            precondition(s.doc==original && !s.dirty && s.history.isEmpty)
            precondition(DocumentCategory.kind(dir.appendingPathComponent("MODEL.SLDASM")) == .assembly)
            precondition(DocumentCategory.kind(dir.appendingPathComponent("plate.stp")) == .exchange)
            precondition(DocumentCategory.kind(dir.appendingPathComponent("plate.axis")) == .project)
            s.presentHome(1)
            try? await Task.sleep(nanoseconds:450_000_000)
            record(dir,"recent")
            print("PASS",catalog.count,"real model previews,",images.count,"sample previews, welcome tabs, file categories and unchanged document")
            fflush(stdout);exit(0)
        }
        return
    }
    if ProcessInfo.processInfo.environment["AXIS_AGENT_TEST"]==folder{agentSmoke(s,dir);return}
    if ProcessInfo.processInfo.environment["AXIS_AUDIT_TEST"]==folder {
        commandAudit(s,dir:dir,input:findSketchInput);return
    }
    if ProcessInfo.processInfo.environment["AXIS_TOOLS_TEST"]==folder {
        sketchToolsSmoke(s,dir,input:findSketchInput,capture:record);return
    }
    if ProcessInfo.processInfo.environment["AXIS_SKETCHSAVE_TEST"]==folder{
        sketchSaveSmoke(s,dir,input:findSketchInput,capture:record);return
    }
    if ProcessInfo.processInfo.environment["AXIS_SKETCH_TEST"]==folder {
        s.rebuild(Project(),mode:3,fit:true) {
            sketchNavigationSmoke(s,dir,input:findSketchInput,capture:record) {
                print("SKETCH PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            }
        }
        return
    }
    if ProcessInfo.processInfo.environment["AXIS_SUPPORT_TEST"]==folder{
        supportSmoke(s,dir,capture:record);return
    }
    let rotationOnly=ProcessInfo.processInfo.environment["AXIS_REVOLVE_TEST"]==folder
    let filletOnly=ProcessInfo.processInfo.environment["AXIS_FILLET_TEST"]==folder
    let referencesOnly=ProcessInfo.processInfo.environment["AXIS_LINKS_TEST"]==folder
    let edgeOnly=ProcessInfo.processInfo.environment["AXIS_EDGES_TEST"]==folder
    let faceOnly=ProcessInfo.processInfo.environment["AXIS_FACES_TEST"]==folder
    var i = faceOnly ? 186:(edgeOnly ? 173:(referencesOnly ? 164:(filletOnly ? 153:(rotationOnly ? 145:-24))))
    if faceOnly{s.openSample(21)}
    if edgeOnly{s.openSample(20)}
    if referencesOnly{s.openSample(19)}
    if filletOnly{s.openSample(18)}
    if rotationOnly{s.openSample(17)}
    let source=dir.appendingPathComponent("Mount.axis")
    let multi=dir.appendingPathComponent("fixture.step")
    let assembly=dir.appendingPathComponent("Components.axis")
    let exchange=dir.appendingPathComponent("Pair.step")
    var window:NSWindow? {s.ownerWindow ?? NSApp.windows.first{$0.isVisible && $0.frame.width>800}}
    try! JSONEncoder().encode(Project.demo()).write(to:source)
    func proceed(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){
            if s.busy{proceed();return}
            print("SMOKE",i,s.parts.count,s.status,s.problem);fflush(stdout)
            if !s.problem.isEmpty{exit(Int32(50+i))}
            func checkDisc(_ bore:Double){
                let m=s.kernel.request(["action":"mass","keys":["disc"]])
                let blank=Double.pi*(55*55*10+23*23*9)
                let hexArea=1.5*sqrt(3.0)*13*13
                let slots=2*(14*8 + 16*Double.pi)
                let holes=8*Double.pi*(5*5*3+bore*bore/4*7)
                let expected=blank-hexArea*19-slots*10-holes
                let actual=m["volume"] as? Double ?? 0
                print("DISC",bore,expected,actual)
                precondition(s.parts.count==1 && abs(expected-actual)<0.001)
            }
            func frameVolume(_ width:Double,_ drilled:Bool=false){
                let id=s.parts.first!.id
                let m=s.kernel.request(["action":"mass","keys":[id]])
                let a=(width+6)*56-(width-6)*44
                let corners=(4-Double.pi)*(169-49)
                let expected=(a-corners-(drilled ? 4*Double.pi*1.6*1.6:0))*8
                let actual=m["volume"] as? Double ?? 0
                print("FRAME",width,expected,actual);fflush(stdout)
                precondition(s.parts.count==1 && abs(expected-actual)<0.001)
            }
            switch i{
            case -24:
                precondition(s.atStart && !s.modeling)
                window?.setContentSize(NSSize(width:940,height:650))
                s.chooseDocument()
            case -23:
                guard let dialog=s.chooser else{preconditionFailure("No New Document window")}
                precondition(dialog.isVisible && dialog.parent===window && dialog.choices.selected == .part)
                panelSnapshot(dialog,dir.appendingPathComponent("new-file.png"))
                dialog.choices.advanced=true;dialog.choices.step(1)
            case -22:
                let dialog=s.chooser!
                precondition(dialog.choices.selected == .assembly)
                panelSnapshot(dialog,dir.appendingPathComponent("templates.png"))
                dialog.cancelOperation(nil)
                precondition(s.atStart && s.chooser==nil && !s.modeling)
                s.welcomePage=nil
                s.chooseDocument()
            case -21:
                window?.setContentSize(NSSize(width:940,height:650))
            case -20:
                precondition(s.chooser?.isVisible==true)
                let dialog=s.chooser!
                for code:UInt16 in [125,36] {
                    dialog.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:1,windowNumber:dialog.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code)!)
                }
                precondition(s.chooser==nil)
                window?.setContentSize(NSSize(width:1360,height:862))
            case -19:
                precondition(!s.atStart && s.modeling && s.doc.assembly==true && s.parts.isEmpty)
                s.chooseDocument()
                s.open(source,forDrawing:true)
                precondition(s.chooser==nil)
            case -18:
                precondition(s.documentKind == .drawing && !s.atStart && s.drawingFile != nil)
                precondition(NSImage(contentsOf:s.drawingFile!)?.size.width==842)
                record(dir,"model-drawing")
                s.createDocument(.assembly)
            case -17:
                precondition(s.modeling && s.doc.nativeExtension=="SLDASM")
                s.insertComponents([source,multi])
            case -16:
                precondition(s.parts.count==2 && s.isFixed(s.doc.features[0].id))
                precondition(s.doc.features[0].asset.hasSuffix(".brep"))
                precondition(s.parts.contains{$0.surf["solids"] as? Int==2})
                s.select(Pick(id:s.doc.features[0].id));s.trigger("move")
                precondition(s.draft==nil && !s.problem.isEmpty)
                s.show("固定件不能移动")
                s.trigger("fix")
            case -15:
                precondition(!s.isFixed(s.doc.features[0].id));s.historyStep(false)
            case -14:
                precondition(s.isFixed(s.doc.features[0].id));s.clearSelection();s.trigger("collision")
            case -13:
                precondition(s.panel=="interference" && (s.panelData["pairs"] as? [Dict])?.count==1)
                s.panel="";s.select(Pick(id:s.doc.features[1].id));s.trigger("move")
            case -12:
                guard let stage=s.orbit,let window=stage.window else{exit(73)}
                func drag(_ type:NSEvent.EventType,_ x:Double)->NSEvent{
                    NSEvent.mouseEvent(with:type,location:stage.convert(NSPoint(x:x,y:130),to:nil),modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                }
                stage.mouseDown(with:drag(.leftMouseDown,200))
                stage.mouseDragged(with:drag(.leftMouseDragged,245))
                stage.mouseUp(with:drag(.leftMouseUp,245))
                precondition(abs(s.draft?.p["x"] ?? 0)>1 && stage.preview.geometry != nil)
                s.cancel();s.select(Pick(id:s.doc.features[1].id));s.trigger("move")
                s.draft?.p["x"]=120;s.apply()
            case -11:
                precondition(s.parts.contains{$0.lo[0]>50})
                s.duplicateComponent(s.doc.features[0].id)
                s.draft?.p["x"] = -130;s.apply()
            case -10:
                precondition(s.parts.count==3 && s.parts.contains{$0.hi[0] < -50})
                s.url=assembly;s.archive();s.open(assembly)
            case -9:
                precondition(s.parts.count==3 && s.doc.revision==5 && s.doc.fixed?.count==1)
                s.clearSelection();s.trigger("mate")
                precondition(s.pickingMate)
                s.select(Pick(id:s.doc.features[0].id,face:1));s.select(Pick(id:s.doc.features[1].id,face:0))
                precondition(s.draft?.kind=="mate" && s.draft?.target==s.doc.features[1].id)
                s.cancel();s.clearSelection();s.trigger("collision")
            case -8:
                precondition(s.panel=="interference" && (s.panelData["pairs"] as? [Dict])?.isEmpty==true)
                s.panel="";s.show("装配体已重建")
            case -7:
                record(dir,"assembly-components")
                let keys=s.showing.map(\.id)
                let result=s.kernel.request(["action":"export","format":"assembly","keys":keys,"name":"Pair","file":exchange.path])
                precondition(result["verified"] as? Int==4)
                s.solo=keys[0];precondition(s.showing.count==1 && s.doc.nativeExtension=="SLDASM")
                s.solo="";s.save(asCopy:true)
                precondition((s.panel=="send" || s.savePanel != nil) && s.url==assembly)
            case -6:
                if let sheet=window?.attachedSheet{panelSnapshot(sheet,dir.appendingPathComponent("save-sheet.png"))}
                s.savePanel?.cancel(nil)
                s.panel=""
                let job=s.temp.appendingPathComponent("offline")
                try! FileManager.default.createDirectory(at:job,withIntermediateDirectories:false)
                let keys=s.showing.map(\.id)
                let result=s.kernel.request(["action":"export","format":"native","keys":keys,"file":job.path,"assembly":true])
                let counts=result["counts"] as! [Int]
                precondition(counts.sorted()==[1,1,2])
                let dest=s.temp.appendingPathComponent("Ready")
                try! NativeRequest.makeOffline(in:job,destination:dest,assembly:true,counts:counts)
                let text=try! String(contentsOf:dest.appendingPathComponent("AxisConvert.txt"),encoding:.ascii)
                precondition(text.hasPrefix("AXIS-OFFLINE 1 ASSEMBLY\n") && text.split(separator:"\n").count==4)
                s.open(exchange)
            case -5:
                precondition(s.doc.nativeExtension=="SLDASM" && s.tab==3 && s.parts.count==4)
                s.open(multi)
            case -4:
                precondition(s.parts.count==2 && s.doc.nativeExtension=="SLDPRT")
                let job=s.temp.appendingPathComponent("part-job")
                try! FileManager.default.createDirectory(at:job,withIntermediateDirectories:false)
                let result=s.kernel.request(["action":"export","format":"native","keys":s.showing.map(\.id),"file":job.path,"assembly":false])
                precondition(result["counts"] as? [Int]==[2])
                let text=try! NativeRequest.manifest(in:job,assembly:false,counts:[2],prefix:"AXIS-OFFLINE 1")
                precondition(text.hasPrefix("AXIS-OFFLINE 1 PART\nP00001\t2\t"))
                print("PASS welcome, drawing, STEP structure, component snapshots, pins, mate picks, drag, interference, archives and offline export")
            case -3:
                s.createDocument(.assembly)
            case -2:
                precondition(s.modeling && s.tab==3 && s.doc.nativeExtension=="SLDASM")
                precondition(s.startingAssembly && s.treeVisible)
                record(dir,"empty-assembly")
                s.escapeCommand()
                precondition(!s.startingAssembly && s.doc.assembly==true)
                print("PASS first component manager opens on new assembly and dismisses with Escape")
                s.createDocument(.part)
            case -1:
                precondition(s.modeling && s.tab==0 && s.doc.nativeExtension=="SLDPRT")
                s.openSample(0)
            case 0:
                saveTemplate(s, dir.appendingPathComponent("Part.png"))
                guard s.parts.count==1 else{exit(10)}
                record(dir,"plate")
                guard let window=NSApp.windows.first(where:{$0.contentView != nil && $0.isVisible && $0.frame.width>800}),
                      let stage=findView(window.contentView!) else{exit(44)}
                window.makeFirstResponder(stage)
                func mouse(_ type:NSEvent.EventType,_ point:NSPoint)->NSEvent{
                    NSEvent.mouseEvent(with:type,location:stage.convert(point,to:nil),modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                }
                let a=CGPoint(x:2,y:2),b=CGPoint(x:stage.bounds.width-2,y:stage.bounds.height-2)
                let oldAngle=stage.eye
                stage.mouseDown(with:mouse(.leftMouseDown,a))
                stage.mouseDragged(with:mouse(.leftMouseDragged,b))
                stage.mouseUp(with:mouse(.leftMouseUp,b))
                precondition(s.selectedBodies==["base"] && stage.eye==oldAngle)
                s.clearSelection()
                stage.rightMouseDown(with:mouse(.rightMouseDown,a))
                stage.rightMouseDragged(with:mouse(.rightMouseDragged,CGPoint(x:90,y:2)))
                stage.rightMouseUp(with:mouse(.rightMouseUp,CGPoint(x:90,y:2)))
                precondition(s.orientation==3 && stage.guides.wheel==nil)
                print("PASS AppKit mouse window and right gesture")
                func key(_ c:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[])->Bool{
                    let ev=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:1,windowNumber:window.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!
                    return s.handleKey(ev,window:window)
                }
                for (j,id) in [2,6,7,3,1,4,0].enumerated(){
                    precondition(key(String(j+1),Studio.numberCodes[j],.control) && s.orientation==id)
                }
                s.info=["basis":[0.0,0,0, 1,0,0, 0,1,0]]
                precondition(key("8",28,.command) && s.orientation==8)
                stage.orient(8);precondition(abs(stage.lift)>1.57);s.clearSelection()
                precondition(key("f",3) && s.orientation==5 && s.draft==nil)
                precondition(s.shortcutMenu("views").numberOfItems==9 && s.shortcutMenu("commands").numberOfItems>=12)
                precondition(key("l",37) && s.choosingPlane && !s.sketching)
                s.choosePlane(.front)
                precondition(s.sketching && s.draft?.p["profile"]==3 && s.draft?.p["axis"]==1)
                precondition(key("D",2,.shift) && s.quick)
                precondition(key("",53) && s.sketching && !s.editingEntity)
                let idleSketch=s.draft
                precondition(key("",53) && s.sketching && s.draft==idleSketch)
                s.trigger("sketch")
                precondition(!s.sketching && s.draft==nil)
                precondition(key("",101) && !s.treeVisible && key("",101) && s.treeVisible)
                precondition(key("",109) && !s.ribbonVisible && key("",109) && s.ribbonVisible)
                let input=NSTextView(frame:.zero)
                window.contentView?.addSubview(input);window.makeFirstResponder(input)
                precondition(!key("f",3) && !key("s",1) && !key("z",6,.control))
                window.makeFirstResponder(stage);input.removeFromSuperview()
                precondition(!key("q",12,.command))
                s.orient(0)
                print("PASS Windows keys, normal, menus, text focus and Mac passthrough")
                for (name,pr) in [("01-法兰安装板",Project.demo()),("02-定位轴",Project.fixture()),("03-变截面放样",Project.skin()),("04-U形板",Project.sheet()),("06-全约束矩形",Project.constrained()),("07-闭环装配",Project.closedLoop()),("08-多道折弯",Project.strip()),("10-双槽联轴盘",Project.coupling()),("11-圆角安装框",Project.roundedFrame()),("12-双向旋转套筒",Project.rotarySleeve())] {
                    try! JSONEncoder().encode(pr).write(to:dir.appendingPathComponent(name+".axis"),options:.atomic)
                }
                s.edit(s.doc.features[0]);s.quick=true;s.draft?.p["w"]=108
            case 1:record(dir,"quick");s.apply()
            case 2:
                guard abs(s.visibleSize[0]-108)<0.01 else{exit(11)}
                s.historyStep(false)
            case 3:guard abs(s.visibleSize[0]-94)<0.01 else{exit(12)};s.historyStep(true)
            case 4:
                let project=dir.appendingPathComponent("demo.axis")
                s.url=project;s.archive();s.open(project)
            case 5:
                guard abs(s.visibleSize[0]-108)<0.01 else{exit(13)}
                let o=s.kernel.request(["action":"export","keys":["base"],"format":"drawing"])
                guard let views=o["views"] as? Drawing else{exit(14)}
                try! printViews(views,"安装板",s.visibleSize,dir.appendingPathComponent("test.pdf"))
                let hole=s.doc.features[2]
                s.edit(hole);s.draft?.p["d"]=7;s.apply()
            case 6:s.dirty=false;s.openSample(3)
            case 7:s.trigger("flat")
            case 8:
                guard abs(s.visibleSize[0]-115.3097)<0.02 else{exit(15)}
                s.dirty=false;s.openSample(2)
            case 9:s.tab=1;s.edit(s.doc.features[0])
            case 10:record(dir,"loft");s.cancel();s.dirty=false;s.openSample(1)
            case 11:
                saveTemplate(s, dir.appendingPathComponent("Assembly.png"))
                guard abs(s.visibleSize[2]-28)<0.001 else{exit(16)}
                s.open(dir.appendingPathComponent("fixture.step"))
            case 12:
                record(dir,"fixture")
                guard s.parts.count==2 else{exit(17)}
                let path=dir.appendingPathComponent("fixture.axis");s.url=path;s.archive();s.open(path)
            case 13:
                guard s.parts.count==2 else{exit(18)}
                let group=dir.appendingPathComponent("sw")
                try? FileManager.default.createDirectory(at:group,withIntermediateDirectories:true)
                let keys=Array(s.parts.prefix(2).map{$0.id})
                let r=s.kernel.request(["action":"export","format":"assembly","name":"Axis_pair","file":group.appendingPathComponent("Pair.STEP").path,"keys":keys])
                guard r["verified"] as? Int==2 else{exit(19)}
                let batch=s.kernel.request(["action":"export","format":"native","file":group.path,"keys":keys,"assembly":true])
                guard batch["counts"] as? [Int]==[1,1] else{exit(24)}
                do { _=try NativeRequest.endpoint(group);exit(25) }catch{}
                try! checkHandoff(s.temp)
                s.dirty=false;s.openSample(4)
            case 14:
                record(dir,"new-part")
                s.choosePlane(.top);s.trigger("sketch");s.trigger("circle")
                s.draft?.p["d"]=72;s.sketchBlank=false
            case 15:record(dir,"sketch");s.apply()
            case 16:
                precondition(s.parts.isEmpty && s.visibleSketches.count==1 && s.selectedSketch != nil)
                s.trigger("pad");s.draft?.p["depth"]=12
                i=99;proceed();return
            case 99:
                precondition(s.previewMesh != nil && s.parts.isEmpty)
                record(dir,"boss-preview")
                guard let handle=s.orbit?.depthHandle else{exit(41)}
                let dragged=CGPoint(x:handle.tip.x+handle.vector.dx*6,y:handle.tip.y+handle.vector.dy*6)
                precondition(handle.depth(dragged)==18)
                s.apply()
                i=100;proceed();return
            case 100:
                guard abs(s.visibleSize[0]-72)<0.001,abs(s.visibleSize[2]-12)<0.001,s.visibleSketches.isEmpty else{exit(20)}
                i=16
                print("PASS free sketch, linked extrusion and preview")
                s.dirty=false;s.open(dir.appendingPathComponent("fixture.axis"))
            case 17:
                guard let plate=s.parts.first(where:{$0.name.hasSuffix("· 1")}) else{exit(21)}
                for ix in 0..<min((plate.surf["ends"] as? [Int] ?? []).count,50) {
                    s.select(Pick(id:plate.id,face:ix))
                    if let b=s.info["basis"] as? [Double],abs(b[2])<1e-4 {break}
                }
                s.trigger("dim")
                guard s.quick && s.draft?.kind=="push" else{exit(22)}
                s.cancel();s.dirty=false;s.openSample(0)
            case 18:
                s.select(Pick(id:"base"))
                s.simulate(20,500,0,0.2)
            case 19:
                guard s.panelData["pixels"] != nil else{exit(23)}
                s.openSample(5)
            case 20:
                s.edit(s.doc.features[0]);s.trigger("dim")
                s.draft?.relations?[4].goal=98
                s.solveDraft();guard s.sketchFreedom==0 else{exit(26)}
                s.sketching=true
            case 21:
                record(dir,"dimensions");s.apply()
            case 22:
                guard abs(s.visibleSize[0]-98)<0.001 else{exit(27)}
                s.dirty=false;s.openSample(6)
            case 23:
                let stats=s.mateInfo["stats"] as? Dict
                guard stats?["dof"] as? Int==6 && abs(s.visibleSize[2]-36)<0.001 else{exit(28)}
                record(dir,"mate");s.tab=3
                s.tab=4;s.openSample(0)
            case 24:
                s.simulate3(1.8,100,10,0.62)
            case 25:
                guard let g=GasField(s.panelData),g.dims==[50,30,30],g.sample(0,0,0.5) != nil,g.sample(1,2,0.5) != nil,g.sample(2,1,0.3) != nil else{exit(29)}
                try! g.vtk().write(to:dir.appendingPathComponent("sample.vtk"))
                try! g.csv().write(to:dir.appendingPathComponent("sample.csv"),atomically:true,encoding:.utf8)
                s.tab=2;s.openSample(7)
            case 26:
                try! s.doc.features[0].stripDXF().write(to:dir.appendingPathComponent("unfold.dxf"),atomically:true,encoding:.ascii)
                record(dir,"strip");s.trigger("flat")
            case 27:
                guard abs(s.visibleSize[0]-s.doc.features[0].unfolded.0)<0.0001 else{exit(30)}
                if let window=NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}){
                    window.setContentSize(NSSize(width:940,height:650))
                }
                s.dirty=false;s.openSample(5);s.tab=0
            case 28:
                s.edit(s.doc.features[0]);s.sketching=true;s.trigger("dim")
            case 29:
                record(dir,"compact")
                s.cancel();s.dirty=false;s.openSample(7);s.tab=2
            case 30:
                s.edit(s.doc.features[0])
            case 31:
                record(dir,"compact-strip")
                s.name="法兰安装板-左右对称安装孔与中心凸台-装配尺寸校核-修订版-2026"
                s.dirty=true
            case 32:
                record(dir,"compact-title")
                if let window=NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}){
                    window.setContentSize(NSSize(width:1360,height:862))
                }
                s.cancel();s.dirty=false;s.newDocument(false)
            case 33:
                s.trigger("pad")
                precondition(s.choosingPlane)
                s.choosePlane(.front);s.trigger("centerRect")
                s.sketchBlank=false;s.draft?.p["w"]=60;s.draft?.p["h"]=40
                s.apply()
                precondition(s.draft?.kind=="pad" && s.doc.features.isEmpty)
                s.draft?.p["midplane"]=1
                s.draft?.p["depth"]=16
            case 34:
                precondition(s.previewMesh != nil)
                s.apply()
            case 35:
                precondition(s.parts.count==1 && s.doc.features.count==2 && abs(s.parts[0].lo[1]+8)<0.001 && abs(s.parts[0].hi[1]-8)<0.001)
                s.editSketch(s.doc.features[1]);s.draft?.p["w"]=96;s.apply()
            case 36:
                precondition(abs(s.visibleSize[0]-96)<0.001 && s.doc.features[1].p["w"]==96)
                s.url=dir.appendingPathComponent("linked.axis");s.archive();s.open(s.url)
            case 37:
                precondition(s.doc.features[1].sketchID==s.doc.features[0].id && abs(s.visibleSize[0]-96)<0.001)
                s.change(0,delete:true)
                precondition(!s.problem.isEmpty && s.doc.features.count==2 && !s.busy)
                s.show("OK")
                s.choosePlane(.front);s.trigger("cut");s.trigger("circle");s.sketchBlank=false;s.draft?.p["d"]=10;s.apply();s.apply()
            case 38:
                let id=s.parts[0].id
                s.select(Pick(id:id))
                let volume=s.info["volume"] as? Double ?? 0
                precondition(abs(volume-16*(96*40-25*Double.pi))<0.01)
                s.clearSelection()
                guard let stage=s.orbit else{exit(40)}
                let rect=stage.bounds.insetBy(dx:1,dy:1)
                precondition(stage.windowHits(rect,crossing:false)==[id])
                precondition(OrbitView.intersects(CGRect(x:0,y:0,width:30,height:20),CGPoint(x:-10,y:5),CGPoint(x:40,y:5)))
                precondition(!OrbitView.intersects(CGRect(x:0,y:0,width:30,height:20),CGPoint(x:-10,y:5),CGPoint(x:0,y:40)))
                s.historyStep(false)
            case 39:
                precondition(s.doc.features.count==2)
                s.historyStep(true)
            case 40:
                precondition(s.doc.features.count==4)
                let saved=s.doc
                s.choosePlane(.right);s.trigger("pad");s.trigger("circle");s.sketchBlank=false;s.apply();s.cancel()
                precondition(s.doc==saved && s.previewMesh==nil)
                print("PASS plane-first, boss-first, midplane, parent edit, reopen, dependency rollback, through cut volume, window selection, undo, redo and cancel")
                s.dirty=false;s.newDocument(false)
            case 41:
                s.choosePlane(.top);s.trigger("sketch");s.trigger("centerRect")
                i=49;proceed();return
            case 49:
                guard let window=NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),
                      let root=window.contentView,let input=findSketchInput(root) else{exit(42)}
                let scale=min(input.bounds.width/144,input.bounds.height/118)
                let mid=CGPoint(x:input.bounds.midX,y:input.bounds.midY)
                let corner=CGPoint(x:mid.x+40*scale,y:mid.y-20*scale)
                func click(_ p:CGPoint){
                    let location=input.convert(p,to:nil)
                    for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                        let event=NSEvent.mouseEvent(with:kind,location:location,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                        window.sendEvent(event)
                    }
                }
                click(mid)
                precondition(s.sketchAnchor != nil)
                click(corner)
                precondition(!s.sketchBlank && s.draft?.p["w"]==80 && s.draft?.p["h"]==40)
                print("PASS window event dispatch creates a centered 80 by 40 rectangle")
                let canvas=SketchView(s:s)
                i=41
                s.trigger("circle")
                canvas.update(CGPoint(x:-10,y:0),CGPoint(x:-15,y:0),true,1,.zero)
                s.sketchTool=""
                s.trigger("circle")
                canvas.update(CGPoint(x:20,y:0),CGPoint(x:15,y:0),true,1,.zero)
                s.sketchTool=""
                precondition(s.draft?.contours?.count==2)
                s.selectNearestContour(CGPoint(x:40,y:0),1,.zero)
                precondition(s.draft?.p["w"]==80 && s.draft?.p["h"]==40)
            case 42:
                record(dir,"multiple-contours")
                s.trigger("pad");s.draft?.p["depth"]=8;s.apply()
            case 43:
                precondition(s.parts.count==1)
                s.configure("加厚",create:true)
            case 44:
                s.edit(s.doc.features[1]);s.draft?.p["depth"]=14;s.apply()
            case 45:
                precondition(abs(s.visibleSize[2]-14)<0.001)
                s.url=dir.appendingPathComponent("configs.axis");s.archive();s.open(s.url)
            case 46:
                precondition(s.doc.configurationName=="加厚")
                s.configure("默认")
            case 47:
                precondition(abs(s.visibleSize[2]-8)<0.001)
                let r=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
                precondition(abs((r["volume"] as? Double ?? 0)-8*(3200-50*Double.pi))<0.001)
                print("PASS multiple profiles, sketch picking, depth handle, configuration save and switch")
                s.manager=0
            case 48:
                record(dir,"two-holes")
                let part=s.parts[0]
                for index in (part.surf["ends"] as! [Int]).indices{
                    s.select(Pick(id:part.id,face:index))
                    if let b=s.info["basis"] as? [Double],abs(b[2]-8)<0.001{break}
                }
                s.trigger("convert")
                precondition(s.sketching && s.draft?.p["w"]==80 && s.draft?.contours==nil)
                s.historyStep(false);precondition(s.sketchBlank)
                s.trigger("convertAll")
                precondition(s.draft?.supportID==part.id && s.draft?.p["supportFace"] != nil)
                precondition(s.draft?.contours?.count==2 && s.draft?.contours?.allSatisfy{abs(($0.p["d"] ?? 0)-10)<0.001}==true)
                s.trigger("pad");s.draft?.p["depth"]=3;s.apply()
                i=59;proceed();return
            case 59:
                let m=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
                precondition(abs((m["volume"] as? Double ?? 0)-11*(3200-50*Double.pi))<0.001)
                print("PASS convert outer edges and inner circles from selected face, undo, re-extrude")
                s.dirty=false;s.openSample(8);i=50;proceed();return
            case 50:
                checkDisc(5.4)
                record(dir,"coupling")
                let path=dir.appendingPathComponent("coupling.step")
                let r=s.kernel.request(["action":"export","keys":["disc"],"format":"step","file":path.path])
                precondition(r["error"]==nil)
                let dwg=s.kernel.request(["action":"export","keys":["disc"],"format":"drawing"])
                try! printViews(dwg["views"] as! Drawing,"Coupling",s.visibleSize,dir.appendingPathComponent("coupling.pdf"))
                s.selectFeature(s.doc.features[5]);i=60;proceed();return
            case 60:
                record(dir,"selection-path")
                s.trigger("linear")
                precondition(s.draft?.usesCutter==true && s.draft?.other=="bolt");s.cancel()
                s.edit(s.doc.features[6]);i=51;proceed();return
            case 51:
                guard let preview=s.previewMesh,let lo=preview["lo"] as? [Double],let hi=preview["hi"] as? [Double] else{exit(82)}
                precondition(lo[2] > -6 && hi[2] < 19)
                record(dir,"pattern-preview");s.cancel()
                s.edit(s.doc.features[5]);s.draft?.p["d"]=6;s.apply()
            case 52:
                checkDisc(6)
                s.url=dir.appendingPathComponent("coupling.axis");s.archive();s.open(s.url)
            case 53:
                precondition(s.doc.revision==2)
                checkDisc(6)
                s.edit(s.doc.features[1])
            case 54:
                record(dir,"two-directions");s.cancel()
                let before=s.doc
                s.change(5)
                i=55
                func afterFailure(){
                    if s.busy{DispatchQueue.main.asyncAfter(deadline:.now()+0.1){afterFailure()};return}
                    precondition(!s.problem.isEmpty && s.doc==before)
                    s.cancel();s.dirty=false;s.openSample(4);proceed()
                }
                afterFailure();return
            case 55:
                print("PASS associative pattern, preview, save, reopen and missing seed rollback")
                s.choosePlane(.front);s.trigger("slot")
            case 56:
                guard let w=NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),
                      let input=findSketchInput(w.contentView!) else{exit(81)}
                let scale=min(input.bounds.width/144,input.bounds.height/118)
                func click(_ x:Double,_ y:Double){
                    let p=CGPoint(x:input.bounds.midX+x*scale,y:input.bounds.midY-y*scale)
                    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                        w.sendEvent(NSEvent.mouseEvent(with:type,location:input.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!)
                    }
                }
                click(-30,-8);click(0,-8)
                precondition(s.slotSizing);click(-15,-3)
                precondition(s.draft?.p["span"]==30 && s.draft?.p["d"]==10 && !s.slotSizing)
                s.trigger("sketchOffset");s.adjustment.distance=2;s.apply()
                precondition(s.draft?.p["d"]==14 && s.draft?.contours?.count==1)
                s.historyStep(false);precondition(s.draft?.p["d"]==10)
                s.historyStep(true);precondition(s.draft?.p["d"]==14)
                s.trigger("centerSlot");click(0,0);click(5,0);s.escapeCommand()
                precondition(!s.slotSizing && s.draft?.p["d"]==14 && !s.sketchBlank)
                s.trigger("polygon");click(25,0);click(38,0)
                precondition(s.draft?.p["d"]==26 && s.draft?.profileIndex==7)
            case 57:
                record(dir,"slot-sketch")
                s.trigger("pad");s.draft?.p["secondDir"]=1;s.draft?.p["depth2"]=3;s.apply()
            case 58:
                let result=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
                let rings=30*4+Double.pi*(49-25)
                precondition(abs((result["volume"] as? Double ?? 0)-13*(rings+1.5*sqrt(3.0)*169))<0.001)
                print("PASS AppKit slot, offset, undo/redo, cancel, polygon and two-direction solid")
                s.dirty=false;s.openSample(4);i=61;proceed();return
            case 61:
                s.choosePlane(.top);s.trigger("centerRect")
                SketchView(s:s).update(CGPoint(x:44,y:-25),.zero,true,1,.zero)
                s.sketchTool=""
                let original=s.draft
                s.trigger("sketchFillet");s.adjustment.radius=26;s.adjustment.selected=Set(0..<4)
                s.apply()
                precondition(!s.problem.isEmpty && s.draft==original && s.adjustment.active)
                s.escapeCommand();precondition(s.draft==original && s.sketching)
                s.trigger("sketchFillet");s.adjustment.radius=10;s.adjustment.virtualCorners=true
            case 62:
                guard let w=NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),
                      let input=findSketchInput(w.contentView!) else{exit(91)}
                let scale=min(input.bounds.width/144,input.bounds.height/118)
                for v in s.draft!.corners{
                    let p=CGPoint(x:input.bounds.midX+v.x*scale,y:input.bounds.midY-v.y*scale)
                    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                        w.sendEvent(NSEvent.mouseEvent(with:type,location:input.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!)
                    }
                }
                precondition(s.adjustment.selected.count==4 && s.displaySketch?.detail?.radii[2]==10)
            case 63:
                record(dir,"sketch-fillet")
                s.apply();precondition(s.draft?.hasRounds==true)
                s.historyStep(false);precondition(s.draft?.hasRounds==false)
                s.historyStep(true);precondition(s.draft?.hasRounds==true)
                s.trigger("sketchOffset");s.adjustment.both=true;s.adjustment.distance=3;s.adjustment.baseConstruction=true
            case 64:
                record(dir,"bidirectional")
                s.apply()
                precondition(s.draft?.contours?.count==2 && s.draft?.linkedOffset==true)
                precondition(s.draft?.detail?.radii[0]==13 && s.draft?.contours?[1].detail?.radii[0]==7)
                s.activateContour(0)
                precondition(s.draft?.construction==true)
                s.trigger("construction");precondition(s.draft?.construction==false)
                s.historyStep(false);precondition(s.draft?.construction==true)
                s.trigger("pad");s.draft?.p["depth"]=8;s.apply()
            case 65:
                frameVolume(88)
                s.editSketch(s.doc.features[1]);s.draft?.p["w"]=100
                precondition(s.displaySketch?.contours?[0].p["w"]==106)
                s.apply()
            case 66:
                frameVolume(100)
                s.url=dir.appendingPathComponent("linked-frame.axis");s.archive();s.open(s.url)
            case 67:
                precondition(s.doc.revision==3 && s.doc.features.first?.construction==true)
                frameVolume(100)
                s.openSample(9)
            case 68:
                frameVolume(88,true)
                record(dir,"rounded-frame")
                let output=dir.appendingPathComponent("frame.step")
                let r=s.kernel.request(["action":"export","format":"step","keys":["frame"],"file":output.path])
                precondition(r["error"]==nil)
                try! checkSketchDetails()
                print("PASS corner picks, invalid radius rollback, linked bidirectional offset, construction, resize, undo and reopen")
                s.dirty=false
                s.openSample(10)
            case 69:
                record(dir,"sleeve")
                let r=s.kernel.request(["action":"mass","keys":["rotor"]])
                let annulus=Double.pi*((32*32-12*12)*8+(22*22-12*12)*24)
                let bevel=Double.pi*4*((22*22+22*19+19*19)/3.0-12*12)
                let expected=(annulus+bevel)*280/360
                print("SLEEVE",expected,r["volume"] ?? 0)
                precondition(abs((r["volume"] as? Double ?? 0)-expected)<0.001)
                s.toggleSection()
            case 70:
                precondition(s.sectionView && !s.sectionBodies.isEmpty)
                record(dir,"section")
                s.endSection();s.edit(s.doc.features[1])
            case 71:
                record(dir,"revolve")
                s.cancel();s.dirty=false;s.openSample(0)
            case 72:
                s.showFilters=true
                s.toggleFilter(.vertex)
                let part=s.parts[0]
                let hit=s.filtered(Pick(id:part.id,face:0),tolerance:500)
                precondition((hit?.vertex ?? 0)>0)
                s.toggleFilter(.edge)
                precondition((s.filtered(Pick(id:part.id,face:0),tolerance:500)?.edge ?? 0)>0)
                s.toggleFilter(.none)
                s.tab=3;s.taskPane="设计库"
            case 73:
                record(dir,"rail")
                s.showFilters=false;s.taskPane=""
                try! checkNewModeler()
                s.dirty=false;s.openSample(4)
            case 74:
                s.presentHome()
            case 75:
                record(dir,"welcome");s.presentHome(2)
            case 76:
                record(dir,"learn")
                s.newDocument(false)
            case 77:
                precondition(s.welcomePage==nil && s.parts.isEmpty)
                record(dir,"blank")
                print("PASS revolve, live section, selection filters, welcome and new document")
                s.openSample(8)
            case 78:
                s.drawEdges=false;s.sceneStyle=2
                s.select(Pick(id:"disc"));s.trigger("paint")
                s.draft?.name="外观 · 阳极氧化";s.draft?.finish=Finish.library[5];s.draft?.color=Finish.library[5].color
            case 79:
                precondition(s.orbit?.renderingAPI == .metal)
                precondition(s.orbit?.looks["disc"]?.body?.title==Finish.library[5].title)
                record(dir,"finish-editor");s.apply()
            case 80:
                guard let stage=s.orbit else{exit(87)}
                precondition(stage.partNodes["disc"]?.geometry?.firstMaterial?.lightingModel == .physicallyBased)
                s.goView(1)
            case 81:
                guard let stage=s.orbit else{exit(88)}
                let pt=CGPoint(x:stage.bounds.midX,y:stage.bounds.midY+stage.bounds.height*0.10)
                guard let top=stage.hit(pt),top.face>=0 else{preconditionFailure("top hit")}
                s.select(top);s.trigger("paint")
                s.draft?.name="外观 · 黄铜";s.draft?.finish=Finish.library[2];s.draft?.color=Finish.library[2].color
                precondition(s.draft?.p["faceOnly"]==1);s.apply()
            case 82:
                let stage=s.orbit!
                let pt=CGPoint(x:stage.bounds.midX,y:stage.bounds.midY+stage.bounds.height*0.10)
                precondition(stage.looks["disc"]?.faces.count==1)
                precondition(stage.hit(pt)?.face==stage.looks["disc"]?.faces.keys.first)
                s.goView(0);s.url=dir.appendingPathComponent("Finishes.axis");s.archive();s.open(s.url)
            case 83:
                precondition(s.doc.revision==5 && s.look(s.parts[0]).faces.values.first?.title==Finish.library[2].title)
                record(dir,"finishes")
                s.select(Pick(id:"disc"));s.trigger("paint")
                s.draft?.name="外观 · 胡桃木";s.draft?.finish=Finish.library[10];s.draft?.color=Finish.library[10].color
            case 84:
                record(dir,"walnut")
                s.cancel()
            case 85:
                precondition(s.focus==nil && s.draft==nil)
                let original=s.look(s.parts[0],preview:false)
                precondition(original.faces.values.first?.title==Finish.library[2].title)
                precondition(s.orbit?.looks["disc"]==original)
                precondition(s.orbit?.looks["disc"]?.faces.count==1)
                print("PASS Metal finishes, face ID after splitting, editor preview, cancellation and archive")
                s.dirty=false;s.openSample(11)
            case 86:
                precondition(s.parts.count==1 && s.doc.fileRevision==6 && s.doc.absorbed==["diameter","coil"])
                record(dir,"spring")
                s.edit(s.doc.features[1])
                s.draft?.p["turns"]=3.5
                s.draft?.p["pitch"]=9
                s.draft?.p["clockwise"]=1
            case 87:
                precondition(s.draft?.kind=="helix")
                record(dir,"helix")
                s.apply()
            case 88:
                let volume=s.kernel.request(["action":"mass","keys":["wire"]])["volume"] as! Double
                let expected=Double.pi*1.8*1.8*hypot(32*Double.pi,9)*3.5
                precondition(abs(volume/expected-1)<0.0005)
                s.url=dir.appendingPathComponent("Spring.axis")
                s.archive();s.open(s.url)
            case 89:
                precondition(s.doc.revision==6 && s.doc.features.last?.guides?.path=="coil")
                s.edit(s.doc.features.last!)
                s.cancel();s.dirty=false;s.openSample(12)
            case 90:
                precondition(s.parts.count==1 && s.doc.features.last?.guides?.sections?.count==4)
                record(dir,"loft-sections")
                s.edit(s.doc.features.last!)
            case 91:
                record(dir,"loft-selection")
                s.cancel()
                s.selectFeature(s.doc.features[1]);s.trigger("loft");s.selectFeature(s.doc.features[3])
                precondition(s.draft?.guides?.sections==["section-0","section-1"])
                s.cancel()
                s.selectFeature(s.doc.features[3]);s.trigger("helix")
                precondition(s.draft?.guides?.profile=="section-1")
                s.cancel()
                try! checkGuideHistory(s.temp)
                print("PASS helix, associative spring, loft, PropertyManager selection, archive and rebuild")
                s.dirty=false;s.openSample(13)
            case 92:
                precondition(s.parts.count==1 && s.doc.fileRevision==7)
                record(dir,"draft-plate")
                s.edit(s.doc.features[3])
            case 93:
                record(dir,"hole-type")
                s.holePage=1
            case 94:
                record(dir,"hole-positions")
                s.cancel()
                s.edit(s.doc.features[1])
            case 95:
                record(dir,"draft-side")
                s.cancel()
                s.rebuild(Project(features:[Feature("pad","基体",["depth":10,"w":60,"h":40],"","stock")]),mode:3,fit:true)
            case 96:
                let face=(0..<6).first { i in
                    let value=s.kernel.request(["action":"info","id":"stock","face":i,"point":[0,0,10]])
                    let b=value["basis"] as? [Double] ?? []
                    return b.count==9 && abs(b[2]-10)<1e-6
                }!
                s.select(Pick(id:"stock",face:face,point:[0,0,10]));s.trigger("hole")
                s.holePage=1
                s.select(Pick(id:"stock",face:face,point:[10,-7,10]))
                s.select(Pick(id:"stock",face:face,point:[-10,7,10]))
                precondition(s.draft?.holeLayout==2 && s.draft?.points.count==2)
                s.draft?.p["d"]=6
                s.apply()
            case 97:
                let volume=s.kernel.request(["action":"mass","keys":["stock"]])["volume"] as! Double
                precondition(abs(volume-24000+180*Double.pi)<0.0001)
                s.url=dir.appendingPathComponent("HolePositions.axis")
                s.archive();s.open(s.url)
            case 98:
                let savedHole=s.doc.features.last!
                precondition(s.doc.revision==18 && savedHole.points==[[10,-7],[-10,7]])
                precondition(savedHole.supportID=="stock" && savedHole.shapeLinks?["supportFace"]?.owner=="stock")
                var legacy=s.doc
                legacy.features[1].clearMount();legacy.revision=7
                precondition(legacy.fileRevision==7)
                print("PASS selected planar face, multi-location hole wizard, draft plate and file round trip")
                s.dirty=false;s.openSample(14)
                i=101;proceed();return
            case 101:
                precondition(s.parts.count==1 && s.doc.fileRevision==8)
                record(dir,"ribbed")
                s.edit(s.doc.features[2])
            case 102:
                record(dir,"rib-edit")
                s.cancel()
                s.trigger("split")
                s.draft?.p["axis"]=2;s.draft?.p["distance"]=0
            case 103:
                record(dir,"split")
                s.apply()
            case 104:
                precondition(s.parts.count==2)
                s.url=dir.appendingPathComponent("SplitBracket.axis")
                s.archive();s.open(s.url)
            case 105:
                precondition(s.parts.count==2 && s.doc.revision==8)
                s.dirty=false
                let base=Feature("pad","凸台-拉伸1",["profile":1,"d":40,"depth":10],"","stem")
                s.rebuild(Project(features:[base]),mode:3,fit:true)
            case 106:
                let top=(0..<3).first { i in
                    let result=s.kernel.request(["action":"info","id":"stem","face":i,"point":[0,0,10]])
                    let b=result["basis"] as? [Double] ?? []
                    return b.count==9 && abs(b[2]-10)<1e-6
                }!
                s.select(Pick(id:"stem",face:top,point:[0,0,10]))
                s.trigger("dome");s.draft?.p["height"]=12;s.apply()
            case 107:
                let volume=s.kernel.request(["action":"mass","keys":["stem"]])["volume"] as! Double
                let expected=Double.pi*(400*10+12*(3*400+144)/6)
                precondition(abs(volume-expected)<1e-4)
                record(dir,"dome")
                print("PASS direct features, rib editing, split bodies, dome analytic volume and archive")
                s.dirty=false;s.openSample(14)
            case 108:
                s.drawEdges=true;s.sceneStyle=0
                precondition(ViewDirection.all.count==26)
                let box=CGRect(x:0,y:0,width:608,height:553)
                let front=SelectorFace.build(box,rear:false)
                let rear=SelectorFace.build(box,rear:true)
                precondition(Set((front+rear).map(\.direction))==Set(ViewDirection.all))
                precondition((front+rear).allSatisfy{$0.outline.contains($0.center)})
                if let theme=DirectionTheme.normal,let reverse=DirectionTheme.rear {
                    precondition(Set(theme.keys.values).union(reverse.keys.values)==Set(ViewDirection.all))
                    precondition(theme.direction(at:CGPoint(x:186,y:237),in:box)==ViewDirection(0,-1,0))
                }
                s.toggleViewSelector(palette:true)
                s.orbit?.selector?.hover(ViewDirection(0,-1,0))
            case 109:
                let stage=s.orbit!
                guard let panel=stage.selector else{preconditionFailure("View selector missing")}
                record(dir,"orientation")
                panel.updateRear(true,at:CGPoint(x:panel.cube.midX,y:panel.cube.midY))
                panel.hover(ViewDirection(-1,1,-1))
            case 110:
                let stage=s.orbit!
                record(dir,"orientation-rear")
                stage.selector?.finish(ViewDirection(1,0,0))
                precondition(simd_length(stage.cameraAxes.columns.2-SIMD3<Double>(1,0,0))<1e-8)
                stage.tumble(0.27,0.12)
                let old=stage.cameraAxes
                let span=stage.cameraNode.camera!.orthographicScale
                s.toggleViewSelector(palette:false)
                stage.selector?.finish(nil)
                precondition(stage.selector==nil && stage.cameraNode.camera!.orthographicScale==span)
                precondition(simd_length(stage.cameraAxes.columns.2-old.columns.2)<1e-8)
                print("PASS 26 view directions, front and rear previews, click alignment and exact cancellation")
                if ProcessInfo.processInfo.environment["AXIS_VERIFY_EXPORT"]=="1" {try! verifyExamples(dir,temporary:s.temp)}
                s.dirty=false;s.openSample(13)
            case 111:
                precondition(s.doc.activeCount==4)
                s.roll(to:1)
            case 112:
                precondition(s.doc.activeCount==1 && s.doc.features.count==4)
                let v=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
                precondition(abs(v-102400)<1e-5)
                record(dir,"rollback")
                s.trigger("hole");s.draft?.p["x"]=14;s.draft?.p["d"]=5;s.apply()
            case 113:
                precondition(s.doc.activeCount==2 && s.doc.features.count==5)
                precondition(s.doc.features[1].kind=="hole" && s.doc.features[2].id=="taper")
                s.url=dir.appendingPathComponent("History.axis")
                s.archive();s.open(s.url)
            case 114:
                precondition(s.doc.revision==10 && s.doc.rollbackBefore=="taper")
                let volume=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
                precondition(abs(volume-102400+100*Double.pi)<1e-4)
                s.roll(to:3)
            case 115:
                precondition(s.doc.activeCount==3 && s.rollKey(126))
            case 116:
                precondition(s.doc.activeCount==2)
                s.historyStep(false)
            case 117:
                precondition(s.doc.activeCount==3)
                s.historyStep(true)
            case 118:
                precondition(s.doc.activeCount==2)
                s.roll(to:s.doc.features.count)
            case 119:
                precondition(s.doc.rollbackBefore==nil && s.parts.count==1 && s.doc.activeCount==5)
                record(dir,"history-restored")
                var project=Project.spring()
                project.rollbackBefore="wire";project.features[1].skip=true
                let partial=try! project.buildRequest(in:s.temp)
                precondition((partial["features"] as? [Dict])?.count==2 && project.fileRevision==10)
                try! project.switchConfig("Short",create:true)
                project.rollbackBefore=nil
                let invalid=try? project.buildRequest(in:s.temp)
                precondition(invalid==nil)
                try! project.switchConfig("默认",create:false)
                precondition(project.rollbackBefore=="wire")
                s.roll(to:0)
            case 120:
                precondition(s.parts.isEmpty && s.doc.activeCount==0 && s.doc.features.count==5)
                s.roll(to:s.doc.features.count)
            case 121:
                precondition(s.parts.count==1 && s.doc.activeCount==5)
                print("PASS rollback, inserting ahead of the cursor, undo, redo, reopen, independent configurations and end")
                let blocks=[
                    Feature("pad","铝制底板",["w":60,"h":48,"depth":8],"","base"),
                    Feature("pad","钢质滑块",["w":18,"h":22,"depth":24,"x":12,"z":8],"","weight")]
                s.url=nil;s.name="配重组件"
                s.rebuild(Project(features:blocks,material:Material.examples[0]),mode:3,fit:true)
            case 122:
                precondition(s.parts.count==2)
                s.tab=4
                s.select(Pick(id:"weight"));s.trigger("material")
                precondition(s.panel=="material" && s.materialTargets==["weight"])
            case 123:
                if let sheet=window?.attachedSheet{panelSnapshot(sheet,dir.appendingPathComponent("body-material.png"))}
                s.applyMaterial(Material.examples[1],to:s.materialTargets)
                precondition(s.dirty && s.history.count==1 && s.doc.fileRevision==11)
                s.clearSelection()
                s.trigger("mass")
            case 124:
                let mass=60*48*8*2.7/1000+18*22*24*7.85/1000
                precondition(abs((s.panelData["mass"] as? Double ?? -1)-mass)<1e-5)
                let marker=PropertyMarker(s.panelData)!
                precondition(abs(marker.xyz.x-12*18*22*24*7.85/1000/mass)<1e-5)
                let report=PropertyReport(data:s.panelData,document:s.doc,parts:s.parts,digits:5)
                precondition(report.plainText("配重组件").contains("惯性张量") && report.hasMass)
                s.propertyMarker=marker
                if let sheet=window?.attachedSheet{panelSnapshot(sheet,dir.appendingPathComponent("mass-result.png"))}
                s.panel=""
            case 125:
                record(dir,"center-of-mass")
                s.url=dir.appendingPathComponent("Mass.axis")
                s.archive();s.open(s.url)
            case 126:
                precondition(s.propertyMarker==nil && s.doc.revision==11 && s.doc.material(for:"weight")==Material.examples[1])
                var saved=s.doc
                try! saved.switchConfig("轻量",create:true)
                saved.assign(nil,to:["weight"])
                precondition(saved.bodyMaterials==nil && saved.material(for:"weight")==Material.examples[0])
                try! saved.switchConfig("默认",create:false)
                precondition(saved.material(for:"weight")==Material.examples[1])
                s.select(Pick(id:"weight"));s.trigger("mass")
            case 127:
                precondition(abs((s.panelData["mass"] as? Double ?? -1)-18*22*24*7.85/1000)<1e-5)
                s.panel=""
                s.clearSelection();s.visibility("weight")
                s.massProperties()
            case 128:
                precondition(s.panelData["count"] as? Int==1)
                s.massProperties(includeHidden:true)
            case 129:
                precondition(s.panelData["count"] as? Int==2)
                s.panel=""
                s.applyMaterial(nil,to:[])
                s.visibility("weight")
                s.massProperties()
            case 130:
                precondition(s.panelData["mass"]==nil && s.panelData["missing"] as? [String]==["base"])
                precondition(PropertyMarker(s.panelData)==nil)
                s.panel=""
                s.historyStep(false)
            case 131:
                precondition(s.doc.material==Material.examples[0])
                s.visibility("weight")
                var found=false
                for i in 0..<6 {
                    let d=s.kernel.request(["action":"info","id":"base","face":i,"point":[0,0,8]])
                    if let basis=d["basis"] as? [Double],abs(basis[2]-8)<1e-6 {
                        s.select(Pick(id:"base",face:i,point:[0,0,8]));found=true;break
                    }
                }
                precondition(found);s.trigger("sectionProps")
            case 132:
                let report=PropertyReport(data:s.panelData,document:s.doc,parts:s.parts,digits:4)
                precondition(report.section && report.plainText(s.basename).contains("惯性半径"))
                precondition(abs((s.panelData["area"] as? Double ?? -1)-60*48)<1e-5)
                if let sheet=window?.attachedSheet{panelSnapshot(sheet,dir.appendingPathComponent("face-result.png"))}
                s.panel=""
                print("PASS body material selection, reports, centroid, selection, visibility, configurations, undo, file and section properties")
                try! checkEquations(dir,temporary:s.temp)
                s.dirty=false;s.openSample(15)
            case 133:
                verifyPlate(s,100)
                s.tab=4;s.trigger("equations")
                precondition(s.panel=="equations")
            case 134:
                guard let sheet=window?.attachedSheet else{preconditionFailure("Missing equations panel")}
                panelSnapshot(sheet,dir.appendingPathComponent("equations.png"))
                let previous=s.doc
                var rules=previous.equations!
                rules[0].input="\"边距\" * 2"
                s.saveEquations(rules)
                precondition(!s.busy && s.problem.contains("循环引用") && s.doc==previous && s.panel=="equations")
                rules[0].input="12cm"
                s.saveEquations(rules)
            case 135:
                verifyPlate(s,120)
                precondition(s.panel.isEmpty && s.dirty)
                record(dir,"equation-plate")
                s.historyStep(false)
            case 136:
                verifyPlate(s,100)
                s.historyStep(true)
            case 137:
                verifyPlate(s,120)
                s.url=dir.appendingPathComponent("Equations.axis")
                s.archive();s.open(s.url)
            case 138:
                verifyPlate(s,120)
                precondition(s.doc.revision==12)
                let snapshot=s.agentSnapshot(full:true)
                let records=snapshot["features"] as! [Dict]
                precondition((records[1]["editable"] as? Params)?["depth"]==nil)
                s.edit(s.doc.features[1]);s.draft?.p["depth"]=14;s.apply()
                precondition(!s.busy && s.problem.contains("方程式"))
                s.cancel()
                print("PASS equations panel, rejected cycle, actual rebuild, undo, redo, archive and protected driven dimensions")
                s.dirty=false;s.openSample(16)
            case 139:
                precondition(s.doc.revision==13 && s.parts.count==6)
                let first=s.kernel.request(["action":"mass","keys":["post0"]])["volume"] as! Double
                let other=s.kernel.request(["action":"mass","keys":["post1"]])["volume"] as! Double
                precondition(abs(first-Double.pi*49*(40-40*0.28/0.96))<0.001 && abs(other-Double.pi*49*(40+40*0.28/0.96))<0.001)
                record(dir,"inclined-support")
                s.url=dir.appendingPathComponent("Inclined.axis");s.archive()
                let written=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("Inclined.step").path])
                precondition(written["error"]==nil)
                var next=s.doc;next.features[3].p["z"]=59
                s.rebuild(next)
            case 140:
                let moved=s.kernel.request(["action":"mass","keys":["post0"]])["volume"] as! Double
                precondition(abs(moved-Double.pi*49*(50-40*0.28/0.96))<0.001)
                s.edit(s.doc.features[4])
                s.draft?.clearEndReference()
                s.draft?.p["limitPlane"]=2;s.draft?.p["surfaceGap"]=1.92
                var chosen:Pick?
                for i in 0..<6{
                    let r=s.kernel.request(["action":"info","id":"roof","face":i,"point":[0,0,59]])
                    if let b=r["basis"] as? [Double],abs(b[2]-59)<1e-5{
                        chosen=Pick(id:"roof",face:i,point:[0,0,59]);break
                    }
                }
                precondition(chosen != nil)
                s.pickingLimit=true;s.select(chosen)
                precondition(!s.pickingLimit && s.draft?.advancedEnd==true && s.draft?.other=="roof")
            case 141:
                precondition(s.previewMesh != nil)
                record(dir,"inclined-edit")
                s.apply()
            case 142:
                let short=s.kernel.request(["action":"mass","keys":["post0"]])["volume"] as! Double
                precondition(abs(short-Double.pi*49*(48-40*0.28/0.96))<0.001)
                s.edit(s.doc.features[4]);s.draft?.clearEndReference();s.draft?.p["limitPlane"]=3;s.pickingLimit=true
                let approximate=Pick(id:"roof",face:4,point:[-53.76,-33,43.32])
                let snap=s.filtered(approximate,tolerance:0.1)
                precondition(snap?.vertex ?? 0 > 0)
                s.select(snap);precondition(s.draft?.termination==3 && s.draft?.hasEndReference==true)
                s.apply()
            case 143:
                let level=s.kernel.request(["action":"mass","keys":["post0"]])["volume"] as! Double
                precondition(abs(level-Double.pi*49*(43.32-9))<0.001)
                s.url=dir.appendingPathComponent("Vertex.axis")
                s.archive();s.open(s.url)
            case 144:
                precondition(s.doc.revision==13 && s.doc.features[4].termination==3 && s.parts.count==6)
                let level=s.kernel.request(["action":"mass","keys":["post0"]])["volume"] as! Double
                precondition(abs(level-Double.pi*49*(43.32-9))<0.001)
                print("PASS inclined body termination, reference edit, face offset, regenerated preview, vertex snap and archive")
                s.dirty=false;s.openSample(17)
            case 145:
                precondition(s.parts.count==3 && s.doc.fileRevision==14)
                let expected=Double.pi*3600
                let volume=s.kernel.request(["action":"mass","keys":["arc"]])["volume"] as! Double
                precondition(abs(volume-expected)<1e-5)
                s.url=dir.appendingPathComponent("Turn.axis")
                s.archive()
                let export=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("Turn.step").path])
                precondition(export["error"]==nil)
                record(dir,"return-bend")
                s.edit(s.doc.features[3])
                s.changeTurn("forward",to:.vertex)
                // Drilling the downstream hole can renumber every face.
                // Pick the current top plane, then map the result to the earlier solid.
                var visibleTop:Int?
                let lug=s.parts.first{$0.id=="lug0"}!
                let faces=lug.surf["ends"] as! [Int]
                for index in faces.indices{
                    let data=s.kernel.request(["action":"info","id":"lug0","face":index,"point":[0,24,5]])
                    guard let frame=data["basis"] as? [Double],abs(frame[2]-5)<1e-6 else{continue}
                    visibleTop=index;break
                }
                let snap=s.filtered(Pick(id:"lug0",face:visibleTop!,point:[0,24,5]),tolerance:0.05)
                precondition((snap?.vertex ?? 0)>0)
                s.select(snap)
                precondition(s.pickingTurn==nil && s.draft?.revolveRefs?["forward"]?.kind == .vertex)
            case 146:
                precondition(s.previewMesh != nil)
                record(dir,"revolve-references")
                s.apply()
            case 147:
                precondition(s.doc.features[3].revolveRefs?["forward"]?.vertex ?? 0 > 0)
                s.url=dir.appendingPathComponent("TurnVertex.axis")
                s.archive();s.open(s.url)
            case 148:
                precondition(s.doc.revision==14)
                var next=s.doc
                next.features[0].p["x"]=0
                s.rebuild(next)
            case 149:
                let theta=atan2(24.0,10.0)+Double.pi*0.5
                let volume=s.kernel.request(["action":"mass","keys":["arc"]])["volume"] as! Double
                precondition(abs(volume-3600*theta)<1e-4)
                s.edit(s.doc.features[3])
                s.changeTurn("back",to:.offset);s.draft?.p["revGap2"]=3
            case 150:
                precondition(s.previewMesh != nil && s.draft?.revolveRefs?["back"]?.kind == .offset)
                s.apply()
            case 151:
                let v=s.kernel.request(["action":"mass","keys":["arc"]])["volume"] as! Double
                let angle=atan2(24.0,10.0)
                func areaAt(_ r:Double)->Double{(r*r*acos(3/r)-3*sqrt(r*r-9))*0.5}
                precondition(abs(v-3600*angle-10*(areaAt(36)-areaAt(24)))<1e-3)
                s.historyStep(false)
            case 152:
                precondition(s.doc.features[3].revolveRefs?["back"]?.kind == .plane)
                print("PASS two-sided revolution, model vertex snap, planar and offset stops, actual preview, undo, archive and upstream edit")
                s.dirty=false;s.openSample(18)
            case 153:
                precondition(s.parts.count==1 && s.doc.fileRevision==15)
                let v=s.kernel.request(["action":"mass","keys":["grip"]])["volume"] as! Double
                precondition(abs(v-56761.59)<0.08)
                s.url=dir.appendingPathComponent("Grip.axis")
                s.archive()
                let saved=s.kernel.request(["action":"export","format":"step","keys":["grip"],"file":dir.appendingPathComponent("Grip.step").path])
                precondition(saved["error"]==nil)
                record(dir,"grip")
                s.ambientOcclusion=true
                s.edit(s.doc.features[1])
            case 154:
                let mesh=s.previewMesh!
                let points=mesh["blendMarkers"] as! [Dict]
                precondition(points.count==5 && s.edgeError==nil)
                record(dir,"grip-edit")
                let view=findView(window!.contentView!)!
                precondition(view.cameraNode.camera?.screenSpaceAmbientOcclusionIntensity==0)
                let center=view.projection.project(SIMD3(0.0,-18,16))
                let handle=view.filletHandle(at:center)!
                handle.move(s,to:view.projection.project(SIMD3(6.0,-18,16)))
                precondition(s.draft?.blendPoints?[1].percent==56)
                s.draft?.blendPoints?[1].radius=8
                s.draft?.p["flipEnds"]=1
            case 155:
                let marks=s.previewMesh!["blendMarkers"] as! [Dict]
                let center=marks[2]["point"] as! [Double]
                precondition(abs(center[0]+6)<1e-5)
                record(dir,"grip-edit-reversed")
                s.apply()
            case 156:
                precondition(s.doc.features[1].blendPoints?[1].radius==8)
                let view=findView(window!.contentView!)!
                precondition((view.cameraNode.camera?.screenSpaceAmbientOcclusionIntensity ?? 0)>0)
                record(dir,"grip-ambient")
                s.ambientOcclusion=false
                s.url=dir.appendingPathComponent("GripReversed.axis")
                s.archive()
                let saved=s.kernel.request(["action":"export","format":"step","keys":["grip"],"file":dir.appendingPathComponent("GripReversed.step").path])
                precondition(saved["error"]==nil)
                s.historyStep(false)
            case 157:
                precondition(s.doc.features[1].blendPoints?[1].percent==50 && s.doc.features[1].p["flipEnds"]==nil)
                s.dirty=false;s.open(dir.appendingPathComponent("GripReversed.axis"))
            case 158:
                precondition(s.doc.revision==15 && s.doc.features[1].blendPoints?[1].percent==56)
                var next=s.doc
                let mid=next.features[1].blendPoints![1]
                next.equations=[DesignRule(target:EquationTarget("edge",mid.radiusKey),input:"6mm"),
                                DesignRule(target:EquationTarget("edge",mid.positionKey),input:"51")]
                next.features[1].blendPoints?.reverse()
                try! next.applyEquations()
                precondition(next.features[1].blendPoints!.first{$0.id==mid.id}?.radius==6)
                next.features[1].blendPoints?.removeAll{$0.id==mid.id}
                precondition(!next.computedRules(next.equations!).error.isEmpty)
                var edited=s.doc
                edited.features[0].p["w"]=120
                s.rebuild(edited)
            case 159:
                let v=s.kernel.request(["action":"mass","keys":["grip"]])["volume"] as! Double
                precondition(v>67000 && v<69000)
                s.edit(s.doc.features[1])
                s.draft?.blendPoints?[1].percent=24
            case 160:
                precondition(s.draft?.blendError != nil && s.previewMesh==nil)
                s.cancel()
                s.dirty=false
                s.rebuild(Project(features:[s.doc.features[0]]),mode:3,fit:true)
            case 161:
                s.select(Pick(id:"grip",face:5,point:[0,-18,16]))
                s.trigger("fillet")
                s.draft?.p["variable"]=1
                s.draft?.p["edges"]=0
                s.draft?.p["r2"]=4
                let hit=s.filtered(Pick(id:"grip",face:5,point:[0,-18,16]),tolerance:0.1)
                s.select(hit)
                precondition(s.draft?.p["edge"]==4)
                s.draft?.addBlendPoint()
                precondition(s.draft?.blendPoints?.first?.percent==50)
                s.draft?.blendPoints?[0].radius=5
            case 162:
                precondition(s.previewMesh != nil && s.doc.features.count==1)
                s.apply()
            case 163:
                precondition(s.doc.features.count==2 && s.doc.fileRevision==15)
                precondition(findView(window!.contentView!)!.cameraNode.camera?.screenSpaceAmbientOcclusionIntensity==0)
                print("PASS optional ambient occlusion and unoccluded edge previews")
                print("PASS control point fillet, model drag, reversing, formulas by ID, undo, save, reopen, upstream width, validation and edge pick")
                s.dirty=false;s.openSample(19)
            case 164:
                let fields=s.doc.features
                precondition(fields[1].skip && fields[2].shapeLinks?["endFace"]?.index==5)
                precondition(fields[3].shapeLinks?["endVertex"]?.index==6 && fields[4].shapeLinks?["edge"]?.index==10)
                record(dir,"links-suppressed")
                s.url=dir.appendingPathComponent("Stops.axis");s.archive()
                s.roll(to:2)
            case 165:
                precondition(s.doc.activeCount==2 && s.parts.count==1)
                s.change(1)
            case 166:
                precondition(!s.doc.features[1].skip && s.doc.features[4].shapeLinks?["edge"]?.index==10)
                s.url=dir.appendingPathComponent("StopsRolled.axis");s.archive()
                s.open(s.url)
            case 167:
                precondition(s.doc.activeCount==2 && s.parts.count==1)
                s.roll(to:s.doc.features.count)
            case 168:
                let features=s.doc.features
                precondition(features[2].p["endFace"]==4 && features[3].p["endFace"]==4)
                precondition(features[3].p["endVertex"]==8 && features[4].p["edge"]==13)
                let volume=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
                precondition(abs(volume-(80*40*12-Double.pi*16*12-80*9*(1-Double.pi/4)))<1e-4)
                s.url=dir.appendingPathComponent("StopsDrilled.axis");s.archive()
                let result=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("StopsDrilled.step").path])
                precondition(result["error"]==nil)
                record(dir,"links-drilled")
                s.change(1)
            case 169:
                precondition(s.doc.features[1].skip && s.doc.features[4].p["edge"]==10 && s.doc.features[3].p["endVertex"]==6)
                s.historyStep(false)
            case 170:
                precondition(!s.doc.features[1].skip && s.doc.features[4].p["edge"]==13)
                s.dirty=false;s.open(dir.appendingPathComponent("StopsDrilled.axis"))
            case 171:
                var raised=s.doc
                raised.features[0].p["depth"]=17
                s.rebuild(raised)
            case 172:
                for id in ["right","left"]{
                    let v=s.kernel.request(["action":"mass","keys":[id]])["volume"] as! Double
                    precondition(abs(v-16*16*17)<1e-5)
                }
                s.url=dir.appendingPathComponent("StopsRaised.axis")
                s.archive()
                let result=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("StopsRaised.step").path])
                precondition(result["error"]==nil)
                record(dir,"links-raised")
                print("PASS persistent vertex, plane and edge references across rollback, suppress, undo, save and upstream resizing")
                s.dirty=false;s.openSample(20)
            case 173:
                precondition(s.doc.fileRevision==16 && s.doc.features[1].edgeIndices==[4,10])
                let v=s.kernel.request(["action":"mass","keys":["base"]])["volume"] as! Double
                let expected=96.0*44*14-96*58*(1-Double.pi/4)-Double.pi*49*14
                precondition(abs(expected-v)<1e-4)
                record(dir,"edge-guide")
                s.url=dir.appendingPathComponent("GuidePlate.axis");s.archive()
                let e=s.kernel.request(["action":"export","format":"step","keys":["base"],"file":dir.appendingPathComponent("GuidePlate.step").path])
                precondition(e["error"]==nil)
                s.edit(s.doc.features[1])
            case 174:
                precondition((s.previewMesh?["newFaces"] as? [Int])?.count==2)
                record(dir,"edge-radii")
                let view=s.orbit!,window=view.window!
                let mark=view.edgeCallouts.first{$0.index==10}!
                let position=view.convert(CGPoint(x:mark.frame.midX,y:mark.frame.midY),to:nil)
                for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
                    let event=NSEvent.mouseEvent(with:type,location:position,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                    window.sendEvent(event)
                }
                guard let editor=view.radiusInput else{
                    print("Missing inline editor", type(of:window.firstResponder), view.last, mark.frame, s.status)
                    fflush(stdout);exit(126)
                }
                let text=editor.currentEditor() as! NSTextView
                text.string="0"
                text.doCommand(by:#selector(NSResponder.insertNewline(_:)))
                precondition(s.draft?.extraEdges?[0].radius==7 && view.radiusInput != nil)
                text.string="6,5"
                text.doCommand(by:#selector(NSResponder.insertNewline(_:)))
                precondition(view.radiusInput==nil && s.draft?.extraEdges?[0].radius==6.5)
                s.editSelectedEdges()
            case 175:
                precondition(s.previewMesh?["edgeSource"] as? Bool==true && s.sourceEdgeMode)
                let stage=s.orbit!,window=stage.window!
                let source=stage.projection.project(SIMD3(47.5,0,14))
                let pick=stage.hit(source)
                precondition(pick != nil)
                let request=s.filtered(pick,tolerance:1)
                precondition(request?.edge ?? 0 > 0)
                for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
                    let click=NSEvent.mouseEvent(with:type,location:stage.convert(source,to:nil),modifierFlags:[],timestamp:1,
                        windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                    window.sendEvent(click)
                }
                precondition(s.draft?.edgeIndices.count==3)
                s.draft?.extraEdges?[1].radius=4
            case 176:
                let data=s.previewMesh!["selectedEdges"] as! Data
                precondition(!data.isEmpty)
                record(dir,"edge-before")
                s.escapeCommand()
                precondition(s.draft?.edgeIndices==[4,10])
                s.editSelectedEdges()
            case 177:
                s.select(s.filtered(Pick(id:"base",face:5,point:[0,22,14]),tolerance:1))
                precondition(s.draft?.edgeIndices==[4])
                s.select(s.filtered(Pick(id:"base",face:5,point:[0,22,14]),tolerance:1))
                precondition(s.draft?.edgeIndices==[4,10])
                s.draft?.p["multipleRadius"]=1
                s.draft?.extraEdges?[0].radius=5
                s.finishSelectingEdges(cancel:false)
            case 178:
                precondition(s.previewMesh?["edgeSource"]==nil && s.edgeError==nil)
                s.apply()
            case 179:
                precondition(s.doc.features[1].extraEdges?[0].radius==5)
                s.historyStep(false)
            case 180:
                precondition(s.doc.features[1].extraEdges?[0].radius==7)
                s.dirty=false;s.open(dir.appendingPathComponent("GuidePlate.axis"))
            case 181:
                precondition(s.doc.fileRevision==16 && s.doc.features[1].extraEdges?[0].edge==10)
                var p=s.doc
                let radius=p.features[1].extraEdges![0].dimension
                p.equations=[DesignRule(target:EquationTarget("rounds",radius),input:"4mm")]
                s.rebuild(p)
            case 182:
                precondition(s.doc.features[1].extraEdges?[0].radius==4)
                let v=s.kernel.request(["action":"mass","keys":["base"]])["volume"] as! Double
                let expected=96.0*44*14-96*25*(1-Double.pi/4)-Double.pi*49*14
                precondition(abs(expected-v)<1e-4)
                var q=s.doc;q.equations=nil
                q.features[1].kind="chamfer";q.features[1].name="双边倒角"
                q.features[1].p["multipleRadius"]=nil;q.features[1].p["r"]=2
                s.rebuild(q)
            case 183:
                precondition(s.doc.features[1].kind=="chamfer" && s.doc.features[1].edgeIndices==[4,10])
                s.url=dir.appendingPathComponent("GuideChamfer.axis");s.archive()
                let e=s.kernel.request(["action":"export","format":"step","keys":["base"],"file":dir.appendingPathComponent("GuideChamfer.step").path])
                precondition(e["error"]==nil)
                record(dir,"edge-chamfer")
                print("PASS window event selection on original edges, multiple radii, linked dimensions, undo, save, reopen and dual chamfers")
                s.dirty=false;s.rebuild(Project(features:[s.doc.features[0]]),mode:3,fit:true)
            case 184:
                s.selectionFilter = .edge
                for hit in [[0.0,-22.0,14.0],[0.0,22.0,14.0],[48.0,0.0,14.0]]{
                    let selected=s.filtered(Pick(id:"base",face:5,point:hit),tolerance:0.1)
                    s.selectPointer(selected,adding:s.focus != nil)
                }
                precondition(s.morePicks.count==1)
                s.trigger("fillet")
                precondition(s.draft?.edgeIndices==[4,10,7])
            case 185:
                precondition(s.previewMesh != nil)
                s.cancel()
                print("PASS three preselected edges enter a single fillet with command-click")
                s.dirty=false;s.openSample(21)
            case 186:
                precondition(s.parts.count==1 && s.doc.fileRevision==17 && s.doc.features[1].fullRound)
                let v=s.kernel.request(["action":"mass","keys":["ear"]])["volume"] as! Double
                let expected=(80.0*24-(2-Double.pi/2)*144-Double.pi*25)*20
                precondition(abs(v-expected)<1e-4)
                record(dir,"lug")
                s.url=dir.appendingPathComponent("Lug.axis");s.archive()
                let e=s.kernel.request(["action":"export","format":"step","keys":["ear"],"file":dir.appendingPathComponent("Lug.step").path])
                precondition(e["error"]==nil)
                s.edit(s.doc.features[1])
            case 187:
                precondition((s.previewMesh?["newFaces"] as? [Int])?.count==1)
                record(dir,"full-round")
                s.selectBlendSide("middleFace",clear:true)
            case 188:
                precondition(s.sourceEdgeMode && s.blendFaceSlot=="middleFace" && s.draft?.missingSide=="middleFace")
                let view=s.orbit!,w=view.window!
                let click=view.projection.project(SIMD3(40,0,12))
                precondition(view.hit(click)?.face==1)
                record(dir,"full-selection")
                for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
                    let event=NSEvent.mouseEvent(with:type,location:view.convert(click,to:nil),modifierFlags:[],timestamp:1,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                    w.sendEvent(event)
                }
                precondition(!s.sourceEdgeMode && s.draft?.missingSide==nil)
                s.previewEdges(1)
            case 189:
                precondition(s.previewMesh != nil && s.edgePreviewMode==1)
                record(dir,"full-partial")
                s.previewEdges(2)
            case 190:
                precondition(s.previewMesh==nil && s.edgePreviewMode==2)
                s.cancel()
                s.dirty=false;s.open(dir.appendingPathComponent("Lug.axis"))
            case 191:
                precondition(s.doc.fileRevision==17 && s.doc.features[1].shapeLinks?.count==3)
                var p=s.doc;p.features[0].p["depth"]=30
                s.rebuild(p)
            case 192:
                let v=s.kernel.request(["action":"mass","keys":["ear"]])["volume"] as! Double
                let expected=(80.0*30-(2-Double.pi/2)*225-Double.pi*25)*20
                precondition(abs(v-expected)<1e-4)
                s.url=dir.appendingPathComponent("LugTall.axis");s.archive()
                let e=s.kernel.request(["action":"export","format":"step","keys":["ear"],"file":dir.appendingPathComponent("LugTall.step").path])
                precondition(e["error"]==nil)
                s.edit(s.doc.features[1])
                s.changeFilletMode(.faces)
            case 193:
                precondition(s.sourceEdgeMode && s.blendFaceSlot=="sideB")
                s.select(Pick(id:"ear",face:5))
                precondition(s.sourceEdgeMode && s.blendFaceSlot=="sideB")
                s.select(Pick(id:"ear",face:3))
                precondition(!s.sourceEdgeMode && s.draft?.filletMode == .faces)
                s.draft?.p["r"]=4
            case 194:
                precondition(s.previewMesh != nil && s.edgeError==nil)
                record(dir,"face-fillet")
                s.apply()
            case 195:
                precondition(s.doc.features[1].faceBlend && !s.doc.features[1].fullRound)
                let expected=20*(80.0*30-16*(1-Double.pi/4)-Double.pi*25)
                let v=s.kernel.request(["action":"mass","keys":["ear"]])["volume"] as! Double
                precondition(abs(v-expected)<1e-4)
                s.url=dir.appendingPathComponent("LugFace.axis");s.archive()
                let e=s.kernel.request(["action":"export","format":"step","keys":["ear"],"file":dir.appendingPathComponent("LugFace.step").path])
                precondition(e["error"]==nil)
                record(dir,"lug-face")
                s.historyStep(false)
            case 196:
                precondition(s.doc.features[1].fullRound)
                print("PASS full and adjacent face blends, window face groups, three preview modes, saved references and resize")
                if !faceOnly && !edgeOnly && !filletOnly && !referencesOnly && !rotationOnly{
                    supportSmoke(s,dir,capture:record);return
                }
                print("SMOKE PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(21)
            }
            i+=1;proceed()
        }
    }
    proceed()
}
#endif

#if AXIS_TEST
private func checkSketchDetails()throws{
    let kernel=AxisKernel()
    func build(_ f:Feature)throws->Dict{
        let op=try f.request("")
        return kernel.request(["action":"build","features":[op]])
    }
    func volume(_ f:Feature)throws->Double{
        let response=try build(f)
        precondition(response["error"]==nil)
        return kernel.request(["action":"mass","keys":[f.id]])["volume"] as! Double
    }
    var base=Feature("pad","板",["profile":0,"w":30,"h":20,"depth":3])
    base.rectangleRelations()
    base.detail=SketchDetail(radii:[0:2,2:4],individual:true)
    _=try base.solveSketch()
    let v=try volume(base)
    precondition(abs(v-3*(600-(1-Double.pi/4)*20))<0.001 && base.relations?.count==8)
    let ring=Feature("pad","环",["profile":1,"d":40,"depth":5])
    var offset=SketchAdjustment(command:"sketchOffset",distance:2,both:true,baseConstruction:true)
    var test=try offset.applying(to:ring)
    let v2=try volume(test)
    precondition(abs(v2-Double.pi*160*5)<0.001)
    try test.changeOffset(3)
    let both=try volume(test)
    precondition(abs(both-Double.pi*240*5)<0.001 && test.contours?[1].detail?.distance == -3)
    let geometry=try base.cornerGeometry()
    precondition(base.sketchDistance(geometry[0].mid)<1e-6)
    precondition(base.sketchDistance(geometry[0].vertex)>0.8)
    test.contours?.remove(at:0)
    do{try test.resolveOffsets();preconditionFailure("missing base accepted")}catch is StatusError{}
    offset.offsetConstruction=true
    var guides=try offset.applying(to:ring)
    let bad=try build(guides)
    precondition(bad["error"] != nil)
    guides.kind="sketch"
    let allowed=try build(guides)
    precondition(allowed["error"]==nil)
    offset.baseConstruction=false
    let v3=try volume(offset.applying(to:ring))
    precondition(abs(v3-Double.pi*400*5)<0.001)
    var polygon=Feature("pad","六边形",["profile":7,"d":40,"sides":6,"rotation":33,"depth":4])
    polygon.detail=SketchDetail(radii:[0:2,1:2,2:2,3:2,4:2,5:2])
    let v4=try volume(polygon)
    let removal=24*(1/sqrt(3.0)-Double.pi/6)
    precondition(abs(v4-4*(600*sqrt(3.0)-removal))<0.001)
    print("PASS constrained corners, independent radii, circular offsets, construction-only sketch and rotated polygon")
}
#endif

#if AXIS_TEST
private func checkNewModeler()throws{
    let k=AxisKernel()
    func evaluate(_ input:Project)throws->(Double,[Piece]){
        var p=input
        for i in p.features.indices where !p.features[i].skip{try p.resolveSketch(at:i)}
        let ops=try p.features.map{try $0.buildRecord(in:p)}
        let result=k.request(["action":"build","features":ops])
        if let error=result["error"] as? String{throw StatusError(error)}
        let pieces=(result["bodies"] as! [Dict]).map(Piece.init)
        let mass=k.request(["action":"mass","keys":pieces.filter{$0.surf["solids"] as? Int != 0}.map(\.id)])
        return (mass["volume"] as? Double ?? 0,pieces)
    }
    var ring=Feature("pad","薄壁",["profile":1,"d":40,"thin":1,"wall":4,"wallMode":1,"depth":10],"","ring")
    var p=Project(features:[ring])
    let volume=try evaluate(p).0
    precondition(abs(volume-1600*Double.pi)<1e-4 && p.fileRevision==4)
    ring.p["wallMode"]=2;ring.p["wall2"]=1
    let both=try evaluate(Project(features:[ring])).0
    precondition(abs(both-2150*Double.pi)<1e-4)
    let ref=Feature("reference","基准面1",["axis":1,"distance":25],"","plane")
    var sketch=Feature("sketch","草图",["profile":0,"w":40,"h":20],"","guide")
    sketch.planeID=ref.id
    var pad=Feature("pad","拉伸",["depth":10],"","plate")
    pad.useSketch(sketch)
    p=Project(features:[ref,sketch,pad])
    let initial=try evaluate(p)
    let first=initial.1.first{$0.id=="plate"}!
    precondition(abs(initial.0-8000)<1e-4 && abs(first.lo[1]+35)<1e-4)
    p.features[0].p["distance"]=30
    let moved=try evaluate(p).1.first{$0.id=="plate"}!
    precondition(abs(moved.hi[1]+30)<1e-4)
    var rotation=Feature("revolve","旋转",["w":10,"h":6,"pivot":20,"axisAngle":90,"angle":120,"revMid":1,"solid":1])
    let r=try evaluate(Project(features:[rotation])).0
    precondition(abs(r-800*Double.pi)<1e-4)
    rotation.p["revMid"]=0;rotation.p["angle2"]=50;rotation.p["revTwo"]=1;rotation.p["flipRev"]=1
    rotation.p["thin"]=1;rotation.p["wall"]=1;rotation.p["wallFlip"]=1
    let thin=try evaluate(Project(features:[rotation])).0
    precondition(abs(thin-(60-32)*40*Double.pi*170/360)<1e-4)
    print("PASS exact thin walls and two-way thin revolve, horizontal axis, reference plane rebuild")
}

private func checkGuideHistory(_ folder: URL) throws {
    let kernel = AxisKernel()
    func evaluate(_ input: Project) throws -> Double {
        var project = input
        let r = kernel.request(try project.buildRequest(in:folder))
        if let error = r["error"] as? String { throw StatusError(error) }
        let m = kernel.request(["action":"mass","keys":[project.features.last!.id]])
        if let error = m["error"] as? String { throw StatusError(error) }
        return m["volume"] as! Double
    }
    var wire = Project.spring()
    wire.features[0].p["d"] = 28
    let length = hypot(28*Double.pi,7)*5.5
    let actual = try evaluate(wire)
    precondition(abs(actual/(Double.pi*1.8*1.8*length)-1)<0.0005)
    var body = Project.nozzle()
    let before = try evaluate(body)
    body.features[6].p["distance"] = 74
    let after = try evaluate(body)
    precondition(after > before)
    let restored = try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(body))
    let reread = try evaluate(restored)
    precondition(abs(after-reread)<1e-5)
    body.features[3].skip = true
    let missing = try? evaluate(body)
    precondition(missing == nil)
    wire.features.swapAt(1,2)
    let downstream = try? evaluate(wire)
    precondition(downstream == nil)
    let kept = kernel.request(["action":"mass","keys":["nozzle"]])["volume"] as? Double
    precondition(abs((kept ?? 0)-reread)<1e-5)
}
#endif
