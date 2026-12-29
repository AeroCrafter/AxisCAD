import AppKit
import SceneKit
import simd

/// Guides and picking share exactly the same projected quad and label.
struct ProjectedPlane {
    let id: ReferencePlane
    let corners: [CGPoint]
    let label: CGRect
    let anchor: CGPoint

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

    func draw(active: Bool) {
        let ink=rgb(active ? "DE7206":"26669F")
        let outline=path
        ink.withAlphaComponent(active ? 0.16:0.042).setFill()
        outline.fill()
        ink.setStroke()
        outline.lineWidth=active ? 2:1.15
        outline.stroke()
        let leader=NSBezierPath()
        leader.move(to:anchor);leader.line(to:CGPoint(x:label.midX,y:label.midY))
        leader.lineWidth=0.8;leader.stroke()
        let plate=NSBezierPath(roundedRect:label,xRadius:3,yRadius:3)
        NSColor(white:1,alpha:0.94).setFill();plate.fill()
        if active { plate.stroke() }
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:ink]
        let title=id.title as NSString
        let size=title.size(withAttributes:attrs)
        title.draw(at:CGPoint(x:label.midX-size.width/2,y:label.midY-size.height/2),withAttributes:attrs)
    }
}

extension OrbitView {
    var referencePlanes: [ProjectedPlane] {
        guard let s=studio,!s.sketching,!s.busy,!s.sectionView,s.draft==nil else { return [] }
        let choosing=s.choosingPlane && renderMemo.isEmpty && s.outlines.isEmpty
        let ids = choosing || s.showPlanes ? ReferencePlane.allCases : [s.selectedPlane].compactMap{$0}
        guard !ids.isEmpty else {return []}
        let view=projection
        let extent=radius * (renderMemo.isEmpty ? 0.48:0.92)
        let center=view.project(.zero)
        var result=[ProjectedPlane]()
        for id in ids {
            let plane=SketchPlane(id)
            let corners=[(-1.0,-1.0),(1,-1),(1,1),(-1,1)].map { x,y in
                view.project(plane.world(CGPoint(x:x*extent,y:y*extent)))
            }
            // Pick an outside corner, keeping labels apart in edge-on views.
            var cost=Double.infinity, anchor=CGPoint.zero, label=CGRect.zero
            for p in corners {
                let x=p.x-center.x, y=p.y-center.y
                for side in [-1.0,1.0] {
                    let r=CGRect(x:p.x+side*50-38,y:p.y+(y>0 ? 4:-24),width:76,height:20)
                    var score = -hypot(x,y) + (x*side<0 ? 250:0)
                    if !bounds.insetBy(dx:8,dy:40).contains(r){score+=10000}
                    if result.contains(where:{$0.label.insetBy(dx:-4,dy:-4).intersects(r)}){score+=5000}
                    if score<cost {cost=score;anchor=p;label=r}
                }
            }
            result.append(ProjectedPlane(id:id,corners:corners,label:label,anchor:anchor))
        }
        return result
    }

    func planeAt(_ p: CGPoint) -> ReferencePlane? {
        let planes=referencePlanes
        if let label=planes.first(where:{$0.label.contains(p)}) { return label.id }
        guard studio?.choosingPlane==true || studio?.showPlanes==true else { return nil }
        if let edge=planes.min(by:{$0.edgeDistance(p)<$1.edgeDistance(p)}),edge.edgeDistance(p)<5 { return edge.id }
        // Filled quads must never block picking a model face.
        guard renderMemo.isEmpty else {return nil}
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
        let active=planeHover ?? studio?.selectedPlane
        for plane in planes where plane.id != active { plane.draw(active:false) }
        planes.first{$0.id==active}?.draw(active:true)
        let c=projection.project(.zero)
        let cross=NSBezierPath()
        cross.move(to:CGPoint(x:c.x-5,y:c.y));cross.line(to:CGPoint(x:c.x+5,y:c.y))
        cross.move(to:CGPoint(x:c.x,y:c.y-5));cross.line(to:CGPoint(x:c.x,y:c.y+5))
        rgb("C2302A").setStroke();cross.lineWidth=1.6;cross.stroke()
    }
}
