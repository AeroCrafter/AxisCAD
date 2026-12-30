import SwiftUI

extension Feature {
    var bodyOperation:Bool { ["rib","dome","heal","split","thicken"].contains(kind) }
    var previewsBody:Bool { if surfaceSpec != nil{return !surfaceHidden.isEmpty};return usesHoleSpec || arrayReplaces || mirrorReplaces || edgeTreatment || kind=="shell" || kind == "draft" || (bodyOperation && kind != "rib") }
    var toolSummary:String {
        switch kind {
        case "rib":return fmt(p["thickness"] ?? 3)+" × "+fmt(p["height"] ?? 10)
        case "dome":return "高度 "+fmt(p["height"] ?? 5)
        case "split":return "等距 "+fmt(p["distance"] ?? 0)
        case "heal":return "面<"+String((Int(exactly:p["face"] ?? -1) ?? -1)+1)+">"
        case "thicken":return "厚度 "+fmt(p["thickness"] ?? 1)
        default:return ""
        }
    }
}

extension Studio {
    func prepareBodyOperation(_ op:inout Feature){
        guard op.bodyOperation else{return}
        op.name=nextName(tool(op.kind).title)
        let piece=parts.first{$0.id==op.target}
        switch op.kind{
        case "rib":
            op.basis=info["basis"] as? [Double] ?? []
            var half=15.0
            if let piece,op.basis.isEmpty {
                op.basis=[(piece.lo[0]+piece.hi[0])*0.5,(piece.lo[1]+piece.hi[1])*0.5,
                          piece.hi[2],1,0,0,0,1,0]
                half=max(0.2,(piece.hi[0]-piece.lo[0])*0.3)
            }
            op.points=[[-half,0],[half,0]]
            op.p["thickness"]=3;op.p["height"]=10;op.p["height2"]=5
            op.p["draftAngle"]=1
        case "split":
            if let plane=activeFeature,plane.kind=="reference",!plane.skip{
                op.planeID=plane.id;op.basis=plane.offsetBasis
            }else if let piece{
                let ax=selectedPlane ?? .top
                op.p["axis"]=Double(ax.rawValue)
                let dim=ax == .right ? 0 : ax == .front ? 1:2
                let midpoint=(piece.lo[dim]+piece.hi[dim])/2
                op.p["distance"]=ax == .front ? -midpoint:midpoint
            }
        case "dome": op.p["height"]=5
        case "thicken": op.p["thickness"]=1
        default:break
        }
    }

    func pickBodyReference(_ hit:Pick?)->Bool{
        guard var op=draft else{return false}
        if op.kind=="rib" && ribPoint>0{
            guard let hit,hit.id==op.target,hit.face>=0 else{
                notice("请在支承面上点选端点。");return true
            }
            let r=kernel.request(["action":"info","id":hit.id,"face":hit.face,"point":hit.point])
            guard let frame=r["basis"] as? [Double],frame.count==9 else{notice("请选择平面。");return true}
            guard op.points.count==2 else{notice("直筋需要两个端点。");return true}
            if ribPoint==1{
                op.basis=frame;op.p["face"]=Double(hit.face)
                for key in ["x","y","z","du","dv"] {op.p[key]=0}
            }
            do{
                op.points[ribPoint-1]=try op.localCenter(hit.point)
                ribPoint = ribPoint == 1 ? 2:0
                draft=op;show(ribPoint==2 ? "请单击筋的终点。":"已选筋的两端。")
            }catch{notice("终点应与起点共面。")}
            return true
        }
        guard ["dome","heal"].contains(op.kind) else{return false}
        guard let hit,hit.id==op.target,hit.face>=0 else{notice("请单击目标实体上的面。");return true}
        op.p["face"]=Double(hit.face);draft=op
        show(op.toolSummary)
        return true
    }
}

struct BodyOperationPanel: View {
    @ObservedObject var s: Studio
    @Binding var f: Feature
    private func number(_ name:String,_ fallback:Double=0)->Binding<Double>{
        Binding(get:{f.p[name] ?? fallback},set:{f.p[name]=$0})
    }
    private func flag(_ name:String,_ label:String)->some View{
        Toggle(label,isOn:Binding(get:{f.p[name]==1},set:{f.p[name]=$0 ? 1:0})).toggleStyle(.checkbox)
    }
    private func xy(_ i:Int,_ j:Int)->Binding<Double>{
        Binding(get:{
            f.points.indices.contains(i) && f.points[i].count==2 ? f.points[i][j]:0
        },set:{v in
            if f.points.indices.contains(i),f.points[i].count==2{f.points[i][j]=v}
        })
    }
    @ViewBuilder private var rib: some View{
        Caption("筋的轮廓")
        Button(s.ribPoint==0 ? "在支承面选取两点":s.ribPoint==1 ? "选择起点":"选择终点"){
            s.ribPoint=s.ribPoint==0 ? 1:0
            s.show(s.ribPoint==1 ? "单击平面上的起点，再单击终点。":"已结束端点选择。")
        }.help("点选两个共面端点，或在下方直接输入坐标")
        ForEach(0..<2,id:\.self){i in
            HStack(spacing:4) {
                Text(i==0 ? "起点":"终点")
                Scalar(title:"U",value:xy(i,0),small:true)
                Scalar(title:"V",value:xy(i,1),small:true)
            }
        }
        Caption("筋厚度")
        Picker("对齐",selection:number("ribSide")){
            Text("两侧对称").tag(0.0);Text("第一侧").tag(1.0);Text("第二侧").tag(2.0)
        }.labelsHidden()
        Scalar(title:"厚度",value:number("thickness",3))
        Scalar(title:"高度",value:number("height",10))
        flag("uneven","指定终点高度")
        if f.p["uneven"]==1 { Scalar(title:"终点高度",value:number("height2",5)) }
        flag("reverse","反向")
        Divider()
        flag("ribDraft","拔模")
        if f.p["ribDraft"]==1{
            Scalar(title:"角度 °",value:number("draftAngle",1))
            flag("flipDraft","向外拔模")
        }
    }
    @ViewBuilder private var split: some View{
        Caption("剪裁工具")
        let planes=f.earlier(in:s.doc).filter{$0.kind=="reference"}
        Picker("剪裁平面",selection:Binding(get:{f.planeID ?? ""},set:{id in
            f.planeID=id.isEmpty ? nil:id
            f.basis=planes.first(where:{$0.id==id})?.offsetBasis ?? []
            f.p["distance"]=0
        })){
            Text("坐标基准面").tag("")
            ForEach(planes){plane in Text(plane.name).tag(plane.id)}
        }.labelsHidden()
        if f.planeID==nil {
            Picker("坐标平面",selection:number("axis")){
                Text("上视基准面").tag(0.0);Text("前视基准面").tag(1.0);Text("右视基准面").tag(2.0)
            }.labelsHidden()
        }
        Scalar(title:"等距",value:number("distance"))
        flag("reverse","反转法向")
        Caption("所产生的实体")
        Picker("保留",selection:number("keepSide")){
            Text("保留两侧").tag(0.0);Text("仅保留负侧").tag(1.0);Text("仅保留正侧").tag(2.0)
        }.labelsHidden()
        Text("保留两侧时，预览以黄色显示正侧。").font(.caption).foregroundStyle(infoGray)
    }
    @ViewBuilder private var selectedFace: some View {
        Caption(f.kind=="dome" ? "圆形端面":"要删除的面")
        let index=Int(exactly:f.p["face"] ?? -1) ?? -1
        Text(index<0 ? "请在图形区中选择一个面":"面<"+String(index+1)+">")
            .frame(maxWidth:.infinity,alignment:.leading).padding(6).background(selectionBlue).border(blueInk)
        if f.kind=="dome" {
            Scalar(title:"高度",value:number("height",5))
            flag("lower","向内凹陷")
            Text("选择无孔的圆形平面。高度不得超过半径。").font(.caption).foregroundStyle(infoGray)
        }else{
            Text("删除并修补").fontWeight(.medium)
            Text("延伸相邻曲面封闭实体。要去除简单通孔，可选择孔的圆柱面。").font(.caption).foregroundStyle(infoGray)
        }
    }
    var body:some View{
        Group{
            switch f.kind {
            case "rib":rib
            case "split":split
            case "dome","heal":selectedFace
            case "thicken":
                Caption("曲面加厚")
                Scalar(title:"厚度",value:number("thickness",1))
                flag("reverse","反向")
                flag("copy","保留原曲面")
            default:EmptyView()
            }
        }.font(.system(size:12)).controlSize(.small)
    }
}

extension Project {
    static func ribbedBracket()->Project{
        let plate=Feature("pad","凸台-拉伸1",["w":96,"h":60,"depth":8],"","plate")
        let post=Feature("pad","凸台-拉伸2",["w":10,"x":-34,"h":52,"z":8,"depth":36,"merge":1],"plate","post")
        var ribs=[Feature]()
        for i in 0..<2 {
            var rib=Feature("rib","筋"+String(i+1),["z":8,"thickness":5,"height":32,"uneven":1,
                "height2":4,"draftAngle":1.5,"ribDraft":1],"plate","rib"+String(i))
            let y = i==0 ? 14.0 : -14.0
            rib.points=[[-29,y],[21,y]];ribs.append(rib)
        }
        var hole=Feature("hole","柱形沉头孔1",["d":7,"through":1,"head":12,"recess":3,"positions":1,"z":8],"plate","bore")
        hole.points=[[34,-19],[34,19]]
        return Project(features:[plate,post]+ribs+[hole],revision:8)
    }
}
