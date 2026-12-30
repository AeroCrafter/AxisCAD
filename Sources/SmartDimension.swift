import SwiftUI
import simd

enum DimensionPick:Equatable {
    case parameter(String),corner(Int),segment(Int),vertex(Int),edge(Int),rectPoint(Int),rectEdge(Int),center,origin
}

struct SmartDimension {
    var key:String
    var label:UV
    var a:UV
    var b:UV
    var value:Double
    var prefix=""
    var kind:LinkKind?
    var picks=[SketchPick]()
    var index:Int?
    var diameter=false
    var angleCenter:UV?
    var title:String{prefix+fmt(abs(value))+(kind == .angle ? "°":"")}
    var displayKey:String{
        if let kind{return kind.rawValue}
        return ["w":"宽度","h":"高度","d":"直径","span":"中心距","cornerRadius":"半径","segment":"长度","centerX":"水平距离","centerY":"垂直距离"][key] ?? "尺寸"
    }

    static func direction(_ a:UV,_ b:UV,_ q:UV)->LinkKind {
        let d=b-a
        if abs(d.x)<1e-6{return .dy}
        if abs(d.y)<1e-6{return .dx}
        let insideX=(q.x-a.x)*(q.x-b.x)<=0,insideY=(q.y-a.y)*(q.y-b.y)<=0
        if insideX && !insideY{return .dx}
        if insideY && !insideX{return .dy}
        return .distance
    }
    static func parameter(_ key:String,_ f:Feature,_ q:UV)->Self?{
        let o=UV(f.sketchOffset),w=f.p["w"] ?? 45,h=f.p["h"] ?? 28
        let value=f.p[key] ?? 0
        switch key{
        case "w":
            let v=UV(0,q.y>o.y ? h/2 : -h/2)
            return Self(key:key,label:q,a:o+v-UV(w/2,0),b:o+v+UV(w/2,0),value:w)
        case "h":
            let v=UV(q.x>o.x ? w/2 : -w/2,0)
            return Self(key:key,label:q,a:o+v-UV(0,h/2),b:o+v+UV(0,h/2),value:h)
        case "d":
            let axis=UV(cos(f.rotation),sin(f.rotation))
            let center=f.profileIndex==6 ? o+axis*(simd_dot(q-o,axis)>0 ? f.slotHalfLength : -f.slotHalfLength):o
            let u=(q-center)/max(1e-7,(q-center).mag)
            return Self(key:key,label:q,a:center,b:center+u*value/2,value:value,prefix:"Ø",diameter:true)
        case "span":
            let u=UV(cos(f.rotation),sin(f.rotation))*f.slotHalfLength
            return Self(key:key,label:q,a:o-u,b:o+u,value:value)
        case "centerX","centerY":
            return Self(key:key,label:q,a:.zero,b:o,value:key=="centerX" ? o.x:o.y)
        default:return nil
        }
    }
    static func network(_ g:SketchNetwork,_ kind:LinkKind,_ picks:[SketchPick],_ q:UV)->Self?{
        guard let link=try? g.link(kind,picks) else{return nil}
        let (points,lines,arcs)=g.unpack(picks)
        var dim=Self(key:"network",label:q,a:.zero,b:.zero,value:link.value,kind:kind,picks:picks)
        if let arc=arcs.first{
            let c=g.curve(arc)
            guard let center=c.center else{return nil}
            dim.a=center;dim.b=c.nearest(q);dim.prefix=arc.circle ? "Ø":"R"
            if arc.circle{dim.diameter=true;dim.value*=2}
        }else if points.count==2{
            dim.a=g.nodes[points[0]];dim.b=g.nodes[points[1]]
        }else if let l=lines.first{
            let a=g.nodes[l.a],b=g.nodes[l.b],u=b-a
            guard u.mag>1e-7 else{return nil}
            if let p=points.first{
                dim.a=g.nodes[p];dim.b=a+u*(simd_dot(dim.a-a,u)/simd_length_squared(u))
            }else if kind == .angle,lines.count==2{
                let v=g.nodes[lines[1].b]-g.nodes[lines[1].a]
                guard abs(u.cross2(v))>1e-8 else{return nil}
                let mid=a+u*((g.nodes[lines[1].a]-a).cross2(v)/u.cross2(v))
                dim.angleCenter=mid;dim.a=mid+u;dim.b=mid+v
            }else{dim.a=a;dim.b=b}
        }else{return nil}
        return dim
    }

    static func make(_ f:Feature,_ hits:[DimensionPick],_ q:UV)->Self?{
        guard let first=hits.first else{return nil}
        if let g=f.net{
            var picks=[SketchPick]()
            for hit in hits{
                switch hit{
                case .vertex(let i) where g.nodes.indices.contains(i):picks.append(.vertex(i))
                case .edge(let i) where g.edges.indices.contains(i) && g.edges[i].source==nil:picks.append(.edge(i))
                default:return nil
                }
            }
            let (pts,lines,arcs)=g.unpack(picks)
            let kind:LinkKind
            if pts.count==2{kind=direction(g.nodes[pts[0]],g.nodes[pts[1]],q)}
            else if lines.count==2{
                let l=lines[0],r=lines[1],u=g.nodes[l.b]-g.nodes[l.a],v=g.nodes[r.b]-g.nodes[r.a]
                if abs(u.cross2(v))<1e-7*u.mag*v.mag{
                    kind = .distance;picks=[.vertex(r.a),picks[0]]
                }else{kind = .angle}
            }else if lines.count==1 && pts.count==1{kind = .distance}
            else if picks.count==1 && arcs.count==1{kind = .radius}
            else if picks.count==1 && lines.count==1{kind = .length}
            else{return nil}
            return network(g,kind,picks,q)
        }
        let o=UV(f.sketchOffset)
        if hits.count==2 {
            if case .rectEdge(let i)=first,case .rectEdge(let j)=hits[1],abs(i-j)==2{
                return parameter(i%2==0 ? "h":"w",f,q)
            }
            if hits.contains(.origin) && hits.contains(.center){
                let delta=q-o/2
                let horizontal=abs(o.y)<1e-7 || (abs(o.x)>1e-7 && abs(delta.y)>abs(delta.x))
                return parameter(horizontal ? "centerX":"centerY",f,q)
            }
            if case .rectPoint(let i)=first,case .rectPoint(let j)=hits[1],
               f.corners.indices.contains(i),f.corners.indices.contains(j){
                let a=UV(f.corners[i])+o,b=UV(f.corners[j])+o
                let kind=direction(a,b,q)
                return parameter(kind == .dx || (kind == .distance && abs(q.y-o.y)>abs(q.x-o.x)) ? "w":"h",f,q)
            }
            return nil
        }
        switch first{
        case .rectEdge(let i):return parameter(i%2==0 ? "w":"h",f,q)
        case .parameter(let key):return parameter(key,f,q)
        case .segment(let i) where f.points.indices.contains(i):
            let j=(i+1)%f.points.count
            let a=UV(f.points[i][0],f.points[i][1])+o,b=UV(f.points[j][0],f.points[j][1])+o
            return Self(key:"segment",label:q,a:a,b:b,value:(b-a).mag,index:i)
        case .corner(let i):
            guard let corners=try? f.cornerGeometry(),corners.indices.contains(i) else{return nil}
            let arc=corners[i],m=UV(arc.mid),v=m-(UV(arc.entry)+UV(arc.exit))/2
            return Self(key:"cornerRadius",label:q,a:o+m-v*arc.radius/max(1e-7,v.mag),b:o+m,value:arc.radius,prefix:"R",index:i)
        default:return nil
        }
    }
    func draw(_ g:inout GraphicsContext,_ view:SketchProjection,preview:Bool){
        let ink=preview ? Color(nsColor:rgb("1A70C4")):Color(nsColor:rgb("264260"))
        func screen(_ p:UV)->UV{UV(view.screen(p.cg))}
        func stroke(_ a:UV,_ b:UV){
            var path=Path();path.move(to:a.cg);path.addLine(to:b.cg)
            g.stroke(path,with:.color(ink),lineWidth:1)
        }
        func arrow(_ point:UV,_ toward:UV){
            let d=toward-point
            guard d.mag>0.001 else{return}
            let v=d/d.mag
            var path=Path();path.move(to:point.cg);path.addLine(to:(point+v*8+v.turn*2).cg)
            path.addLine(to:(point+v*8-v.turn*2).cg);path.closeSubpath()
            g.fill(path,with:.color(ink))
        }
        let p=screen(label)
        if let c=angleCenter{
            let r=(label-c).mag,start=atan2(a.y-c.y,a.x-c.x),sweep=value * .pi/180
            var last=screen(c+UV(cos(start),sin(start))*r)
            let first=last
            for i in 1...32{
                let t=start+sweep*Double(i)/32,next=screen(c+UV(cos(t),sin(t))*r)
                stroke(last,next)
                if i==1{arrow(first,next)}
                if i==32{arrow(next,last)}
                last=next
            }
            stroke(screen(c),first);stroke(screen(c),last)
        }else if !prefix.isEmpty{
            let tip=screen(b),back=screen(diameter ? a*2-b:a)
            stroke(back,tip);stroke(tip,p);arrow(tip,back)
            if diameter{arrow(back,tip)}
        }else{
            var axis=b-a
            if kind == .dx || key=="centerX"{axis=UV(1,0)}
            if kind == .dy || key=="centerY"{axis=UV(0,1)}
            guard axis.mag>1e-7 else{return}
            let dir=axis/axis.mag
            let start=screen(label+dir*simd_dot(a-label,dir)),end=screen(label+dir*simd_dot(b-label,dir))
            stroke(screen(a),start);stroke(screen(b),end)
            stroke(start,end);stroke(start,p);arrow(start,end);arrow(end,start)
        }
        let t=g.resolve(Text(title).font(.system(size:13,weight:.medium,design:.monospaced)).foregroundColor(ink))
        let w=t.measure(in:CGSize(width:240,height:28)).width+8
        let rect=CGRect(x:p.x-w/2,y:p.y-10,width:w,height:20)
        g.fill(Path(roundedRect:rect,cornerRadius:2),with:.color(.white.opacity(0.96)))
        g.draw(t,at:p.cg)
    }
}

extension Feature {
    var placedDimensions:[SmartDimension]{
        if let net {
            return net.links.compactMap{link in
                guard let q=link.labelAt,link.kind.dimensional else{return nil}
                return SmartDimension.network(net,link.kind,link.picks,q)
            }
        }
        guard let labels=detail?.dimensionLabels else{return []}
        return labels.keys.sorted().compactMap{key in
            guard let q=labels[key] else{return nil}
            return SmartDimension.parameter(key,self,q)
        }
    }
}

extension Studio {
    func dimensionHit(_ q:UV,in f:Feature)->DimensionPick?{
        if let g=f.net{
            guard let pick=selectCurve(q,in:g) else{return nil}
            switch pick{
            case .vertex(let i):return .vertex(i)
            case .edge(let i):return .edge(i)
            }
        }
        let offset=UV(f.sketchOffset),v=q-offset
        let tol=8/curveScale
        if f.profileIndex==0,!f.hasRounds,let i=f.corners.firstIndex(where:{(UV($0)-v).mag<tol}){return .rectPoint(i)}
        if f.profileIndex<3 && offset.mag>tol {
            if v.mag<tol{return .center}
            if q.mag<tol && f.sketchDistance(q.cg)>tol{return .origin}
        }
        guard f.sketchDistance(q.cg)*curveScale<10 else{return nil}
        if f.hasRounds,let corners=try? f.cornerGeometry(),
           let i=corners.indices.min(by:{corners[$0].arcDistance(v.cg)<corners[$1].arcDistance(v.cg)}),
           corners[i].arcDistance(v.cg)<tol{return .corner(i)}
        switch f.profileIndex{
        case 0,2:
            let dx=abs(abs(v.x)-(f.p["w"] ?? 45)/2),dy=abs(abs(v.y)-(f.p["h"] ?? 28)/2)
            if f.profileIndex==0 && !f.hasRounds{return .rectEdge(dy<dx ? (v.y<0 ? 0:2):(v.x>0 ? 1:3))}
            return .parameter(dy<dx ? "w":"h")
        case 1,7:return .parameter("d")
        case 6:return .parameter(abs(f.localXY(v.x,v.y).x)<=f.slotHalfLength ? "span":"d")
        case 3:
            let pts=f.corners.map(UV.init)
            guard pts.count>=3 else{return nil}
            func distance(_ i:Int)->Double{PlanarCurve(a:pts[i],b:pts[(i+1)%pts.count]).distance(v)}
            return pts.indices.min(by:{distance($0)<distance($1)}).map(DimensionPick.segment)
        default:return nil
        }
    }
}

extension SketchView {
    func drawDimensionSelection(_ f:Feature,_ g:inout GraphicsContext){
        func dot(_ p:UV){
            let v=projection.screen(p.cg)
            g.fill(Path(ellipseIn:CGRect(x:v.x-4,y:v.y-4,width:8,height:8)),with:.color(.orange))
        }
        let o=UV(f.sketchOffset)
        for hit in s.dimensionPicks{
            switch hit{
            case .origin:dot(.zero)
            case .center:dot(o)
            case .rectPoint(let i) where f.corners.indices.contains(i):dot(o+UV(f.corners[i]))
            case .rectEdge(let i) where f.corners.count==4:
                let a=o+UV(f.corners[i]),b=o+UV(f.corners[(i+1)%4])
                g.stroke(netPath(PlanarCurve(a:a,b:b)),with:.color(.orange),lineWidth:2.5)
            case .parameter("d") where f.profileIndex==1:
                let v=o+UV((f.p["d"] ?? 20)/2,0)
                g.stroke(netPath(PlanarCurve(a:v,b:v,center:o)),with:.color(.orange),lineWidth:2.5)
            case .vertex(let i):
                if let net=f.net,net.nodes.indices.contains(i){dot(net.nodes[i])}
            case .edge(let i):
                if let net=f.net,net.edges.indices.contains(i){
                    g.stroke(netPath(net.curve(net.edges[i])),with:.color(.orange),lineWidth:2.5)
                }
            default:break
            }
        }
    }
}
