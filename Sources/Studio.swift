import SwiftUI
import Cocoa
import SceneKit
import UniformTypeIdentifiers

final class Studio:ObservableObject {
    let kernel=AxisKernel(), queue=DispatchQueue(label:"axis.kernel",qos:.userInitiated)
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("Axis-"+UUID().uuidString)
    @Published var atStart=true
    @Published var chooser:DocumentDialog?
    @Published var drawingFile:URL?
    #if AXIS_TEST
    var auditDestination:URL?
    var auditSave:((URL)->Void)?
    #endif
    var afterSheet:(()->Void)?
    weak var savePanel:NSSavePanel?
    let tabID=UUID()
    weak var book:DocumentBook?
    var openedFrom:URL?
    var inspectOriginal = false
    var nativeRing:NativeRingSource?
    var nativeReplay:NativeReplaySource?
    @Published var expandedProfiles=Set<String>()
    var cachedView:OrbitView?
    @Published var native:NativeDocument?
    let agent=AgentSession()
    @Published var doc=Project(){didSet{agent.documentChanged();propertyMarker=nil}}
    var materialTargets=Set<String>()
    var materialRecompute=false
    var propertyMarker:PropertyMarker? {
        didSet{if oldValue != propertyMarker{orbit?.guides.needsDisplay=true}}
    }
    @Published var welcomePage:Int?
    @Published var selectionFilter=SelectionFilter.none
    @Published var displayOptions=DisplayOptions.load() {didSet{shareDisplay(oldValue)}}
    var receivingDisplay=false
    var optionsPage=OptionsPage.general
    @Published var sectionView=false
    @Published var sectionBodies=[Piece]()
    @Published var sectionAxis=1
    @Published var station=0.0
    @Published var stationRange=0.0...1.0
    @Published var sectionFlip=false
    @Published var showPlanes=false
    @Published var planeOverrides=[ReferencePlane:Bool]()
    @Published var referenceOverrides=[String:Bool]()
    @Published var hideSketchSupport=false
    @Published var peekPlanes=false
    var animateViewRequest=false
    @Published var zoomBox=false
    @Published var parts=[Piece]()
    @Published var regions=[ExtrudeRegion]()
    @Published var regionProblem=""
    @Published var draft:Feature? {
        didSet {
            if let prior=oldValue,prior.convertInner != nil,let current=draft,
               current.convertInner != nil,prior.id==current.id,!current.sameBoundary(as:prior){
                draft?.convertInner=nil;sketchFreedom=nil
            }
            if curves.selection != nil{clearSketchSelection()}
            updateRegions(previous:oldValue)
            refreshPreview()
        }
    }
    @Published var manager=0
    @Published var taskPane=""
    @Published var floatingBar=""
    var shortcutPopover:NSPopover?
    @Published var commandStrip:CADShortcutBar?
    @Published var drawingReset=0
    @Published var selectedFeature:String?
    @Published var selectedPlane:ReferencePlane?
    @Published var choosingPlane=false
    @Published var planeEdit:SketchPlaneEdit?
    @Published var transformEdit:SketchTransformEdit?
    @Published var meshLines=false
    var rapidSketch:Bool {get{displayOptions.rapidSketch} set{displayOptions.rapidSketch=newValue}}
    var instant2D:Bool {get{displayOptions.instant2D} set{displayOptions.instant2D=newValue}}
    @Published var showMarks=true
    var workshop=""
    @Published var outlines=[Piece]()
    @Published var boxIDs=Set<String>()
    @Published var curves=CurveEditing()
    @Published var sketchTool=""
    @Published var repeatSketchTool=""
    let dimensionCursor=SketchCursor()
    @Published var modifyingDimension:SmartDimension?
    @Published var dimensionPicks=[DimensionPick]()
    func clearDimensionPicks(){
        if !dimensionPicks.isEmpty{dimensionPicks=[]}
        dimensionCursor.move(nil)
    }
    @Published var smartDimension=false{
        didSet{
            if !smartDimension{clearDimensionPicks()}
            if modifyingDimension != nil{modifyingDimension=nil}
        }
    }
    @Published var sketchBlank=false
    @Published var sketchAnchor:CGPoint?
    @Published var rectangleSecond:UV?
    @Published var rectangleCursor:UV?
    var squareModifier=false
    @Published var slotSizing=false
    @Published var adjustment=SketchAdjustment()
    @Published var previewMesh:Dict?
    @Published var edgeError:String?
    @Published var arrayPick=ArraySelection.off
    @Published var arrayStation:ArrayCell?
    @Published var showArrayPreview=true
    @Published var showSurfacePreview=true
    @Published var surfaceStats=""
    @Published var mirrorSelection=MirrorSelection.plane(0)
    @Published var showMirrorPreview=true
    @Published var shellEdit=ShellEdit()
    @Published var edgeSetSnapshot:Feature?
    @Published var blendFaceSlot:String?
    @Published var edgePreviewMode=0
    @Published var previewID=0
    var sketchUndo=[(Feature,Bool)](),sketchRedo=[(Feature,Bool)]()
    var previewJob:DispatchWorkItem?
    var stagedSketch:Feature?
    var pendingFeature:String?
    var pendingTool:String?
    @Published var editing:String?
    @Published var tab=0
    @Published var focus:Pick?
    @Published var second:Pick?
    @Published var morePicks=[Pick]()
    @Published var info=Dict()
    @Published var url:URL? {didSet{if oldValue != url{archiveHash=nil}}}
    @Published var nativeTarget:NativeSaveTarget?
    @Published var savedSketch:SketchSave?
    var archiveHash:String?
    var drawingDestination:URL?
    @Published var name="零件1"
    @Published var status="就绪"
    @Published var problem=""
    @Published var busy=false
    @Published var ghost=false
    @Published var exploded=0.0
    @Published var panel=""
    @Published var panelData=Dict()
    @Published var measure=""
    @Published var pickingPair=false
    @Published var ribPoint = 0
    @Published var holePage = 0 {didSet{orbit?.guides.needsDisplay=true}}
    @Published var pickNeutral=false
    @Published var pickingLimit=false
    @Published var pickingTurn:String?
    @Published var pickingMate=false
    @Published var solo=""
    @Published var search=""
    @Published var quick=false
    @Published var dirty=false
    @Published var sketching=false
    @Published var inlineField=""
    @Published var fitRequest=0
    @Published var orientation=0
    @Published var viewID=0
    var aboutWindow: LaunchWindow?
    weak var ownerWindow:NSWindow?
    weak var orbit:OrbitView?
    var repeatCommand:String?
    @Published var treeVisible=true
    @Published var ribbonVisible=true
    let sketchCamera = SketchCamera()
    @Published var showPalette=false
    @Published var escapeCount=0
    @Published var rollSelected=false
    @Published var history=[Project]()
    @Published var future=[Project]()
    @Published var sketchFreedom:Int?
    @Published var mateInfo=Dict()
    var placements=[String:[Double]]()
    @Published var waiting:UUID?
    @Published var writer: (root: URL, host: NativeRequest.Host)?
    var onDone:(()->Void)?
    var selection:Piece?{parts.first{$0.id==focus?.id}}
    var showing:[Piece]{parts.filter{ !doc.hidden.contains($0.id) && (solo.isEmpty || $0.id==solo)}}
    var basename:String {url?.deletingPathExtension().lastPathComponent ?? name}
    init(){
        curves.automatic=displayOptions.automaticRelations
        try? FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
    }
    func notice(_ s:String){problem=s;status="请检查输入"}
    func clearSelection(){rollSelected=false;selectedFeature=nil;selectedPlane=nil;boxIDs=[];morePicks=[];focus=nil;second=nil;info=[:];measure="";pickingPair=false;pickingMate=false}
    func show(_ s:String){status=s;problem=""}
    func run(_ req:Dict, _ message:String,failure:((String)->Void)?=nil,_ completion:@escaping(Dict)->Void){
        guard !busy else{return}
        busy=true;show(message)
        queue.async{[self] in
            let result=kernel.request(req)
            DispatchQueue.main.async{[self] in
                busy=false
                if let err=result["error"] as? String{notice(err);failure?(err)}else{completion(result)}
                onDone?()
            }
        }
    }
    func rebuild(_ submitted:Project,mode:Int=0,fit:Bool=false,success:(()->Void)?=nil){
        rebuild(submitted,mode:mode,fit:fit,failure:nil,success:success)
    }
    func rebuild(_ submitted:Project,mode:Int,fit:Bool,failure:((String)->Void)?,success:(()->Void)?){
        guard !busy else{return}
        performRebuild(submitted,failure:failure){[self] built,res in
            var next=built
            if mode==3 && next.assembly==nil && res["importedAssembly"] as? Bool==true {
                next.assembly=true
            }
            placements=res["placements"] as? [String:[Double]] ?? [:]
            let rows=res["bodies"] as? [Dict] ?? []
            if mode==0 {history.append(doc);future=[]}
            if mode==1 {future.append(doc);_ = history.popLast()}
            if mode==2 {history.append(doc);_ = future.popLast()}
            if mode==3 {
                history=[];future=[];agent.reset()
                showPlanes=false;planeOverrides=[:];referenceOverrides=[:];hideSketchSupport=false
            }
            if history.count>60{history.removeFirst()}
            if mode != 4{dirty=mode != 3}
            mateInfo=res["mates"] as? Dict ?? [:];sketchFreedom=nil
            if mode==3{nativeTarget=nil;nativeRing=nil;nativeReplay=nil;expandedProfiles=[];archiveHash=nil;drawingDestination=nil}
            if mode==0 && savedSketch?.project==next{dirty=false}
            savedSketch=nil
            let pending=draft
            let editingSolid=editing != nil && pending?.extruded==true && !sketching
            let sketches=Set(next.activeFeatures.filter{$0.kind=="sketch" || $0.kind=="reference" || $0.kind=="helix"}.map(\.id))
            let geometry=rows.map(Piece.init)
            if sectionView{endSection()}
            let reconnected=next.acceptLinks(res)
            doc=next
            outlines=geometry.filter{sketches.contains($0.id)}
            parts=geometry.filter{!sketches.contains($0.id)}.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
            resetCommand()
            solo=""
            clearSelection();exploded=0
            if (mode==1 || mode==2) && tab != 6{tab=next.assembly==true ? 3:0}
            if mode==3{atStart=false;welcomePage=nil;selectionFilter = .none;zoomBox=false;drawingFile=nil;repeatCommand=nil;search="";taskPane="";tab=next.assembly==true ? 3:0}
            if mode==0 && next.assembly==true && submitted.activeFeatures.last?.kind=="import"{tab=3}
            if let op=pending,mode==0{
                if !["delete","import","resize","push"].contains(op.kind){repeatCommand=op.kind}
                let id=parts.first{$0.id==op.id}?.id ?? parts.first{$0.id==op.target}?.id
                if id != nil,op.kind != "sketch"{selectedFeature=op.id}
                if op.kind=="reference" || op.kind=="helix"{selectFeature(op)}
            }
            show(reconnected==0 ? "重建完成":"重建完成 · 已重连 "+String(reconnected)+" 处几何参考")
            if fit || (!editingSolid && pending?.kind != "sketch" && (parts.count==1 && next.features.count<=2 || parts.isEmpty)){orient(next.assembly==true ? 0:9)}
            viewID += 1;success?()
        }
    }

    private func performRebuild(_ submitted:Project,failure:((String)->Void)?,
                                _ completion:@escaping(Project,Dict)->Void){
        let message="几何重建中…"
        guard submitted.activeFeatures.contains(where:{$0.convertInner != nil && !$0.skip}) else{
            do {
                var next=submitted
                let request=try next.buildRequest(in:temp)
                run(request,message,failure:failure){completion(next,$0)}
            }catch{notice(error.localizedDescription);failure?(error.localizedDescription)}
            return
        }
        // Prefix projection can rebuild imported solids. Keep it on the serial
        // geometry queue with the final build, off the AppKit event thread.
        busy=true;show(message)
        queue.async{[self] in
            var next=submitted
            let result:Dict
            do {
                let request=try next.buildRequest(in:temp,referenceKernel:kernel)
                result=kernel.request(request)
            }catch{result=["error":error.localizedDescription]}
            let built=next
            DispatchQueue.main.async{[self] in
                busy=false
                if let error=result["error"] as? String{notice(error);failure?(error)}
                else{completion(built,result)}
                onDone?()
            }
        }
    }
    func historyStep(_ forward:Bool){
        if let native{native.historyStep(forward);return}
        if sketching{undoSketch(forward);return}
        guard !hasCommand else{notice("请先确认或取消当前操作。");return}
        if let item=forward ? future.last:history.last{rebuild(item,mode:forward ? 2:1)}}
    func orient(_ i:Int){orientation=i;fitRequest+=1}
    static let samples:[(name:String,icon:String,make:()->Project)]=[
        ("法兰安装板","pad",Project.demo),("定位轴装配","mate",Project.fixture),
        ("变截面放样","loft",Project.skin),("U 形折弯板","sheet",Project.sheet),
        ("零件1","part",{Project()}),("全约束矩形","sketch",Project.constrained),
        ("三层闭环装配","asm",Project.closedLoop),("异向折弯支架","strip",Project.strip),
        ("双槽联轴盘","radial",Project.coupling),("圆角安装框","sketchFillet",Project.roundedFrame),
        ("双向旋转套筒","revolve",Project.rotarySleeve),
        ("圆柱螺旋弹簧","helix",Project.spring),("多截面喷嘴","loft",Project.nozzle),
        ("拔模安装板","draft",Project.moldPlate),
        ("加强筋支座","rib",Project.ribbedBracket),
        ("方程式安装板","equations",Project.equationPlate),
        ("斜顶板支座","pad",Project.inclinedSupport),
        ("双向旋转弯座","revolve",Project.returnBend),
        ("变半径握柄","fillet",Project.variableGrip),
        ("定位夹板","fillet",Project.locatingPlate),
        ("多半径导向板","fillet",Project.edgeGuide),
        ("半圆头耳板","fillet",Project.roundLug),
        ("导向凸台板","sketch",Project.guideBush),
        ("带孔导向条","convertAll",Project.linkedStrip),
        ("多厚度壳体","shell",Project.shellCase),
        ("双向镜向安装板","mirror",Project.mirrorPlate),
        ("定位孔阵列板","linear",Project.patternPlate),
        ("异型孔安装板","hole",Project.wizardPlate),
        ("曲面修补板","knit",Project.sealedCase)
    ]
    func openSample(_ i:Int){
        if let book{book.sample(i);return}
        guard Self.samples.indices.contains(i),canDiscard() else{return}
        let item=Self.samples[i]
        rebuild(item.make(),mode:3,fit:true){self.url=nil;self.name=item.name}
    }
    func canDiscard(close:Bool=false)->Bool{
        if working{return false}
        if !unsaved{return true}
        let alert=NSAlert()
        alert.messageText="是否保存对“"+basename+"”的更改？"
        alert.informativeText="如果不保存，本次修改将丢失。"
        alert.addButton(withTitle:"保存")
        alert.addButton(withTitle:"不保存")
        alert.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        return resolveClose(alert.runModal(),close:close)
    }
    func resolveClose(_ response:NSApplication.ModalResponse,close:Bool)->Bool {
        switch response{
        case .alertFirstButtonReturn:
            save(modelOnly:true)
            if working || savePanel != nil {
                if close {
                    afterSaving { [weak self] saved in
                        if let self,saved { self.book?.close(self) }
                    }
                }
                return false
            }
            return !unsaved
        case .alertSecondButtonReturn:return true
        default:return false
        }
    }
    func remember(_ file:URL){
        #if !AXIS_TEST
        RecentModels.remember(file);NSDocumentController.shared.noteNewRecentDocumentURL(file);cachePreview(file)
        #endif
    }
    func archive(asCopy:Bool=false,to destination:URL?=nil){
        guard !busy else{return}
        if draft != nil{notice("先应用或取消当前特征。");return}
        var f=destination ?? url
        if destination==nil && (asCopy || f==nil){
            let s=NSSavePanel();s.nameFieldStringValue=basename+".axis";s.allowedContentTypes=[UTType(filenameExtension:"axis") ?? .data]
            guard s.runModal() == .OK else{return};f=s.url
        }
        if let dst=f{do{
            try saveProject(dst,project:doc)
        }catch{notice(error.localizedDescription)}}
    }
    func open(_ file:URL?=nil,append:Bool=false,forDrawing:Bool=false,inFolder:URL?=nil){
        chooser?.finish()
        guard !busy else{return}
        if append && (!modeling || hasCommand){notice("请先完成当前操作。");return}
        var files=file.map{[$0]} ?? []
        #if AXIS_TEST
        if append,files.isEmpty,let root=ProcessInfo.processInfo.environment["AXIS_AUDIT_TEST"]{
            files=[URL(fileURLWithPath:root).appendingPathComponent("input.axis")]
        }
        #endif
        if files.isEmpty{
            let p=NSOpenPanel();p.allowsMultipleSelection = !forDrawing;p.directoryURL=inFolder
            if forDrawing{p.message="选择要生成工程图的零件或装配体。"}
            if append{p.message="可以多选，每个文件作为一个独立零部件插入，保留原始坐标。"}
            let types=Self.formats + NativeSWEngine.formats
            p.allowedContentTypes=types.compactMap{UTType(filenameExtension:$0)}
            guard p.runModal() == .OK else{return};files=p.urls
        }
        if forDrawing && !append{
            var resolved=[URL]()
            for file in files{
                if NativeSWEngine.formats.contains(file.pathExtension.lowercased()){
                    guard let exchange=NativeDocument.exchangeFile(file) else{
                        notice("找不到同名 STEP。可先打开原件查看，或选择配套的 STEP 实体文件。");return
                    }
                    resolved.append(exchange)
                }else{resolved.append(file)}
            }
            files=resolved
        }
        if append{insertComponents(files);return}
        if let book{book.open(files,drawing:forDrawing);return}
        guard let file=files.first,canDiscard() else{return}
        loadFile(file,forDrawing:forDrawing)
    }
    func loadFile(_ file:URL,forDrawing:Bool=false,as kind:DocumentKind?=nil){
        let ext=file.pathExtension.lowercased()
        do{
            guard Self.formats.contains(ext) else{throw StatusError("支持 SLDPRT、SLDASM、STEP、IGES、BREP 和 .axis 项目。")}
            let title=file.deletingPathExtension().lastPathComponent
            let project:Project
            if ext=="axis"{
                project=try Project.readProject(file)
            }else{
                var op=Feature("import",title)
                op.asset=op.id+"."+ext
                project=Project(features:[op],assets:[op.asset:try Data(contentsOf:file)],assembly:kind.map{$0 == .assembly})
            }
            rebuild(project,mode:3,fit:true,failure:{[weak self] _ in self?.openedFrom=nil}){
                self.remember(file);self.url=ext=="axis" ? file:nil;self.archiveHash=ext=="axis" ? try? NativeRequest.hash(file):nil;self.name=title
                if forDrawing{self.projectViews(wholeModel:true)}
            }
        }catch{openedFrom=nil;notice(error.localizedDescription)}
    }
    func select(_ pick:Pick?,pair:Bool=false){
        guard !busy else{return}
        if draft?.surfaceSpec != nil{pickSurface(pick);return}
        if draft?.arraySpec != nil{pickArrayReference(pick);return}
        if draft?.mirrorSpec != nil{pickMirror(pick);return}
        if draft?.kind=="shell"{pickShell(pick);return}
        if planeEdit != nil{pickSketchSupport(pick);return}
        if pickBodyReference(pick) || selectMachining(pick){return}
        if draft?.faceBlend==true{setBlendSide(pick);return}
        if pickingBlendEdge{pickBlendEdge(pick);return}
        if pickingTurn != nil{chooseTurn(pick);return}
        if pickingLimit{chooseEndFace(pick);return}
        if let hit=pick,let item=doc.features.first(where:{$0.id==hit.id}),selectGuide(item){return}
        guard let hit=pick else{clearSelection();return}
        problem=""
        if pickingMate {
            guard hit.face >= 0 else{notice("请在模型上选择平面或圆柱面。");return}
            if let first=focus {
                guard first.id != hit.id else{notice("请在另一个零部件上选择配合面。");return}
                second=hit;pickingMate=false;trigger("mate");return
            }
            focus=hit;show("再选择另一个零部件的配合面 · Esc 取消");return
        }
        if let a=focus,(pair||pickingPair),hit != a{
            second=hit;pickingPair=false;measurePair();return
        }
        boxIDs=[];morePicks=[];selectedPlane=nil;selectedFeature=nil;focus=hit;second=nil;measure="";info=[:]
        let r=kernel.request(["action":"info","id":hit.id,"face":hit.face,"point":hit.point])
        if let e=r["error"] as? String{notice(e)}else{info=r;status=hit.face>=0 ? "已选面 · ⌘ 加选":"已选实体"}
        if hit.edge>0{
            info["edge"]=hit.edge;status="已选边线 \(hit.edge)  ·  长度 "+fmt(info["length"] as? Double ?? 0)+" mm"
        }else if hit.vertex>0{
            info.removeValue(forKey:"edgeData");status="顶点 \(hit.vertex)    "+hit.point.map{fmt($0)}.joined(separator:", ")+" mm"
        }
        if rapidSketch && tab==6 && !hasCommand && !pair && hit.edge==0 && hit.vertex==0 && info["basis"] != nil{
            startProfile("sketch");return
        }
        if choosingPlane {
            if info["basis"] != nil {beginSketch()}else{notice("请选择平面。")}
        }
    }
    func measurePair(_ collision:Bool=false){
        guard let a=focus,let b=second else{pickingPair=true;show("选第一处，按住 ⇧ 加选");return}
        if collision && a.id==b.id{notice("干涉检查需要两个不同实体");return}
        run(["action":collision ? "collision":"measure","id":a.id,"face":a.face,"other":b.id,"ref":b.face,"edge":a.edge,"refEdge":b.edge,"vertex":a.vertex,"refVertex":b.vertex],"计算中…"){[self] r in
            if let v=r["volume"] as? Double{measure=v>0.000001 ? "干涉体积  \(fmt(v,5)) mm³":"未检出正体积干涉"}
            if let v=r["distance"] as? Double{
                measure="最短距离  \(fmt(v,5)) mm"
                if let q=r["axisDistance"] as? Double{measure+="\n轴线间距  \(fmt(q,5)) mm"}
                if let q=r["angle"] as? Double{measure+="\n平面锐夹角  \(fmt(q))°"}
                if a.face>=0 && b.face>=0{measure+="\n拾取点间距  "+fmt(sqrt(zip(a.point,b.point).map{($0-$1)*($0-$1)}.reduce(0,+)))+" mm"}
            }
            status=measure.replacingOccurrences(of:"\n",with:" · ")
        }
    }
    func cancel(){
        if let savedSketch{dirty = doc != savedSketch.project;self.savedSketch=nil}
        if sketching || choosingPlane{orbit?.restoreAfterSketch=true}
        // The selection tint would otherwise cover the restored material.
        if draft?.kind=="paint"{clearSelection()}
        resetCommand();problem="";showPalette=false;pickingPair=false;pickingMate=false
        escapeCount+=1;status="就绪"
    }
    func edit(_ f:Feature){
        guard doc.rollbackBefore==nil || doc.activeFeatures.contains(where:{$0.id==f.id}) else{
            notice("请先将回退栏移到该特征之后。");return
        }
        guard f.kind != "import" else{notice("导入件可继续加孔、切除、圆角和移动。原始特征历史不在 STEP 中。");return}
        guard !hasCommand,!busy else{return}
        cancel()
        var editable=f
        editable.migrateMirror()
        editable.beginArray()
        if editable.kind=="shell"{
            editable.startWallEdit()
            shellEdit=ShellEdit(preview:true)
        }
        sketching=f.kind=="sketch";draft=editable;editing=f.id;manager=1;treeVisible=true
        if sketching {tab=6}
        status="编辑 \(f.name)"
    }
    func change(_ i:Int,delete:Bool=false){
        var next=doc;guard !hasCommand,next.activeFeatures.indices.contains(i) else{return}
        if delete{
            let key=next.features[i].id
            next.fixed?.removeValue(forKey:key)
            next.bodyMaterials=next.bodyMaterials?.filter{$0.key != key && !$0.key.hasPrefix(key+"_")}
            if next.bodyMaterials?.isEmpty==true{next.bodyMaterials=nil}
            next.features.remove(at:i)
        }else{next.features[i].skip.toggle()}
        rebuild(next)
    }
    func apply(){
        if transformEdit != nil{endTransform(cancel:false);return}
        if planeEdit != nil{confirmSketchPlane();return}
        if trimming{finishTrim(cancel:false);return}
        if floatingBar=="relations"{curves.clear();floatingBar="";show("编辑草图 · "+planeName);return}
        if adjustment.active{commitAdjustment();return}
        if sketching {finishSketch();return}
        commitDraft()
    }
    func commitDraft(_ success:(()->Void)?=nil) {
        guard var f=draft,!busy else{return}
        if editing != nil,doc.controlledEdit(f){
            notice("该尺寸由方程式控制。请取消当前修改，再用「工具 → 方程式」更改。");return
        }
        if f.kind=="move",f.p["copy"]==1,editing==nil{f.sourcePose=placements[f.target]}
        if f.kind=="paint",editing==nil,let part=parts.first(where:{$0.id==f.target}),
           f.finish==nil || look(part)==look(part,preview:false) {
            cancel();success?();return
        }
        if f.kind=="paint",f.p["faceOnly"]==1,(f.p["face"] ?? -1)<0{notice("请选择有效的面。");return}
        if f.faceBlend,let side=f.missingSide{notice("请选择"+f.sideTitle(side));return}
        if f.edgeTreatment && !f.faceBlend && (f.p["edges"] ?? 0)==0 && f.firstEdge<=0{notice("请选择一条实体边线。");return}
        if f.limited && !f.hasEndReference{notice(f.endPrompt);return}
        if ["count","rows"].contains(where:{ if let d=f.p[$0]{return d.rounded() != d};return false}){notice("阵列数必须是整数。");return}
        var next=doc
        if f.kind=="move",isFixed(f.target),f.p["copy"] != 1 {notice("请先浮动该零部件。");return}
        if f.kind=="mate" || (f.kind=="move" && f.p["copy"]==1 && tab==3){next.assembly=true}
        if let k=editing,let i=doc.features.firstIndex(where:{$0.id==k}){next.features[i]=f}
        else{
            if let stagedSketch{next.insertFeature(stagedSketch)}
            next.insertFeature(f)
        }
        if f.selectedRegions != nil,let index=next.features.firstIndex(where:{$0.id==f.id}){next.bindRegions(at:index)}
        rebuild(next,success:success)
    }
    func visibility(_ key:String){
        if doc.hidden.contains(key){doc.hidden.remove(key)}else{doc.hidden.insert(key)}
        dirty=true;viewID+=1
    }
    func trigger(_ k:String){
        if let native{native.action(k);return}
        if k=="group"{save(asCopy:true);return}
        guard modeling,!busy else{return}
        rollSelected=false
        if transformEdit != nil{notice("请先确认或取消草图变换。");return}
        if dispatchPartTool(k){return}
        if sketching && !["snap","autoRelations","construction","dim"].contains(k){repeatSketchTool=""}
        if trimming {
            if k=="trim" || k=="extend"{changeTrimMode(k=="trim" ? .power:.extend)}
            else if k=="sketch"{finishTrim(cancel:false)}
            else{show("请先确定剪裁，或按 Esc 取消。")}
            return
        }
        if floatingBar=="relations"{curves.clear()}
        showPalette=false;floatingBar="";problem=""
        if k=="trim" || k=="extend"{beginTrim(k=="extend" ? .extend:.power);return}
        if k=="construction" && sketching && draft?.net != nil {modifySelectedCurve(delete:false);return}
        if k=="autoRelations" {automaticRelations.toggle();show(curves.automatic ? "自动几何关系已打开":"自动几何关系已关闭");return}
        if sectionView{endSection()}
        if adjustment.active{if adjustment.command==k{endAdjustment()}else{notice("请先确定或取消当前草图操作。")};return}
        if ["sketchOffset","sketchFillet","construction"].contains(k){startAdjustment(k);return}
        if sketchTools[k] != nil {chooseTool(k);return}
        if k=="convert" || k=="convertAll"{convertFace(includeInner:k=="convertAll");return}
        if k=="sketch" {
            if sketching {finishSketch()}
            else if draft==nil {startProfile(k)}
            return
        }
        if profileCommands.contains(k) || k=="revolveCut" {
            if sketching {finishSketch(k)}
            else if draft==nil {startProfile(k)}
            else {notice("请先完成当前操作。")}
            return
        }
        if k=="snap" {snap.toggle();return}
        if k=="instant" {
            orbit?.finishDepthDrag(commit:false)
            instant3D.toggle()
            orbit?.guides.needsDisplay=true
            show(instant3D ? "选拉伸特征或端面，拖箭头修改深度。":"Instant3D 已关闭")
            return
        }
        if k=="smart" || k=="relations" || k=="addRelation" || k=="solve" {
            guard sketching else{notice("请先编辑草图。");return}
            guard sketchAnchor==nil,!slotSizing else{notice("请先完成轮廓，或按 Esc 取消。");return}
            manager=1;treeVisible=true;quick=false
            if k=="smart" {
                if sketchBlank,let i=draft?.contours?.indices.last{activateContour(i)}
                clearSketchSelection();curves.clear();sketchTool="";smartDimension.toggle()
                show(smartDimension ? "选择边线、圆弧或两个点，再单击放置尺寸。":"编辑草图")
            }
            if k=="relations" || k=="addRelation" {
                smartDimension=false;sketchTool=""
                if sketchBlank,let last=draft?.contours?.indices.last{activateContour(last)}
                floatingBar="relations";beginLinks()
                show("选择轮廓查看几何关系，按 Esc 返回草图属性。")
            }
            if k=="solve" {solveDraft()}
            return
        }
        if hasCommand && k != "dim" {notice("请先完成或取消当前操作。");return}
        switch k {
        case "mass":massProperties();return
        case "sectionProps":sectionProperties();return
        case "equations":panel="equations";return
        case "material":editMaterial(solidSelection);return
        case "intersect":
            trigger("boolean")
            if draft?.kind=="boolean"{draft?.p["op"]=2;draft?.name="相交"}
            return
        case "sweepCut","loftCut":
            guard let target=focus?.id ?? (parts.count==1 ? parts[0].id:nil) else{notice("请选择要切除的目标实体。");return}
            trigger(k=="sweepCut" ? "sweep":"loft")
            draft?.name=tool(k).title
            draft?.target=target;draft?.p["subtract"]=1;return
        case "dim":
            if draft==nil,let feature=activeFeature,feature.kind != "import" {edit(feature)}
            if draft==nil{
                let ids=doc.activeFeatures.filter{$0.id==focus?.id || $0.target==focus?.id}
                let sel=ids.last(where:{$0.kind=="hole" && info["diameter"] != nil && (abs(($0.p["d"] ?? -1)-(info["diameter"] as? Double ?? -2))<0.05 || abs(($0.p["head"] ?? -1)-(info["diameter"] as? Double ?? -2))<0.05)})
                let f=sel ?? ids.first(where:{$0.kind != "import" && !$0.dims.isEmpty}) ?? (focus==nil ? doc.activeFeatures.last:nil)
                if let f{edit(f)}else if let hit=focus{
                    guard hit.face>=0 else{notice("在视图中点选平面或圆柱面，然后按 D。");return}
                    trigger("push")
                    guard draft != nil else{return}
                }
            }
            guard draft != nil else{notice("请选择一个可编辑特征。");return}
            manager=1;treeVisible=true;quick.toggle();return
        case "measure":measurePair();return
        case "collision":checkInterference();return
        case "insert":open(append:true);return
        case "fix","duplicate":
            guard let id=focus?.id ?? (parts.count==1 ? parts.first?.id:nil) else{notice("请选择一个零部件。");return}
            if k=="fix"{toggleFixed(id)}else{duplicateComponent(id)}
            return
        case "explode":exploded=exploded>0 ? 0:0.48;return
        case "isolate":solo = solo.isEmpty ? (focus?.id ?? ""):"";viewID+=1;return
        case "flow","flow3":guard focus != nil || parts.count==1 else{notice("请先选择一个实体");return};panelData=[:];panel=k;return
        case "flat","flatDXF":
            guard let f=doc.activeFeatures.last(where:{["strip","sheet"].contains($0.kind) && !$0.skip && (focus==nil || focus?.id==$0.id)}) else{notice("请先插入折弯板。");return}
            if k=="flatDXF"{flatExport(f);return}
            var q=f;q.p["flat"]=(q.p["flat"]==1 ? 0:1);draft=q;editing=q.id;apply();return
        case "drawing","step","assembly","stl","iges","brep","bom":export(k);return
        default:break
        }
        if surfaceTools.contains(k){beginSurface(k);return}
        let support=k=="hole" ? selectedSketch?.supportID:nil
        let attached=support.flatMap{owner in parts.contains(where:{$0.id==owner}) ? owner:nil}
        let selected=focus?.id ?? attached ?? (parts.count==1 ? parts[0].id:(["mirror","linear","radial"].contains(k) ? showing.first?.id ?? "":""))
        if k=="mate", (focus?.face ?? -1)<0 || (second?.face ?? -1)<0 || second?.id==selected {
            guard showing.count>1 else{notice("请先插入第二个零部件。");return}
            if (focus?.face ?? -1)<0 {clearSelection()}
            second=nil;pickingMate=true
            show(focus==nil ? "选择第一个配合面 · Esc 取消":"选择另一个零部件的配合面 · Esc 取消")
            return
        }
        if ["rib","dome","split","draft","push","cut","hole","fillet","chamfer","shell","linear","radial","mirror","boolean","offset","move","mate","section","delete","paint","scale"].contains(k)&&selected.isEmpty{notice("先选择要操作的实体。");return}
        if ["mate","boolean"].contains(k) && (second==nil || second?.id==selected){pickingPair=true;notice("用 ⇧ 选中两个对象后重试");return}
        if k=="mate" && ((focus?.face ?? -1)<0 || (second?.face ?? -1)<0){notice("在模型上选两个平面或两个圆柱面。");return}
        var q=Feature(k,tool(k).title,[:],selected)
        q.other=second?.id ?? ""
        q.p=["axis":0,"x":0,"y":0,"z":0,"face":Double(focus?.face ?? -1),"ref":Double(second?.face ?? -1),"edge":info["edge"] as? Double ?? 0]
        func add(_ p:Params){q.p.merge(p){_,b in b}}
        if ["pad","sketch","surface","cut","hole"].contains(k),let basis=info["basis"] as? [Double]{
            q.basis=basis
            if k=="hole",doc.assembly != true,let hit=focus,hit.face>=0{q.mount(on:hit)}
        }
        switch k{
        case "push":
            if let d=info["diameter"] as? Double,info["type"] as? String=="圆柱面"{
                q.kind="resize";q.name="修改圆柱直径";add(["d":d])
            }else if info["basis"] != nil{add(["distance":1])}
            else{notice("请先在实体上选平面或圆柱面");return}
        case "mate":
            if isFixed(selected) && !isFixed(q.other) {
                let moving=q.other;q.other=selected;q.target=moving
                let face=q.p["face"];q.p["face"]=q.p["ref"];q.p["ref"]=face
            }
            add(["angle":90,"mode":0,"gap":0])
        case "loft":q.points=sections0;add(["solid":1])
        case "sweep","curve":q.points=sweep0;add(["solid":1,"d":5,"spline":1])
        case "sphere":add(["d":25])
        case "linear","radial":
            add(["count":4,"angle":360,"dx":35,"dy":0,"dz":0,"rows":1,"pitch":30])
            if let seed=activeFeature,seed.cutter,!seed.skip,seed.target==selected{q.selectSource(seed)}
            prepareArray(&q)
        case "paint":
            if let piece=parts.first(where:{$0.id==selected}){
                let surface=look(piece),face=focus?.face ?? -1
                let finish=surface.faces[face] ?? surface.body
                q.finish=finish;q.color=finish?.color ?? surface.baseColor
                q.name=finish.map{"外观 · "+$0.title} ?? "编辑外观"
                q.p["faceOnly"]=face>=0 ? 1:0
            }
        case "scale":add(["factor":1.5])
        case "reference":
            q.target="";q.name=nextName("基准面")
            add(["axis":Double(selectedPlane?.rawValue ?? 0),"distance":10])
            q.basis=info["basis"] as? [Double] ?? []
        case "move":
            exploded=0
            guard !isFixed(selected) else{notice("该零部件已固定，先选择「浮动」再移动。");return}
            add(["rx":0,"ry":0,"rz":0])
        case "fillet","chamfer":
            add(["r":1,"edges":(q.p["edge"] ?? 0)>0 ? 0:1])
            let chosen=[focus,second].compactMap{$0}+morePicks
            let edges=chosen.filter{$0.edge>0}
            if edges.count>1{
                guard edges.allSatisfy({$0.id==selected}) else{notice("同一组圆角或倒角需要选取同一实体上的边。");return}
                q.clearEdges()
                do{
                    for hit in edges where !q.edgeIndices.contains(hit.edge){try q.selectEdge(hit.edge,face:hit.face)}
                }catch{notice(error.localizedDescription);return}
            }
        case "strip":q.points=[[90,2,18],[-90,2,22]];add(["w":50,"h":30,"t":1.5,"k":0.4])
        case "sheet":add(["w":68,"h":42,"t":1.5,"r":3,"leg":18,"angle":90,"k":0.40,"bends":2])
        case "hole":add(["d":4,"px":37,"py":17,"depth":5,"through":1,"head":0,"recess":2])
        case "mirror":prepareMirror(&q)
        case "shell":
            do{try prepareShell(&q)}catch{notice(error.localizedDescription);return}
        case "offset":add(["t":1])
        case "delete":q.name="移除实体"
        default:break
        }
        prepareBodyOperation(&q)
        prepareMachining(&q)
        if k=="hole",let sketch=selectedSketch{
            do{try q.positionHoles(HoleLocations(source:sketch.id),sketch:sketch)}
            catch{
                if sketch.profileIndex==1{
                    do{try q.positionHoles(HoleLocations(source:sketch.id,centers:true),sketch:sketch)}
                    catch{notice(error.localizedDescription);return}
                }else{notice(error.localizedDescription);return}
            }
        }
        if q.usesGuideEditor{prepareGuides(&q)}
        sketchFreedom=nil;draft=q;editing=nil;quick=false;sketching=false;manager=1;treeVisible=true
        status=q.name+" · Esc 取消"
    }
    func simulate(_ re:Double,_ steps:Double,_ plane:Int,_ station:Double){
        guard let id=focus?.id ?? parts.first?.id else{return}
        run(["action":"flow","id":id,"re":re,"steps":steps,"plane":plane,"fraction":station],"求解二维截面…"){[self] out in panelData=out;show("二维求解结束 · 检查相对变化")}
    }
}
