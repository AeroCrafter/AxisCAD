import SwiftUI
import Cocoa
import SceneKit
import UniformTypeIdentifiers

final class Studio:ObservableObject {
    let kernel=AxisKernel(), queue=DispatchQueue(label:"axis.kernel",qos:.userInitiated)
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("Axis-"+UUID().uuidString)
    @Published var doc=Project()
    @Published var parts=[Piece]()
    @Published var draft:Feature? { didSet { refreshPreview() } }
    @Published var manager=0
    @Published var taskPane=""
    @Published var floatingBar=""
    var shortcutPopover:NSPopover?
    @Published var selectedFeature:String?
    @Published var selectedPlane:ReferencePlane?
    @Published var choosingPlane=false
    @Published var outlines=[Piece]()
    @Published var boxIDs=Set<String>()
    @Published var sketchTool=""
    @Published var smartDimension=false
    @Published var sketchBlank=false
    @Published var snap=true
    @Published var sketchAnchor:CGPoint?
    @Published var slotSizing=false
    @Published var offsetting=false
    @Published var previewMesh:Dict?
    @Published var previewID=0
    @Published var wireframe=false
    var sketchUndo=[(Feature,Bool)](),sketchRedo=[(Feature,Bool)]()
    var previewJob:DispatchWorkItem?
    var stagedSketch:Feature?
    var pendingFeature:String?
    var pendingTool:String?
    @Published var editing:String?
    @Published var tab=0
    @Published var focus:Pick?
    @Published var second:Pick?
    @Published var info=Dict()
    @Published var url:URL?
    @Published var name="零件1"
    @Published var status="就绪"
    @Published var problem=""
    @Published var busy=false
    @Published var drawEdges=true
    @Published var grid=false
    @Published var ghost=false
    @Published var exploded=0.0
    @Published var panel=""
    @Published var panelData=Dict()
    @Published var measure=""
    @Published var pickingPair=false
    @Published var solo=""
    @Published var search=""
    @Published var quick=false
    @Published var dirty=false
    @Published var sketching=false
    @Published var inlineField=""
    @Published var fitRequest=0
    @Published var orientation=0
    @Published var viewID=0
    weak var orbit:OrbitView?
    var repeatCommand:String?
    @Published var treeVisible=true
    @Published var ribbonVisible=true
    @Published var sketchZoom=1.0
    @Published var showPalette=false
    @Published var escapeCount=0
    @Published var history=[Project]()
    @Published var future=[Project]()
    @Published var sketchFreedom:Int?
    @Published var mateInfo=Dict()
    @Published var waiting:UUID?
    var onDone:(()->Void)?
    var selection:Piece?{parts.first{$0.id==focus?.id}}
    var showing:[Piece]{parts.filter{ !doc.hidden.contains($0.id) && (solo.isEmpty || $0.id==solo)}}
    var basename:String {url?.deletingPathExtension().lastPathComponent ?? name}
    init(){try? FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)}
    func notice(_ s:String){problem=s;status="请检查输入"}
    func clearSelection(){selectedFeature=nil;selectedPlane=nil;boxIDs=[];focus=nil;second=nil;info=[:];measure="";pickingPair=false}
    func show(_ s:String){status=s;problem=""}
    func run(_ req:Dict, _ message:String,_ completion:@escaping(Dict)->Void){
        guard !busy else{return}
        busy=true;show(message)
        queue.async{[self] in
            let result=kernel.request(req)
            DispatchQueue.main.async{[self] in
                busy=false
                if let err=result["error"] as? String{notice(err)}else{completion(result)}
                onDone?()
            }
        }
    }
    func rebuild(_ submitted:Project,mode:Int=0,fit:Bool=false,success:(()->Void)?=nil){
        guard !busy else{return}
        do {
            var next=submitted
            for i in next.features.indices where !next.features[i].skip {
                let f=next.features[i]
                if f.kind=="strip"{
                    guard f.points.allSatisfy({$0.count==3}), (f.openings ?? []).allSatisfy({$0.count==5 && $0.allSatisfy({$0.isFinite && abs($0)<1e6})}) else{throw StatusError("无效的折弯或孔槽表")}
                }
                guard f.points.allSatisfy({$0.count>=2 && $0.allSatisfy({$0.isFinite && abs($0)<1e6})}),
                      f.p.values.allSatisfy({$0.isFinite && abs($0)<1e6}),
                      f.basis.isEmpty || f.basis.count==9 else {throw StatusError("模型含缺失或不合理的参数")}
                try next.resolveSketch(at:i)
            }
            var records=[Dict]()
            for op in next.features{
                var path=""
                if op.kind=="import" {
                    guard let data=next.assets[op.asset],UUID(uuidString:op.id) != nil,["step","stp","igs","iges","brep"].contains(op.asset.components(separatedBy:".").last ?? "") else {throw StatusError("项目内缺少导入数据或文件格式无效。")}
                    let file=temp.appendingPathComponent(op.id+"."+(op.asset.components(separatedBy:".").last ?? "step"))
                    if !FileManager.default.fileExists(atPath:file.path){try data.write(to:file,options:.atomic)}
                    path=file.path
                }
                records.append(try op.buildRecord(in:next,file:path))
            }
            run(["action":"build","features":records],"几何重建中…"){[self] res in
                let rows=res["bodies"] as? [Dict] ?? []
                if mode==0 {history.append(doc);future=[]}
                if mode==1 {future.append(doc);_ = history.popLast()}
                if mode==2 {history.append(doc);_ = future.popLast()}
                if mode==3 {history=[];future=[]}
                if history.count>60{history.removeFirst()}
                if mode != 4{dirty=mode != 3}
                mateInfo=res["mates"] as? Dict ?? [:];sketchFreedom=nil
                let pending=draft
                let sketches=Set(next.features.filter{$0.kind=="sketch"}.map(\.id))
                let geometry=rows.map(Piece.init)
                doc=next
                outlines=geometry.filter{sketches.contains($0.id)}
                parts=geometry.filter{!sketches.contains($0.id)}.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
                resetCommand()
                solo=""
                clearSelection();exploded=0
                if mode==3{repeatCommand=nil;search="";taskPane="";tab=next.assembly==true ? 3:0}
                if mode==0 && next.assembly==true && submitted.features.last?.kind=="import"{tab=3}
                if let op=pending,mode==0{
                    if !["delete","import","resize","push"].contains(op.kind){repeatCommand=op.kind}
                    let id=parts.first{$0.id==op.id}?.id ?? parts.first{$0.id==op.target}?.id
                    if id != nil,op.kind != "sketch"{selectedFeature=op.id}
                }
                show("重建完成")
                if fit || parts.count==1 && next.features.count<=2 || parts.isEmpty{orient(0)}
                viewID += 1;success?()
            }
        }catch{notice(error.localizedDescription)}
    }
    func historyStep(_ forward:Bool){
        if sketching{undoSketch(forward);return}
        guard !hasCommand else{notice("请先确认或取消当前操作。");return}
        if let item=forward ? future.last:history.last{rebuild(item,mode:forward ? 2:1)}}
    func orient(_ i:Int){orientation=i;fitRequest+=1}
    func openSample(_ i:Int){
        guard canDiscard() else{return}
        let a:[(Project,String)]=[(.demo(),"法兰安装板"),(.fixture(),"定位轴装配"),(.skin(),"变截面放样"),(.sheet(),"U 形支架"),(Project(),"零件1"),(.constrained(),"全约束矩形"),(.closedLoop(),"三层闭环装配"),(.strip(),"异向折弯支架"),(.coupling(),"双槽联轴盘")]
        rebuild(a[i].0,mode:3,fit:true){self.url=nil;self.name=a[i].1}
    }
    func canDiscard()->Bool{
        if busy{return false}
        if !dirty && draft==nil{return true}
        let a=NSAlert();a.messageText="先保存当前设计？";a.informativeText=draft==nil ? "当前项目含未保存的修改。":"草稿还没有应用。取消并点「应用」后才能把草稿写入项目。"
        if draft==nil{a.addButton(withTitle:"保存")}
        a.addButton(withTitle:"取消");a.addButton(withTitle:"放弃修改")
        let r=a.runModal()
        if draft != nil{return r == .alertSecondButtonReturn}
        if r == .alertFirstButtonReturn {save();return !dirty}
        return r == .alertThirdButtonReturn
    }
    private func remember(_ file:URL){
        #if !AXIS_TEST
        NSDocumentController.shared.noteNewRecentDocumentURL(file)
        #endif
    }
    func save(asCopy:Bool=false){
        guard !busy else{return}
        if draft != nil{notice("先应用或取消当前特征。");return}
        var f=url
        if asCopy||f==nil{
            let s=NSSavePanel();s.nameFieldStringValue=basename+".axis";s.allowedContentTypes=[UTType(filenameExtension:"axis") ?? .data]
            guard s.runModal() == .OK else{return};f=s.url
        }
        if let dst=f{do{
            var out=doc;out.revision=doc.fileRevision;var active=Set(doc.features.map{$0.asset})
            for config in (doc.configurations ?? [:]).values {active.formUnion(config.features.map{$0.asset})}
            out.assets=doc.assets.filter{active.contains($0.key)}
            try JSONEncoder().encode(out).write(to:dst,options:.atomic)
            remember(dst);url=dst;dirty=false;show("已保存 \(dst.lastPathComponent)")
        }catch{notice(error.localizedDescription)}}
    }
    func open(_ file:URL?=nil,append:Bool=false){
        var u=file
        if u==nil{
            let p=NSOpenPanel();p.allowsMultipleSelection=false
            let formats=["step","stp","brep","igs","iges"]+(append ? []:["axis"])
            p.allowedContentTypes=formats.compactMap{UTType(filenameExtension:$0)}
            guard p.runModal() == .OK else{return};u=p.url
        }
        guard let file=u,!busy,append || canDiscard() else{return}
        if append && hasCommand{notice("请先完成当前操作。");return}
        let ext=file.pathExtension.lowercased()
        do{
            if ext=="axis"{
                let project=try JSONDecoder().decode(Project.self,from:Data(contentsOf:file))
                guard (1...2).contains(project.revision),Set(project.features.map{$0.id}).count==project.features.count else{throw StatusError("项目版本或特征 ID 无效。")}
                rebuild(project,mode:3,fit:true){self.remember(file);self.url=file;self.name=file.deletingPathExtension().lastPathComponent}
                return
            }
            guard ["step","stp","iges","igs","brep"].contains(ext) else{throw StatusError("支持 STEP、IGES、BREP 和 .axis 项目。原生 SLDPRT 请在 2024 中另存为 STEP。")}
            var op=Feature("import",file.deletingPathExtension().lastPathComponent)
            var next=append ? doc:Project()
            op.asset=op.id+"."+ext
            next.assets[op.asset]=try Data(contentsOf:file);next.features.append(op);if append{next.assembly=true}
            rebuild(next,mode:append ? 0:3,fit:true){if !append{self.remember(file);self.url=nil;self.name=op.name}}
        }catch{notice(error.localizedDescription)}
    }
    func select(_ pick:Pick?,pair:Bool=false){
        guard !busy else{return}
        guard let hit=pick else{clearSelection();return}
        problem=""
        if let a=focus,(pair||pickingPair),hit != a{
            second=hit;pickingPair=false;measurePair();return
        }
        boxIDs=[];selectedPlane=nil;selectedFeature=nil;focus=hit;second=nil;measure="";info=[:]
        let r=kernel.request(["action":"info","id":hit.id,"face":hit.face,"point":hit.point])
        if let e=r["error"] as? String{notice(e)}else{info=r;status=hit.face>=0 ? "已选面 · Ctrl 加选":"已选实体"}
        if choosingPlane {
            if info["basis"] != nil {beginSketch()}else{notice("请选择平面。")}
        }
    }
    func measurePair(_ collision:Bool=false){
        guard let a=focus,let b=second else{pickingPair=true;show("选第一处，按住 ⇧ 加选");return}
        if collision && a.id==b.id{notice("干涉检查需要两个不同实体");return}
        run(["action":collision ? "collision":"measure","id":a.id,"face":a.face,"other":b.id,"ref":b.face],"计算中…"){[self] r in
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
    func cancel(){resetCommand();problem="";showPalette=false;pickingPair=false;escapeCount+=1;status="就绪"}
    func edit(_ f:Feature){
        guard f.kind != "import" else{notice("导入件可继续加孔、切除、圆角和移动。原始特征历史不在 STEP 中。");return}
        guard !hasCommand,!busy else{return}
        cancel();sketching=f.kind=="sketch";draft=f;editing=f.id;manager=1;treeVisible=true
        if sketching {tab=6}
        status="编辑 \(f.name)"
    }
    func change(_ i:Int,delete:Bool=false){
        var next=doc;guard !hasCommand,next.features.indices.contains(i) else{return}
        if delete{next.features.remove(at:i)}else{next.features[i].skip.toggle()}
        rebuild(next)
    }
    func apply(){
        if sketching {finishSketch();return}
        commitDraft()
    }
    func commitDraft(_ success:(()->Void)?=nil) {
        guard let f=draft,!busy else{return}
        if ["count","rows"].contains(where:{ if let d=f.p[$0]{return d.rounded() != d};return false}){notice("阵列数必须是整数。");return}
        var next=doc
        if let k=editing,let i=doc.features.firstIndex(where:{$0.id==k}){next.features[i]=f}
        else{
            if let stagedSketch{next.features.append(stagedSketch)}
            next.features.append(f)
        }
        rebuild(next,success:success)
    }
    func visibility(_ key:String){
        if doc.hidden.contains(key){doc.hidden.remove(key)}else{doc.hidden.insert(key)}
        dirty=true;viewID+=1
    }
    func trigger(_ k:String){
        guard !busy else{return}
        showPalette=false;floatingBar="";problem=""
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
        if k=="sketchOffset"{
            guard sketching,!sketchBlank,sketchAnchor==nil,!slotSizing,let f=draft,[0,1,6,7].contains(f.profileIndex) else{notice("请先选择矩形、圆、直槽口或正多边形。");return}
            treeVisible=true;manager=1;quick=false;smartDimension=false;sketchTool=""
            offsetting.toggle();return
        }
        if k=="smart" || k=="relations" || k=="solve" {
            guard sketching else{notice("请先编辑草图。");return}
            guard sketchAnchor==nil,!slotSizing else{notice("请先完成轮廓，或按 Esc 取消。");return}
            offsetting=false
            manager=1;treeVisible=true;quick=false
            if k=="smart" {sketchTool="";smartDimension.toggle();show("选择矩形边、圆或线段以输入尺寸。")}
            if k=="solve" {solveDraft()}
            return
        }
        if hasCommand && k != "dim" {notice("请先完成或取消当前操作。");return}
        switch k {
        case "mass":massProperties();return
        case "material":panel="material";return
        case "sweepCut","loftCut":
            guard let target=focus?.id ?? (parts.count==1 ? parts[0].id:nil) else{notice("请选择要切除的目标实体。");return}
            trigger(k=="sweepCut" ? "sweep":"loft")
            draft?.name=tool(k).title
            draft?.target=target;draft?.p["subtract"]=1;return
        case "dim":
            if draft==nil,let feature=activeFeature,feature.kind != "import" {edit(feature)}
            if draft==nil{
                let ids=doc.features.filter{$0.id==focus?.id || $0.target==focus?.id}
                let sel=ids.last(where:{$0.kind=="hole" && info["diameter"] != nil && (abs(($0.p["d"] ?? -1)-(info["diameter"] as? Double ?? -2))<0.05 || abs(($0.p["head"] ?? -1)-(info["diameter"] as? Double ?? -2))<0.05)})
                let f=sel ?? ids.first(where:{$0.kind != "import" && !$0.dims.isEmpty}) ?? (focus==nil ? doc.features.last:nil)
                if let f{edit(f)}else if let hit=focus{
                    guard hit.face>=0 else{notice("在视图中点选平面或圆柱面，然后按 D。");return}
                    trigger("push")
                    guard draft != nil else{return}
                }
            }
            guard draft != nil else{notice("请选择一个可编辑特征。");return}
            manager=1;treeVisible=true;quick.toggle();return
        case "measure":measurePair();return
        case "collision":measurePair(true);return
        case "insert":open(append:true);return
        case "explode":exploded=exploded>0 ? 0:0.48;return
        case "isolate":solo = solo.isEmpty ? (focus?.id ?? ""):"";viewID+=1;return
        case "flow","flow3":guard focus != nil || parts.count==1 else{notice("请先选择一个实体");return};panelData=[:];panel=k;return
        case "flat","flatDXF":
            guard let f=doc.features.last(where:{["strip","sheet"].contains($0.kind) && !$0.skip && (focus==nil || focus?.id==$0.id)}) else{notice("请先插入折弯板。");return}
            if k=="flatDXF"{flatExport(f);return}
            var q=f;q.p["flat"]=(q.p["flat"]==1 ? 0:1);draft=q;editing=q.id;apply();return
        case "drawing","step","assembly","stl","iges","brep","group","bom":export(k);return
        default:break
        }
        let selected=focus?.id ?? (parts.count==1 ? parts[0].id:"")
        if ["push","cut","hole","fillet","chamfer","shell","linear","radial","mirror","boolean","offset","move","mate","section","delete","paint"].contains(k)&&selected.isEmpty{notice("先选择要操作的实体。");return}
        if ["mate","boolean"].contains(k) && (second==nil || second?.id==selected){pickingPair=true;notice("用 ⇧ 选中两个对象后重试");return}
        if k=="mate" && ((focus?.face ?? -1)<0 || (second?.face ?? -1)<0){notice("在模型上选两个平面或两个圆柱面。");return}
        var q=Feature(k,tool(k).title,[:],selected)
        q.other=second?.id ?? ""
        q.p=["axis":0,"x":0,"y":0,"z":0,"face":Double(focus?.face ?? -1),"ref":Double(second?.face ?? -1),"edge":info["edge"] as? Double ?? 0]
        func add(_ p:Params){q.p.merge(p){_,b in b}}
        if ["pad","sketch","surface","cut","hole"].contains(k),let basis=info["basis"] as? [Double]{q.basis=basis}
        switch k{
        case "push":
            if let d=info["diameter"] as? Double,info["type"] as? String=="圆柱面"{
                q.kind="resize";q.name="修改圆柱直径";add(["d":d])
            }else if info["basis"] != nil{add(["distance":1])}
            else{notice("请先在实体上选平面或圆柱面");return}
        case "mate":add(["angle":90,"mode":0,"gap":0])
        case "loft":q.points=sections0;add(["solid":1])
        case "sweep","curve":q.points=sweep0;add(["solid":1,"d":5,"spline":1])
        case "sphere":add(["d":25])
        case "linear","radial":
            add(["count":4,"angle":360,"dx":35,"dy":0,"dz":0,"rows":1,"pitch":30])
            if let seed=activeFeature,seed.cutter,!seed.skip,seed.target==selected{q.selectSource(seed)}
        case "move":add(["rx":0,"ry":0,"rz":0])
        case "fillet","chamfer":add(["r":1,"edges":(q.p["edge"] ?? 0)>0 ? 0:1])
        case "strip":q.points=[[90,2,18],[-90,2,22]];add(["w":50,"h":30,"t":1.5,"k":0.4])
        case "sheet":add(["w":68,"h":42,"t":1.5,"r":3,"leg":18,"angle":90,"k":0.40,"bends":2])
        case "hole":add(["d":4,"px":37,"py":17,"depth":5,"through":1,"head":0,"recess":2])
        case "shell","offset":add(["t":1])
        case "delete":q.name="移除实体"
        default:break
        }
        sketchFreedom=nil;draft=q;editing=nil;quick=false;sketching=false;manager=1;treeVisible=true
        status=q.name+" · Esc 取消"
    }
    func simulate(_ re:Double,_ steps:Double,_ plane:Int,_ station:Double){
        guard let id=focus?.id ?? parts.first?.id else{return}
        run(["action":"flow","id":id,"re":re,"steps":steps,"plane":plane,"fraction":station],"求解二维截面…"){[self] out in panelData=out;show("二维求解结束 · 检查相对变化")}
    }
}
