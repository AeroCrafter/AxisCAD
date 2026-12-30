import Foundation
import simd

typealias UV = SIMD2<Double>
extension SIMD2 where Scalar==Double {
    init(_ p:CGPoint){self.init(p.x,p.y)}
    var cg:CGPoint{CGPoint(x:x,y:y)}
    var mag:Double{hypot(x,y)}
    var turn:UV{UV(-y,x)}
    func cross2(_ v:UV)->Double{x*v.y-y*v.x}
}
private let turnAngle=Double.pi*2
private func positive(_ a:Double)->Double{
    let t=a.truncatingRemainder(dividingBy:turnAngle)
    return t<0 ? t+turnAngle:t
}

struct SketchEdge:Equatable,Codable {
    var a:Int
    var b:Int
    var center:Int?
    var clockwise=false
    var guide=false
    var infinite:Bool?
    var source:CurveSpan?
    var circle:Bool{a==b && center != nil}
    var indices:[Int]{[a,b]+[center].compactMap{$0}}
    var reversed:Self{Self(a:b,b:a,center:center,clockwise:!clockwise,guide:guide,infinite:infinite,source:source?.range(1,0))}
    func reindexed(_ map:(Int)->Int)->Self{
        Self(a:map(a),b:map(b),center:center.map(map),clockwise:clockwise,guide:guide,infinite:infinite,source:source)
    }
}

/// Parameter 0...1 always follows the edge from a to b. A full circle has a
/// seam for the solver only. Trimming never treats it as an intersection.
struct PlanarCurve {
    var a,b:UV
    var center:UV?
    var clockwise=false
    var source:CurveSpan?
    var infinite=false
    var isCircle:Bool {(center != nil || source != nil) && a==b}
    var radius:Double{center.map{(a-$0).mag} ?? 0}
    var sweep:Double{
        guard let c=center else{return 0}
        if isCircle{return clockwise ? -turnAngle:turnAngle}
        let u=a-c,v=b-c
        let angle=atan2(u.cross2(v),simd_dot(u,v))
        return clockwise ? -positive(-angle):positive(angle)
    }
    var length:Double{source?.length ?? (center==nil ? (b-a).mag:abs(sweep)*radius)}
    func at(_ t:Double)->UV{
        if t==0{return a};if t==1{return b}
        if let source{return source.point(t)}
        guard let c=center else{return a+(b-a)*t}
        let u=a-c,angle=sweep*t
        return c+u*cos(angle)+u.turn*sin(angle)
    }
    func fraction(_ p:UV)->Double{
        if let source{
            if (p-a).mag<1e-7{return 0}
            if (p-b).mag<1e-7{return 1}
            return source.fraction(p)
        }
        guard let c=center else{return simd_dot(p-a,b-a)/max(1e-20,simd_length_squared(b-a))}
        if (p-a).mag<1e-7{return 0}
        if (p-b).mag<1e-7{return 1}
        let u=a-c,v=p-c,t=atan2(u.cross2(v),simd_dot(u,v))
        return positive(clockwise ? -t:t)/max(1e-15,abs(sweep))
    }
    func contains(_ p:UV)->Bool{
        let t=fraction(p)
        if infinite{return (p-at(t)).mag<1e-5}
        return t >= -1e-8 && t<=1+1e-8 && (p-at(min(1,max(0,t)))).mag<1e-5
    }
    func nearest(_ p:UV)->UV{
        let t=fraction(p)
        if infinite || (0...1).contains(t){return at(t)}
        return (p-a).mag<(p-b).mag ? a:b
    }
    func distance(_ p:UV)->Double{(p-nearest(p)).mag}
    func intersections(_ other:Self,extend:Bool=false,both:Bool=false)->[UV] {
        let hits:[UV]
        if let source{hits=source.hits(other)}
        else if let source=other.source{hits=source.hits(self)}
        else if let c=center,let d=other.center {
            let l=(d-c).mag,r=radius,s=other.radius
            guard l>1e-8,l<r+s+1e-8,l>abs(r-s)-1e-8 else{return []}
            let axis=(d-c)/l,h=(r*r-s*s+l*l)/(2*l)
            let base=c+h*axis,z=sqrt(max(0,r*r-h*h))
            hits=z<1e-7 ? [base]:[base+axis.turn*z,base-axis.turn*z]
        }else if center != nil || other.center != nil {
            let circle=center==nil ? other:self,line=center==nil ? self:other
            guard let c=circle.center,line.length>1e-8 else{return []}
            let foot=line.at(line.fraction(c)),h=circle.radius*circle.radius-simd_length_squared(foot-c)
            guard h >= -1e-8 else{return []}
            let offset=(line.b-line.a)*(sqrt(max(0,h))/line.length)
            hits=offset.mag<1e-7 ? [foot]:[foot-offset,foot+offset]
        }else{
            let u=b-a,v=other.b-other.a,den=u.cross2(v)
            guard abs(den)>1e-12*u.mag*v.mag else{return []}
            hits=[a+u*((other.a-a).cross2(v)/den)]
        }
        return hits.filter{(extend || both || contains($0)) && (both || other.contains($0))}
    }
    static func arc(_ a:UV,_ mid:UV,_ b:UV)throws->Self{
        let u=mid-a,v=b-a,k=2*u.cross2(v)
        guard abs(k)>1e-8 else{throw StatusError("圆弧的三个点不能重合或共线。")}
        let c=a+(u.turn*simd_length_squared(v)-v.turn*simd_length_squared(u))/k
        return Self(a:a,b:b,center:c,clockwise:k<0)
    }
    var record:[Double]{
        if let source{return source.record}
        if isCircle,let c=center{return [c.x,c.y,radius]}
        if center != nil{let m=at(0.5);return [a.x,a.y,m.x,m.y,b.x,b.y]}
        return [a.x,a.y,b.x,b.y]
    }
}

struct SketchNetwork:Equatable,Codable {
    var nodes=[UV]()
    var edges=[SketchEdge]()
    var links=[SketchLink]()
    // Point-indexed constraints from older closed polylines. Preserve their
    // original equation and dimensions when the sketch becomes a network.
    var pointRules:[Relation]?
    var relationCount:Int{links.count+(pointRules?.count ?? 0)}
    func curve(_ e:SketchEdge)->PlanarCurve{
        PlanarCurve(a:nodes[e.a],b:nodes[e.b],center:e.center.map{nodes[$0]},clockwise:e.clockwise,source:e.source,infinite:e.infinite==true)
    }
    mutating func node(_ p:UV,join:Bool=true)->Int{
        if join,let i=nodes.indices.first(where:{i in
            (nodes[i]-p).mag<1e-7 && !edges.contains(where:{$0.circle && $0.a==i})
        }){return i}
        nodes.append(p);return nodes.count-1
    }
    // A point on a segment needs an equation to follow later edits. Shared
    // endpoints already move together and must not receive redundant rules.
    mutating func attach(_ vertex:Int,to candidates:[Int]){
        for i in candidates {
            let edge=edges[i]
            guard edge.source==nil,!edge.indices.contains(vertex) else{continue}
            let shape=curve(edge),p=nodes[vertex]
            guard shape.distance(p)<1e-7 else{continue}
            let picks:[SketchPick]=[.vertex(vertex),.edge(i)]
            if !links.contains(where:{$0.kind == .coincident && Set($0.picks)==Set(picks)}){
                links.append(SketchLink(kind:.coincident,picks:picks))
            }
        }
    }
    mutating func append(_ c:PlanarCurve,guide:Bool=false) {
        let a=node(c.a,join:!c.isCircle), b=c.isCircle ? a:node(c.b)
        var center:Int?
        if let p=c.center{center=node(p,join:false)}
        edges.append(SketchEdge(a:a,b:b,center:center,clockwise:c.clockwise,guide:guide || c.infinite,infinite:c.infinite ? true:nil,source:c.source))
    }
    func validate(checkShape:Bool=true)throws{
        guard nodes.count<=8192,edges.count<=4096,links.count<=1200,
              nodes.allSatisfy({$0.x.isFinite && $0.y.isFinite && abs($0.x)<1e6 && abs($0.y)<1e6}) else{throw StatusError("草图点无效或数量超限。")}
        for e in edges{
            if e.infinite==true && (!e.guide || e.source != nil || e.center != nil){throw StatusError("无限长度只适用于直线构造几何体。")}
            guard e.indices.allSatisfy(nodes.indices.contains) else{throw StatusError("草图线段引用了不存在的点。")}
            if let source=e.source{
                try source.verify()
                guard let first=source.samples.first,let last=source.samples.last,
                      (first-nodes[e.a]).mag<1e-6,(last-nodes[e.b]).mag<1e-6 else{throw StatusError("原曲线的剪裁端点不能单独移动。")}
            }
            if !checkShape{continue}
            let c=curve(e)
            guard c.length>1e-6 else{throw StatusError("操作会产生零长度线段。")}
            if let center=c.center {
                guard c.radius>0.0002,abs((c.b-center).mag-c.radius)<1e-5 else{throw StatusError("圆弧端点半径不一致。")}
            }
        }
        for link in links{try link.validate(in:self)}
        for rule in pointRules ?? [] {
            guard (0...15).contains(rule.type),rule.goal.isFinite,rule.aux.isFinite,
                  [rule.a,rule.b,rule.c,rule.d].allSatisfy(nodes.indices.contains) else{throw StatusError("旧草图关系中的控制点无效。")}
        }
    }

    /// Weld geometrically coincident endpoints for topology only. Independent
    /// point IDs and their constraints remain independent in the document.
    func paths(allowOpen:Bool)throws->[(chain:[[Double]],guide:Bool)]{
        try validate()
        guard !edges.isEmpty else{throw StatusError("草图中没有线段。")}
        var result=[(chain:[[Double]],guide:Bool)]()
        if allowOpen {return edges.map{([curve($0).record],$0.guide)}}
        var unused=edges.filter{!$0.guide}
        while let first=unused.popLast(){
            var path=[curve(first).record]
            let start=nodes[first.a]
            var tip=nodes[first.b]
            while (tip-start).mag>1e-7{
                let matches=unused.indices.filter{i in
                    let e=unused[i]
                    return !e.circle && ((nodes[e.a]-tip).mag<1e-7 || (nodes[e.b]-tip).mag<1e-7)
                }
                guard matches.count==1 else{
                    throw StatusError(matches.isEmpty ? "草图有开放端点，请补线闭合或将多余线段设为构造几何体。":"端点处有分支，请修剪多余的线段。")
                }
                var next=unused.remove(at:matches[0])
                if (nodes[next.a]-tip).mag>1e-7{next=next.reversed}
                path.append(curve(next).record);tip=nodes[next.b]
            }
            result.append((path,false))
        }
        return result
    }
    func nearestEdge(_ p:UV,ignoring:Set<Int>=[],skipGuides:Bool=false)->Int?{
        var best:Int?,distance=Double.infinity
        for i in edges.indices where !ignoring.contains(i) && (!skipGuides || !edges[i].guide){
            let d=curve(edges[i]).distance(p)
            if d<distance{distance=d;best=i}
        }
        return best
    }
    var bounds:CGRect {
        var box=CGRect.null
        for e in edges {
            let c=curve(e)
            if let source=c.source{
                for p in source.samples{box=box.union(CGRect(origin:p.cg,size:.zero))}
                continue
            }
            for i in 0...(c.center==nil ? 1:32){
                let p=c.at(Double(i)/(c.center==nil ? 1:32))
                box=box.union(CGRect(origin:p.cg,size:.zero))
            }
        }
        return box.isNull ? .zero:box
    }
}

extension Feature {
    var usesNewCurves:Bool{
        sketchPins?.isEmpty==false || net?.edges.contains(where:{($0.source?.kind ?? 0)>=9})==true ||
        contours?.contains(where:{$0.net?.edges.contains(where:{($0.source?.kind ?? 0)>=9})==true})==true
    }
    var hasNetwork:Bool{net != nil || contours?.contains(where:{$0.net != nil})==true}
    mutating func adopt(_ g:SketchNetwork){
        setPlaneOrigin();p["profile"]=8
        net=g;detail=nil;points=[];relations=nil;contours=nil
    }
    func wireRecords(sketch:Bool)throws->[Dict]{
        if profileIndex==9 && !sketch{return []}
        guard let g=net else{
            var records=[try contourRecord()]
            if sketch && drawnRectangle{
                var parameters=p;parameters["profile"]=8
                for (a,b) in rectangleLines where (a-b).mag>1e-7{
                    records.append(["p":parameters,"basis":basis,"chain":[[a.x,a.y,b.x,b.y]],"construction":true])
                }
            }
            return records
        }
        return try g.paths(allowOpen:sketch).map{ path in
            ["p":p,"basis":basis,"chain":path.chain,"construction":path.guide] as Dict
        }
    }
    func unifiedNetwork()throws->SketchNetwork{
        var network=SketchNetwork()
        for f in [self]+(contours ?? []).map({$0.feature(basis)}) {
            if let g=f.net {
                try g.validate()
                let base=network.nodes.count,edges=network.edges.count
                network.nodes+=g.nodes
                network.edges+=g.edges.map{$0.reindexed{$0+base}}
                network.links+=g.links.map{$0.shifted(nodes:base,edges:edges)}
                if let raw=g.pointRules {
                    network.pointRules=(network.pointRules ?? [])+raw.compactMap{$0.remapped{$0+base}}
                }
                continue
            }
            guard !f.linkedOffset else{throw StatusError("请先解除关联等距，避免剪裁破坏原始轮廓的引用。")}
            if f.relations?.isEmpty==false && (f.profileIndex != 3 || f.hasRounds){
                throw StatusError("该曲线含受约束的虚拟点。请先解除相关点约束。")
            }
            let o=UV(f.sketchOffset),r=(f.p["d"] ?? 20)/2
            func line(_ a:UV,_ b:UV){
                if (a-b).mag>1e-7{network.append(PlanarCurve(a:a,b:b),guide:f.construction)}
            }
            if f.hasRounds {
                let corners=try f.cornerGeometry()
                for i in corners.indices {
                    let q=corners[i]
                    if q.radius>0 {network.append(try .arc(o+UV(q.entry),o+UV(q.mid),o+UV(q.exit)),guide:f.construction)}
                    line(o+UV(q.exit),o+UV(corners[(i+1)%corners.count].entry))
                }
            }else if [0,3,7].contains(f.profileIndex){
                let pts=f.corners.map{o+UV($0)}
                let base=network.edges.count
                for i in pts.indices{line(pts[i],pts[(i+1)%pts.count])}
                if f.profileIndex==0{
                    for i in base..<network.edges.count{
                        let edge=network.edges[i]
                        let kind:LinkKind=network.nodes[edge.a].x==network.nodes[edge.b].x ? .vertical:.horizontal
                        network.links.append(SketchLink(kind:kind,picks:[.edge(i)]))
                    }
                }else if let rules=f.relations,!rules.isEmpty{
                    let map=pts.map{p in network.nodes.firstIndex(where:{($0-p).mag<1e-7})}
                    var added=network.pointRules ?? []
                    for rule in rules{
                        guard var r=rule.remapped({map.indices.contains($0) ? map[$0]:nil}) else{throw StatusError("不能映射原来的控制点。")}
                        if [0,12,14].contains(r.type){r.goal+=o.x}
                        if [13,15].contains(r.type){r.goal+=o.y}
                        if r.type==0{r.aux+=o.y}
                        added.append(r)
                    }
                    network.pointRules=added
                }
            }else if f.profileIndex==2 || f.profileIndex==4{
                let data=f.profileIndex==2 ? [o.x,o.y,(f.p["w"] ?? 45)/2,(f.p["h"] ?? 28)/2]:
                    f.points.flatMap{[o.x+$0[0],o.y+$0[1]]}
                let span=CurveSpan(kind:f.profileIndex,data:data)
                try span.verify()
                let p=span.point(0)
                network.append(PlanarCurve(a:p,b:p,source:span),guide:f.construction)
            }else if f.profileIndex==1{
                let p=o+UV(r,0)
                network.append(PlanarCurve(a:p,b:p,center:o),guide:f.construction)
            }else if f.profileIndex==6{
                let u=UV(cos(f.rotation),sin(f.rotation)),n=u.turn*r
                let a=o-u*f.slotHalfLength,b=o+u*f.slotHalfLength
                line(a-n,b-n);network.append(PlanarCurve(a:b-n,b:b+n,center:b),guide:f.construction)
                line(b+n,a+n);network.append(PlanarCurve(a:a+n,b:a-n,center:a),guide:f.construction)
            }else if f.profileIndex==5 && f.points.count==3{
                let pts=f.points.map{o+UV($0[0],$0[1])}
                network.append(try .arc(pts[0],pts[1],pts[2]),guide:f.construction)
                line(pts[2],pts[0])
            }else{throw StatusError("请先完成绘制，再选择要修改的曲线。")}
            for (a,b) in f.rectangleLines where (a-b).mag>1e-7{
                network.append(PlanarCurve(a:o+a,b:o+b),guide:true)
            }
        }
        try network.validate()
        return network
    }
}
