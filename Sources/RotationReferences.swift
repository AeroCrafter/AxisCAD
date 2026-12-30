import SwiftUI

enum RotationKind:String,Codable,CaseIterable {
    case blind, vertex, plane, offset, middle, edge
    var label:String{
        switch self{
        case .blind:return "给定角度"
        case .vertex:return "成形到一顶点"
        case .plane:return "成形到一面"
        case .offset:return "到离指定面指定的距离"
        case .middle:return "两侧对称"
        case .edge:return "边线"
        }
    }
    var prompt:String{
        switch self{
        case .vertex:return "选择终止顶点"
        case .plane,.offset:return "选择终止平面"
        case .edge:return "选择草图平面内的直线边"
        default:return ""
        }
    }
}
struct RotationReference:Codable,Equatable{
    var kind:RotationKind
    var body=""
    var face = -1
    var edge=0
    var vertex=0
    var ready:Bool{
        guard !body.isEmpty else{return false}
        switch kind{
        case .edge:return edge>0
        case .vertex:return vertex>0
        case .plane,.offset:return face>=0
        default:return false
        }
    }
    var title:String{
        switch kind{
        case .edge:return "边线<\(edge)>"
        case .vertex:return "顶点<\(vertex)>"
        default:return "面<\(face+1)>"
        }
    }
}
extension Feature{
    var hasRotationRefs:Bool{kind=="revolve" && revolveRefs?.isEmpty==false}
    func turnKind(_ side:String)->RotationKind{
        if side=="forward",p["revMid"]==1{return .middle}
        return revolveRefs?[side]?.kind ?? .blind
    }
    func turnRecord()throws->Dict{
        var data=Dict()
        for (key,ref) in revolveRefs ?? [:]{
            guard ["axis","forward","back"].contains(key),ref.ready,
                  (key=="axis") == (ref.kind == .edge),ref.body != id else{
                throw StatusError(ref.kind.prompt.isEmpty ? "旋转参考无效。":ref.kind.prompt)
            }
            if key != "axis" && p["revMid"]==1 || key=="back" && p["revTwo"] != 1{
                throw StatusError("旋转方向与终止条件不一致。")
            }
            let suffix=key=="back" ? "2":""
            data[key]=["kind":ref.kind.rawValue,"body":ref.body,"edge":ref.edge,"face":ref.face,"vertex":ref.vertex,
                       "gap":p["revGap"+suffix] ?? 0,"reverse":p["reverseGap"+suffix]==1] as Dict
            if key=="axis",let mark=shapeLinks?["axis.edge"],mark.owner==ref.body,mark.index==ref.edge,
               var axis=data[key] as? Dict{axis["axisReverse"]=mark.reversed;data[key]=axis}
        }
        return data
    }
    mutating func turnEnd(_ side:String,_ kind:RotationKind){
        var refs=revolveRefs ?? [:]
        if side=="forward"{
            p["revMid"]=kind == .middle ? 1:0
            if kind == .middle{p["revTwo"]=0;refs["back"]=nil}
        }
        if kind == .blind || kind == .middle{
            refs[side]=nil
        }else if var old=refs[side],(old.kind == .plane || old.kind == .offset),(kind == .plane || kind == .offset){
            old.kind=kind;refs[side]=old
        }else{refs[side]=RotationReference(kind:kind)}
        if kind == .offset{
            let key=side=="forward" ? "revGap":"revGap2"
            if p[key]==nil{p[key]=1}
        }
        revolveRefs=refs.isEmpty ? nil:refs
    }
}

extension Studio{
    var turnSelection:RotationKind?{
        guard let side=pickingTurn else{return nil}
        return draft?.revolveRefs?[side]?.kind
    }
    func changeTurn(_ side:String,to kind:RotationKind){
        guard var op=draft,op.kind=="revolve" else{return}
        op.turnEnd(side,kind)
        pickingTurn=op.revolveRefs?[side]?.ready==false ? side:nil
        draft=op
        show(pickingTurn==nil ? "编辑旋转":kind.prompt)
    }
    func chooseTurn(_ pick:Pick?){
        guard let side=pickingTurn,var op=draft,var ref=op.revolveRefs?[side] else{pickingTurn=nil;return}
        guard let hit=pick,hit.id != op.id else{notice(ref.kind.prompt);return}
        if ref.kind == .edge && hit.edge<=0 || ref.kind == .vertex && hit.vertex<=0{
            notice(ref.kind.prompt);return
        }
        do{
            let resolved=try priorReference(hit,for:op).0
            ref.body=resolved.id;ref.edge=resolved.edge;ref.vertex=resolved.vertex;ref.face=resolved.face
        }catch{notice(error.localizedDescription);return}
        op.revolveRefs?[side]=ref
        pickingTurn=nil;draft=op
        show("已选择"+ref.title)
    }
}

struct RevolveDirections:View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    private func field(_ k:String,_ label:String,_ fallback:Double)->some View{
        Scalar(title:label,value:Binding(get:{f.p[k] ?? fallback},set:{f.p[k]=$0}))
            .equationStatus(s.doc,f.id,k)
    }
    @ViewBuilder private func reference(_ side:String)->some View{
        if let ref=f.revolveRefs?[side] {
            let name=s.parts.first{$0.id==ref.body}?.name ?? ""
            let label=ref.ready && s.pickingTurn != side ? ref.title+"@"+name:ref.kind.prompt
            HStack(spacing:4){
                Button{s.pickingTurn=side;s.show(ref.kind.prompt)}label:{
                    HStack(spacing:4){
                        CommandIcon(id:ref.kind == .edge ? "edgeFilter":ref.kind == .vertex ? "vertexFilter":"faceFilter",size:16)
                        Text(label).lineLimit(2).truncationMode(.middle)
                        Spacer(minLength:1)
                    }.padding(5).background(s.pickingTurn==side ? Color(nsColor:rgb("A7D2FA")):selectionBlue).border(blueInk)
                }.buttonStyle(.plain)
                Button{s.changeTurn(side,to:.blind)}label:{Image(systemName:"xmark").frame(width:15,height:18)}
                    .buttonStyle(.plain).help("移除旋转参考")
            }
            if ref.kind == .offset{
                let suffix=side=="back" ? "2":""
                field("revGap"+suffix,"等距距离",1)
                Toggle("反向等距",isOn:Binding(get:{f.p["reverseGap"+suffix]==1},set:{f.p["reverseGap"+suffix]=$0 ? 1:0}))
                    .toggleStyle(.checkbox)
            }
        }
    }
    @ViewBuilder private func direction(_ side:String)->some View{
        let first=side=="forward",mode=f.turnKind(side)
        HStack{
            if first{
                Button{f.p["flipRev"]=f.p["flipRev"]==1 ? 0:1}label:{
                    Image(systemName:f.p["flipRev"]==1 ? "arrow.counterclockwise":"arrow.clockwise")
                }.help("反向").disabled(mode == .middle)
            }
            Picker("终止条件",selection:Binding(get:{f.turnKind(side)},set:{s.changeTurn(side,to:$0)})){
                ForEach(RotationKind.allCases.filter{$0 != .edge && (first || $0 != .middle)},id:\.self){item in
                    Text(item.label).tag(item)
                }
            }.labelsHidden()
        }
        if mode == .blind || mode == .middle{
            field(first ? "angle":"angle2",mode == .middle ? "总角度 °":first ? "角度 °":"反向角度 °",first ? 360:45)
        }else{reference(side)}
    }
    var body:some View{
        Caption("旋转轴")
        if f.revolveRefs?["axis"] != nil{
            reference("axis")
        }else{
            Picker("轴线",selection:Binding(get:{
                let angle=f.p["axisAngle"] ?? 0
                return angle==0 ? 0:angle==90 ? 1:2
            },set:{v in f.p["axisAngle"]=v==0 ? 0:v==1 ? 90:45})){
                Text("竖直").tag(0);Text("水平").tag(1);Text("自定义").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            field("axisAngle","轴线角度 °",0)
            field("pivot","轴线偏距",0)
            if !s.parts.isEmpty{
                Button("选择直线边作为旋转轴…"){s.changeTurn("axis",to:.edge)}
            }
        }
        Caption("方向 1")
        direction("forward")
        if f.p["revMid"] != 1{
            Toggle("方向 2",isOn:Binding(get:{f.p["revTwo"]==1},set:{on in
                var copy=f
                copy.p["revTwo"]=on ? 1:0
                if on && (copy.p["angle"] ?? 360)>=360 && copy.turnKind("forward") == .blind{copy.p["angle"]=180}
                if !on{copy.turnEnd("back",.blind);if s.pickingTurn=="back"{s.pickingTurn=nil}}
                f=copy
            })).toggleStyle(.checkbox)
            if f.p["revTwo"]==1{direction("back")}
        }
    }
}

extension Project {
    static func returnBend()->Project {
        var components=[Feature]()
        for (i,y) in [30.0,-30].enumerated(){
            var lug=Feature("pad","端块\(i+1)",["w":20,"h":12,"depth":10,"x":-10,"y":y,"z":-5],"","lug\(i)")
            lug.color="537E9E"
            components.append(lug)
        }
        var section=Feature("sketch","草图1",["axis":1,"profile":3],"","section")
        section.points=[[24,-5],[36,-5],[36,5],[24,5]]
        var elbow=Feature("revolve","旋转1",["solid":1,"angle":90,"angle2":90,"revTwo":1,"pivot":0],"","arc")
        elbow.useSketch(section)
        elbow.revolveRefs=["forward":RotationReference(kind:.plane,body:"lug0",face:1),
                           "back":RotationReference(kind:.plane,body:"lug1",face:1)]
        elbow.color="C09858"
        components += [section,elbow]
        components.append(Feature("hole","端块通孔1",["d":6,"x":-12,"y":30,"through":1],"lug0","bore1"))
        components.append(Feature("hole","端块通孔2",["d":6,"x":-12,"y":-30,"through":1],"lug1","bore2"))
        return Project(features:components,revision:14)
    }
}

extension Studio {
    func priorReference(_ hit:Pick,for op:Feature,featureFace:Bool=false,featureEdge:Bool=false)throws->(Pick,[Double]){
        let position=doc.activeFeatures.firstIndex(where:{$0.id==op.id}) ?? doc.activeCount
        let result=kernel.request(["action":"referencePick","before":position,"featureFace":featureFace,"featureEdge":featureEdge,"id":hit.id,"face":hit.face,
                                   "vertex":hit.vertex,"edge":hit.edge,"point":hit.point])
        if let error=result["error"] as? String{throw StatusError(error)}
        var revised=hit
        revised.edge=result["edge"] as? Int ?? 0
        revised.vertex=result["vertex"] as? Int ?? 0
        revised.point=result["point"] as? [Double] ?? hit.point
        revised.face=result["face"] as? Int ?? -1
        return (revised,result["basis"] as? [Double] ?? [])
    }
}
