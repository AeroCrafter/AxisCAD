import Foundation
import simd

enum SketchPick:Equatable,Codable,Hashable {
    case vertex(Int), edge(Int)
    var title:String{
        switch self{case .vertex(let i):return "点 \(i+1)";case .edge(let i):return "线 \(i+1)"}
    }
    func mapped(nodes:(Int)->Int?,edges:(Int)->Int?)->Self?{
        switch self{
        case .vertex(let i):return nodes(i).map(Self.vertex)
        case .edge(let i):return edges(i).map(Self.edge)
        }
    }
}

enum LinkKind:String,Codable,CaseIterable {
    case horizontal="水平",vertical="垂直",fixed="固定",parallel="平行",perpendicular="垂直相交",collinear="共线"
    case equal="相等",coincident="重合",midpoint="中点",concentric="同心",tangent="相切",coradial="等半径同心"
    case symmetric="对称",intersection="交点",length="长度",radius="半径",angle="夹角",distance="距离",dx="水平距离",dy="垂直距离"
    var dimensional:Bool{[.length,.radius,.angle,.distance,.dx,.dy].contains(self)}
}

struct SketchLink:Equatable,Codable,Identifiable {
    var id=UUID()
    var kind:LinkKind
    var picks:[SketchPick]
    var value=0.0
    var lock=[UV]()
    var labelAt:UV?
    var title:String{kind.rawValue+"  "+picks.map(\.title).joined(separator:"、")}
    func mapped(nodes:(Int)->Int?,edges:(Int)->Int?)->Self?{
        var copy=self
        copy.picks=picks.compactMap{$0.mapped(nodes:nodes,edges:edges)}
        return copy.picks.count==picks.count ? copy:nil
    }
    func shifted(nodes:Int,edges:Int)->Self{
        mapped(nodes:{$0+nodes},edges:{$0+edges})!
    }
    func validate(in g:SketchNetwork)throws{
        guard value.isFinite,abs(value)<1e6,lock.allSatisfy({$0.x.isFinite && $0.y.isFinite}),
              !picks.isEmpty,picks.count<=3,Set(picks).count==picks.count else{throw StatusError("几何关系参数无效。")}
        for pick in picks{
            switch pick{
            case .vertex(let id):guard g.nodes.indices.contains(id) else{throw StatusError("关系引用的点不存在。")}
            case .edge(let id):guard g.edges.indices.contains(id) else{throw StatusError("关系引用的曲线不存在。")}
            }
        }
        guard g.options(picks).contains(kind) else{throw StatusError("此几何关系与所选对象不匹配。")}
    }

    func equations(_ g:SketchNetwork)throws->[Relation]{
        try validate(in:g)
        let (vertices,lines,arcs)=g.unpack(picks)
        func equation(_ type:Int,_ a:Int,_ b:Int=0,_ c:Int=0,_ d:Int=0,_ goal:Double=0)->Relation{
            Relation(type:type,a:a,b:b,c:c,d:d,goal:goal)
        }
        func pair(_ line:SketchEdge,_ next:SketchEdge,_ type:Int)->Relation{
            equation(type,line.a,line.b,next.a,next.b,value)
        }
        switch kind{
        case .fixed:
            let ids=g.fixedNodes(picks)
            guard ids.count==lock.count else{throw StatusError("固定关系缺少原始位置。")}
            return zip(ids,lock).map{Relation(type:0,a:$0.0,goal:$0.1.x,aux:$0.1.y)}
        case .horizontal,.vertical,.length,.distance,.dx,.dy:
            let type:[LinkKind:Int]=[.horizontal:1,.vertical:2,.length:3,.distance:3,.dx:4,.dy:5]
            if let l=lines.first,let v=vertices.first{return [equation(22,l.a,l.b,v,0,value)]}
            let pts=lines.first.map{[$0.a,$0.b]} ?? vertices
            return [equation(type[kind]!,pts[0],pts[1],0,0,value)]
        case .parallel,.perpendicular,.collinear,.angle:
            let type:[LinkKind:Int]=[.parallel:7,.perpendicular:8,.collinear:16,.angle:9]
            return [pair(lines[0],lines[1],type[kind]!)]
        case .equal:
            if lines.count==2{return [pair(lines[0],lines[1],6)]}
            return [equation(6,arcs[0].center!,arcs[0].a,arcs[1].center!,arcs[1].a)]
        case .radius:return [equation(3,arcs[0].center!,arcs[0].a,0,0,value)]
        case .coincident:
            if let l=lines.first{return [equation(17,l.a,l.b,vertices[0])]}
            if let c=arcs.first{return [equation(18,c.center!,c.a,vertices[0])]}
            return [equation(10,vertices[0],vertices[1])]
        case .midpoint:return [equation(11,vertices[0],lines[0].a,lines[0].b)]
        case .intersection:return lines.map{equation(17,$0.a,$0.b,vertices[0])}
        case .symmetric:return [equation(21,vertices[0],vertices[1],lines[0].a,lines[0].b)]
        case .concentric,.coradial:
            let target=vertices.first ?? arcs[1].center!
            var equations=[equation(10,arcs[0].center!,target)]
            if kind == .coradial{equations.append(equation(6,arcs[0].center!,arcs[0].a,target,arcs[1].a))}
            return equations
        case .tangent:
            if let l=lines.first{return [equation(19,l.a,l.b,arcs[0].center!,arcs[0].a,value)]}
            let a=arcs[value == -2 ? 1:0],b=arcs[value == -2 ? 0:1]
            return [equation(20,a.center!,a.a,b.center!,b.a,value<0 ? -1:1)]
        }
    }
}

extension SketchNetwork {
    func unpack(_ picks:[SketchPick])->([Int],[SketchEdge],[SketchEdge]){
        var vertices=[Int](),lines=[SketchEdge](),arcs=[SketchEdge]()
        for p in picks{
            switch p{
            case .vertex(let i):if nodes.indices.contains(i){vertices.append(i)}
            case .edge(let i):
                if edges.indices.contains(i){
                    if edges[i].center==nil{lines.append(edges[i])}else{arcs.append(edges[i])}
                }
            }
        }
        return (vertices,lines,arcs)
    }
    func fixedNodes(_ picks:[SketchPick])->[Int]{
        let (v,l,a)=unpack(picks)
        return Array(Set(v+(l+a).flatMap(\.indices))).sorted()
    }
    func options(_ picks:[SketchPick])->[LinkKind]{
        for pick in picks{
            if case .edge(let i)=pick,edges.indices.contains(i),edges[i].source != nil{return []}
        }
        let (v,l,a)=unpack(picks)
        switch (v.count,l.count,a.count){
        case (1,0,0):return [.fixed]
        case (0,1,0):return [.horizontal,.vertical,.fixed,.length]
        case (0,0,1):return [.fixed,.radius]
        case (2,0,0):return [.coincident,.horizontal,.vertical,.distance,.dx,.dy]
        case (0,2,0):return [.parallel,.perpendicular,.collinear,.equal,.angle]
        case (0,1,1):return [.tangent]
        case (0,0,2):return [.concentric,.equal,.tangent,.coradial]
        case (1,1,0):return [.coincident,.midpoint,.distance]
        case (1,0,1):return [.coincident,.concentric]
        case (2,1,0):return [.symmetric]
        case (1,2,0):return [.intersection]
        default:return []
        }
    }

    func link(_ kind:LinkKind,_ picks:[SketchPick],goal:Double?=nil)throws->SketchLink{
        guard options(picks).contains(kind),Set(picks).count==picks.count else{throw StatusError("请重新选择要约束的点或曲线。")}
        var r=SketchLink(kind:kind,picks:picks)
        let (v,l,a)=unpack(picks)
        if kind == .fixed{r.lock=fixedNodes(picks).map{nodes[$0]}}
        if kind == .tangent {
            if let line=l.first{
                r.value=(nodes[a[0].center!]-nodes[line.a]).cross2(nodes[line.b]-nodes[line.a])<0 ? -1:1
            }else{
                let first=curve(a[0]),second=curve(a[1])
                let d=(first.center!-second.center!).mag
                r.value=d>max(first.radius,second.radius) ? 1:(first.radius>=second.radius ? -1:-2)
            }
        }
        if kind.dimensional {
            if kind == .angle{
                let x=nodes[l[0].b]-nodes[l[0].a],y=nodes[l[1].b]-nodes[l[1].a]
                r.value=atan2(x.cross2(y),simd_dot(x,y))*180 / .pi
            }else if kind == .radius{r.value=curve(a[0]).radius}
            else if let line=l.first{
                r.value=curve(line).length
                if let p=v.first{r.value=(nodes[p]-nodes[line.a]).cross2(nodes[line.b]-nodes[line.a])/r.value}
            }else{
                let d=nodes[v[1]]-nodes[v[0]]
                r.value=kind == .dx ? d.x:kind == .dy ? d.y:d.mag
            }
            if let goal{r.value=goal}
            if [.radius,.length].contains(kind) || (kind == .distance && l.isEmpty){
                guard r.value>1e-5 else{throw StatusError("长度和半径必须大于零。")}
            }
        }
        try r.validate(in:self)
        return r
    }

    mutating func solve(extra:[Relation]=[])throws->Int{
        try validate(checkShape:false)
        var equations=try links.flatMap{try $0.equations(self)}+extra+(pointRules ?? [])
        for e in edges {
            if let center=e.center{
                if e.circle{equations.append(Relation(type:1,a:center,b:e.a))}
                else{equations.append(Relation(type:6,a:center,b:e.a,c:center,d:e.b))}
            }
        }
        if equations.isEmpty{try validate();return nodes.count*2}
        let ids=Set(equations.flatMap{[$0.a,$0.b,$0.c,$0.d]}).sorted()
        let remap=Dictionary(uniqueKeysWithValues:ids.enumerated().map{($1,$0)})
        let request=equations.map{ r->Dict in
            var q=r
            q.a=remap[r.a]!;q.b=remap[r.b]!;q.c=remap[r.c]!;q.d=remap[r.d]!
            return q.item
        }
        let answer=AxisKernel().request(["action":"sketch","points":ids.map{[nodes[$0].x,nodes[$0].y]},"relations":request])
        guard let result=answer["points"] as? [[Double]],let info=answer["status"] as? Dict,let n=info["dof"] as? Int else{
            throw StatusError(answer["error"] as? String ?? "几何关系求解失败。")
        }
        var candidate=self
        for (i,index) in ids.enumerated(){candidate.nodes[index]=UV(result[i][0],result[i][1])}
        try candidate.validate()
        nodes=candidate.nodes
        return n+2*(nodes.count-ids.count)
    }
    @discardableResult mutating func constrain(_ kind:LinkKind,_ picks:[SketchPick],goal:Double?=nil)throws->Int {
        var new=try link(kind,picks,goal:goal)
        var copy=self
        if let i=links.firstIndex(where:{$0.kind==kind && Set($0.picks)==Set(picks)}){
            guard kind.dimensional,goal != nil else{throw StatusError("已存在相同关系。")}
            new.id=links[i].id;new.labelAt=links[i].labelAt
            copy.links[i]=new
        }else{copy.links.append(new)}
        // A radius edit should not translate free circle centers. Retain the
        // center coordinates when compatible, then measure the actual DOF.
        if kind == .radius || kind == .equal{
            let pins=copy.edges.compactMap{e->Relation? in
                guard e.circle,let c=e.center else{return nil}
                return Relation(type:0,a:c,goal:copy.nodes[c].x,aux:copy.nodes[c].y)
            }
            if !pins.isEmpty{_=try? copy.solve(extra:pins)}
        }
        // At a right angle the derivative of sine vanishes, as does the
        // cosine derivative at parallel lines. Start with a rigid rotation
        // of the movable edge instead of an almost singular Newton step.
        let lines=copy.unpack(picks).1
        let locked=Set(links.filter{$0.kind == .fixed}.flatMap{fixedNodes($0.picks)})
        func align(_ moving:SketchEdge,_ target:UV,_ reference:SketchEdge?=nil){
            let a=nodes[moving.a],b=nodes[moving.b],length=(b-a).mag
            guard length>1e-6,target.mag>1e-8 else{return}
            var delta=target*(length/target.mag)
            if kind != .angle && simd_dot(delta,b-a)<0{delta = -delta}
            let lockA=locked.contains(moving.a) || reference?.indices.contains(moving.a)==true
            let lockB=locked.contains(moving.b) || reference?.indices.contains(moving.b)==true
            guard !(lockA && lockB) else{return}
            if lockA{copy.nodes[moving.b]=a+delta}
            else if lockB{copy.nodes[moving.a]=b-delta}
            else{copy.nodes[moving.a]=(a+b-delta)/2;copy.nodes[moving.b]=(a+b+delta)/2}
        }
        if [.perpendicular,.parallel,.angle,.collinear].contains(kind){
            let flip=lines[1].indices.allSatisfy(locked.contains)
            let base=lines[flip ? 1:0],moving=lines[flip ? 0:1]
            let u=nodes[base.b]-nodes[base.a]
            let theta=kind == .angle ? new.value * .pi / 180 * (flip ? -1:1):kind == .perpendicular ? .pi/2:0
            align(moving,u*cos(theta)+u.turn*sin(theta),base)
        }else if let edge=lines.first,kind == .horizontal || kind == .vertical{
            align(edge,kind == .horizontal ? UV(1,0):UV(0,1))
        }
        let freedom=try copy.solve()
        self=copy
        return freedom
    }
}
