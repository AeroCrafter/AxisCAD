import SwiftUI
import simd

extension Feature {
    var extruded:Bool{["pad","cut","surface"].contains(kind)}
    var limited:Bool{extruded && (p["limitPlane"] ?? 0) != 0}
    var needsNewModeler:Bool{
        kind=="reference" || kind=="scale" || planeID != nil || ["axisAngle","revMid","revTwo","flipRev","thin","limitPlane","variable","chamferMode","scaleBody"].contains{(p[$0] ?? 0) != 0}
    }
    var supportNormal:SIMD3<Double>{
        if basis.count==9{
            return simd_normalize(simd_cross(SIMD3(basis[3],basis[4],basis[5]),SIMD3(basis[6],basis[7],basis[8])))
        }
        return ReferencePlane(rawValue:Int(p["axis"] ?? 0))?.normal ?? SIMD3(0,0,1)
    }

    // Thin walls use two true parallel boundaries. Neither offset is inserted in
    // the document. Editing the driving sketch regenerates both on every build.
    func modelingRecord(_ file:String)throws->Dict{
        if p["thin"] != 1 || skip{return try request(file)}
        guard ["pad","cut","revolve"].contains(kind),kind != "revolve" || p["solid"] != 0,
              !construction,!(contours ?? []).contains(where:{$0.detail?.construction != true}) else{
            throw StatusError("薄壁特征需要单个普通闭合轮廓，请选中外轮廓或关闭薄壁。")
        }
        let first=p["wall"] ?? 1,second=p["wall2"] ?? 1
        let mode=p["wallMode"] ?? 0
        guard first>=0.001,mode != 2 || second>=0.001 else{throw StatusError("薄壁厚度必须为正。")}
        var outer=mode==1 ? first/2:first
        var inner=mode==1 ? first/2:mode==2 ? second:0
        if p["wallFlip"]==1{swap(&outer,&inner)}
        var solid=outer==0 ? self:try offsetGeometry(by:outer)
        let hole=inner==0 ? self:try offsetGeometry(by:-inner)
        solid.contours=[SketchContour(hole)]
        return try solid.request(file)
    }
    var termination:Int {Int(exactly:p["limitPlane"] ?? 0) ?? 0}
    var advancedEnd:Bool {extruded && (termination>=3 || p["followPlane"]==1)}
    var hasEndReference:Bool{
        switch termination {
        case 1,2:return !other.isEmpty && (p["endFace"] ?? -1)>=0
        case 3:return !other.isEmpty && (p["endVertex"] ?? 0)>0
        case 4:return !other.isEmpty
        case 5:return kind=="cut" && !target.isEmpty
        default:return false
        }
    }
    var endPrompt:String{
        switch termination{
        case 3:return "单击目标实体的顶点。"
        case 4:return "选择要终止于的实体。"
        case 5:return "请选择要切除的实体。"
        default:return "请选择终止平面。"
        }
    }
    var endLabel:String{
        switch termination{
        case 3:return "顶点<\(Int(p["endVertex"] ?? 0))>"
        case 4:return "实体"
        default:return "面<\(Int(p["endFace"] ?? -1)+1)>"
        }
    }
    mutating func clearEndReference(){
        other=""
        for k in ["endFace","endStation","endSense","endVertex","endNX","endNY","endNZ","followPlane","translateGap"]{p[k]=nil}
    }
    mutating func setLimit(_ hit:Pick,_ basis:[Double])throws{
        if termination==3{
            guard hit.vertex>0,hit.point.count==3 else{throw StatusError(endPrompt)}
            clearEndReference()
            other=hit.id
            p["endFace"]=Double(hit.face);p["endVertex"]=Double(hit.vertex)
            p["endStation"]=simd_dot(SIMD3(hit.point[0],hit.point[1],hit.point[2]),supportNormal)
            return
        }
        if termination==4{
            guard kind != "surface",!hit.id.isEmpty else{throw StatusError(endPrompt)}
            guard hit.id != target || (kind != "cut" && p["merge"] != 1) else{
                throw StatusError("请选择另一个终止实体。切除当前实体可选「成形到下一面」。")
            }
            clearEndReference();other=hit.id
            return
        }
        guard hit.face>=0,basis.count==9 else{throw StatusError("请选择平面。曲面终止请用「成形到实体」。")}
        let u=SIMD3(basis[3],basis[4],basis[5]),v=SIMD3(basis[6],basis[7],basis[8])
        let normal=simd_normalize(simd_cross(u,v)),dir=simd_dot(normal,supportNormal)
        guard abs(dir)>1e-7 else{throw StatusError("拉伸方向与目标平面平行，无法到达该面。")}
        p["endStation"]=simd_dot(SIMD3(basis[0],basis[1],basis[2]),normal)
        p["endSense"]=dir>0 ? 1:-1;p["followPlane"]=1
        p["endNX"]=normal.x;p["endNY"]=normal.y;p["endNZ"]=normal.z
        other=hit.id;p["endFace"]=Double(hit.face)
    }
}
extension Studio{
    func chooseEndFace(_ pick:Pick?){
        guard var f=draft,f.limited else{return}
        guard let hit=pick else{notice(f.endPrompt);return}
        do{
            let basis:[Double]
            if f.termination==4{
                guard parts.contains(where:{$0.id==hit.id && ($0.surf["solids"] as? Int ?? 0)>0}) else{
                    throw StatusError("请选择封闭实体。")
                }
                basis=[]
            }else if f.termination==3{basis=[]}
            else{
                let r=kernel.request(["action":"info","id":hit.id,"face":hit.face,"point":hit.point])
                basis=r["basis"] as? [Double] ?? []
            }
            try f.setLimit(hit,basis)
            draft=f;pickingLimit=false;show("已选择终止"+f.endLabel)
        }catch{notice(error.localizedDescription)}
    }
}

extension Project {
    // Four posts meet the underside of a tilted plate. Changing the upper
    // plate's Z dimension regenerates every contact, without four new lengths.
    static func inclinedSupport()->Project{
        var base=Feature("pad","基座",["w":122,"h":82,"depth":9],"","base")
        base.color="889BA9"
        let fillet=Feature("fillet","基座圆角",["edges":1,"r":8],"base","corner")
        let drill=Feature("hole","底板安装孔",["d":6,"px":104,"py":64,"four":1,"through":1],"base","holes")
        var roof=Feature("pad","斜顶板",["w":112,"h":66,"depth":7,"z":49],"","roof")
        roof.basis=[0,0,0,0.96,0,0.28,0,1,0]
        roof.color="547D9C"
        var list=[base,fillet,drill,roof]
        for (i,pair) in [(-40.0,-20.0),(40,-20),(-40,20),(40,20)].enumerated(){
            var post=Feature("pad","支柱\(i+1)",["profile":1,"d":14,"x":pair.0,"y":pair.1,"z":9,"depth":1,"limitPlane":4],"","post\(i)")
            post.other=roof.id
            post.color="B38B55"
            list.append(post)
        }
        return Project(features:list,revision:13,material:Material.examples[0])
    }
}

struct ThinOptions:View {
    @Binding var f:Feature
    func thickness(_ key:String,_ label:String)->some View{
        Scalar(title:label,value:Binding(get:{f.p[key] ?? 1},set:{f.p[key]=$0}))
    }
    var body:some View{
        Divider()
        Toggle("薄壁特征",isOn:Binding(get:{f.p["thin"]==1},set:{on in
            f.p["thin"]=on ? 1:0
            if on && f.kind=="revolve"{f.p["solid"]=1}
        })).toggleStyle(.checkbox).fontWeight(.medium)
        if f.p["thin"]==1{
            let mode=f.p["wallMode"] ?? 0
            HStack{
                Button{f.p["wallFlip"]=f.p["wallFlip"]==1 ? 0:1}label:{
                    Image(systemName:f.p["wallFlip"]==1 ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right")
                }.help("反向").disabled(mode==1)
                Picker("薄壁类型",selection:Binding(get:{mode},set:{f.p["wallMode"]=$0})){
                    Text("单向").tag(0.0);Text("两侧对称").tag(1.0);Text("双向").tag(2.0)
                }.labelsHidden()
            }
            let flip=f.p["wallFlip"]==1
            thickness("wall",mode==1 ? "总厚度":flip ? "内侧厚度":"外侧厚度")
            if mode==2{thickness("wall2",flip ? "外侧厚度":"内侧厚度")}
        }
    }
}

struct RevolveDirections:View {
    @Binding var f:Feature
    func field(_ k:String,_ label:String,_ fallback:Double)->some View{
        Scalar(title:label,value:Binding(get:{f.p[k] ?? fallback},set:{f.p[k]=$0}))
    }
    var body:some View{
        Caption("旋转轴")
        Picker("轴线",selection:Binding(get:{
            let angle=f.p["axisAngle"] ?? 0
            return angle==0 ? 0:angle==90 ? 1:2
        },set:{v in f.p["axisAngle"]=v==0 ? 0:v==1 ? 90:45})){
            Text("竖直").tag(0);Text("水平").tag(1);Text("自定义").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        field("axisAngle","轴线角度 °",0)
        field("pivot","轴线偏距",0)
        Caption("方向 1")
        HStack{
            Button{f.p["flipRev"]=f.p["flipRev"]==1 ? 0:1}label:{
                Image(systemName:f.p["flipRev"]==1 ? "arrow.counterclockwise":"arrow.clockwise")
            }.help("反向").disabled(f.p["revMid"]==1)
            Picker("终止条件",selection:Binding(get:{f.p["revMid"]==1},set:{on in
                f.p["revMid"]=on ? 1:0;if on{f.p["revTwo"]=0}
            })){
                Text("给定深度").tag(false);Text("两侧对称").tag(true)
            }.labelsHidden()
        }
        field("angle",f.p["revMid"]==1 ? "总角度 °":"角度 °",360)
        if f.p["revMid"] != 1{
            Toggle("方向 2",isOn:Binding(get:{f.p["revTwo"]==1},set:{on in
                f.p["revTwo"]=on ? 1:0
                if on && (f.p["angle"] ?? 360)>=360{f.p["angle"]=180}
            })).toggleStyle(.checkbox)
            if f.p["revTwo"]==1{field("angle2","反向角度 °",45)}
        }
    }
}

struct EdgeTreatment:View {
    @Binding var f:Feature
    var body:some View{
        if f.kind=="fillet"{
            Toggle("变半径",isOn:Binding(get:{f.p["variable"]==1},set:{v in
                f.p["variable"]=v ? 1:0
                if v{f.p["edges"]=0}
            })).toggleStyle(.checkbox)
            if f.p["variable"]==1{
                Scalar(title:"终点半径",value:Binding(get:{f.p["r2"] ?? 2},set:{f.p["r2"]=$0}))
            }
        }else{
            Picker("倒角类型",selection:Binding(get:{f.p["chamferMode"] ?? 0},set:{v in
                f.p["chamferMode"]=v
                if v != 0 && f.p["edges"] != 2{f.p["edges"]=0}
            })){
                Text("等距离").tag(0.0);Text("距离 - 距离").tag(1.0);Text("角度 - 距离").tag(2.0)
            }.labelsHidden()
            if f.p["chamferMode"]==1{Scalar(title:"距离 2",value:Binding(get:{f.p["r2"] ?? 2},set:{f.p["r2"]=$0}))}
            if f.p["chamferMode"]==2{Scalar(title:"角度 °",value:Binding(get:{f.p["chamferAngle"] ?? 45},set:{f.p["chamferAngle"]=$0}))}
        }
        if f.p["variable"]==1 || (f.p["chamferMode"] ?? 0)>0{
            Toggle("反向",isOn:Binding(get:{f.p["flipEnds"]==1},set:{f.p["flipEnds"]=$0 ? 1:0})).toggleStyle(.checkbox)
        }
    }
}

extension Feature {
    var offsetBasis:[Double]{
        let axis=Int(p["axis"] ?? 0)
        let frame=basis.count==9 ? basis : (axis==0 ? [0,0,0,1,0,0,0,1,0] : axis==1 ? [0,0,0,1,0,0,0,0,1]:[0,0,0,0,1,0,0,0,1])
        var result=frame
        let n=supportNormal
        for i in 0..<3{result[i]+=n[i]*(p["distance"] ?? 0)}
        return result
    }
}
extension Project{
    static func rotarySleeve()->Project{
        var profile=Feature("sketch","草图1",["axis":1,"profile":3],"","section")
        profile.points=[[12,-18],[32,-18],[32,-10],[22,-10],[22,14],[19,18],[12,18]]
        var sleeve=Feature("revolve","旋转1",["solid":1,"angle":150,"revTwo":1,"angle2":130,"pivot":0],"","rotor")
        sleeve.useSketch(profile)
        sleeve.color="93969B"
        return Project(features:[profile,sleeve],revision:4)
    }
}
