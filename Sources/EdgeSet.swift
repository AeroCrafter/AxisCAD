import SwiftUI
import SceneKit

struct ExtraEdge:Identifiable,Equatable,Codable {
    var id=UUID()
    var edge:Int
    var radius:Double
    var key:String{"extra."+id.uuidString}
    var dimension:String{"edgeRadius."+id.uuidString}
    var record:Dict{["id":id.uuidString,"edge":edge,"radius":radius]}
}

extension Feature {
    var selectsOneEdgeAtATime:Bool{variableBlend || kind=="chamfer" && (p["chamferMode"] ?? 0)>0}
    var hasExtraEdges:Bool{edgeTreatment && extraEdges?.isEmpty==false}
    var perEdgeRadii:Bool{kind=="fillet" && hasExtraEdges && p["multipleRadius"]==1}
    var firstEdge:Int{Int(exactly:p["edge"] ?? 0) ?? 0}
    var edgeIndices:[Int]{
        guard (p["edges"] ?? 0)==0,firstEdge>0 else{return []}
        return [firstEdge]+(extraEdges ?? []).map(\.edge)
    }
    func selectionRecords()throws->[Dict]?{
        guard let entries=extraEdges,!entries.isEmpty else{return nil}
        guard edgeTreatment,!selectsOneEdgeAtATime,(p["edges"] ?? 0)==0,firstEdge>0,
              entries.count<256,Set(entries.map(\.id)).count==entries.count,
              Set(edgeIndices).count==entries.count+1,entries.allSatisfy({
                  $0.edge>0 && $0.edge<10_000_000 && $0.radius.isFinite && $0.radius>0 && $0.radius<1e6
              })else{throw StatusError("选择包含重复或失效的边线，请检查选取对象和半径。")}
        return entries.map(\.record)
    }
    mutating func clearEdges(){
        p["edge"]=0;p["face"] = -1;p["multipleRadius"]=nil
        extraEdges=nil
        shapeLinks=shapeLinks?.filter{!$0.key.hasPrefix("extra.") && $0.key != "edge" && $0.key != "face"}
    }
    mutating func dropEdge(_ index:Int){
        var rows=extraEdges ?? []
        if index==firstEdge{
            guard !rows.isEmpty else{clearEdges();return}
            let first=rows.removeFirst()
            if perEdgeRadii{p["r"]=first.radius}
            p["edge"]=Double(first.edge);p["face"] = -1
            shapeLinks?["face"]=nil
            let link=shapeLinks?[first.key]
            shapeLinks?["edge"]=link
            shapeLinks?[first.key]=nil
        }else if let whereRow=rows.firstIndex(where:{$0.edge==index}){
            shapeLinks?[rows.remove(at:whereRow).key]=nil
        }
        extraEdges=rows.isEmpty ? nil:rows
        if rows.isEmpty{p["multipleRadius"]=nil}
    }
    mutating func selectEdge(_ index:Int,face:Int)throws{
        guard index>0 else{throw StatusError("请选择一条实体边线。")}
        p["edges"]=0
        if selectsOneEdgeAtATime || firstEdge<=0{
            clearEdges();p["edge"]=Double(index);p["face"]=Double(face)
        }else if edgeIndices.contains(index){
            dropEdge(index)
        }else{
            guard edgeIndices.count<256 else{throw StatusError("一个特征最多支持 256 条边。")}
            extraEdges=(extraEdges ?? [])+[ExtraEdge(edge:index,radius:max(0.001,p["r"] ?? 1))]
        }
    }
}

extension Studio {
    var sourceEdgeMode:Bool{edgeSetSnapshot != nil && draft?.edgeTreatment==true}
    var edgeBefore:Int{doc.activeFeatures.firstIndex{$0.id==draft?.id} ?? doc.activeCount}
    func editSelectedEdges(){
        guard var op=draft,op.edgeTreatment else{return}
        if sourceEdgeMode{finishSelectingEdges(cancel:false);return}
        edgeSetSnapshot=op
        if (op.p["edges"] ?? 0) != 0{op.clearEdges();op.p["edges"]=0}
        problem="";previewMesh=nil
        draft=op
        show("在原始实体上选边，再次单击可移除。完成后查看预览。")
    }
    func finishSelectingEdges(cancel:Bool){
        guard let previous=edgeSetSnapshot else{return}
        edgeSetSnapshot=nil;blendFaceSlot=nil
        previewMesh=nil
        if cancel{draft=previous}else{refreshPreview()}
        problem="";show(cancel ? "已恢复原选择":"预览所选边线")
    }
}

struct SelectedEdgesPanel:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    func radius(_ key:UUID?)->Binding<Double>{
        Binding(get:{
            guard let key else{return f.p["r"] ?? 1}
            return f.extraEdges?.first{$0.id==key}?.radius ?? 1
        },set:{v in
            if let key,let i=f.extraEdges?.firstIndex(where:{$0.id==key}){f.extraEdges?[i].radius=v}
            else if key==nil{f.p["r"]=v}
        })
    }
    @ViewBuilder func row(_ index:Int,_ item:ExtraEdge?) -> some View{
        HStack(spacing:4){
            Text("边线<"+String(index)+">").lineLimit(1)
                .font(.system(size:12)).frame(maxWidth:.infinity,alignment:.leading)
            if f.perEdgeRadii{
                Scalar(title:"R",value:radius(item?.id),small:true)
                    .equationStatus(s.doc,f.id,item?.dimension ?? "r").frame(width:91)
            }
            Button{f.dropEdge(index)}label:{Image(systemName:"xmark").font(.system(size:10))}
                .buttonStyle(.plain).frame(width:16).help("移除边线")
        }.padding(.horizontal,6).frame(minHeight:23)
    }
    var body:some View{
        HStack(spacing:4){
            Caption(f.kind=="fillet" ? "圆角项目":"要倒角化的项目")
            Button(s.sourceEdgeMode ? "完成选取":"选择边线"){s.editSelectedEdges()}
                .controlSize(.small)
        }
        if (f.p["edges"] ?? 0)==0{
            VStack(spacing:3){
                if f.firstEdge>0{
                    ScrollView{
                        VStack(spacing:2){
                            row(f.firstEdge,nil)
                            ForEach(f.extraEdges ?? []){item in row(item.edge,item)}
                        }
                    }.frame(height:min(CGFloat(f.edgeIndices.count)*(f.perEdgeRadii ? 32:25)+2,149))
                }else{Text("单击要加工的边线").font(.caption).foregroundStyle(infoGray).frame(maxWidth:.infinity,minHeight:39)}
            }.padding(.vertical,3)
            .background(Color(nsColor:rgb(s.sourceEdgeMode ? "D7EBFF":"EDF5FE")))
            .overlay(Rectangle().stroke(s.sourceEdgeMode ? teal:teal.opacity(0.45)))
            HStack{
                Text("已选 "+String(f.edgeIndices.count)+" 条边").foregroundStyle(infoGray)
                Spacer()
                if s.sourceEdgeMode{Button("恢复"){s.finishSelectingEdges(cancel:true)}}
                Button("清空"){f.clearEdges()}.disabled(f.firstEdge<=0)
            }.controlSize(.small).font(.system(size:11))
            if f.kind=="fillet" && f.hasExtraEdges {
                Toggle("多半径圆角",isOn:Binding(get:{f.perEdgeRadii},set:{v in
                    var op=f;op.p["multipleRadius"]=v ? 1:0
                    if v,let items=op.extraEdges{
                        op.extraEdges=items.map{old in var next=old;next.radius=op.p["r"] ?? 1;return next}
                    }
                    f=op
                })).toggleStyle(.checkbox)
            }
        }
    }
}

extension Project {
    static func edgeGuide()->Project{
        var base=Feature("pad","导向板",["w":96,"h":44,"depth":14],"","base")
        base.color="88ACC8"
        var fillet=Feature("fillet","多半径圆角1",["r":3,"edges":0,"edge":4,"multipleRadius":1],"base","rounds")
        fillet.extraEdges=[ExtraEdge(edge:10,radius:7)]
        let holes=Feature("hole","安装孔",["d":7,"through":1,"four":1,"px":66,"py":18],"base","mount")
        return Project(features:[base,fillet,holes],revision:16)
    }
}

extension OrbitView {
    func drawEdgeSelection(){
        guard let studio,studio.sourceEdgeMode,let mesh=studio.previewMesh,
              mesh["edgeSource"] as? Bool==true,
              let lines=mesh["selectedEdges"] as? Data,!lines.isEmpty else{return}
        let path=NSBezierPath()
        let space=projection
        lines.withUnsafeBytes{bytes in
            var index=0
            func value(_ position:Int)->Double{Double(bytes.loadUnaligned(fromByteOffset:position,as:Float.self))}
            while index+24<=bytes.count{
                let start=space.project(SIMD3(value(index),value(index+4),value(index+8)))
                let finish=space.project(SIMD3(value(index+12),value(index+16),value(index+20)))
                path.move(to:start);path.line(to:finish);index+=24
            }
        }
        path.lineCapStyle = .round
        NSColor.white.withAlphaComponent(0.8).setStroke();path.lineWidth=4;path.stroke()
        rgb("0879D0").setStroke();path.lineWidth=2.4;path.stroke()
    }
}
