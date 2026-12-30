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
            case 3:click(-20,0);click(20,0);s.escapeCommand()
            case 4:click(-16,-6);click(14,-12);click(16,13);click(-17,15);s.escapeCommand()
            case 5:click(-20,0);click(0,20);click(20,0)
            case 6:click(-14,0);click(14,0);click(4,7)
            default:click(-10,-10);click(15,12)
            }
            s.apply()
        },verify:{
            guard let f=s.doc.features.last,let bytes=s.outlines.first?.surf["lines"] as? Data,!bytes.isEmpty else{return false}
            if mode==3 || mode==5{return f.net?.edges.count==1 && (f.net?.edges.first?.center != nil)==(mode==5)}
            return f.profileIndex==mode
        })
    }
    add("smart",empty,"在矩形边上打开尺寸输入",prepare:rectangle,run:{s.trigger("smart");click(0,16)},verify:{
        let w=s.ownerWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800})
        return s.smartDimension && w?.firstResponder is NSTextView
    })
    for key in ["convert","convertAll"]{
        add(key,single,"从平面提取边界，校验宽高",run:{s.select(face());s.trigger(key)},verify:{
            guard let f=s.draft else{return false}
            return s.sketching && !s.sketchBlank && abs((f.p["w"] ?? 0)*(f.p["h"] ?? 0)-8000)<1e-5
        })
    }
    add("sketchOffset",empty,"追踪等距关系",prepare:rectangle,run:{s.trigger("sketchOffset");s.adjustment.distance=3;s.apply()},verify:{s.draft?.linkedOffset==true})
    add("sketchFillet",empty,"检查四个真实圆角",prepare:rectangle,run:{s.trigger("sketchFillet");s.adjustment.selected=Set(0..<4);s.apply()},verify:{s.draft?.detail?.radii.count==4})
    add("construction",empty,"切换构造线",prepare:rectangle,run:{s.trigger("construction")},verify:{s.draft?.construction==true})
    add("snap",empty,"关闭后恢复网格捕捉",prepare:freshSketch,run:{s.snap=true;s.trigger("snap")},verify:{let ok = !s.snap;s.trigger("snap");return ok && s.snap})
    add("autoRelations",empty,"关闭自动关系后画水平线",prepare:freshSketch,run:{
        s.curves.automatic=true;s.trigger("autoRelations");s.trigger("line");click(-10,0);click(10,0)
    },verify:{let ok=s.draft?.net?.links.isEmpty==true;s.trigger("autoRelations");return ok})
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
            if key=="linear"{s.draft?.p["dx"]=120}
            if key=="paint"{s.draft?.finish=Finish.library[5];s.draft?.color=Finish.library[5].color}
            s.apply()
        },verify:{
            guard s.doc.features.count==2,!s.parts.isEmpty else{return false}
            switch key{
            case "hole","shell","sweepCut","loftCut","fillet","chamfer":return volume()<stockVolume
            case "move":return abs(s.parts[0].lo[0]+37)<1e-3
            case "mirror","duplicate","section":return s.parts.count==2
            case "paint":return s.look(s.parts[0]).body.title==Finish.library[5].title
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
    add("instant",single,"切换直接编辑开关",run:{s.instant3D=true;s.trigger("instant")},verify:{let ok = !s.instant3D;s.trigger("instant");return ok})
    add("dim",single,"快捷尺寸打开实际特征",run:{s.selectFeature(stock);s.trigger("dim")},verify:{s.quick && s.draft?.id=="plate"})
    add("material",single,"打开材质管理器",run:{s.trigger("material")},verify:{s.panel=="material"})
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
    add("fix",pair,"固定选中的零件",run:{s.select(Pick(id:"slider"));s.trigger("fix")},verify:{s.isFixed("slider")})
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
    add("group",Project.closedLoop(),"检查原生保存面板入口",run:{s.trigger("group")},verify:{
        if let panel=s.savePanel{panel.cancel(nil);return true}
        return s.panel=="send"
    })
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
    let missing=Set(toolset.flatMap{$0.map(\.id)}).subtracting(cases.map(\.key))
    var rows=["命令\t名称\t结果\t检查内容\t反馈"]
    var position=0,phase=0,failed=0
    func advance(){
        guard position<cases.count else{
            for id in missing.sorted(){rows.append("\(id)\t\(tool(id).title)\t未测\t未配置样件\t")}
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
                s.dirty=false;s.panel="";s.url=nil;s.drawingFile=nil;s.cancel();s.clearSelection()
                s.rebuild(item.project,mode:3,fit:true)
            case 1:item.prepare()
            case 2:
                print("RUN",item.key);fflush(stdout);item.run()
            default:
                let ok=s.problem.isEmpty && item.verify()
                if !ok{failed+=1}
                let fields=[item.key,tool(item.key).title,ok ? "通过":"失败",item.evidence,s.problem.isEmpty ? s.status:s.problem]
                rows.append(fields.map{$0.replacingOccurrences(of:"\n",with:" ")}.joined(separator:"\t"))
                print(ok ? "PASS":"FAIL",rows.last!);fflush(stdout)
                position+=1;phase = -1
                s.panel="";s.auditDestination=nil
            }
            phase+=1
        }
        let delay=phase==2 && s.sketching ? 0.40:0.16
        DispatchQueue.main.asyncAfter(deadline:.now()+delay){advance()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.45){advance()}
}
#endif
