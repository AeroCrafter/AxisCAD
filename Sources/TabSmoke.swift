#if AXIS_TEST
import AppKit
import SceneKit

private func tabCapture(_ studio:Studio,_ folder:URL,_ name:String){
    guard let root=studio.ownerWindow?.contentView else{preconditionFailure("Missing workspace window")}
    func find(_ v:NSView)->SCNView?{
        if let view=v as? SCNView{return view}
        for child in v.subviews{if let match=find(child){return match}}
        return nil
    }
    root.layoutSubtreeIfNeeded()
    let replacement=NSImageView()
    if let view=find(root){
        replacement.frame=view.bounds
        replacement.imageScaling = .scaleAxesIndependently
        replacement.image=view.snapshot()
        view.addSubview(replacement,positioned:.below,relativeTo:(view as? OrbitView)?.guides)
    }
    defer{replacement.removeFromSuperview()}
    let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
    root.cacheDisplay(in:root.bounds,to:rep)
    try! rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
}

func tabsSmoke(_ book:DocumentBook,folder:String){
    let dir=URL(fileURLWithPath:folder,isDirectory:true)
    if let input=ProcessInfo.processInfo.environment["AXIS_REPLAY_PARTS"]{
        nativeReplayWindow(book,dir,URL(fileURLWithPath:input),capture:tabCapture)
        return
    }
    if let inputs=ProcessInfo.processInfo.environment["AXIS_REPLAY_FIXTURES"]{
        nativeReplayBatch(dir, URL(fileURLWithPath:inputs))
        return
    }
    let initial=book.current
    let env=ProcessInfo.processInfo.environment
    if let root=env["AXIS_NATIVE_UNIFIED"]{nativeUnifiedSmoke(book,dir,URL(fileURLWithPath:root),capture:tabCapture);return}
    if env["AXIS_SELECTION_TEST"]=="1"{selectionDisplaySmoke(book,dir);return}
    if env["AXIS_DISPLAY_TEST"]=="1"{displaySmoke(book,dir,capture:tabCapture);return}
    if let input=env["AXIS_DIRECT_PARTS"] {
        directOpenSmoke(book,dir:dir,input:URL(fileURLWithPath:input),desktop:env["AXIS_DIRECT_DESKTOP"],capture:tabCapture)
        return
    }
    if env["AXIS_PART_ROUNDTRIP"]=="1" {
        partRoundTripSmoke(book,dir,washer:env["AXIS_WASHER"],capture:tabCapture)
        return
    }
    if env["AXIS_NATIVE_ROUNDTRIP"]=="1"{nativeRoundTrip(book,dir);return}
    let inputs=["AXIS_NATIVE_PART","AXIS_NATIVE_ASSEMBLY","AXIS_NATIVE_LARGE"].compactMap{env[$0]}.map{URL(fileURLWithPath:$0)}
    var work=[()->Void]()
    var assembly:Studio?
    var draft:Feature?
    work.append{
        initial.ownerWindow?.setContentSize(NSSize(width:1360,height:862))
        initial.createDocument(.part)
    }
    work.append{
        precondition(initial.modeling && initial.saveExtension=="SLDPRT")
        initial.rebuild(Project.demo(),fit:true)
    }
    work.append{
        precondition(initial.dirty && initial.history.count==1)
        initial.trigger("sphere")
        draft=initial.draft
        initial.agent.enable(true,in:initial)
        precondition(initial.agent.listener != nil)
        initial.createDocument(.assembly)
        assembly=book.current
    }
    work.append{
        precondition(book.tabs.count==2 && book.current !== initial && book.current.startingAssembly)
        precondition(initial.agent.listener==nil && initial.doc.features.count==5 && initial.draft != nil)
        precondition(book.current.saveExtension=="SLDASM" && book.current.history.isEmpty)
        book.advance(-1)
    }
    work.append{
        precondition(book.current===initial && initial.draft==draft && initial.dirty)
        initial.cancel()
        initial.newDocument(false)
    }
    work.append{
        precondition(book.current.basename=="零件2" && book.tabs.count==3)
        book.close(book.current)
        precondition(book.current===assembly && book.tabs.count==2)
        book.activate(initial)
    }
    work.append{
        precondition(book.current===initial && initial.history.count==1 && initial.parts.count==1)
        tabCapture(initial,dir,"tabs")
        print("PASS tabs, draft, history, activation, close and Agent isolation")
    }
    for (index,url) in inputs.enumerated(){
        work.append{
            book.open([url],original:true)
        }
        work.append{
            let s=book.current
            guard let native=s.native,let display=native.display else{preconditionFailure(s.native?.problem ?? s.problem)}
            let data=display.file
            precondition(native.source==url && s.saveExtension==url.pathExtension.uppercased())
            precondition(data.visible>0 && data.faces>0 && display.nodes.count==data.items.count)
            let count=book.tabs.count
            book.open([url],original:true)
            precondition(book.tabs.count==count && book.current===s)
            let destination=dir.appendingPathComponent(UUID().uuidString+"."+s.saveExtension)
            try! NativeDocument.writeCopy(url,to:destination,sha:data.sourceSHA256,edits:[:])
            let savedHash=try! NativeRequest.hash(destination)
            precondition(savedHash==data.sourceSHA256)
            do{try NativeDocument.writeCopy(url,to:destination,sha:data.sourceSHA256,edits:[:]);preconditionFailure("Overwrote a copy")}catch{}
            try! FileManager.default.removeItem(at:destination)
            print("PASS native",url.lastPathComponent,"placed",data.items.count,"visible",data.visible,"triangles",data.faces,"unplaced",data.unplaced,"suppressed",data.suppressed,"verified copy")
            tabCapture(s,dir,"native-\(index)")
        }
        if index<2{
            work.append{
                guard let editor=book.current.native,editor.exchange != nil else{preconditionFailure("Missing paired exchange file")}
                editor.importSolid()
            }
            work.append{
                let s=book.current
                precondition(s.modeling && !s.parts.isEmpty,s.problem)
                precondition(s.saveExtension==url.pathExtension.uppercased())
                precondition(s.openedFrom?.pathExtension.lowercased()=="step")
                print("PASS editable",url.lastPathComponent,s.parts.count,"bodies",s.saveExtension)
                tabCapture(s,dir,"import-\(index)")
                s.save(asCopy:true)
                precondition(s.panel=="send" || s.savePanel != nil)
            }
            work.append{
                tabCapture(book.current,dir,"save-\(index)")
                book.current.savePanel?.cancel(nil)
                book.current.panel=""
            }
        }
    }
    if let path=env["AXIS_INLINE_PROJECT"] {
        let input=URL(fileURLWithPath:path)
        let folder=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let standalone=dir.appendingPathComponent(UUID().uuidString+".SLDPRT")
        let key="黑色电池.step.sldprt"
        let fields=["I3621":4.98]
        work.append {book.open([input],original:true)}
        work.append {
            let n=book.current.native!
            guard let f=n.display?.file,let i=f.items.firstIndex(where:{$0.component==key}) else{preconditionFailure(n.problem)}
            n.inspectTree(i)
            precondition(n.selectedDepth?.embedded==key && n.treePart==nil)
            n.treeInputs=fields.mapValues{String($0)}
        }
        work.append {
            let n=book.current.native!
            tabCapture(book.current,dir,"inline-edit")
            n.saveDepth(input,n.selectedDepth!,mm:0,to:folder,fields:fields)
        }
        work.append {
            let n=book.current.native!
            guard n.source.deletingLastPathComponent().standardizedFileURL==folder.standardizedFileURL,
                  let f=n.display?.file,let i=f.items.firstIndex(where:{$0.component==key}) else{preconditionFailure(n.problem)}
            n.inspectTree(i)
            precondition(n.selectedDepth?.fields?.first?.mm==4.98 && f.unplaced==0)
            n.saveDepth(n.source,n.selectedDepth!,mm:0,to:standalone,fields:[:],detach:true)
        }
        work.append {
            let n=book.current.native!
            guard n.source.standardizedFileURL==standalone.standardizedFileURL,let f=n.display?.file else{preconditionFailure(n.problem)}
            precondition(f.items.count==1 && f.faces>0 && n.selectedDepth?.fields?.first?.mm==4.98)
            tabCapture(book.current,dir,"detached")
            print("VERIFIED NATIVE EMBEDDED",f.faces)
        }
    }
    if let path=env["AXIS_DRIVE_PROJECT"] {
        let input=URL(fileURLWithPath:path)
        let folder=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
        var updated=[simd_float4x4]()
        work.append { book.open([input],original:true) }
        work.append {
            let n=book.current.native!
            guard let drive=n.drive,let d=n.display else {preconditionFailure(n.problem)}
            precondition(drive.groups(d.file).count==2 && drive.members.count==48)
            n.pane=1;n.driveOpen=true;n.showDriveGroup(0)
        }
        work.append {
            let n=book.current.native!
            let original=n.display!.nodes.map{$0.simdTransform}
            tabCapture(book.current,dir,"before-drive")
            n.drivePreview.set(120,model:n)
            precondition(n.driveEdited && book.current.unsaved)
            updated=n.display!.nodes.map{$0.simdTransform}
            precondition(zip(original,updated).filter{$0 != $1}.count==48)
            n.drivePreview.clear(n)
            precondition(!book.current.unsaved && original==n.display!.nodes.map{$0.simdTransform})
            n.drivePreview.play(n)
        }
        work.append {
            let n=book.current.native!
            precondition(n.drivePreview.playing && n.drivePreview.degrees>0)
            n.drivePreview.pause()
            n.drivePreview.set(120,model:n)
        }
        work.append {
            tabCapture(book.current,dir,"after-drive")
            book.current.native!.showDriveGroup(-1)
        }
        work.append {
            tabCapture(book.current,dir,"driven-assembly")
            book.current.native!.saveDrive(to:folder)
        }
        work.append {
            let n=book.current.native!
            guard n.source.lastPathComponent==input.lastPathComponent,
                  n.source.deletingLastPathComponent().standardizedFileURL==folder.standardizedFileURL,
                  let d=n.display else{preconditionFailure(n.problem+n.status)}
            precondition(d.file.items.count==608 && d.file.missing.isEmpty && d.file.unplaced==0)
            for (node,expected) in zip(d.nodes,updated) {
                for col in 0..<4 {precondition(simd_length(node.simdTransform[col]-expected[col])<0.0004)}
            }
            precondition(n.status.contains("48") && n.status.contains("45"))
            print("VERIFIED NATIVE DRIVE",n.status)
            tabCapture(book.current,dir,"reopened-drive")
        }
    }
    if let path = env["AXIS_FEATURE_PROJECT"], let name = env["AXIS_FEATURE_MEMBER"] {
        let input = URL(fileURLWithPath:path)
        let member = input.deletingLastPathComponent().appendingPathComponent(name)
        let folder = dir.appendingPathComponent(UUID().uuidString, isDirectory:true)
        let copy = folder.appendingPathComponent(name)
        let edits = ["hole":4.5,"top":11.5,"fillet":2.0]
        var poses = [[Float]]()
        work.append { book.open([input],original:true) }
        work.append {
            let n=book.current.native!
            guard let f=n.display?.file else { preconditionFailure(n.problem) }
            precondition(f.catalog?.count==180 && f.items.count==608 && f.unplaced==0)
            let dimCount=f.catalog!.values.flatMap{$0}.flatMap{$0.dimensions}.filter{$0.role != nil}.count
            print("NATIVE catalog",f.catalog!.count,dimCount,"sketch dimensions",f.editable?.count ?? 0,"editable parts")
            tabCapture(book.current,dir,"assembly-tree")
            precondition(f.lineage?.count == 43 && f.lineage?.values.filter { $0.path != nil }.count == 3)
            precondition(f.mateRows?.count == 899 && f.mateInfo?.documents == 21)
            precondition(f.mateInfo?.suppressed == 53 && f.mateInfo!.verified == 740 && f.mateInfo?.inactive == 104)
            precondition(f.gearPairs?.count==2 && f.mateInfo?.ratio==2)
            if let base=env["AXIS_RECOGNITION"] {try! testNativeProfiles(f,fixtures:URL(fileURLWithPath:base),target:dir)}
            n.pane=1
        }
        work.append {
            let n=book.current.native!
            let f=n.display!.file
            tabCapture(book.current,dir,"all-mates")
            let mirror=f.items.indices.first { i in
                guard let key=f.items[i].component, let original=f.lineage?[key]?.path else {return false}
                return f.editable?[original] != nil
            }
            precondition(mirror != nil)
            n.inspectTree(mirror!)
        }
        work.append {
            let n=book.current.native!
            let f=n.display!.file
            tabCapture(book.current,dir,"linked-source")
            let matches=f.items.indices.filter { f.items[$0].part==member.path }
            precondition(matches.count==2)
            poses=matches.map{f.items[$0].placement!}
            n.inspectTree(matches[0])
        }
        work.append {
            let n=book.current.native!
            precondition(n.treePart==member && n.display!.file.editable![member.path]!.fields?.count==4)
            n.treeInputs=edits.mapValues{String($0)}
            precondition(book.current.unsaved)
        }
        work.append {
            let n=book.current.native!
            tabCapture(book.current,dir,"original-sketch")
            n.saveDepth(member,n.display!.file.editable![member.path]!,mm:22,to:folder,fields:edits)
        }
        work.append {
            let n=book.current.native!
            let saved=folder.appendingPathComponent(input.lastPathComponent)
            precondition(n.source.standardizedFileURL==saved.standardizedFileURL,"打开 \(n.source.path) · 预期 \(saved.path) · \(n.status) \(n.problem)")
            guard let f=n.display?.file else { preconditionFailure(n.problem) }
            let matches=f.items.indices.filter{f.items[$0].part==copy.path}
            precondition(matches.count==2 && f.items.count==608 && f.unplaced==0)
            for (i,index) in matches.enumerated() {
                let v=f.items[index].placement!
                precondition(abs(v[13]-poses[i][13]-0.0005)<1e-7)
                precondition(v[12]==poses[i][12] && v[14]==poses[i][14])
            }
            precondition(n.status.contains("6 条"),n.status)
            print("NATIVE verified two original instances and six constraints", n.status,folder.path)
            n.inspectTree(matches[0])
        }
        work.append {
            let n=book.current.native!
            let f=n.display!.file
            let fields=f.editable![copy.path]!.fields!
            for (key,value) in edits { precondition(fields.first(where:{$0.key==key})?.mm==value) }
            tabCapture(book.current,dir,"reopened-tree")
            book.open([copy],original:true)
        }
        work.append {
            let n=book.current.native!
            guard let f=n.display?.file else {preconditionFailure(n.problem)}
            precondition(f.history?.last?.dimensions.first?.value==0.002)
            tabCapture(book.current,dir,"reopened-part")
            print("NATIVE original sketch, bore, placement and fillet readback passed")
        }
        if env["AXIS_RECOGNITION"] != nil {
            var recovered:NativeFaceSet?
            let part=input.deletingLastPathComponent().appendingPathComponent("八爪拨盘平面盘体-5.9.SLDPRT")
            work.append { book.open([part],original:true) }
            work.append {
                let document=book.current.native!
                guard let detail=document.display?.file.editable?[part.path] else {preconditionFailure(document.problem)}
                precondition(detail.fields?.first?.key=="I1666")
                tabCapture(book.current,dir,"imported-holes")
                document.recognize(part.lastPathComponent.lowercased()){recovered=$0}
            }
            work.append {
                let document=book.current.native!
                guard let face=recovered?.profiles.first else {preconditionFailure(document.problem)}
                precondition(face.loops==18 && face.skipped==0)
                book.openNativeProfile(document,title:"八爪拨盘平面盘体",project:try! face.project(extrude:true))
            }
            work.append {
                precondition(book.current.native==nil && book.current.dirty && book.current.parts.count==1)
                tabCapture(book.current,dir,"recognized-pad")
                print("NATIVE imported hole recognition, reconstruction and tab passed")
            }
        }
    }
    if let path = env["AXIS_DEPTH_PROJECT"], let name = env["AXIS_DEPTH_PART"] {
        let input = URL(fileURLWithPath:path)
        let part = input.deletingLastPathComponent().appendingPathComponent(name)
        let folder = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = folder.appendingPathComponent(input.lastPathComponent)
        let updated = folder.appendingPathComponent(name)
        var originalCount = 0
        var mates = [[String]]()
        work.append { book.open([input],original:true) }
        work.append {
            guard let n = book.current.native, let file = n.display?.file else {
                preconditionFailure(book.current.native?.problem ?? "No assembly")
            }
            originalCount = file.items.count
            mates = file.records ?? []
            precondition(file.unplaced == 0 && !mates.isEmpty && file.editable?[part.path] != nil)
            print("NATIVE assembly", originalCount, "parts", file.visible, "visible", mates.count, "mates", file.editable?.count ?? 0, "editable")
            tabCapture(book.current,dir,"tree")
            n.editableOnly = true
        }
        work.append {
            tabCapture(book.current,dir,"editable")
            let n = book.current.native!
            n.isolated = n.display!.file.items.firstIndex(where: { $0.part == part.path })
            precondition(n.isolated != nil)
        }
        work.append {
            tabCapture(book.current,dir,"selected")
            let n = book.current.native!
            let depth = n.display!.file.editable![part.path]!
            precondition(abs(depth.mm - 2) < 1e-6)
            n.saveDepth(part, depth, mm: 2.5, to:folder)
        }
        work.append {
            guard let n = book.current.native, n.source == target, let f = n.display?.file else {
                preconditionFailure(book.current.native?.problem ?? "Missing saved assembly")
            }
            precondition(f.items.count == originalCount && f.records == mates && f.unplaced == 0)
            precondition(f.editable?[updated.path]?.mm == 2.5)
            let selected = f.items.indices.filter { f.items[$0].part == updated.path }
            precondition(selected.count == 2)
            for i in selected {
                let box = n.display!.nodes[i].boundingBox
                precondition(abs(box.max.z-box.min.z-2.5) < 0.001)
            }
            print("NATIVE verified both instances at 2.5 mm after reopening",target.path)
            n.pane = 1
        }
        work.append {
            tabCapture(book.current,dir,"mates")
            book.open([updated],original:true)
        }
        work.append {
            guard let n = book.current.native, let f = n.display?.file else {
                preconditionFailure(book.current.native?.problem ?? "Missing saved part")
            }
            precondition(f.history?.last?.dimensions.first?.value == 0.0025)
            precondition(f.editable?[updated.path]?.mm == 2.5)
            tabCapture(book.current,dir,"feature")
            print("NATIVE verified original sketch and D1")
        }
    }
    work.append{
        book.activate(initial)
        precondition(initial.dirty && initial.history.count==1 && initial.parts.count==1)
        initial.ownerWindow?.setContentSize(NSSize(width:940,height:650))
    }
    work.append{
        tabCapture(initial,dir,"compact-tabs")
        initial.historyStep(false)
    }
    work.append{
        precondition(initial.parts.isEmpty && initial.future.count==1)
        book.tabs.forEach{$0.dispose()}
        print("TABS PASS");fflush(stdout);exit(0)
    }
    var index=0
    func tick(){
        if !book.current.working{
            work[index]()
            index+=1
            fflush(stdout)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.55){tick()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5){tick()}
}

// Optional integration test with user-installed SP5 reference files. The
// produced model is reloaded from disk and solved in a different Studio.
private func nativeRoundTrip(_ book:DocumentBook,_ folder:URL) {
    let layer=Project.closedLoop()
    var flushMate=Feature("mate","顶面齐平",["face":4,"ref":5,"flip":1],"plate")
    flushMate.other="base"
    let pair=Project(features:[
        Feature("pad","底座",["w":44,"h":28,"depth":8,"x":-55],"","base"),
        Feature("pad","板",["w":48,"h":30,"depth":8,"x":25],"","plate"),
        Feature("hole","通孔",["d":10,"x":25,"through":1],"plate","bore"),
        flushMate
    ],assembly:true)
    func relation(_ moving:String,_ fixed:String,_ mode:Double,_ gap:Double)->Feature {
        var feature=Feature("mate","水平配合",["face":4,"ref":5,"mode":mode,"gap":gap],moving)
        feature.other=fixed
        return feature
    }
    let mixed=Project(features:[
        Feature("pad","底座",["w":80,"h":48,"depth":8],"","base"),
        Feature("pad","托座",["w":72,"h":44,"depth":8,"z":12.5],"","support"),
        Feature("pad","压板",["w":66,"h":38,"depth":8,"z":20.5],"","plate"),
        Feature("pad","盖板",["w":48,"h":30,"depth":8,"z":36],"","cap"),
        relation("support","base",0,4.5),relation("plate","support",0,0),relation("cap","plate",1,0)
    ],assembly:true)
    let prism=Project(features:[Feature("pad","七边形拉伸",["profile":7,"sides":7,"d":48,"depth":15,"rotation":19],"","prism")])
    let split=Project(features:[
        Feature("pad","首层",["w":80,"h":40,"depth":3],"","a"),
        Feature("pad","同截面加厚",["w":80,"h":40,"z":3,"depth":5,"merge":1],"a","b")
    ])
    let staged=Project(features:[
        Feature("pad","底座",["w":84,"h":52,"depth":6],"","a"),
        Feature("pad","凸台",["profile":7,"sides":7,"d":43,"depth":9,"z":6,"merge":1],"a","b"),
        Feature("cut","定位槽",["w":16,"h":12,"depth":-3,"through":0,"z":15],"a","c"),
        Feature("cut","贯穿口",["profile":7,"sides":5,"d":8,"depth":-12,"through":1,"z":12],"a","d")
    ])
    let foot=Feature("pad","底座",["w":90,"h":62,"depth":12],"","a")
    let slot=Feature("cut","定位槽",["w":6,"h":5,"x":-20,"z":12,"depth":-12,"through":1],"a","c")
    func pattern(_ kind:String)->Project{
        var repeatCut=Feature(kind,"重复切除",["patternFeature":1,"count":4,"dx":12,"angle":360],"a","pattern")
        repeatCut.other="c"
        return Project(features:[foot,slot,repeatCut])
    }
    var transition=Feature("loft","变截面支架",["solid":1,"ruled":1],"","loft")
    transition.points=[[0,0,0,50,34,0],[10,2,0,45,31,0],[20,4,0,38,28,0],[30,6,0,33,25,0]]
    let collar=Feature("revolve","套筒旋转",["profile":0,"axis":1,"w":6,"h":20,"z":10,"x":13,"pivot":-13,"angle":360,"solid":1],"","spin")
    let rolled=Project(features:[foot,Feature("fillet","棱边圆角",["r":4,"edges":1],"a","f")])
    let jobs:[(String,Project,Bool)]=[
        ("三层装配",layer,false),("定位轴装配",Project.fixture(),false),
        ("带孔底板",Project(features:[
            Feature("pad","矩形拉伸",["w":80,"h":42,"depth":8],"","base"),
            Feature("hole","中心孔",["d":12,"through":1],"base","bore")
        ]),false),
        ("圆角安装板",Project.constrained(),true),("原生顶面重合",pair,false),
        ("七边形拉伸",prism,false),("混合配合",mixed,false),
        ("两次拉伸",split,false),("连续成形",staged,false),
        ("原生圆角",rolled,false),("截面放样",Project(features:[transition]),false),
        ("整周旋转",Project(features:[collar]),false),("线性阵列",pattern("linear"),false),
        ("圆周阵列",pattern("radial"),false)
    ]
    var index=0
    func next(){
        if index==jobs.count{
            print("NATIVE ROUNDTRIP PASS");fflush(stdout);exit(0)
        }
        let (name,model,faceted)=jobs[index]
        book.newModel(model.assembly==true)
        let s=book.current
        let path=folder.appendingPathComponent(name+(model.assembly==true ? "":".SLDPRT"))
        func render(){
            if s.working {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.3){render()}
                return
            }
            s.rebuild(model,mode:3,fit:true,failure:{fatalError($0)},success:{
                let source=s.doc, total=s.parts.count
                s.writeLocal2025(to:path,faceted:faceted,strict:index==0 || index==2 || index>=4){result in
                    guard case .success(let output)=result else{fatalError("Failed to write \(name) \(result)")}
                    let saved=try! MacSolidWorks.restore(output)
                    precondition(saved.features==source.features && saved.fixed==source.fixed)
                    precondition(!FileManager.default.fileExists(atPath:path.appendingPathComponent("RestoreMates.swb").path))
                    book.open([output],original:true)
                    let opened=book.current
                    var restored=false
                    func poll(){
                        if book.current.working{
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.3){poll()}
                        }else if !restored{
                            guard let file=opened.native,let display=file.display else{fatalError(opened.native?.problem ?? opened.problem)}
                            precondition(display.file.visible==total)
                            tabCapture(opened,folder,"native-"+String(index))
                            restored=true
                            // An explicit inspector must not swallow an ordinary
                            // open of the same path. Restore into one clean tab.
                            book.open([output])
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.45){poll()}
                        }else{
                            let editable=book.current
                            if let native=editable.native{fatalError("History: \(native.problem)")}
                            precondition(editable !== s && editable !== opened && editable.nativeFileURL==output)
                            precondition(editable.modeling && editable.parts.count==total && editable.doc.features==source.features && !editable.unsaved)
                            print("PASS local save, independent open and design rebuild",name,total,editable.doc.features.count);fflush(stdout)
                            tabCapture(editable,folder,"editable-"+String(index))
                            if index==2 {
                                var edit=editable.doc
                                edit.features[1].p["d"]=16
                                editable.rebuild(edit,mode:0,fit:false,failure:{fatalError($0)},success:{
                                    precondition(editable.doc.features[1].p["d"]==16)
                                    print("PASS restored bore edited from 12 to 16 mm");fflush(stdout)
                                    index+=1;next()
                                })
                            }else{index+=1;next()}
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.6){poll()}
                }
            })
        }
        render()
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+240){fatalError("Local native test timeout")}
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6){next()}
}
#endif
