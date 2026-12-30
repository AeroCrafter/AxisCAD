import AppKit
import SceneKit
import simd

/// Guides and picking share exactly the same projected quad and label.
struct ProjectedPlane {
    let id: ReferencePlane
    let corners: [CGPoint]
    let label: CGRect
    let anchor: CGPoint
    let baseline: CGPoint
    let vertical: CGPoint
    var name:String?
    var titleArea:NSBezierPath{
        let path=NSBezierPath()
        path.move(to:anchor)
        path.line(to:CGPoint(x:anchor.x+baseline.x,y:anchor.y+baseline.y))
        path.line(to:CGPoint(x:anchor.x+baseline.x+vertical.x,y:anchor.y+baseline.y+vertical.y))
        path.line(to:CGPoint(x:anchor.x+vertical.x,y:anchor.y+vertical.y))
        path.close()
        return path
    }

    var path: NSBezierPath {
        let line=NSBezierPath()
        line.move(to:corners[0])
        for p in corners.dropFirst() { line.line(to:p) }
        line.close()
        return line
    }

    func edgeDistance(_ p: CGPoint) -> Double {
        var result=Double.infinity
        for i in corners.indices {
            let a=corners[i], b=corners[(i+1)%4]
            let d=SIMD2(b.x-a.x,b.y-a.y), v=SIMD2(p.x-a.x,p.y-a.y)
            let t=max(0,min(1,simd_dot(v,d)/max(1e-9,simd_length_squared(d))))
            result=min(result,simd_length(v-d*t))
        }
        return result
    }

    func draw(active: Bool,editing:Bool=false) {
        let ink=rgb(active ? "F09313":editing ? "466DAD":"546EBA")
        let outline=path
        if editing{
            ink.withAlphaComponent(0.045).setFill()
            outline.fill()
        }
        ink.setStroke()
        outline.lineWidth=active ? 1.8:0.85
        outline.stroke()
        if active && !editing{
            let guide=NSBezierPath()
            for i in 0...1{
                func mid(_ j:Int)->CGPoint{((UV(corners[j])+UV(corners[(j+1)%4]))/2).cg}
                guide.move(to:mid(i));guide.line(to:mid(i+2))
            }
            guide.lineWidth=0.7;guide.setLineDash([4,3],count:2,phase:0)
            rgb("737373").setStroke();guide.stroke()
        }
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:15,weight:.medium),.foregroundColor:ink]
        let title=(name ?? id.title) as NSString,size=title.size(withAttributes:attrs)
        NSGraphicsContext.saveGraphicsState()
        defer{NSGraphicsContext.restoreGraphicsState()}
        let t=NSAffineTransform()
        t.transformStruct=NSAffineTransformStruct(m11:baseline.x/size.width,m12:baseline.y/size.width,
            m21:vertical.x/size.height,m22:vertical.y/size.height,tX:anchor.x,tY:anchor.y)
        t.concat()
        title.draw(at:.zero,withAttributes:attrs)
    }
}

struct SketchViewpoint {
    let eye,lift,roll,radius,span,planeUnit:Double
    let focus:SCNVector3
    let center:SIMD3<Double>
    init(_ v:OrbitView){
        eye=v.eye;lift=v.lift;roll=v.roll;radius=v.radius;focus=v.focusPoint
        planeUnit=v.sketchPlaneUnit
        center=v.modelCenter;span=v.cameraNode.camera?.orthographicScale ?? 1
    }
    func restore(_ v:OrbitView){
        v.eye=eye;v.lift=lift;v.roll=roll;v.radius=radius;v.focusPoint=focus;v.modelCenter=center
        v.sketchPlaneUnit=planeUnit
        v.cameraNode.camera?.orthographicScale=span
        v.cameraNode.camera?.zNear=radius*0.0001;v.cameraNode.camera?.zFar=radius*1000
        v.locate()
    }
}

extension OrbitView {
    // The document stays in kernel coordinates. The preview's wide and
    // narrow plane edges are measured in the same space as actual picking.
    func preparePlanes(){
        eye=atan(0.525);lift=0.542;roll=0
        focusPoint=SCNVector3();modelCenter = .zero
        let wide=1.6*cos(eye)+sin(eye)
        let high=cos(lift)+1.6*cos(eye)*sin(lift)
        let unit=min(bounds.width*0.81/wide,bounds.height*0.82/high)
        cameraNode.camera?.orthographicScale=radius*max(1,bounds.height)/(2*max(1,unit))
        locate()
    }
    var referencePlanes: [ProjectedPlane] {
        guard let s=studio,!s.sectionView else{return []}
        let choosing=s.choosingPlane && renderMemo.isEmpty && s.outlines.isEmpty
        let ids=ReferencePlane.allCases.filter{
            choosing || s.peekPlanes || s.planeVisible($0) || (s.draft==nil && s.selectedPlane==$0) || planeHover==$0
        }
        let view=projection
        let unit=s.sketching ? sketchPlaneUnit:radius*(renderMemo.isEmpty ? 1:1.15)
        var result=[ProjectedPlane]()
        var items=ids.map{($0,SketchPlane($0),nil as String?)}
        if s.sketching,s.sketchDatum==nil,s.supportVisible,let plane=activeSheet{
            items.append((.top,plane,s.supportTitle))
        }
        for (id,plane,name) in items{
            let corners=[(-0.8,-0.5),(0.8,-0.5),(0.8,0.5),(-0.8,0.5)].map{x,y in
                view.project(plane.world(CGPoint(x:x*unit,y:y*unit)))
            }
            let top=UV(corners[3]),across=UV(corners[2])-top,down=UV(corners[0])-top
            var u=across/1.6,v = -down
            if u.cross2(v)<0{u = -u}
            // Keep text legible even when an edge is nearly end-on.
            var base=u*min(0.29,112/max(1,u.mag))
            var height=v*min(0.055,23/max(1,v.mag))
            if base.mag<56 || abs(base.cross2(height))<base.mag*8 {
                base=base.mag<1 ? UV(66,0):base/base.mag*max(66,base.mag)
                height=base.turn/base.mag*15
            }
            let start=simd_dot(base,across)<0 ? UV(corners[2]):top
            var a=start+base*0.03-height*1.10
            if simd_dot(height,down)>0{a=start+base*0.03+height*0.10}
            let mid=a+(base+height)*0.5
            var clamped=UV(min(bounds.width-40,max(40,mid.x)),min(bounds.height-42,max(22,mid.y)))
            for previous in result where (clamped-UV(previous.label.midX,previous.label.midY)).mag<34 {
                clamped+=base*1.1
            }
            a+=clamped-mid
            if s.sketching{
                let w=CGFloat((name ?? id.title).count)*13+2
                base=UV(w,0);height=UV(0,16)
                let corner=corners.max{$0.y-$0.x*0.001<$1.y-$1.x*0.001}!
                a=UV(max(7,min(bounds.width-w-8,corner.x+3)),max(6,min(bounds.height-49,corner.y+2)))
                for prior in result where abs(a.y+8-prior.label.midY)<16 && abs(a.x+w*0.5-prior.label.midX)<w{a.y-=18}
                clamped=a+(base+height)*0.5
            }
            let label=CGRect(x:clamped.x-9,y:clamped.y-7,width:18,height:14)
            result.append(ProjectedPlane(id:id,corners:corners,label:label,anchor:a.cg,baseline:base.cg,vertical:height.cg,name:name))
        }
        return result
    }

    func planeAt(_ p: CGPoint) -> ReferencePlane? {
        guard let s=studio,s.draft==nil || s.planeEdit != nil else{return nil}
        let planes=referencePlanes
        let titles=planes.filter{$0.titleArea.contains(p) || $0.label.contains(p)}
        func distance(_ plane:ProjectedPlane)->Double{hypot(plane.label.midX-p.x,plane.label.midY-p.y)}
        if let label=titles.min(by:{distance($0)<distance($1)}){return label.id}
        guard !planes.isEmpty else{return nil}
        if let edge=planes.min(by:{$0.edgeDistance(p)<$1.edgeDistance(p)}),edge.edgeDistance(p)<5 { return edge.id }
        // Filled quads must never block picking a model face.
        guard renderMemo.isEmpty,s.outlines.isEmpty else {return nil}
        let view=projection
        let point = view.focus + view.right*((p.x-bounds.midX)/view.scale) + view.up*((p.y-bounds.midY)/view.scale)
        var best = -Double.infinity, hit:ReferencePlane?
        for plane in planes where plane.path.contains(p) {
            let n=plane.id.normal
            let d=simd_dot(view.normal,n)
            guard abs(d)>1e-6 else{continue}
            let depth = -simd_dot(point,n)/d
            if depth>best {best=depth;hit=plane.id}
        }
        return hit
    }
    func drawPlanes() {
        let planes=referencePlanes
        guard !planes.isEmpty else{return}
        if let s=studio,s.sketching{
            for plane in planes {
                plane.draw(active:plane.name==nil && planeHover==plane.id,editing:plane.name != nil || plane.id==s.sketchDatum)
            }
            return
        }
        let active=planeHover ?? studio?.selectedPlane
        for plane in planes where plane.id != active { plane.draw(active:false) }
        planes.first{$0.id==active}?.draw(active:true)
        if studio?.choosingPlane==true && renderMemo.isEmpty{
            let label=abs(eye-atan(0.525))<0.001 && abs(lift-0.542)<0.001 && abs(roll)<0.001 ? "*三轴测":""
            (label as NSString).draw(at:CGPoint(x:7,y:5),withAttributes:[.font:NSFont.systemFont(ofSize:11.5,weight:.medium),.foregroundColor:rgb("222222")])
        }
    }
}
