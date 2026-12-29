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
    mutating func clearEndReference(){
        other=""
        for k in ["endFace","endStation","endSense"]{p[k]=nil}
    }
    mutating func setLimit(_ hit:Pick,_ basis:[Double])throws{
        guard hit.face>=0,basis.count==9 else{throw StatusError("请选择平面。")}
        let u=SIMD3(basis[3],basis[4],basis[5]),v=SIMD3(basis[6],basis[7],basis[8])
        let dir=simd_dot(simd_normalize(simd_cross(u,v)),supportNormal)
        guard abs(dir)>1-1e-9 else{throw StatusError("终止面需与草图平面平行。")}
        p["endStation"]=simd_dot(SIMD3(basis[0],basis[1],basis[2]),supportNormal)
        p["endSense"]=dir>0 ? 1:-1
        other=hit.id;p["endFace"]=Double(hit.face)
    }
}
extension Studio{
    func chooseEndFace(_ pick:Pick?){
        guard var f=draft,f.limited,let p=pick,p.face>=0 else{notice("请单击要终止的平面。");return}
        let r=kernel.request(["action":"info","id":p.id,"face":p.face,"point":p.point])
        do{
            try f.setLimit(p,r["basis"] as? [Double] ?? [])
            draft=f;pickingLimit=false;show("已选择终止面")
        }catch{notice(error.localizedDescription)}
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
