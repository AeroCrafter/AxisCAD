#if AXIS_TEST
import AppKit

/// Dispatch through the same Studio entry point as the ribbon. Each case
/// receives a fresh document. Report a missing effect rather than marking a
/// command as successful merely because an action exists.
func commandAudit(_ s:Studio,dir:URL,input:@escaping (NSView)->SketchPointerView?) {
    typealias Check=()->Bool
    struct Audit {
        let key:String
        let project:Project
        let prepare:()->Void
        let run:()->Void
        let verify:Check
        let evidence:String
        var steps:[()throws->Void]=[]
    }
    var cases=[Audit]()
    let empty=Project()
    let stock=Feature("pad","试件",["w":100,"h":80,"depth":20],"","plate")
    let single=Project(features:[stock])
    let pair=Project(features:[stock,Feature("pad","滑块",["w":20,"h":30,"depth":10,"x":47],"","slider")],assembly:true)
    let file=dir.appendingPathComponent("input.axis")
    try! single.archiveData().write(to:file)
    func add(_ id:String,_ doc:Project,_ note:String,prepare:@escaping()->Void={},run:@escaping()->Void,verify:@escaping Check){
        cases.append(Audit(key:id,project:doc,prepare:prepare,run:run,verify:verify,evidence:note))
    }
    func exercise(_ key:String,_ model:Project,_ note:String,prepare:@escaping()->Void={},steps:[()throws->Void]){
        cases.append(Audit(key:key,project:model,prepare:prepare,run:{},verify:{true},evidence:note,steps:steps))
    }
    let controls=AuditControls(s,dir)
    func require(_ ok:Bool,_ message:String)throws{if !ok{throw StatusError(message)}}
    func click(_ x:Double,_ y:Double){
        guard let window=s.ownerWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),let root=window.contentView else{preconditionFailure("Missing test window")}
        root.layoutSubtreeIfNeeded()
        guard let view=input(root),view.bounds.width>1 else{preconditionFailure("Missing sketch pointer for window event")}
        let p=s.sketchCamera.projection.screen(CGPoint(x:x,y:y))
        for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
            let event=NSEvent.mouseEvent(with:kind,location:view.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            window.sendEvent(event)
        }
    }
    func face(_ id:String="plate",_ z:Double=20)->Pick?{
        for i in 0..<6{
            let d=s.kernel.request(["action":"info","id":id,"face":i,"point":[0,0,z]])
            if let basis=d["basis"] as? [Double],abs(basis[2]-z)<1e-6{return Pick(id:id,face:i,point:[0,0,z])}
        }
        return nil
    }
    func volume()->Double{
        let v=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
        return v["volume"] as? Double ?? 0
    }
    func freshSketch(){s.choosePlane(.top);s.trigger("sketch")}
    func rectangle(){freshSketch();s.trigger("centerRect");s.draft?.p["w"]=50;s.draft?.p["h"]=32;s.sketchBlank=false;s.sketchTool=""}
    add("sketch",empty,"选面进入草图",run:freshSketch,verify:{s.sketching && s.draft?.kind=="sketch"})
    for (key,mode) in sketchTools.sorted(by:{$0.key<$1.key}){
        add(key,empty,"窗口落点并退出草图，检查内核轮廓",prepare:freshSketch,run:{
            s.trigger(key)
            switch mode{
            case 1 where key=="perimeterCircle":click(10,0);click(0,10);click(-10,0)
            case 3 where rectangleTools.contains(key):click(-18,-12);click(14,0);click(10,12)
            case 3:click(-20,0);click(20,0);s.escapeCommand()
            case 4:click(-16,-6);click(14,-12);click(16,13);click(-17,15);s.escapeCommand()
            case 5:click(-20,0);click(0,20);click(20,0)
            case 6:click(-14,0);click(14,0);click(4,7)
            default:click(-10,-10);click(15,12)
            }
            s.apply()
        },verify:{
            guard let f=s.doc.features.last,let bytes=s.outlines.first?.surf["lines"] as? Data,!bytes.isEmpty else{return false}
            if key=="centerLine"{return f.net?.edges.first?.guide==true}
            if key=="midpointLine",let g=f.net,let e=g.edges.first{return g.nodes[e.a]==UV(-60,0) && g.nodes[e.b]==UV(20,0)}
            if key=="perimeterCircle"{return abs((f.p["d"] ?? 0)-20)<0.001 && f.sketchOffset == .zero}
            if mode==3 && rectangleTools.contains(key){
                guard f.points.count==4 else{return false}
                let p=f.points.map{UV($0[0],$0[1])}
                let u=p[1]-p[0],v=p[2]-p[1]
                return (p[0]+p[2]-p[1]-p[3]).mag<0.0001 && abs(u.cross2(v))>1 &&
                    (key=="parallelogram" || abs(u.x*v.x+u.y*v.y)<0.0001)
            }
            if mode==3 || mode==5{return f.net?.edges.count==1 && (f.net?.edges.first?.center != nil)==(mode==5)}
            return f.profileIndex==mode
        })
    }
    exercise("smart",empty,"在矩形边上输入宽度 64，回车、撤销、重做并拉伸 8 mm，体积 16384 mm³",prepare:rectangle,steps:[
        {s.trigger("smart");click(0,16);click(0,26)},
        {try controls.enter("64")},
        {try require(s.draft?.p["w"]==64,"未写入宽度");s.historyStep(false)},
        {try require(s.draft?.p["w"]==50,"撤销尺寸失败");s.historyStep(true)},
        {try require(s.draft?.p["w"]==64,"重做尺寸失败");s.trigger("pad")},
        {try require(s.draft?.kind=="pad","未进入拉伸");s.draft?.p["depth"]=8;s.apply()},
        {try require(abs(volume()-16384)<0.001,"拉伸体积错误")}
    ])
    for key in ["convert","convertAll"]{
        add(key,single,"从平面提取边界，校验宽高和转换关联范围",run:{s.select(face());s.trigger(key)},verify:{
            guard let f=s.draft else{return false}
            return s.sketching && !s.sketchBlank && f.convertInner==(key=="convertAll") && abs((f.p["w"] ?? 0)*(f.p["h"] ?? 0)-8000)<1e-5
        })
    }
    add("sketchOffset",empty,"追踪等距关系",prepare:rectangle,run:{s.trigger("sketchOffset");s.adjustment.distance=3;s.apply()},verify:{s.draft?.linkedOffset==true})
    add("sketchFillet",empty,"检查四个真实圆角",prepare:rectangle,run:{s.trigger("sketchFillet");s.adjustment.selected=Set(0..<4);s.apply()},verify:{s.draft?.detail?.radii.count==4})
    exercise("construction",empty,"把矩形转为构造线，在内部画圆，验证只有圆参与 5 mm 拉伸",prepare:rectangle,steps:[
        {s.trigger("construction");try require(s.draft?.construction==true,"构造线未生效")
            s.trigger("circle");click(0,0);click(10,0);s.trigger("pad")},
        {try require(s.draft?.kind=="pad","未进入拉伸");s.draft?.p["depth"]=5;s.apply()},
        {try require(abs(volume()-500*Double.pi)<0.001,"构造矩形参与了拉伸")}
    ])
    exercise("snap",empty,"开关网格捕捉后在相同位置点选，核对两个实际端点",prepare:freshSketch,steps:[
        {s.snap=true;s.curves.automatic=false;s.trigger("line");click(5.35,6.28);click(18.33,9.32);s.escapeCommand()},
        {try require(s.draft?.net?.nodes.first==UV(5,6),"未捕捉整数网格")
            s.trigger("snap");s.trigger("line");click(5.35,6.28);click(18.33,9.32);s.escapeCommand()},
        {defer{s.snap=true;s.curves.automatic=true}
            guard let g=s.draft?.net,g.edges.count==2 else{throw StatusError("第二条线没有生成")}
            try require((g.nodes[g.edges[1].a]-UV(5.35,6.28)).mag<0.02,"关闭捕捉后仍吸附整数网格")}
    ])
    exercise("autoRelations",empty,"画两条水平线，分别检查启用和禁用后的实际水平关系",prepare:freshSketch,steps:[
        {s.curves.automatic=true;s.trigger("autoRelations");s.trigger("line");click(-10,0);click(10,0);s.escapeCommand()},
        {try require(s.draft?.net?.links.isEmpty==true,"关闭后仍创建关系");s.trigger("autoRelations")
            s.trigger("line");click(-10,10);click(10,10);s.escapeCommand()},
        {try require(s.draft?.net?.links.map(\.kind)==[.horizontal],"启用后没有自动添加水平关系")}
    ])
    add("addRelation",empty,"窗口选边并添加长度约束",prepare:{rectangle();s.trigger("addRelation")},run:{
        click(0,-16);s.applyLink(.length,value:52)
    },verify:{
        guard let g=s.draft?.net,let link=g.links.first(where:{$0.kind == .length}),case .edge(let i)?=link.picks.first else{return false}
        return abs(g.curve(g.edges[i]).length-52)<1e-5
    })
    add("relations",empty,"窗口选取一个顶点并固定",prepare:{rectangle();s.trigger("relations")},run:{
        click(-25,-16);s.applyLink(.fixed)
    },verify:{s.draft?.net?.links.contains(where:{$0.kind == .fixed && $0.lock.count==1})==true})
    add("solve",empty,"转换矩形并求解到零自由度",prepare:rectangle,run:{s.draft?.rectangleRelations();s.trigger("solve")},verify:{s.sketchFreedom==0})
    for key in ["extend","trim"]{
        add(key,empty,"窗口点击后检查实际端点",prepare:{
            freshSketch()
            var net=SketchNetwork()
            net.append(PlanarCurve(a:UV(-20,0),b:UV(key=="extend" ? 0:20,0)))
            net.append(PlanarCurve(a:UV(10,-8),b:UV(10,8)))
            s.draft?.adopt(net);s.sketchBlank=false
            s.trigger(key)
            if key=="trim"{s.changeTrimMode(.closest)}
        },run:{
            click(key=="trim" ? 16:-2,0);s.apply()
        },verify:{
            guard let g=s.draft?.net,let edge=g.edges.first else{return false}
            return abs(g.curve(edge).length-30)<1e-5
        })
    }
    let stockVolume=160000.0
    for key in ["pad","cut","revolve","revolveCut","surface"]{
        let subtract=key=="cut" || key=="revolveCut"
        add(key,subtract ? single:empty,"草图生成特征，检查曲面或体积",run:{
            s.choosePlane(key.hasPrefix("revolve") ? .front:.top);s.trigger(key)
            s.trigger("circle");s.sketchBlank=false
            s.draft?.p["x"]=12;s.draft?.p["d"]=4
            if key.hasPrefix("revolve"){s.draft?.p["z"]=10}
            s.apply()
            if key.hasPrefix("revolve"){s.draft?.p["pivot"] = -12}
            s.apply()
        },verify:{
            if key=="surface"{return s.parts.first?.surf["verts"] as? Data != nil}
            return s.doc.features.count>=2 && (subtract ? volume()<stockVolume:volume()>0)
        })
    }
    for key in ["hole","push","fillet","chamfer","draft","shell","offset","mirror","section","linear","radial","scale","sweepCut","loftCut","move","duplicate","paint"]{
        add(key,single,"提交并重建试件，检查特征历史和输出",run:{
            if ["push","shell","draft","hole"].contains(key){s.select(face())}
            s.trigger(key)
            if key=="draft"{s.draft?.draftFaces=[0,1,2,3]}
            if key=="section"{s.draft?.p["z"]=10}
            if key=="move"{s.draft?.p["x"]=13}
            if key=="radial"{s.draft?.p["x"]=120}
            if key=="linear"{s.draft?.p["spacing"]=120}
            if key=="paint"{s.draft?.finish=Finish.library[5];s.draft?.color=Finish.library[5].color}
            s.apply()
        },verify:{
            guard s.doc.features.count==2,!s.parts.isEmpty else{return false}
            switch key{
            case "hole","shell","sweepCut","loftCut","fillet","chamfer":return volume()<stockVolume
            case "move":return abs(s.parts[0].lo[0]+37)<1e-3
            case "mirror","duplicate","section":return s.parts.count==2
            case "paint":return s.look(s.parts[0]).body?.title==Finish.library[5].title
            default:return abs(volume()-stockVolume)>1e-4
            }
        })
    }
    for key in ["helix","curve","reference","sphere","strip","sheet","loft","sweep"]{
        add(key,empty,"提交特征并检查几何输出",run:{s.trigger(key);s.apply()},verify:{
            s.doc.features.last?.kind==key && !s.parts.isEmpty || s.outlines.first?.id==s.doc.features.last?.id && !s.outlines.isEmpty
        })
    }
    let sheet=Project(features:[Feature("sheet","折弯板",["w":68,"h":42,"t":1.5,"r":3,"leg":18,"angle":90,"k":0.4],"","fold")])
    add("flat",sheet,"展开折弯板并检查厚度",run:{s.trigger("flat")},verify:{s.doc.features[0].p["flat"]==1 && s.visibleSize[2]<1.51})
    exercise("instant",single,"点拉伸端面，关闭和启用箭头，取消一次，再拖深度 20 → 26 mm，验证体积及撤销",steps:[
        {s.instant3D=true;s.select(face());s.trigger("instant")},
        {try require(s.orbit?.depthHandle==nil && !s.instant3D,"关闭后仍有拖动箭头");s.trigger("instant")},
        {try controls.dragDepth(4,cancel:true)},
        {try require(s.draft==nil && s.history.isEmpty && abs(volume()-stockVolume)<0.001,"取消后模型改变")
            s.selectFeature(stock)},
        {try controls.dragDepth(6,cancel:false)},
        {try require(s.draft==nil && s.history.count==1 && abs(volume()-208000)<0.001,"松手未形成正确实体");s.historyStep(false)},
        {try require(abs(volume()-stockVolume)<0.001,"撤销拖动失败");s.edit(stock)},
        {try controls.dragDepth(3,cancel:true)
            try require(s.editing==stock.id && s.draft?.p["depth"]==20,"取消拖动应保留原有草稿")
            try controls.dragDepth(5,cancel:false)
            try require(s.draft?.p["depth"]==25 && abs(volume()-stockVolume)<0.001,"属性编辑中的拖动应先更新草稿")
            s.apply()},
        {try require(abs(volume()-200000)<0.001,"确认草稿后的体积错误")}
    ])
    exercise("dim",single,"快捷尺寸输入深度 24 mm，回车重建、撤销和重做，体积 192000 mm³",steps:[
        {s.selectFeature(stock);s.trigger("dim")},
        {try require(s.quick && s.draft?.id==stock.id,"未选中试件");try controls.focusNumber(20)},
        {try controls.enter("24")},
        {try require(s.draft==nil && abs(volume()-192000)<0.001,"回车未提交尺寸");s.historyStep(false)},
        {try require(abs(volume()-stockVolume)<0.001,"撤销快捷尺寸失败");s.historyStep(true)},
        {try require(abs(volume()-192000)<0.001,"重做快捷尺寸失败")}
    ])
    var solids=pair
    solids.assembly=false;solids.material=Material.examples[0]
    exercise("material",solids,"只把滑块改为钢，核对总质量 479.1 g、保存重开和撤销",steps:[
        {s.select(Pick(id:"slider"));s.trigger("material")},
        {try require(s.panel=="material" && s.materialTargets==["slider"],"材质应用范围错误")
            s.applyMaterial(Material.examples[1],to:s.materialTargets);s.clearSelection()},
        {s.trigger("mass")},
        {try require(s.panel=="mass" && abs((s.panelData["mass"] as? Double ?? -1)-479.1)<1e-5,"混合密度质量错误")
            s.panel=""
            let file=dir.appendingPathComponent("Material.axis")
            s.archive(to:file)
            let saved=try Project.readProject(file)
            try require(saved.material(for:"plate")==Material.examples[0] && saved.material(for:"slider")==Material.examples[1],"材质未保存在工程中")},
        {s.historyStep(false)},
        {try require(s.doc.material(for:"slider")==Material.examples[0],"撤销未恢复默认材质");s.trigger("mass")},
        {try require(abs((s.panelData["mass"] as? Double ?? -1)-448.2)<1e-5,"撤销后总质量未恢复");s.panel=""}
    ])
    add("mass",single,"核对试件体积",run:{s.trigger("mass")},verify:{abs((s.panelData["volume"] as? Double ?? 0)-stockVolume)<1e-4})
    add("sectionProps",single,"计算 100 × 80 平面的面积与周长",run:{s.select(face());s.trigger("sectionProps")},verify:{
        s.panelData["isSection"] as? Bool==true && abs((s.panelData["area"] as? Double ?? 0)-8000)<1e-4 &&
        abs((s.panelData["perimeter"] as? Double ?? 0)-360)<1e-4
    })
    add("equations",single,"打开方程式并让变量驱动拉伸深度",run:{
        s.trigger("equations")
        guard s.panel=="equations" else{return}
        s.saveEquations([DesignRule(variable:"厚",input:"1.2cm"),
                         DesignRule(target:EquationTarget("plate","depth"),input:"\"厚\"")])
    },verify:{s.panel.isEmpty && abs(volume()-96000)<1e-4})
    add("flow",single,"运行二维示例并检查像素",run:{s.trigger("flow");s.simulate(20,500,0,0.2)},verify:{s.panelData["pixels"] != nil})
    add("flow3",single,"运行三维示例并检查体积误差字段",run:{s.trigger("flow3");s.simulate3(1.8,100,10,0.62)},verify:{s.panelData["volumeError"] != nil})
    add("drawing",single,"实际生成三视图 PDF",run:{s.trigger("drawing")},verify:{s.drawingFile.map{FileManager.default.fileExists(atPath:$0.path)} == true})
    add("insert",Project(assembly:true),"插入可编辑工程快照",run:{s.trigger("insert")},verify:{s.parts.count==1 && s.doc.fixed?.count==1})
    exercise("fix",pair,"同一路径拖动底板，固定时位置不变，浮动后可移，撤销恢复",steps:[
        {s.select(Pick(id:"plate"));s.trigger("fix")},
        {try require(s.isFixed("plate"),"未固定试件");try controls.dragPlate()},
        {try require(s.doc.features.count==2 && s.history.count==1,"固定后仍然移动");s.select(Pick(id:"plate"));s.trigger("fix")},
        {try require(!s.isFixed("plate"),"未浮动试件");try controls.dragPlate()},
        {try require(s.doc.features.last?.kind=="move" && s.parts.first(where:{$0.id=="plate"}).map{abs($0.lo[0]+50)>0.01}==true,"浮动后无法移动")
            s.historyStep(false)},
        {try require(s.doc.features.count==2 && s.parts.first(where:{$0.id=="plate"}).map{abs($0.lo[0]+50)<0.001}==true,"移动撤销失败")}
    ])
    add("explode",pair,"检查两个场景节点分开",run:{s.trigger("explode")},verify:{
        guard let v=s.orbit,let a=v.partNodes["plate"],let b=v.partNodes["slider"] else{return false}
        return a.position.x != b.position.x
    })
    add("isolate",pair,"隔离后仅剩一个可见实体",run:{s.select(Pick(id:"plate"));s.trigger("isolate")},verify:{s.showing.count==1})
    add("collision",pair,"检查相交实体对",run:{s.trigger("collision")},verify:{(s.panelData["pairs"] as? [Dict])?.count==1})
    add("boolean",pair,"布尔并集并核对体积",run:{s.focus=Pick(id:"plate");s.second=Pick(id:"slider");s.trigger("boolean");s.apply()},verify:{
        s.parts.count==1 && abs(volume()-162100)<1e-4
    })
    add("rib",single,"筋与底板结合后体积增加",run:{s.trigger("rib");s.apply()},verify:{s.doc.features.last?.kind=="rib" && volume()>stockVolume})
    add("split",single,"分割后两个实体总体积守恒",run:{s.trigger("split");s.apply()},verify:{s.parts.count==2 && abs(volume()-stockVolume)<0.001})
    add("intersect",pair,"求相交区域并核对体积",run:{
        s.focus=Pick(id:"plate");s.second=Pick(id:"slider");s.trigger("intersect");s.apply()
    },verify:{s.parts.count==1 && abs(volume()-3900)<0.001})
    let capExample=Project.sealedCase()
    let opened=Project(features:Array(capExample.features.prefix(2)))
    let capped=Project(features:Array(capExample.features.prefix(3)))
    for key in ["planar","fillSurface"]{
        add(key,opened,"补齐单一矩形开口，核对 3200 平方毫米面积",run:{s.trigger(key);s.apply()},verify:{
            guard s.parts.count==2,let part=s.parts.first(where:{$0.id != "block"}) else{return false}
            let out=s.kernel.request(["action":"info","id":part.id,"point":[0,0,10]])
            return part.sheetBody && abs((out["area"] as? Double ?? 0)-3200)<1e-5
        })
    }
    add("knit",capped,"缝合并生成封闭实体，核对体积",run:{
        s.trigger("knit");s.draft?.surfaceSpec?.bodies=["block","lid"];s.draft?.surfaceSpec?.solid=true;s.apply()
    },verify:{s.parts.count==1 && abs(volume()-32000)<1e-5})
    add("offsetSurface",single,"等距顶面并核对保留的原始实体",run:{
        s.select(face());s.trigger("offsetSurface");s.draft?.p["t"]=3;s.apply()
    },verify:{s.parts.count==2 && s.parts.contains(where:{$0.sheetBody && abs($0.lo[2]-23)<1e-5})})
    let profile=Feature("sketch","测试草图",["w":20,"h":10,"z":10],"","section")
    var mid=Feature("planar","平面区域",[:],"","mid")
    mid.surfaceSpec=SurfaceRecipe();mid.setSurfaceSketch(profile)
    add("thickCut",Project(features:[stock,profile,mid]),"以平面曲面为中心两侧各切 1 mm",run:{
        s.trigger("thickCut");s.draft?.surfaceSpec?.both=true;s.apply()
    },verify:{s.parts.count==1 && abs(volume()-159600)<1e-4})
    let tube=Feature("surface","圆柱面",["profile":1,"d":16,"depth":20],"","wall")
    add("thicken",Project(features:[tube]),"加厚圆柱面得到空心管",run:{s.trigger("thicken");s.draft?.p["thickness"]=2;s.apply()},verify:{
        let v=volume()
        return abs(v-20*Double.pi*36)<0.01 || abs(v-20*Double.pi*28)<0.01
    })
    let cylinder=Feature("pad","圆台",["profile":1,"d":30,"depth":15],"","plate")
    add("dome",Project(features:[cylinder]),"球冠和基体总体积",run:{
        s.select(face("plate",15));s.trigger("dome");s.draft?.p["height"]=7;s.apply()
    },verify:{abs(volume()-Double.pi*(225*15+7*(3*225+49)/6.0))<0.002})
    let drilled=Project(features:[stock,Feature("hole","孔",["d":6,"z":20,"through":1],"plate","bore")])
    add("heal",drilled,"删除圆柱孔壁并检查补面结果",run:{
        for i in 0..<7{
            let info=s.kernel.request(["action":"info","id":"plate","face":i,"point":[3,0,6]])
            if info["diameter"] != nil{s.select(Pick(id:"plate",face:i,point:[3,0,6]));break}
        }
        s.trigger("heal");s.apply()
    },verify:{abs(volume()-stockVolume)<0.001})
    add("mate",pair,"检查面对面配合重建",run:{s.focus=face("slider",0);s.second=face();s.trigger("mate");s.apply()},verify:{s.doc.features.last?.kind=="mate"})
    add("measure",pair,"计算两处间距",run:{s.focus=face("slider",0);s.second=face();s.trigger("measure")},verify:{!s.measure.isEmpty})
    exercise("group",single,"保存零件及双件装配，回读原生显示几何、引用零件和设计记录",steps:[
        {try controls.save("Plate.SLDPRT")},
        {try controls.confirmSave()},
        {try controls.reopen("Plate.SLDPRT",model:single);s.rebuild(pair,mode:3,fit:true)},
        {try controls.save("Pair")},
        {try controls.confirmSave()},
        {try controls.reopen("Pair/Pair.SLDASM",model:pair)}
    ])
    for id in ["step","assembly","iges","stl","brep","flatDXF","bom"] {
        let ext=["assembly":"step","flatDXF":"dxf","bom":"csv"][id] ?? id
        let dest=dir.appendingPathComponent(id+"."+ext)
        add(id,id=="flatDXF" ? sheet:id=="assembly" ? pair:single,"实际写文件，核对非空输出",run:{
            s.auditDestination=dest
            s.trigger(id)
        },verify:{
            s.auditDestination=nil
            return (try? Data(contentsOf:dest).count) ?? 0 > 32
        })
    }
    func motif(){
        s.choosePlane(.top);s.trigger("sketch")
        s.sketchBlank=false;s.draft?.p["profile"]=1;s.draft?.p["x"]=12;s.draft?.p["d"]=6
    }
    for kind in SketchTransform.allCases{
        let id=kind.rawValue
        add(id,empty,"在实际草图中确认"+kind.title+"，核对曲线数量和位置",prepare:motif,run:{
            if kind == .repair{
                var graph=SketchNetwork()
                let line=PlanarCurve(a:UV(0,0),b:UV(4,0))
                graph.append(line);graph.append(line)
                s.draft?.adopt(graph)
            }
            s.trigger(id)
            if s.transformEdit?.kind==kind{s.confirmOperation()}
        },verify:{
            guard let g=s.draft?.net,s.transformEdit==nil,!g.edges.isEmpty else{return false}
            let first=g.curve(g.edges[0]),last=g.curve(g.edges.last!)
            switch kind{
            case .move:return first.center==UV(37,0)
            case .copy:return g.edges.count==2 && last.center==UV(37,0)
            case .linear:return g.edges.count==3 && last.center==UV(62,0)
            case .polar:return g.edges.count==6 && abs((last.center?.mag ?? 0)-12)<1e-6
            case .mirror:return g.edges.count==2 && last.center==UV(-12,0)
            case .rotate:return abs((first.center?.y ?? 0)-sqrt(72))<1e-5
            case .scale:return abs(first.radius-4.5)<1e-5
            case .repair:return g.edges.count==1 && first.length==4
            }
        })
    }
    add("rapidSketch",single,"选择平面后直接进入草图",prepare:{s.tab=6;s.rapidSketch=false},run:{
        s.trigger("rapidSketch");s.select(face());s.rapidSketch=false
    },verify:{s.sketching && s.draft?.supportID=="plate"})
    add("instant2D",empty,"切换尺寸直接编辑状态",prepare:motif,run:{
        s.instant2D=false;s.trigger("instant2D")
    },verify:{s.instant2D})
    add("shadedSketch",empty,"切换草图轮廓上色",prepare:motif,run:{
        s.shadeProfiles=false;s.trigger("shadedSketch")
    },verify:{s.shadeProfiles})
    add("surfaceSketchOffset",single,"转换平面边界并打开等距控制",run:{
        s.select(face());s.trigger("surfaceSketchOffset")
    },verify:{s.sketching && s.adjustment.command=="sketchOffset"})
    for id in ["sketchPoint","sketchText"]{
        add(id,empty,"建立"+tool(id).title+"后检查图元",prepare:{s.choosePlane(.top);s.trigger("sketch")},run:{
            s.trigger(id)
            guard s.workshop==id,s.panel=="partTool" else{return}
            s.panel=""
            if id=="sketchPoint"{s.placePin(UV(4,7))}
            else if let glyphs=try? SketchOutlines.text("O",at:.zero,height:10){s.appendText(glyphs)}
        },verify:{id=="sketchPoint" ? s.draft?.sketchPins==[UV(4,7)]:(s.draft?.net?.edges.count ?? 0)>2})
    }
    let beam=try! MemberSizes().build("member")
    add("member",empty,"矩形管 40 × 25 × 2，长度 180，核实体积",run:{
        s.trigger("member");guard s.workshop=="member" else{return}
        s.panel="";s.rebuild(Project(features:[beam]))
    },verify:{
        let m=s.kernel.request(["action":"mass","keys":["member"]])
        return abs((m["volume"] as? Double ?? 0)-180*(40*25-36*21))<0.0001
    })
    add("trimMember",Project(features:[beam]),"剪裁直线结构构件到 120 mm",run:{
        s.trigger("trimMember");s.draft?.p["depth"]=120;s.apply()
    },verify:{abs(s.visibleSize[0]-120)<1e-4})
    add("endCap",single,"从选中平面创建 3 mm 端盖",run:{
        s.select(face());s.trigger("endCap");s.apply()
    },verify:{abs(volume()-100*80*23)<1e-5})
    add("cutList",Project(features:[beam]),"核对切割清单、包围框和数量",run:{s.trigger("cutList")},
        verify:{s.workshop=="cutList" && s.cutRows.count==1 && s.cutRows[0][2]=="1"})
    add("meshLines",single,"在三维窗口切换三角形边线覆盖层",run:{
        s.meshLines=false;s.trigger("meshLines")
    },verify:{
        let ok=s.meshLines && s.orbit?.partNodes["plate"]?.childNode(withName:"AxisCAD.Facets",recursively:false) != nil
        s.meshLines=false;return ok
    })
    add("meshReport",single,"检查长方体十二个三角面及表面积",run:{s.trigger("meshReport")},verify:{
        let r=FacetReport(s.inspectionBodies)
        return s.workshop=="meshReport" && r.count==12 && r.degenerate==0 && abs(r.totalArea-23200)<0.005
    })
    add("meshSlice",single,"生成实体截面并检查截面结果",run:{s.trigger("meshSlice")},verify:{
        s.sectionView && !s.sectionBodies.isEmpty
    })
    for id in ["note3D","balloon","weldSymbol","datumTag","finishTag"]{
        add(id,single,"向实体添加"+tool(id).title+"并核对锚点",run:{
            s.select(face());s.trigger(id);guard s.workshop==id && s.panel=="partTool" else{return}
            s.panel="";s.addMarks([id],caption:"A")
        },verify:{s.doc.marks?.first?.kind==id && s.doc.marks?.first?.body=="plate"})
    }
    for id in ["boxDims","dimX","dimY","dimZ","edgeDim"]{
        add(id,single,"核对模型标注记录及实体尺寸",run:{s.select(face());s.trigger(id)},verify:{
            guard let marks=s.doc.marks,let part=s.parts.first else{return false}
            return marks.count==(id=="boxDims" ? 3:1) && !marks[0].label(in:part).isEmpty
        })
    }
    add("diameter3D",drilled,"标注圆孔直径 Ø6",run:{
        for i in 0..<7{
            s.select(Pick(id:"plate",face:i,point:[3,0,10]))
            if s.info["diameter"] != nil{break}
        }
        s.trigger("diameter3D")
    },verify:{s.doc.marks?.first?.text=="Ø6"})
    add("toggleNotes",single,"切换注解可见状态",run:{s.showMarks=false;s.trigger("toggleNotes")},verify:{s.showMarks})
    for id in ["noteList","savedViews"]{
        add(id,single,"进入注解与视图管理器",run:{s.trigger(id)},verify:{s.manager==4 && s.treeVisible})
    }
    add("capture3D",single,"保存当前视角、缩放、配置和注解状态",run:{s.trigger("capture3D")},verify:{
        s.doc.views3D?.first?.valid==true
    })
    let page=dir.appendingPathComponent("ModelView.pdf")
    add("viewPDF",single,"将视图和引线输出到 PDF",run:{s.auditDestination=page;s.trigger("viewPDF")},verify:{
        guard let d=try? Data(contentsOf:page) else{return false}
        return d.starts(with:Data("%PDF-".utf8)) && d.count>5000
    })
    add("localExtensions",empty,"打开本地扩展列表",run:{s.trigger("localExtensions")},
        verify:{s.workshop=="localExtensions" && s.panel=="partTool"})
    add("agentTools",empty,"切换本机建模工具窗格",run:{s.trigger("agentTools")},verify:{s.taskPane=="Agent"})
    add("nativeSetup",single,"打开原生格式写入设置",run:{s.trigger("nativeSetup")},verify:{s.panel=="send"})
    let missing=Set(toolset.flatMap{$0.map(\.id)}).subtracting(cases.map(\.key))
    var rows=["命令\t名称\t结果\t检查内容\t反馈\t验证"]
    var position=0,phase=0,failed=0
    if ProcessInfo.processInfo.environment["AXIS_ACTIONS_ONLY"]=="1"{cases.removeAll{$0.steps.isEmpty}}
    func advance(){
        guard position<cases.count else{
            for id in missing.sorted(){rows.append("\(id)\t\(tool(id).title)\t未测\t未配置样件\t\t")}
            try! rows.joined(separator:"\n").write(to:dir.appendingPathComponent("commands.tsv"),atomically:true,encoding:.utf8)
            print("AUDIT",position,"commands",failed,"failures",missing.count,"missing")
            fflush(stdout);try? FileManager.default.removeItem(at:s.temp)
            exit(failed==0 && missing.isEmpty ? 0:1)
        }
        let item=cases[position]
        if !s.busy {
            switch phase {
            case 0:
                s.ownerWindow?.makeFirstResponder(nil)
                s.dirty=false;s.panel="";s.url=nil;s.openedFrom=nil;s.nativeTarget=nil;s.archiveHash=nil;s.drawingFile=nil;s.cancel();s.clearSelection()
                s.rebuild(item.project,mode:3,fit:true)
            case 1:item.prepare()
            case 2:
                print("RUN",item.key);fflush(stdout);item.run()
            case _ where phase-3<item.steps.count && s.problem.isEmpty:
                do{try item.steps[phase-3]()}
                catch{s.notice("步骤 \(phase-2) · "+error.localizedDescription)}
            default:
                let ok=s.problem.isEmpty && item.verify()
                if !ok{failed+=1}
                let fields=[item.key,tool(item.key).title,ok ? "通过":"失败",item.evidence,s.problem.isEmpty ? s.status:s.problem,item.steps.isEmpty ? "单项":"多步"]
                rows.append(fields.map{$0.replacingOccurrences(of:"\n",with:" ")}.joined(separator:"\t"))
                print(ok ? "PASS":"FAIL",rows.last!);fflush(stdout)
                position+=1;phase = -1
                s.savePanel?.cancel(nil);s.panel="";s.auditDestination=nil
            }
            phase+=1
        }
        let delay=phase>=2 && (s.sketching || !item.steps.isEmpty) ? 0.40:0.16
        DispatchQueue.main.asyncAfter(deadline:.now()+delay){advance()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.45){advance()}
}
#endif
