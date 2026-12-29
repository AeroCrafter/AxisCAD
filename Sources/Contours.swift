import SwiftUI

// A sketch keeps one directly editable loop plus its sibling loops. The original
// single-loop encoding remains readable. All loops share the same support plane.
struct SketchContour:Codable,Equatable {
    var p:Params
    var points:[[Double]]
    var relations:[Relation]?
    var detail:SketchDetail?
    var net:SketchNetwork?
    init(_ feature:Feature){
        p=feature.p.filter{profileKeys.contains($0.key)}
        points=feature.points
        relations=feature.relations;detail=feature.detail;net=feature.net
    }
    func feature(_ basis:[Double])->Feature{
        var f=Feature("sketch","草图",p)
        f.basis=basis;f.points=points;f.relations=relations;f.detail=detail;f.net=net
        return f
    }
    var name:String{
        let names=["矩形","圆","椭圆","折线","样条曲线","圆弧","直槽口","多边形","草图线段"]
        let i=Int(p["profile"] ?? 0)
        return (detail?.construction==true ? "构造 · ":detail?.source != nil ? "等距 · ":"")+(names.indices.contains(i) ? names[i]:"轮廓")
    }
}
extension Feature{
    var sketchOffset:CGPoint{
        let axis=Int(p["axis"] ?? 0)
        return CGPoint(x:p[basis.isEmpty ? (axis==2 ? "y":"x"):"du"] ?? 0,y:p[basis.isEmpty ? (axis==0 ? "y":"z"):"dv"] ?? 0)
    }
    mutating func setPlaneOrigin(){
        let axis=Int(p["axis"] ?? 0)
        if basis.isEmpty{
            p[axis==2 ? "y":"x"]=0;p[axis==0 ? "y":"z"]=0
        }else{p["du"]=0;p["dv"]=0}
    }
    mutating func validateContours()throws{
        guard var loops=contours else{return}
        guard isProfile,loops.count<=100 else{throw StatusError("草图包含无效或过多的轮廓。")}
        for i in loops.indices{
            var loop=loops[i].feature(basis)
            guard loop.p.values.allSatisfy({$0.isFinite && abs($0)<1e6}),
                  loop.points.allSatisfy({$0.count>=2 && $0.allSatisfy({$0.isFinite && abs($0)<1e6})}) else{
                throw StatusError("无效草图轮廓")
            }
            _=try loop.solveSketch()
            loops[i]=SketchContour(loop)
        }
        contours=loops
    }
    // Distance to the visible curve, used for switching the active dimension target.
    func sketchDistance(_ point:CGPoint)->Double{
        if let net{return net.edges.map{net.curve($0).distance(UV(point))}.min() ?? .infinity}
        let x=point.x-sketchOffset.x,y=point.y-sketchOffset.y
        if hasRounds,let corners=try? cornerGeometry(){
            let q=CGPoint(x:x,y:y)
            return corners.indices.map{corners[$0].distance(q,to:corners[($0+1)%corners.count])}.min() ?? .infinity
        }
        let a=max(0.0001,(p["w"] ?? 45)/2),b=max(0.0001,(p["h"] ?? 28)/2)
        switch Int(p["profile"] ?? 0){
        case 0:
            let dx=abs(x)-a,dy=abs(y)-b
            return dx>0 || dy>0 ? hypot(max(dx,0),max(dy,0)):min(-dx,-dy)
        case 1:return abs(hypot(x,y)-(p["d"] ?? 20)/2)
        case 2:return abs(hypot(x/a,y/b)-1)*min(a,b)
        case 6:
            let pt=localXY(x,y)
            return abs(hypot(max(0,abs(pt.x)-slotHalfLength),pt.y)-(p["d"] ?? 10)/2)
        case 7:
            let pt=localXY(x,y),vertices=regularVertices()
            var distance=Double.infinity
            for i in vertices.indices{
                let u=vertices[i],v=vertices[(i+1)%vertices.count]
                let ex=v.x-u.x,ey=v.y-u.y,px=pt.x-u.x,py=pt.y-u.y
                let t=min(1,max(0,(ex*px+ey*py)/max(1e-12,ex*ex+ey*ey)))
                distance=min(distance,hypot(px-t*ex,py-t*ey))
            }
            return distance
        default:
            var best=Double.infinity
            for i in points.indices{
                let p=points[i],q=points[(i+1)%points.count]
                let dx=q[0]-p[0],dy=q[1]-p[1]
                let u=x-p[0],v=y-p[1]
                let t=max(0,min(1,(u*dx+v*dy)/max(1e-12,dx*dx+dy*dy)))
                best=min(best,hypot(u-dx*t,v-dy*t))
            }
            return best
        }
    }
}
extension Studio{
    func activateContour(_ index:Int){
        guard !adjustment.active,sketchAnchor==nil,!slotSizing,var f=draft else{return}
        do{try f.resolveOffsets()}catch{notice(error.localizedDescription);return}
        guard var loops=f.contours,loops.indices.contains(index) else{return}
        let chosen=loops.remove(at:index)
        if !sketchBlank{loops.insert(SketchContour(f),at:index)}
        f.contours=loops.isEmpty ? nil:loops
        for k in profileKeys{f.p[k]=chosen.p[k]}
        f.points=chosen.points;f.relations=chosen.relations;f.detail=chosen.detail;f.net=chosen.net
        draft=f
        sketchAnchor=nil;sketchBlank=false;sketchTool="";sketchFreedom=nil
    }
    func selectNearestContour(_ pt:CGPoint,_ scale:Double,_ mid:CGPoint,centers:Bool=false){
        guard let f=displaySketch,let loops=f.contours,!loops.isEmpty else{return}
        let q=CGPoint(x:(pt.x-mid.x)/scale,y:(mid.y-pt.y)/scale)
        func proximity(_ loop:Feature)->Double{
            let d=loop.sketchDistance(q)
            guard centers,!loop.isPointProfile,loop.net==nil else{return d}
            let o=loop.sketchOffset
            return min(d,hypot(o.x-q.x,o.y-q.y))
        }
        var distance=sketchBlank ? Double.infinity:proximity(f)
        var selected:Int?
        for i in loops.indices {
            let d=proximity(loops[i].feature(f.basis))
            if d<distance {distance=d;selected=i}
        }
        if let selected,distance*scale<20{activateContour(selected)}
    }
}
struct ContourList:View {
    @ObservedObject var s:Studio
    let f:Feature
    var body:some View{
        let loops=f.contours ?? []
        Caption("其他轮廓")
        ForEach(loops.indices,id:\.self){i in
            HStack{
                Button(loops[i].name+"   "+loops[i].feature(f.basis).summary){s.activateContour(i)}
                Spacer()
                Button{
                    guard var copy=s.draft,copy.contours?.indices.contains(i)==true else{return}
                    copy.contours?.remove(at:i)
                    do{try copy.resolveOffsets();s.rememberSketch();s.draft=copy}
                    catch{s.notice(error.localizedDescription)}
                } label:{Image(systemName:"minus.circle")}.help("删除轮廓")
            }.buttonStyle(.plain).font(.callout)
        }
    }
}
