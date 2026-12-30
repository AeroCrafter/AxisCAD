import SceneKit
import SwiftUI
import AppKit

// Keep identities independent of both the list order and the position on the edge.
struct FilletStation:Identifiable,Codable,Equatable {
    var id=UUID()
    var percent:Double
    var radius:Double
    var positionKey:String{"filletPosition."+id.uuidString}
    var radiusKey:String{"filletRadius."+id.uuidString}
}
extension Feature {
    var edgeTreatment:Bool{kind=="fillet" || kind=="chamfer"}
    var variableBlend:Bool{kind=="fillet" && p["variable"]==1}
    var hasBlendPoints:Bool{kind=="fillet" && blendPoints?.isEmpty==false}
    var blendError:String?{
        guard variableBlend else{return nil}
        let stations=blendPoints ?? []
        guard stations.count<=16,Set(stations.map(\.id)).count==stations.count else{return "控制点过多或重复。"}
        guard stations.allSatisfy({$0.percent>0 && $0.percent<100 && $0.radius>=0.0005 && $0.radius<1e6}) else{return "位置须在 0% 与 100% 之间，半径须为正数。"}
        let stops=[0.0]+stations.map(\.percent).sorted()+[100.0]
        guard zip(stops,stops.dropFirst()).allSatisfy({$1-$0>=0.0099999}) else{return "控制点之间至少留出 0.01%。"}
        return nil
    }
    mutating func addBlendPoint(){
        guard variableBlend,blendError==nil,(blendPoints?.count ?? 0)<16 else{return}
        let start=FilletStation(percent:0,radius:p["r"] ?? 1)
        let end=FilletStation(percent:100,radius:p["r2"] ?? 2)
        var list=(blendPoints ?? []).sorted{$0.percent<$1.percent}
        let stations=[start]+list+[end]
        let gaps=zip(stations,stations.dropFirst()).map{$1.percent-$0.percent}
        guard let i=gaps.firstIndex(of:gaps.max() ?? 0) else{return}
        let a=stations[i],b=stations[i+1]
        list.insert(FilletStation(percent:((a.percent+b.percent)*50).rounded()/100,radius:(a.radius+b.radius)/2),at:i)
        blendPoints=list
    }
}
extension Project {
    static func variableGrip()->Project{
        var plate=Feature("pad","握柄基体",["w":100,"h":36,"depth":16],"","grip")
        plate.color="88AACA"
        var blend=Feature("fillet","变半径圆角1",["r":2,"r2":4,"variable":1,"edges":0,"edge":4],"grip","edge")
        blend.blendPoints=[FilletStation(percent:24,radius:5),FilletStation(percent:50,radius:9),FilletStation(percent:76,radius:6)]
        return Project(features:[plate,blend],revision:15)
    }
}

struct FilletPointEditor:View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    func field(_ point:FilletStation,_ key:WritableKeyPath<FilletStation,Double>)->Binding<Double>{
        Binding(get:{f.blendPoints?.first{$0.id==point.id}?[keyPath:key] ?? point[keyPath:key]},set:{value in
            if let i=f.blendPoints?.firstIndex(where:{$0.id==point.id}){f.blendPoints?[i][keyPath:key]=value}
        })
    }
    var body:some View{
        HStack{
            Caption("控制点")
            Button("添加"){f.addBlendPoint()}.controlSize(.small)
                .disabled(f.blendError != nil || (f.blendPoints?.count ?? 0)>=16)
        }
        if let points=f.blendPoints,!points.isEmpty{
            HStack(spacing:4){
                Text("位置 %").frame(maxWidth:.infinity)
                Text("半径 mm").frame(maxWidth:.infinity)
                Spacer().frame(width:17)
            }.font(.system(size:11)).foregroundStyle(infoGray)
            ForEach(points){point in
                HStack(spacing:4){
                    Scalar(title:"",value:field(point,\.percent),small:true).equationStatus(s.doc,f.id,point.positionKey)
                    Scalar(title:"",value:field(point,\.radius),small:true).equationStatus(s.doc,f.id,point.radiusKey)
                    Button{
                        f.blendPoints?.removeAll{$0.id==point.id}
                        if f.blendPoints?.isEmpty==true{f.blendPoints=nil}
                    }label:{Image(systemName:"minus.circle").frame(width:17)}
                        .buttonStyle(.plain).help("移除控制点")
                }
            }
        }
        let message=f.blendError ?? s.edgeError
        Text(message ?? ((f.p["edge"] ?? 0)>0 ? "添加后可沿边拖动蓝点，或输入位置和半径。":"请先在模型上选择一条边。"))
            .foregroundStyle(message==nil ? infoGray:Color.red)
            .font(.system(size:11.5)).fixedSize(horizontal:false,vertical:true)
    }
}

extension Studio {
    var pickingBlendEdge:Bool{draft?.edgeTreatment==true && draft?.faceBlend != true && (editing==nil || sourceEdgeMode) && (draft?.p["edges"] ?? 0)==0}
    func pickBlendEdge(_ pick:Pick?) {
        guard var f=draft,let pick,pick.id==f.target,pick.edge>0 else{
            show("请单击同一实体的一条边。");return
        }
        do{
            try f.selectEdge(pick.edge,face:pick.face)
            draft=f;problem="";status="已选 "+String(f.edgeIndices.count)+" 条边线"
        }catch{notice(error.localizedDescription)}
    }
}

struct FilletDrag {
    let feature:String
    let station:UUID
    let path:[CGPoint]
    func fraction(at location:CGPoint)->Double?{
        guard path.count>1 else{return nil}
        var closest=Double.infinity,percent:Double?
        for i in 1..<path.count{
            let a=path[i-1],b=path[i],dx=b.x-a.x,dy=b.y-a.y
            let q=dx*dx+dy*dy
            guard q>1e-8 else{continue}
            let t=min(1,max(0,((location.x-a.x)*dx+(location.y-a.y)*dy)/q))
            let distance=hypot(location.x-a.x-t*dx,location.y-a.y-t*dy)
            if distance<closest{
                closest=distance
                percent=100*(Double(i-1)+t)/Double(path.count-1)
            }
        }
        return percent
    }
    func move(_ studio:Studio,to location:CGPoint){
        guard !studio.busy,var f=studio.draft,f.id==feature,f.variableBlend,let points=f.blendPoints,
              let index=points.firstIndex(where:{$0.id==station}),let percent=fraction(at:location) else{return}
        let current=points[index]
        if studio.doc.equations?.contains(where:{!$0.disabled && $0.target==EquationTarget(f.id,current.positionKey)})==true{
            studio.show("该位置由方程式控制。");return
        }
        let lower=(points.map(\.percent).filter{$0<current.percent}.max() ?? 0)+0.01
        let upper=(points.map(\.percent).filter{$0>current.percent}.min() ?? 100)-0.01
        guard lower<=upper else{return}
        let value=min(upper,max(lower,(percent*10).rounded()/10))
        guard abs(value-current.percent)>0.000001 else{return}
        f.blendPoints?[index].percent=value
        studio.draft=f
    }
}

extension OrbitView {
    private var filletMarkers:[(location:CGPoint,percent:Double,radius:Double)]{
        guard let s=studio,s.draft?.variableBlend==true,s.exploded==0,!s.sectionView,
              let marks=s.previewMesh?["blendMarkers"] as? [Dict] else{return []}
        return marks.compactMap{item in
            guard let xyz=item["point"] as? [Double],xyz.count==3,
                  let t=item["percent"] as? Double,let r=item["radius"] as? Double else{return nil}
            return (projection.project(SIMD3(xyz[0],xyz[1],xyz[2])),t,r)
        }
    }
    func filletHandle(at click:CGPoint)->FilletDrag?{
        guard let s=studio,let f=s.draft,let points=f.blendPoints,
              let path=s.previewMesh?["blendPath"] as? [[Double]],path.count>1,
              path.allSatisfy({$0.count==3}) else{return nil}
        let hits=filletMarkers.filter{$0.percent>0 && $0.percent<100}
        func distance(_ p:CGPoint)->Double{hypot(click.x-p.x,click.y-p.y)}
        guard let match=hits.min(by:{distance($0.location)<distance($1.location)}),distance(match.location)<=10,
              let point=points.first(where:{abs($0.percent-match.percent)<1e-6}) else{return nil}
        return FilletDrag(feature:f.id,station:point.id,path:path.map{projection.project(SIMD3($0[0],$0[1],$0[2]))})
    }
    func drawFilletMarkers(){
        let markers=filletMarkers
        guard !markers.isEmpty else{return}
        let blue=rgb("075BA6")
        var labels=[CGRect]()
        for (i,item) in markers.enumerated(){
            let p=item.location
            guard bounds.contains(p) else{continue}
            let fixed=i==0 || i==markers.count-1
            let dot=NSBezierPath(ovalIn:CGRect(x:p.x-5,y:p.y-5,width:10,height:10))
            (fixed ? rgb("34495F"):blue).setFill();dot.fill()
            NSColor.white.setStroke();dot.lineWidth=1.5;dot.stroke()
            let title=(fmt(item.percent,2)+"%   R"+fmt(item.radius,3)) as NSString
            let style:[NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.medium),.foregroundColor:rgb("14374E")]
            let w=title.size(withAttributes:style).width+14
            let x=max(4,min(p.x-w/2,bounds.width-w-4))
            for h:CGFloat in [34,-35,62,-63,90,-91,118,-119]{
                let box=CGRect(x:x,y:p.y+h-10,width:w,height:20)
                guard bounds.insetBy(dx:3,dy:4).contains(box),!labels.contains(where:{$0.intersects(box)}) else{continue}
                guard !markers.contains(where:{box.insetBy(dx:-5,dy:-5).contains($0.location)}) else{continue}
                let link=NSBezierPath()
                link.move(to:CGPoint(x:p.x,y:p.y+(h>0 ? 5:-5)))
                link.line(to:CGPoint(x:max(box.minX+4,min(p.x,box.maxX-4)),y:h>0 ? box.minY:box.maxY))
                blue.setStroke();link.stroke()
                let bubble=NSBezierPath(roundedRect:box,xRadius:2,yRadius:2)
                rgb("F8FCFF").setFill();bubble.fill()
                rgb("628BB1").setStroke();bubble.stroke()
                title.draw(at:CGPoint(x:box.minX+7,y:box.minY+3),withAttributes:style)
                labels.append(box.insetBy(dx:-4,dy:-3))
                break
            }
        }
    }
}

// Both materials share the same vertices and normals. Keep triangles grouped by
// face so that the changed area, including the true width of the blend, is visible.
extension OrbitView {
    func highlightEdges(_ base:SCNGeometry,ends:[Int],generated:Set<Int>)->SCNGeometry{
        var original=[UInt32](),changed=[UInt32]()
        var offset=0
        for (face,end) in ends.enumerated(){
            let range=UInt32(offset)..<UInt32(3*end)
            if generated.contains(face){changed.append(contentsOf:range)}
            else{original.append(contentsOf:range)}
            offset=3*end
        }
        guard !original.isEmpty,!changed.isEmpty,let material=base.firstMaterial else{return base}
        let shape=SCNGeometry(sources:base.sources,elements:[
            SCNGeometryElement(indices:original,primitiveType:.triangles),
            SCNGeometryElement(indices:changed,primitiveType:.triangles)])
        let stock=SCNMaterial()
        stock.diffuse.contents=rgb("8FAEC5");stock.lightingModel = .blinn
        stock.specular.contents=NSColor(white:0.10,alpha:1)
        material.diffuse.contents=rgb("F5AC25")
        shape.materials=[stock,material]
        return shape
    }
}
