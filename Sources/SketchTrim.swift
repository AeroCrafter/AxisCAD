import Foundation
import simd

enum TrimMode:String,CaseIterable {
    case power="强劲剪裁",corner="边角",inside="在内剪除",outside="在外剪除",closest="剪裁到最近端",extend="延伸实体"
    var prompt:String{
        switch self{
        case .power:return "按住左键划过要剪掉的线段，或单击一段。"
        case .corner:return "依次点两条线要保留的一侧。"
        case .inside,.outside:return "先选两条边界，再点要剪裁的曲线。"
        case .closest:return "点选两交点间或端点到交点的部分。"
        case .extend:return "点击靠近待延伸端点的一侧。"
        }
    }
}
struct TrimChoice {
    var mode=TrimMode.power
    var keep=false
    var ignoreGuides=true
    var limits=[Int]()
    var first:UV?
    var stroke=[UV]()
    var original:Feature?
    var history=[(Feature,Bool)]()
    var redo=[(Feature,Bool)]()
    var active:Bool{original != nil}
}
private struct Fragment {
    let shape:PlanarCurve
    let guide:Bool
}
private extension PlanarCurve {
    func piece(_ lo:Double,_ hi:Double)->Self{
        Self(a:at(lo),b:at(hi),center:center,clockwise:clockwise,source:source?.range(lo,hi))
    }
    /// Distance along the continuation past the chosen endpoint.
    func extensionDistance(_ p:UV,fromStart:Bool)->Double? {
        let t=fraction(p)
        guard source==nil,!isCircle,!contains(p) else{return nil}
        if center != nil{return fromStart ? 2*Double.pi*radius-t*length:(t-1)*length}
        if fromStart ? t>=0:t<=1{return nil}
        return (fromStart ? -t:t-1)*length
    }
    func cornerAt(_ point:UV,keeping pick:UV)throws->(Self,Self?){
        guard !isCircle else{throw StatusError("边角操作请选直线或开放圆弧。")}
        if contains(point) {
            let t=fraction(point)
            if t<1e-7 || t>1-1e-7{return (self,nil)}
            return fraction(pick)<t ? (piece(0,t),piece(t,1)):(piece(t,1),piece(0,t))
        }
        guard source==nil else{throw StatusError("只能向外交点延伸直线与圆弧。")}
        var result=self
        if let left=extensionDistance(point,fromStart:true),
           left<(extensionDistance(point,fromStart:false) ?? .infinity){result.a=point}
        else{result.b=point}
        return (result,nil)
    }
}

extension SketchNetwork {
    private func intervals(_ i:Int,bounds:[Int],inside:Bool,click:UV)throws->[(Double,Double,Bool)] {
        let c=curve(edges[i])
        var stops=[Double]()
        let indices=bounds.isEmpty ? Array(edges.indices):bounds
        for index in indices where index != i{
            let hits=c.intersections(curve(edges[index]))
            if bounds.count==2 && (hits.count != 1 || c.isCircle){
                throw StatusError("开放曲线必须与两条边界各相交一次。")
            }
            for p in hits {
                let t=c.fraction(p)
                if !stops.contains(where:{abs($0-t)<1e-8}){stops.append(t)}
            }
        }
        stops.sort()
        if bounds.count==2 {
            guard stops.count==2 else{throw StatusError("两条边界的交点重合。")}
            return [(0,stops[0],!inside),(stops[0],stops[1],inside),(stops[1],1,!inside)]
        }
        let t=c.fraction(c.nearest(click))
        if c.isCircle {
            if stops.isEmpty{return [(0,1,true)]}
            guard stops.count>1 else{throw StatusError("整圆需要两个不同的交点。")}
            let lo=stops.last(where:{$0<=t}) ?? (stops.last!-1)
            let hi=stops.first(where:{$0>t}) ?? (stops[0]+1)
            return [(lo,hi,true),(hi,lo+1,false)]
        }
        let lo=stops.last(where:{$0>1e-8 && $0<=t && $0<1-1e-8}) ?? 0
        let hi=stops.first(where:{$0>t && $0>1e-8}) ?? 1
        return [(0,lo,false),(lo,hi,true),(hi,1,false)]
    }

    /// Unaffected edge IDs are stable until this remap. Drop only constraints
    /// that reference removed geometry, and discard orphaned solver variables.
    private mutating func replace(_ edits:[Int:[Fragment]],automatic:Bool=false)throws{
        var next=self
        next.edges=[]
        var map=[Int:Int](),piecesByEdge=[Int:[Int]]()
        var cutNodes=Set<Int>()
        let seams=Set(edges.filter(\.circle).map(\.a))
        for i in edges.indices{
            guard let pieces=edits[i] else{
                map[i]=next.edges.count;next.edges.append(edges[i]);continue
            }
            let source=edges[i]
            func endpoint(_ p:UV)->Int{
                // Preserve the original index even if another contour lies on it.
                if !source.circle{
                    if (nodes[source.a]-p).mag<1e-7{return source.a}
                    if (nodes[source.b]-p).mag<1e-7{return source.b}
                }
                let id=next.nodes.indices.first{!seams.contains($0) && (next.nodes[$0]-p).mag<1e-7}
                let index=id ?? next.node(p,join:false)
                cutNodes.insert(index)
                return index
            }
            for part in pieces where part.shape.length>1e-6 {
                let c=part.shape
                let a=c.isCircle ? source.a:endpoint(c.a),b=c.isCircle ? a:endpoint(c.b)
                if a==b && !c.isCircle{continue}
                if part.guide == source.guide{piecesByEdge[i,default:[]].append(next.edges.count)}
                next.edges.append(SketchEdge(a:a,b:b,center:source.center,clockwise:c.clockwise,guide:part.guide,source:c.source))
            }
        }
        let used=Set(next.edges.flatMap(\.indices)).sorted()
        let ids=Dictionary(uniqueKeysWithValues:used.enumerated().map{($1,$0)})
        next.nodes=used.map{next.nodes[$0]}
        next.edges=next.edges.map{$0.reindexed{ids[$0]!}}
        next.pointRules=pointRules?.compactMap{$0.remapped{ids[$0]}}
        // Splitting changes endpoint-dependent dimensions. Direction,
        // circle and support-line constraints still apply to surviving spans.
        next.links=[]
        for link in links{
            let affected=link.picks.compactMap{pick->Int? in
                guard case .edge(let i)=pick,edits[i] != nil else{return nil}
                return i
            }
            if !affected.isEmpty{
                if [.fixed,.length,.midpoint].contains(link.kind){continue}
                if link.kind == .equal && affected.contains(where:{edges[$0].center==nil}){continue}
            }
            let n=affected.compactMap{piecesByEdge[$0]?.count}.max() ?? 1
            for part in 0..<n{
                guard var new=link.mapped(nodes:{ids[$0]},edges:{i in
                    if let pieces=piecesByEdge[i]{return pieces[min(part,pieces.count-1)]}
                    return map[i]
                }) else{continue}
                if new.kind == .coincident{
                    let (points,lines,arcs)=next.unpack(new.picks)
                    if let v=points.first,(lines+arcs).contains(where:{$0.indices.contains(v)}){continue}
                    if let v=points.first,let e=(lines+arcs).first,n>1,
                       !next.curve(e).contains(next.nodes[v]){continue}
                }
                if part>0{
                    if new.kind == .radius,let i=affected.first,let first=piecesByEdge[i]?.first{
                        new=SketchLink(kind:.equal,picks:[.edge(first)]+new.picks)
                    }else if new.kind.dimensional || [.intersection,.symmetric].contains(new.kind){continue}
                    new.id=UUID()
                }
                next.links.append(new)
            }
        }
        if automatic{
            let unchanged=map.values.sorted()
            for id in cutNodes.sorted(){
                if let vertex=ids[id]{next.attach(vertex,to:unchanged)}
            }
        }
        _=try next.solve()
        self=next
    }

    mutating func removeEdge(_ i:Int)throws{
        guard edges.indices.contains(i) else{throw StatusError("请选择曲线。")}
        try replace([i:[]])
    }
    mutating func trim(_ i:Int,at pick:UV,choice:TrimChoice,automatic:Bool=true)throws{
        guard edges.indices.contains(i),choice.limits.allSatisfy(edges.indices.contains),!choice.limits.contains(i) else{
            throw StatusError("请选择边界以外的目标曲线。")
        }
        guard !edges[i].guide || !choice.ignoreGuides else{throw StatusError("已忽略构造几何体。")}
        let c=curve(edges[i])
        var edits=[Int:[Fragment]]()
        switch choice.mode{
        case .corner:
            guard let first=choice.limits.first,let point=choice.first else{throw StatusError("请先选第一条曲线。")}
            let other=curve(edges[first])
            let hits=c.intersections(other,both:true)
            func cost(_ p:UV)->Double{(p-point).mag+(p-pick).mag}
            guard let hit=hits.min(by:{cost($0)<cost($1)}) else{throw StatusError("所选曲线无法形成边角。")}
            for (id,wherePicked) in [(first,point),(i,pick)]{
                let (kept,removed)=try curve(edges[id]).cornerAt(hit,keeping:wherePicked)
                edits[id]=[Fragment(shape:kept,guide:edges[id].guide)]
                if choice.keep,let removed {edits[id]?.append(Fragment(shape:removed,guide:true))}
            }
        case .extend:
            let fromStart=c.fraction(c.nearest(pick))<0.5
            var best=Double.infinity,target:UV?
            for j in edges.indices where i != j{
                for hit in c.intersections(curve(edges[j]),extend:true){
                    if let d=c.extensionDistance(hit,fromStart:fromStart),d>1e-6,d<best{best=d;target=hit}
                }
            }
            guard let target else{throw StatusError("延伸方向上没有交点。")}
            var shape=c
            if fromStart{shape.a=target}else{shape.b=target}
            edits[i]=[Fragment(shape:shape,guide:edges[i].guide)]
        default:
            let bounded=choice.mode == .inside || choice.mode == .outside
            guard !bounded || choice.limits.count==2 else{throw StatusError("请先选择两条边界。")}
            let spans=try intervals(i,bounds:bounded ? choice.limits:[],inside:choice.mode == .inside,click:pick)
            edits[i]=spans.compactMap{lo,hi,remove in
                guard hi-lo>1e-8,(!remove || choice.keep) else{return nil}
                return Fragment(shape:c.piece(lo,hi),guide:remove || edges[i].guide)
            }
        }
        try replace(edits,automatic:automatic)
    }

    mutating func powerTrim(_ points:[UV],choice:TrimChoice,automatic:Bool=true)throws->Int{
        guard points.count>=2 else{return 0}
        var hits=[UV]()
        for (a,b) in zip(points,points.dropFirst()) where (a-b).mag>1e-8 {
            let stroke=PlanarCurve(a:a,b:b)
            var crossed=[UV]()
            for e in edges where !e.guide || !choice.ignoreGuides {
                crossed += stroke.intersections(curve(e))
            }
            for p in crossed.sorted(by:{stroke.fraction($0)<stroke.fraction($1)}){
                if hits.last.map({($0-p).mag>1e-6}) ?? true{hits.append(p)}
            }
        }
        var n=0
        for p in hits{
            if let i=nearestEdge(p,skipGuides:choice.ignoreGuides),curve(edges[i]).distance(p)<1e-6{
                try trim(i,at:p,choice:choice,automatic:automatic);n+=1
            }
        }
        return n
    }
}

extension PlanarCurve {
    func extensionDistanceForDrag(_ p:UV,from start:UV)->Bool{
        let fromStart=(a-start).mag<(b-start).mag
        let dir=fromStart ? a-b:b-a
        if center==nil{return simd_dot(p-start,dir)>0.6*(p-start).mag*dir.mag}
        let radial=(fromStart ? a:b)-center!
        let tangent=radial.turn * (clockwise == fromStart ? 1.0:-1.0)
        return simd_dot(p-start,tangent)>0.45*(p-start).mag*tangent.mag
    }
}
