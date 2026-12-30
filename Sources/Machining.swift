import SwiftUI
import simd

extension Feature {
    var machined:Bool {
        kind == "draft" || (kind == "hole" && (p["positions"] == 1 || p["slotHole"] == 1 ||
            p["drillPoint"] == 1 || p["oneWayHole"] == 1 || (p["sinkAngle"] ?? 90) != 90))
    }
    var holeLayout:Int { p["positions"] == 1 ? 2 : p["four"] == 1 ? 1 : 0 }
    var holeHeader:Int { (p["head"] ?? 0) > 0 ? p["cone"] == 1 ? 2 : 1 : 0 }

    mutating func setHoleLayout(_ mode:Int) {
        p["four"] = mode == 1 ? 1:0
        p["positions"] = mode == 2 ? 1:0
    }
    mutating func setHoleHeader(_ choice:Int) {
        p["cone"] = choice == 2 ? 1:0
        p["head"] = choice == 0 ? 0:max((p["d"] ?? 4)*1.8,p["head"] ?? 0)
    }
    func localCenter(_ pt:[Double]) throws -> [Double] {
        guard basis.count == 9,pt.count == 3 else { throw StatusError("先选择平面，再指定孔位置。") }
        let origin=SIMD3(basis[0],basis[1],basis[2]) + SIMD3(p["x"] ?? 0,p["y"] ?? 0,p["z"] ?? 0)
        let delta=SIMD3(pt[0],pt[1],pt[2])-origin
        let u=simd_normalize(SIMD3(basis[3],basis[4],basis[5]))
        let v=simd_normalize(SIMD3(basis[6],basis[7],basis[8]))
        guard abs(simd_dot(simd_cross(u,v),delta))<0.02 else { throw StatusError("请在同一个平面上选点。") }
        return [simd_dot(u,delta)-(p["du"] ?? 0),simd_dot(v,delta)-(p["dv"] ?? 0)]
    }
}

extension Studio {
    func prepareMachining(_ feature: inout Feature) {
        if feature.kind == "draft" {
            feature.name=nextName("拔模")
            let chosen = info["basis"] != nil && focus?.id == feature.target
            feature.p["neutralFace"] = chosen ? Double(focus?.face ?? -1) : -1
            feature.p["draftAngle"]=3
            feature.p["useBasePlane"]=0
            feature.draftFaces=[]
            pickNeutral = !chosen
        }
        if feature.kind == "hole" {
            holePage=0
            if feature.basis.isEmpty,let a=parts.first(where:{$0.id==feature.target}) {
                feature.p["z"]=a.hi[2]
            }
        }
    }
    func selectMachining(_ hit: Pick?) -> Bool {
        guard var op=draft, op.kind=="draft" || (op.kind=="hole" && holePage==1) else{return false}
        guard let hit,hit.id==op.target,hit.face>=0 else {
            notice("请在目标实体上选择一个面。");return true
        }
        let props=kernel.request(["action":"info","id":hit.id,"face":hit.face,"point":hit.point])
        if op.kind == "draft" {
            if pickNeutral {
                guard props["basis"] != nil else{notice("中性面必须是平面。");return true}
                op.p["neutralFace"]=Double(hit.face);op.p["useBasePlane"]=0
                op.draftFaces?.removeAll { $0 == hit.face }
                pickNeutral=false
                show("选择要拔模的面，再次单击可取消。")
            } else {
                guard Double(hit.face) != op.p["neutralFace"] else{notice("中性面不能同时作为拔模面。");return true}
                var chosen=op.draftFaces ?? []
                if let pos=chosen.firstIndex(of:hit.face){chosen.remove(at:pos)}
                else {chosen.append(hit.face)}
                op.p["allSides"]=0;op.draftFaces=chosen
                show("已选拔模面  " + String(chosen.count))
            }
        } else {
            if op.holeLocations != nil{show("点选已关联的草图位置可跳过或恢复，手动添加前请先取消关联。");return true}
            guard let base=props["basis"] as? [Double],base.count==9 else{notice("请在平面上指定孔中心。");return true}
            if op.basis.isEmpty {
                guard op.holeLayout != 2 || op.points.isEmpty else {
                    notice("已有手动坐标。请清空后重新选择定位面。");return true
                }
                op.basis=base
                if doc.assembly != true{op.mount(on:hit)}
                for key in ["du","dv","x","y","z"] {op.p[key]=0}
            }
            do {
                let pos=try op.localCenter(hit.point)
                guard op.points.count < 256 else { throw StatusError("单组最多 256 个孔。") }
                guard !op.points.contains(where:{ $0.count==2 && hypot($0[0]-pos[0],$0[1]-pos[1])<0.001 })
                else{throw StatusError("此处已有孔中心。")}
                op.setHoleLayout(2);op.points.append(pos)
                show("孔位置  " + String(op.points.count) + "    U " + fmt(pos[0]) + "    V " + fmt(pos[1]))
            }catch{notice(error.localizedDescription);return true}
        }
        draft=op;return true
    }
}

struct MachiningPanel: View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    private func input(_ key:String,_ label:String,_ fallback:Double=0) -> some View {
        Scalar(title:label,value:Binding(get:{f.p[key] ?? fallback},set:{f.p[key]=$0}))
    }
    private func flag(_ key:String,_ text:String) -> some View {
        Toggle(text,isOn:Binding(get:{f.p[key]==1},set:{f.p[key]=$0 ? 1:0})).toggleStyle(.checkbox)
    }
    private func point(_ i:Int,_ j:Int)->Binding<Double>{
        Binding(get:{ f.points.indices.contains(i) && f.points[i].count==2 ? f.points[i][j]:0 },set:{ x in
            guard f.points.indices.contains(i),f.points[i].count==2 else{return}
            f.points[i][j]=x
        })
    }
    @ViewBuilder private var positions:some View{
        HolePositionPanel(s:s,f:$f)
        if f.holeLocations==nil{manualPositions}
    }
    @ViewBuilder private var manualPositions:some View{
        Caption("定位方式")
        Picker("排列方式",selection:Binding(get:{f.holeLayout},set:{f.setHoleLayout($0)})){
            Text("单孔").tag(0);Text("四角").tag(1);Text("多点").tag(2)
        }.labelsHidden().pickerStyle(.segmented)
        if f.holeLayout==1{
            input("px","水平中心距",37);input("py","竖直中心距",17)
        } else if f.holeLayout==2 {
            HStack{
                Text("U");Spacer();Text("V");Spacer()
                Button("清空"){f.points=[]}.buttonStyle(.plain).foregroundStyle(blueInk)
            }.font(.caption)
            ForEach(f.points.indices,id:\.self){i in
                HStack(spacing:4){
                    Scalar(title:"",value:point(i,0),small:true)
                    Scalar(title:"",value:point(i,1),small:true)
                    Button{if f.points.indices.contains(i){f.points.remove(at:i)}}label:{
                        Image(systemName:"minus.circle")
                    }.buttonStyle(.plain).help("移除孔位置")
                }
            }
            Button("添加坐标"){
                let last=f.points.last ?? []
                let du=last.count==2 ? last[0] + max(f.p["d"] ?? 4,f.p["head"] ?? 0)*2 : 0
                f.points.append([du,last.last ?? 0])
            }.disabled(f.points.count>=256)
        }
        Text("在图形区单击同一平面，可按顺序添加多个孔中心。坐标以定位面中心或当前偏移原点为准。")
            .font(.caption).foregroundStyle(infoGray)
    }
    @ViewBuilder private var hole:some View{
        Picker("异型孔向导",selection:$s.holePage){
            Text("类型").tag(0);Text("位置").tag(1)
        }.pickerStyle(.segmented).labelsHidden()
        if s.holePage==1 {
            positions
        } else {
            WizardCatalogPanel(s:s,f:$f)
            if f.wizardSize==nil || f.wizardSize?.overrideSize==true{
            if f.wizardSize?.type != .tap && f.wizardSize?.type != .dowel{
            Caption("孔类型")
            Picker("孔类型",selection:Binding(get:{f.holeHeader},set:{v in
                var q=f;q.setHoleHeader(v)
                if v != 1{q.p["headGap"]=nil;q.clearSink("bottom")}
                if v==2{q.clearSink("near")}
                f=q
            })){
                Text("直孔").tag(0)
                Text("柱形沉头孔").tag(1)
                Text("锥形沉头孔").tag(2)
            }.labelsHidden()
            Toggle("直槽口",isOn:Binding(get:{f.p["slotHole"]==1},set:{value in
                var q=f;q.p["slotHole"]=value ? 1:0
                if value{q.clearSink("near");q.clearSink("bottom");q.clearSink("far")}
                f=q
            }))
            }
            Caption("自定义大小")
            input("d",f.p["slotHole"]==1 ? "槽宽":"直径",4)
            if f.p["slotHole"]==1 {input("span","中心距",12);input("rotation","角度 °")}
            if f.holeHeader>0 {
                input("head","沉头直径",8)
                if f.holeHeader==2{input("sinkAngle","沉头角度 °",90)}
                else{input("recess","沉头深度",2)}
            }
            }
            Caption("终止条件")
            Picker("终止条件",selection:Binding(get:{
                f.p["through"]==0 ? 0:f.p["oneWayHole"]==1 ? 1:2
            },set:{v in
                var q=f;q.p["through"]=v==0 ? 0:1;q.p["oneWayHole"]=v==1 ? 1:0
                if v==0{q.clearSink("far")}
                f=q
            })){
                Text("给定深度").tag(0);Text("完全贯穿").tag(1);Text("双向完全贯穿").tag(2)
            }.labelsHidden()
            if f.p["through"]==0{
                input("depth",f.wizardSize?.type == .tap ? "底孔深度":"深度",5)
                if f.wizardSize?.type == .tap{input("threadDepth","螺纹深度",6)}
                if f.p["slotHole"] != 1 {
                    flag("drillPoint","钻尖")
                    if f.p["drillPoint"]==1 {
                        input("pointAngle","钻尖角度 °",118)
                        flag("tipIncluded","深度包含钻尖")
                    }
                }
            }
            flag("reverse","反向开孔")
            HoleOptionsPanel(f:$f)
        }
        if let error=f.wizardWarning ?? s.edgeError{Text(error).font(.caption).foregroundStyle(.red)}
    }
    @ViewBuilder private var taper:some View {
        Caption("拔模角度")
        input("draftAngle","角度 °",3)
        flag("flipDraft","反转拔模方向")
        Caption("中性面")
        Picker("中性面",selection:Binding(get:{f.p["useBasePlane"]==1},set:{use in
            f.p["useBasePlane"]=use ? 1:0;f.p["neutralFace"] = -1;s.pickNeutral = !use
        })){
            Text("模型面").tag(false);Text("基准面").tag(true)
        }.labelsHidden().pickerStyle(.segmented)
        if f.p["useBasePlane"]==1 {
            Picker("平面",selection:Binding(get:{f.p["axis"] ?? 0},set:{f.p["axis"]=$0})){
                Text("上视基准面").tag(0.0);Text("前视基准面").tag(1.0);Text("右视基准面").tag(2.0)
            }.labelsHidden()
            input("neutralOffset","等距")
        }else{
            let neutral=Int(exactly:f.p["neutralFace"] ?? -1) ?? -1
            Button{ s.pickNeutral=true;s.show("请选择一个平面。") }label:{
                Text(neutral<0 || s.pickNeutral ? "选择中性面":"面<"+String(neutral+1)+">")
                    .frame(maxWidth:.infinity,alignment:.leading).padding(6)
                    .background(s.pickNeutral ? selectionBlue:Color.white).border(blueInk)
            }.buttonStyle(.plain)
        }
        Caption("要拔模的面")
        Toggle("全部垂直侧壁",isOn:Binding(get:{ f.p["allSides"]==1 },set:{ on in
            f.p["allSides"]=on ? 1:0
            if on && (f.p["useBasePlane"]==1 || (f.p["neutralFace"] ?? -1)>=0){s.pickNeutral=false}
        })).toggleStyle(.checkbox)
        if f.p["allSides"] != 1 {
            Button{s.pickNeutral=false;s.show("单击侧面添加，再次单击可取消。")}label:{
                Text("选择侧面").frame(maxWidth:.infinity,alignment:.leading).padding(6)
                    .background(!s.pickNeutral ? selectionBlue:Color.white).border(blueInk)
            }.buttonStyle(.plain)
            ForEach(f.draftFaces ?? [],id:\.self){index in
                HStack{
                    Text("面<"+String(index+1)+">");Spacer()
                    Button{ f.draftFaces?.removeAll{$0==index} }label:{Image(systemName:"xmark")}
                        .buttonStyle(.plain).help("移除此面")
                }.padding(4).background(selectionBlue)
            }
        }
    }
    var body: some View {
        Group {if f.kind=="hole"{hole}else{taper}}.font(.system(size:12)).controlSize(.small)
    }
}

extension Project {
    static func moldPlate() -> Project {
        let plate=Feature("pad","凸台-拉伸1",["w":100,"h":64,"depth":16],"","plate")
        let draft=Feature("draft","拔模1",["draftAngle":4,"allSides":1,"useBasePlane":1],"plate","taper")
        var slots=Feature("hole","柱形沉头槽口1",["d":7,"head":13,"slotHole":1,"span":22,
            "recess":4,"positions":1,"through":1,"z":16],"plate","slots")
        slots.points=[[-20,16],[20,-16]]
        var holes=Feature("hole","锥形沉头孔1",["d":5.4,"head":11,"cone":1,"sinkAngle":82,
            "positions":1,"through":1,"z":16],"plate","holes")
        holes.points=[[35,16],[-35,-16],[0,0]]
        return Project(features:[plate,draft,slots,holes],revision:7)
    }
}
