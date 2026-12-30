import AppKit
import SwiftUI
import SceneKit

enum ReferencePlane: Int, CaseIterable, Identifiable {
    case front = 1, top = 0, right = 2
    var id: Int { rawValue }
    var title: String { ["上视基准面","前视基准面","右视基准面"][rawValue] }
    var normal: SIMD3<Double> { [SIMD3(0,0,1), SIMD3(0,-1,0), SIMD3(1,0,0)][rawValue] }
}

let sketchTools = ["rect":0,"centerRect":0,"corner3":3,"center3":3,"parallelogram":3,"circle":1,"perimeterCircle":1,"ellipse":2,"line":3,"centerLine":3,"midpointLine":3,"spline":4,"arc":5,"slot":6,"centerSlot":6,"polygon":7]
let profileCommands = ["pad","cut","revolve","surface"]
let profileKeys = ["axis","x","y","z","du","dv","w","h","profile","d","center","rotation","span","sides","rectType","rectGuides","rectDim","circleDim","circleDia"]

extension Feature {
    var planeTitle:String {
        if planeID != nil{return "基准面"}
        if !basis.isEmpty { return "所选平面" }
        return ReferencePlane(rawValue:Int(p["axis"] ?? 0))?.title ?? "基准面"
    }
    mutating func useSketch(_ sketch:Feature) {
        for key in profileKeys { p[key]=sketch.p[key] }
        contours=sketch.contours;detail=sketch.detail;net=sketch.net
        points=sketch.points
        relations=sketch.relations
        basis=sketch.basis
        sketchID=sketch.id;planeID=sketch.planeID
    }
}

extension Project {
    // Only earlier, enabled sketches can drive a feature. Save resolved values with
    // the feature as well, so older project readers still see its last dimensions.
    mutating func resolveSketch(at index:Int) throws {
        if ["sketch","split"].contains(features[index].kind),let planeID=features[index].planeID{
            guard let source=features[..<index].first(where:{$0.id==planeID && $0.kind=="reference" && !$0.skip}) else{
                throw StatusError("缺少特征的驱动基准面。")
            }
            features[index].basis=source.offsetBasis
        }
        if let layout=features[index].holeLocations{
            guard let sketch=features[..<index].first(where:{$0.id==layout.source}) else{throw StatusError("定位草图缺失或在孔之后。")}
            try features[index].positionHoles(layout,sketch:sketch)
        }
        try features[index].validateContours()
        if let source=features[index].sketchID {
            guard features[index].kind != "sketch",
                  let sketch=features[..<index].first(where:{$0.id==source && $0.kind=="sketch" && !$0.skip}) else {
                throw StatusError("缺少驱动草图或草图已被压缩，未更改模型。")
            }
            if features[index].extraSketchIDs != nil{
                let prior=Array(features[..<index])
                try features[index].gatherSketches(sketch,prior:prior)
            }else{features[index].useSketch(sketch)}
        } else {
            _=try features[index].solveSketch()
            try features[index].resolveOffsets()
        }
    }
    var absorbed:Set<String> { Set(activeFeatures.filter{!$0.skip}.flatMap(\.linkedIDs)) }
}

extension Studio {
    var hasCommand:Bool { draft != nil || choosingPlane }
    var planeName:String { draft?.planeTitle ?? selectedPlane?.title ?? "" }
    var activeFeature:Feature? { doc.activeFeatures.first{$0.id==selectedFeature} }
    var selectedSketch:Feature? { activeFeature.flatMap{$0.kind=="sketch" && !$0.skip ? $0:nil} }
    var selectedBodies:Set<String> {
        boxIDs.union([focus?.id,second?.id].compactMap{$0}).union(morePicks.map(\.id))
    }
    var visibleSketches:[Piece]{
        var hidden=doc.absorbed.union(doc.hidden)
        for item in doc.activeFeatures where item.kind=="reference"{
            if sketching && draft?.planeID==item.id{hidden.insert(item.id)}
            else if referenceVisible(item.id) || peekPlanes{hidden.remove(item.id)}
            else{hidden.insert(item.id)}
        }
        return outlines.filter{(!hidden.contains($0.id) || $0.id==selectedFeature) && solo.isEmpty}
    }
    var startingAssembly:Bool{!atStart && doc.assembly==true && parts.isEmpty && doc.features.isEmpty && !hasCommand && manager==1}
    func newDocument(_ assembly:Bool) {
        if let book{book.newModel(assembly);return}
        guard canDiscard() else{return}
        createModel(assembly,name:assembly ? "装配体1":"零件1")
    }
    func createModel(_ assembly:Bool,name:String) {
        rebuild(Project(assembly:assembly,properties:DocumentProperties.template(assembly)),mode:3,fit:true){
            self.url=nil
            self.name=name
            self.tab=assembly ? 3:0
            if assembly{self.manager=1;self.treeVisible=true}
            self.show(assembly ? "插入零部件以开始装配":"选择基准面或绘制草图")
        }
    }
    func selectFeature(_ feature:Feature) {
        guard doc.rollbackBefore==nil || doc.activeFeatures.contains(where:{$0.id==feature.id}) else{return}
        if planeEdit != nil{
            if feature.kind=="reference"{setSupportDatum(feature)}
            else{notice("请选择基准面或模型平面。")}
            return
        }
        if var f=draft,f.surfaceSpec != nil{
            if f.kind=="planar",feature.kind=="sketch",f.earlier(in:doc).contains(where:{$0.id==feature.id}){
                f.setSurfaceSketch(feature);draft=f;surfacePreview(true)
            }else if f.kind=="knit"{pickSurface(Pick(id:feature.id))}
            return
        }
        if draft?.kind=="hole",holePage==1,feature.kind=="sketch"{linkHoleSketch(feature);return}
        if draft?.arraySpec != nil{toggleArraySeed(feature);return}
        if mirrorPickedFeature(feature) {return}
        if selectGuide(feature) { return }
        if feature.kind=="reference" && !feature.skip && draft==nil{
            clearSelection();selectedFeature=feature.id;info=["basis":feature.offsetBasis]
            if choosingPlane{beginSketch()}else{show(feature.name+" · 等距 "+fmt(feature.p["distance"] ?? 0)+" mm")}
            return
        }
        guard !hasCommand else{return}
        clearSelection()
        if feature.kind != "sketch", !feature.skip {
            if parts.contains(where:{$0.id==feature.id}){select(Pick(id:feature.id))}
            else if parts.contains(where:{$0.id==feature.target}){select(Pick(id:feature.target))}
        }
        selectedFeature=feature.id
        show(feature.name + "    " + feature.summary)
    }
    func choosePlane(_ plane:ReferencePlane) {
        if planeEdit != nil{setSupportDatum(plane);return}
        if draft?.arraySpec != nil{arrayDatum(plane);return}
        if draft?.mirrorSpec != nil,case .plane(let i)=mirrorSelection{
            selectMirrorPlane(MirrorPlane(axis:plane.rawValue),at:i);return
        }
        if sketching{
            if sketchDatum==plane{setPlane(plane,true)}
            else{setPlane(plane,!planeVisible(plane))}
            return
        }
        guard !busy,draft==nil else{return}
        clearSelection()
        peekPlanes=false;selectedPlane=plane
        if choosingPlane { beginSketch() }
        else { show(plane.title+" 已选中") }
    }
    func startProfile(_ command:String,toolID:String?=nil) {
        if ["cut","revolveCut"].contains(command) && parts.isEmpty { notice("请先建立需要切除的实体。");return }
        if let feature=selectedSketch {
            if command=="sketch" {editSketch(feature);if let toolID{chooseTool(toolID)}}
            else {makeProfileFeature(command,from:feature)}
            return
        }
        if focus?.face ?? -1 >= 0 && info["basis"]==nil {notice("请选择平面或基准面。");return}
        pendingFeature=command=="sketch" ? nil:command
        pendingTool=toolID
        if selectedPlane != nil || info["basis"] != nil {beginSketch()}
        else {
            choosingPlane=true
            treeVisible=true
            manager=1
            tab=6
            show("选择一个基准面或平面以绘制草图。")
        }
    }
    func beginSketch() {
        guard selectedPlane != nil || info["basis"] != nil else{return}
        let axis=Double(selectedPlane?.rawValue ?? 0)
        let id=focus?.id ?? (parts.count==1 ? parts[0].id:"")
        var f=Feature("sketch",nextName("草图"),["axis":axis,"x":0,"y":0,"z":0,"w":45,"h":28,"d":20,"profile":0],id)
        f.basis=info["basis"] as? [Double] ?? []
        if activeFeature?.kind=="reference"{f.planeID=activeFeature?.id}
        else if doc.assembly != true,let hit=focus,hit.face>=0 {f.mount(on:hit)}
        choosingPlane=false;peekPlanes=false
        zoomBox=false
        draft=f
        editing=nil
        sketching=true
        sketchBlank=true
        sketchTool=""
        quick=false
        tab=6
        manager=0
        treeVisible=true
        selectedFeature=nil
        show("编辑草图 · S 快捷栏 · ⇧S 手势轮盘 · 右键拖动选择工具")
        if let pendingTool {chooseTool(pendingTool)}
        pendingTool=nil
    }
    func nextName(_ stem:String)->String {
        var i=1
        let names=Set(doc.features.map(\.name))
        while names.contains(stem+String(i)){i+=1}
        return stem+String(i)
    }
    func chooseTool(_ id:String) {
        guard let mode=sketchTools[id] else{return}
        repeatSketchTool=""
        guard !trimming else{show("请先确定或取消剪裁。");return}
        guard sketchAnchor==nil && !slotSizing else{show("请先完成当前轮廓，或按 Esc 取消。");return}
        floatingBar="";curves.clear()
        curves.line.construction=id=="centerLine"
        curves.line.midpoint=id=="midpointLine"
        if choosingPlane {pendingTool=id;show("请为"+tool(id).title+"选择基准面。");return}
        if draft==nil {startProfile("sketch",toolID:id);return}
        guard sketching,var f=draft,f.isProfile else{notice("请先编辑草图。");return}
        manager=1;treeVisible=true;quick=false
        if !sketchBlank && f.net != nil && (lineCommands.contains(id) || id=="arc"){
            sketchTool=id;smartDimension=false;show("点选起点。");return
        }
        if !sketchBlank && sketchTool==id && (3...5).contains(mode){return}
        if !sketchBlank {
            guard checkSketch(),let solved=draft else{return}
            f=solved
            rememberSketch()
            var contours=f.contours ?? []
            if f.profileIndex != 9{contours.append(SketchContour(f))}
            f.contours=contours
            f.setPlaneOrigin()
        }
        let repeatConstruction=f.construction && f.p["rectType"]==rectangleTools.firstIndex(of:id).map(Double.init) && rectangleTools.contains(id)
        prepareRectangle(id,feature:&f)
        f.points=[]
        f.detail=repeatConstruction ? SketchDetail(construction:true):nil;f.relations=nil;f.net=nil
        sketchFreedom=nil
        sketchBlank=true
        if mode != 1{f.p["circleDia"]=nil;f.p["circleDim"]=nil}
        f.p["profile"]=Double(mode)
        f.p["center"]=["centerRect","centerSlot","polygon"].contains(id) ? 1:0
        if mode==6 || mode==7{
            f.p["d"]=mode==6 ? 8:30;f.p["span"]=20;f.p["sides"]=6;f.p["rotation"]=0
        }
        draft=f
        sketchTool=id
        adjustment=SketchAdjustment()
        smartDimension=false
        sketchAnchor=nil
        quick=false
        if drawingAngledRectangle{show(id=="center3" ? "指定中心、边的中点和角点。":"指定第一条边的两个点，再指定第三点。");return}
        if mode==6{show(id=="slot" ? "单击两个圆心，再指定槽宽。":"单击中心和一端的圆心，再指定槽宽。");return}
        if mode==7{show("指定中心和第一个顶点，在左侧调整边数。");return}
        if lineCommands.contains(id){show(id=="midpointLine" ? "选择中点，再指定端点。":"指定直线起点，或拖动绘制独立线段。");return}
        if id=="perimeterCircle"{show("依次指定圆周上的三个点。");return}
        if id=="arc"{show("依次点选起点、弧上点和终点。");return}
        show(mode>=3 ? "单击放置点，拖动调整。":"单击起点和终点，或按住左键拖动。")
    }
    func rememberSketch(){
        guard let draft,sketching else{return}
        if sketchUndo.last?.0 != draft || sketchUndo.last?.1 != sketchBlank{
            sketchUndo.append((draft,sketchBlank))
            if sketchUndo.count>60 {sketchUndo.removeFirst()}
        }
        sketchRedo=[]
    }
    func undoSketch(_ redo:Bool) {
        if transformEdit != nil{endTransform(cancel:true);return}
        if trimming && !redo && sketchUndo.count<=curves.trim.history.count{return}
        guard let draft,let item=redo ? sketchRedo.popLast():sketchUndo.popLast() else{return}
        if redo {sketchUndo.append((draft,sketchBlank))} else {sketchRedo.append((draft,sketchBlank))}
        slotSizing=false;adjustment=SketchAdjustment();smartDimension=false;self.draft=item.0
        sketchBlank=item.1
        if trimming || pickingLinks{
            curves.preview=try? item.0.unifiedNetwork()
            curves.trim.limits=[];curves.trim.stroke=[];curves.picks=[]
        }else{curves.clear()}
        sketchAnchor=nil;rectangleSecond=nil;rectangleCursor=nil
        sketchFreedom=nil
        sketchTool="";repeatSketchTool=""
        if draft.convertInner != nil || item.0.convertInner != nil{
            manager=1;treeVisible=true
            let label=redo ? "重做":"撤销"
            if let inner=item.0.convertInner{show(label+(inner ? " · 在边线上 · 所有环":" · 在边线上 · 外环"))}
            else{show(label+(item.1 ? " · 空草图":" · 独立轮廓"))}
        }
    }
    func editSketch(_ f:Feature) {
        guard !busy,!hasCommand,f.isProfile else{return}
        let source=doc.features.first{$0.id==f.sketchID} ?? f
        edit(source)
        sketching=true
        sketchBlank=false
        sketchTool=""
        tab=6
        show("编辑草图 · "+source.planeTitle)
    }
    func checkSketch()->Bool {
        guard !adjustment.active else{notice("请先确定或取消当前草图操作。");return false}
        if trimming{show("请先确定或取消剪裁。");return false}
        if sketchBlank,let last=draft?.contours?.indices.last{activateContour(last)}
        guard var f=draft, !sketchBlank,sketchAnchor==nil,!slotSizing else {notice("请完成草图轮廓。");return false}
        do {
            _=try f.solveSketch()
            try f.resolveOffsets()
            let mode=Int(f.p["profile"] ?? 0)
            if (3...5).contains(mode) && (f.points.count<3 || (mode==5 && f.points.count != 3)){throw StatusError("请完成封闭轮廓。")}
            draft=f
            return true
        }catch{notice(error.localizedDescription);return false}
    }
    func makeProfileFeature(_ command:String,from sketch:Feature) {
        if sketch.hasNetwork{
            do{_=try ([sketch]+(sketch.contours ?? []).map{$0.feature(sketch.basis)}).flatMap{try $0.wireRecords(sketch:false)}}
            catch{notice(error.localizedDescription);return}
        }
        let kind=command=="revolveCut" ? "revolve":command
        let target=sketch.target.isEmpty ? (parts.count==1 ? parts[0].id:""):sketch.target
        guard !["cut","revolveCut"].contains(command) || !target.isEmpty else{notice("在要切除的零件平面上绘制草图，或先选择该实体。");return}
        let title=["pad":"凸台-拉伸","cut":"切除-拉伸","revolve":"旋转","surface":"曲面-拉伸"][kind] ?? kind
        var f=Feature(kind,nextName(title),["depth":kind=="cut" ? -10:10,"angle":360,"solid":1,"pivot":-30,"through":kind=="cut" ? 1:0],target)
        if command=="revolveCut"{f.p["subtract"]=1;f.name=nextName("旋转切除")}
        f.useSketch(sketch)
        if !doc.features.contains(where:{$0.id==sketch.id}) { stagedSketch=sketch }
        if !target.isEmpty && kind=="pad" && !sketch.basis.isEmpty {f.p["merge"]=1}
        editing=nil
        pendingFeature=nil
        sketching=false
        choosingPlane=false
        quick=false
        tab=kind=="surface" ? 1:0
        treeVisible=true
        manager=1
        draft=f
        show(tool(kind).title+" · 输入尺寸并确认")
    }
    func finishSketch(_ kind:String?=nil) {
        guard sketching else{return}
        if kind==nil && sketchBlank && draft?.contours?.isEmpty != false && sketchAnchor==nil && editing==nil{
            cancel();return
        }
        guard checkSketch(),let current=draft else{return}
        if current.kind=="sketch",let action=kind ?? pendingFeature {
            if editing != nil {
                commitDraft { self.makeProfileFeature(action,from:current) }
            }else{makeProfileFeature(action,from:current)}
        }else if current.kind != "sketch" && editing==nil {
            sketching=false;tab=0;quick=false;refreshPreview()
        }else{
            let returningToBody=editing != nil && !parts.isEmpty &&
                (doc.absorbed.contains(current.id) || current.kind != "sketch")
            commitDraft {
                if returningToBody {
                    self.orbit?.restoreAfterSketch=true
                }else if current.kind=="sketch" {self.selectedFeature=current.id}
                self.tab=self.doc.assembly==true ? 3:0
            }
        }
    }
    func resetCommand() {
        planeEdit=nil;peekPlanes=false;hideSketchSupport=false
        transformEdit=nil
        curves.clear()
        showSurfacePreview=true;surfaceStats=""
        arrayPick = .off;arrayStation=nil;showArrayPreview=true
        mirrorSelection = .plane(0);showMirrorPreview=true
        shellEdit=ShellEdit()
        edgeSetSnapshot=nil;blendFaceSlot=nil;edgePreviewMode=0
        if sketching || tab==6 && draft?.kind=="sketch" {tab=0}
        if zoomBox{toggleZoomBox()}
        draft=nil
        editing=nil
        ribPoint=0;holePage=0;pickNeutral=false
        choosingPlane=false
        pendingFeature=nil
        pendingTool=nil
        pickingLimit=false;pickingTurn=nil
        stagedSketch=nil
        sketching=false
        repeatSketchTool=""
        sketchBlank=false
        sketchTool=""
        smartDimension=false
        sketchAnchor=nil;rectangleSecond=nil;rectangleCursor=nil
        slotSizing=false;adjustment=SketchAdjustment();sketchUndo=[];sketchRedo=[]
        sketchFreedom=nil
        quick=false
        manager=0
        floatingBar=""
        previewMesh=nil
    }
    func toggleZoomBox(){
        zoomBox.toggle()
        orbit?.guides.rect=nil;orbit?.guides.needsDisplay=true
        show(zoomBox ? "拖动方框放大局部，Esc 取消。":"就绪")
    }
    func escapeCommand() {
        if let native{native.resetPicking();return}
        if modifyingDimension != nil{modifyingDimension=nil;clearDimensionPicks();show("已取消尺寸修改。");return}
        if peekPlanes{peekPlanes=false;return}
        if transformEdit != nil{endTransform(cancel:true);return}
        if startingAssembly{manager=0;return}
        if sectionView{endSection();return}
        if zoomBox{toggleZoomBox();return}
        if pickingMate{clearSelection();show("已取消配合");return}
        if trimming{finishTrim(cancel:true);return}
        if !floatingBar.isEmpty {curves.clear();floatingBar="";show("编辑草图 · "+planeName);return}
        if sketching && !curves.picks.isEmpty{clearSketchSelection();return}
        if draft?.arraySpec != nil && arrayPick != .off{chooseArrayPick(.off);return}
        if sourceEdgeMode{finishSelectingEdges(cancel:true);return}
        if pickingTurn != nil{pickingTurn=nil;show("已取消选取");return}
        if pickingLimit, draft?.hasEndReference==true{pickingLimit=false;return}
        if adjustment.active{endAdjustment();return}
        if smartDimension && !dimensionPicks.isEmpty{
            dimensionPicks.removeLast()
            if dimensionPicks.isEmpty{dimensionCursor.move(nil)}
            show(dimensionPicks.isEmpty ? "选择要标注的对象。":"已取消上一个选择。")
            return
        }
        if editingEntity {endEntity();return}
        if sketching {
            clearSketchSelection()
            show("编辑草图 · 双击空白处退出草图")
            return
        }
        if hasCommand {cancel()}else{clearSelection();cancel()}
    }
    func refreshPreview() {
        previewJob?.cancel()
        if edgeError != nil{edgeError=nil}
        if draft?.surfaceSpec != nil && !showSurfacePreview{previewMesh=nil;return}
        if draft?.arraySpec != nil && !showArrayPreview{previewMesh=nil;return}
        if draft?.mirrorSpec != nil && !showMirrorPreview{previewMesh=nil;return}
        guard !sketching,let f=draft,(planeEdit != nil && planeEdit?.cleared==false) || profileCommands.contains(f.kind) || f.usesCutter || f.kind=="hole" || f.edgeTreatment || f.surfaceSpec != nil || f.arraySpec != nil || f.mirrorSpec != nil || f.kind=="shell" || f.kind=="draft" || f.bodyOperation || f.usesGuideEditor || f.kind=="curve",
              let record=try? f.buildRecord(in:doc,previewTarget:parts.first(where:{$0.id==f.target}))
        else{if previewMesh != nil{previewMesh=nil};return}
        let choosingEdges=sourceEdgeMode || sourceWallMode,previewStyle=edgePreviewMode
        if f.edgeTreatment && !choosingEdges && previewStyle==2{previewMesh=nil;return}
        let baseKernel = kernel
        let before = doc.features.firstIndex { $0.id == f.id } ?? doc.activeCount
        let job=DispatchWorkItem { [weak self] in
            let r:Dict
            if choosingEdges{
                r=baseKernel.request(["action":"edgeSource","id":f.target,"indices":f.kind=="shell" ? []:f.edgeIndices,"before":before])
            }else if f.surfaceSpec != nil{
                r=baseKernel.request(["action":"surfacePreview","feature":record,"before":before])
            }else if f.kind=="hole" && f.usesHoleSpec{
                r=baseKernel.request(["action":"holePreview","feature":record,"before":before])
            }else if f.arraySpec != nil{
                r=baseKernel.request(["action":"arrayPreview","feature":record,"before":before])
            }else if f.mirrorSpec != nil{
                r=baseKernel.request(["action":"mirrorPreview","feature":record,"before":before])
            }else if f.kind=="shell"{
                r=baseKernel.request(["action":"shellPreview","feature":record,"before":before])
            }else if f.limited || f.hasRotationRefs{
                r=baseKernel.request(["action":"endPreview","feature":record,"before":before])
            }else if f.edgeTreatment{
                r=baseKernel.request(["action":"edgePreview","feature":record,"before":before])
            }else if f.previewsBody{
                r=baseKernel.request(["action":f.kind=="draft" ? "draftPreview":"directPreview","feature":record,"before":before])
            }else{r=AxisKernel().request(["action":"preview","feature":record])}
            DispatchQueue.main.async {
                guard let self,self.draft==f,!self.sketching,self.planeEdit?.cleared != true,(self.sourceEdgeMode || self.sourceWallMode)==choosingEdges,self.edgePreviewMode==previewStyle else{return}
                if f.surfaceSpec != nil{
                    guard self.showSurfacePreview else{return}
                    self.edgeError=r["error"] as? String
                    let count=r["faces"] as? Int ?? 0,free=r["free"] as? Int ?? 0,vol=r["volume"] as? Double ?? 0
                    self.surfaceStats=String(count)+" 个面 · "+String(free)+" 条开口边"+(vol>0 ? " · "+fmt(vol)+" mm³":"")
                }
                if f.arraySpec != nil && !self.showArrayPreview{return}
                if f.mirrorSpec != nil && !self.showMirrorPreview{return}
                if f.edgeTreatment || f.usesHoleSpec || f.kind=="shell" || f.arraySpec != nil || f.mirrorSpec != nil{self.edgeError=r["error"] as? String}
                self.previewMesh=r["mesh"] as? Dict
                self.previewID += 1
            }
        }
        previewJob=job
        // Debounce repeated feature edits only. Picking source edges and
        // dragging the depth or radius handle still need immediate feedback.
        let delayed=UserDefaults.standard.bool(forKey:"AxisDelayPreview") && !choosingEdges &&
            orbit?.depthDrag==nil && orbit?.blendDrag==nil
        queue.asyncAfter(deadline:.now()+(delayed ? 0.32:0.08),execute:job)
    }
}
