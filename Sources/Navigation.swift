import SceneKit
import AppKit

// This layer never intercepts clicks. Selection boxes use AppKit's y-up points.
final class ViewGuides:NSView {
    weak var viewport:MouseViewport?
    var rect:CGRect?
    var crossing=false
    var wheel:CGPoint?
    var showTriad=true
    var active:Int?
    let actions=[3,1,7,4]
    var sketchLayout=SketchGestures()
    override func hitTest(_ point:NSPoint)->NSView?{nil}
    func cameraMoved(){
        guard let view=viewport else{return}
        if let s=(view as? OrbitView)?.studio,
           s.hasCommand || s.propertyMarker != nil || (s.showMarks && s.doc.marks?.isEmpty==false) {
            needsDisplay=true
        }else if view.pivot != nil || (view as? NativeMouseView)?.hasGuide==true {
            needsDisplay=true
        }else if showTriad {
            // No full-window Retina bitmap redraw for a bare solid.
            setNeedsDisplay(NSRect(x:0,y:0,width:128,height:128))
        }
    }
    override func draw(_ dirtyRect:NSRect){
        super.draw(dirtyRect)
        guard let view=viewport else{return}
        func text(_ string:String,_ pos:CGPoint,_ color:NSColor,_ size:CGFloat){
            let a:[NSAttributedString.Key:Any]=[.foregroundColor:color,.font:NSFont.systemFont(ofSize:size,weight:.semibold)]
            let s=string as NSString,sz=s.size(withAttributes:a)
            s.draw(at:CGPoint(x:pos.x-sz.width/2,y:pos.y-sz.height/2),withAttributes:a)
        }
        if let model=view as? OrbitView,let s=model.studio,
           s.hasCommand || s.propertyMarker != nil || (s.showMarks && s.doc.marks?.isEmpty==false){
            model.drawPlaneViewName()
            model.drawRegionChoices()
            model.drawPartAnnotations()
            model.drawPropertyMarker()
            model.drawFilletMarkers()
            model.drawEdgeSelection()
            for mark in model.edgeCallouts{mark.draw()}
            for mark in model.arrayMarkers{mark.draw()}
            for mark in model.holeMarkers{mark.draw()}
            model.depthHandle?.draw()
        }
        (view as? NativeMouseView)?.drawNativeGuides()
        let c=CGPoint(x:62,y:62)
        for (i,axis) in view.displayAxes.enumerated() where showTriad{
            let dir=SCNVector3(axis.x,axis.y,axis.z)
            let d=view.cameraNode.convertVector(dir,from:nil)
            let color=rgb(["BE3033","29843A","2466CB"][i])
            let p=CGPoint(x:c.x+d.x*36,y:c.y+d.y*36)
            let path=NSBezierPath()
            path.move(to:c);path.line(to:p);color.setStroke();path.lineWidth=2;path.stroke()
            color.setFill()
            NSBezierPath(ovalIn:CGRect(x:p.x-2.4,y:p.y-2.4,width:5,height:5)).fill()
            text(["X","Y","Z"][i],CGPoint(x:c.x+d.x*47,y:c.y+d.y*47),color,11)
        }
        if let anchor=view.pivot{
            let p=view.projection.project(anchor.point)
            let ring=NSBezierPath(ovalIn:CGRect(x:p.x-6,y:p.y-6,width:12,height:12))
            NSColor.white.setStroke();ring.lineWidth=4;ring.stroke()
            rgb("D700A4").setStroke();ring.lineWidth=2;ring.stroke()
            if let axis=anchor.axis {
                let q=view.projection.project(anchor.point+axis*34/view.projection.scale)
                NSBezierPath.strokeLine(from:CGPoint(x:2*p.x-q.x,y:2*p.y-q.y),to:q)
            }
        }
        if let rect{
            let c=crossing ? rgb("27A352"):rgb("1973CA")
            let box=NSBezierPath(rect:rect)
            c.withAlphaComponent(0.12).setFill();box.fill()
            if crossing {box.setLineDash([5,3],count:2,phase:0)}
            c.setStroke();box.stroke()
        }
        if let p=wheel{
            if view.sketchGestures{
                let r=sketchLayout.extent
                let center=CGPoint(x:max(r,min(bounds.width-r,p.x)),y:max(r,min(bounds.height-r,p.y)))
                sketchLayout.draw(at:center,active:active,keys:false)
                return
            }
            let names=["右","上","左","下"]
            let ring=NSBezierPath(ovalIn:CGRect(x:p.x-47,y:p.y-47,width:94,height:94))
            NSColor.white.withAlphaComponent(0.74).setStroke();ring.lineWidth=35;ring.stroke()
            for i in names.indices{
                let angle=CGFloat(i)*CGFloat.pi/2
                let center=CGPoint(x:p.x+cos(angle)*47,y:p.y+sin(angle)*47)
                let shape=NSBezierPath(ovalIn:CGRect(x:center.x-18,y:center.y-18,width:36,height:36))
                (i==active ? rgb("206AB0"):NSColor.white).setFill();shape.fill()
                rgb("7894AC").setStroke();shape.stroke()
                text(names[i],center,i==active ? .white:rgb("27466A"),13)
            }
        }
    }
}

extension OrbitView {
    func hit(_ point:CGPoint)->Pick?{
        if studio?.sectionView==true{return nil}
        let hits=hitTest(point,options:[.categoryBitMask:1,.backFaceCulling:false,.searchMode:SCNHitTestSearchMode.all.rawValue])
        if let studio,studio.sourceEdgeMode || studio.sourceWallMode{
            guard let mesh=studio.previewMesh,mesh["edgeSource"] as? Bool==true,
                  let ends=mesh["ends"] as? [Int],let id=studio.draft?.target,
                  let hit=hits.first(where:{$0.node===preview}) else{return nil}
            let triangle=hit.faceIndex+(previewOffsets.indices.contains(hit.geometryIndex) ? previewOffsets[hit.geometryIndex]:0)
            guard let face=ends.firstIndex(where:{$0>triangle}) else{return nil}
            return Pick(id:id,face:face,point:hit.localCoordinates.array)
        }
        for h in hits{
            guard let id=h.node.name,let p=renderMemo[id] else{continue}
            let ends=p.surf["ends"] as? [Int] ?? []
            let offsets=faceOffsets[id] ?? [0]
            let triangle=h.faceIndex+(offsets.indices.contains(h.geometryIndex) ? offsets[h.geometryIndex]:0)
            let face=ends.firstIndex(where:{$0>triangle}) ?? -1
            return Pick(id:id,face:face,point:h.localCoordinates.array)
        }
        return nil
    }
    func windowHits(_ rect:CGRect,crossing:Bool)->[String] {
        var hits=[String]()
        for (id,node) in partNodes {
            guard let part=renderMemo[id],let lines=part.surf["lines"] as? Data, !lines.isEmpty else{continue}
            // Test projected edge segments instead of the corners of a world-space
            // bounding box, which gives false positives on rotated parts and holes.
            let transform=simd_inverse(cameraNode.simdWorldTransform)*node.simdWorldTransform
            let factor=Float(bounds.height / (2*CGFloat(cameraNode.camera?.orthographicScale ?? 1)))
            let origin=SIMD2<Float>(Float(bounds.midX),Float(bounds.midY))
            let hit=lines.withUnsafeBytes{data -> Bool in
                func project(_ i:Int)->CGPoint{
                    let v=data.loadUnaligned(fromByteOffset:i,as:SIMD3Packed.self)
                    let p=transform*SIMD4(v.x,v.y,v.z,1)
                    let q=origin+SIMD2(p.x,p.y)*factor
                    return CGPoint(x:CGFloat(q.x),y:CGFloat(q.y))
                }
                for j in stride(from:0,to:data.count-23,by:24){
                    let a=project(j),b=project(j+12)
                    if crossing {
                        if Self.intersects(rect,a,b){return true}
                    }else if !rect.contains(a) || !rect.contains(b){return false}
                }
                return !crossing
            }
            if hit{hits.append(id)}
        }
        return hits.sorted()
    }
    static func intersects(_ rect:CGRect,_ a:CGPoint,_ b:CGPoint)->Bool{
        var start:CGFloat=0,end:CGFloat=1
        for (v,delta,low,high) in [(a.x,b.x-a.x,rect.minX,rect.maxX),(a.y,b.y-a.y,rect.minY,rect.maxY)] {
            if abs(delta)<0.000001 {if v<low || v>high{return false};continue}
            let t=(low-v)/delta,u=(high-v)/delta
            start=max(start,min(t,u));end=min(end,max(t,u))
            if end<start{return false}
        }
        return true
    }
    func completeWindow(adding:Bool) {
        guard let rect=guides.rect,let s=studio else{return}
        let ids=windowHits(rect,crossing:guides.crossing)
        guides.rect=nil;guides.needsDisplay=true
        let kept=adding ? s.selectedBodies:Set<String>()
        let selected=adding && s.doc.assembly==true ? kept.symmetricDifference(ids):kept.union(ids)
        s.select(selected.sorted().first.map{Pick(id:$0)})
        s.boxIDs=selected
        if selected.count==2{ s.second=Pick(id:selected.sorted()[1]) }
        s.show("已框选 \(selected.count) 个实体")
    }
}
struct SIMD3Packed { var x,y,z:Float }

struct DepthHandle {
    let origin:CGPoint
    let tip:CGPoint
    let vector:CGVector
    let initial:Double
    func depth(_ p:CGPoint)->Double{
        let d=vector.dx*vector.dx+vector.dy*vector.dy
        let raw=initial+((p.x-tip.x)*vector.dx+(p.y-tip.y)*vector.dy)/max(0.000001,d)
        let rounded=(raw*10).rounded()/10
        return rounded==0 ? 0.1:rounded
    }
    func draw(){
        let color=rgb("313D52")
        let line=NSBezierPath()
        line.move(to:origin);line.line(to:tip)
        line.lineWidth=2;color.setStroke();line.stroke()
        let theta=atan2(tip.y-origin.y,tip.x-origin.x)
        let head=NSBezierPath()
        head.move(to:tip)
        for offset in [-0.38,0.38]{
            head.line(to:CGPoint(x:tip.x-13*cos(theta+offset),y:tip.y-13*sin(theta+offset)))
        }
        head.close();color.setFill();head.fill()
        let label=(" "+fmt(initial,2)+" mm ") as NSString
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:color,.backgroundColor:NSColor.white.withAlphaComponent(0.91)]
        label.draw(at:CGPoint(x:tip.x+8,y:tip.y-7),withAttributes:attrs)
    }
}
// A direct drag starts from a selection and commits one history item on
// release. A PropertyManager drag only edits its existing draft.
struct DepthDrag {
    let handle:DepthHandle
    let feature:Feature
    let direct:Bool
    let initialPoint:CGPoint
    var changed=false
}
extension OrbitView {
    private var depthFeature:Feature?{
        guard let s=studio,s.instant3D,!s.sketching,!s.choosingPlane,!s.sectionView,s.exploded==0 else{return nil}
        var f=s.draft
        if f==nil{
            guard s.doc.assembly != true,!s.pickingMate,!s.pickingPair,s.selectedBodies.count<=1 else{return nil}
            if let selected=s.activeFeature{
                f=selected
            }else if let pick=s.focus,pick.face>=0,pick.edge==0,pick.vertex==0,
                     let basis=s.info["basis"] as? [Double],basis.count==9{
                // Only offer a handle on the end face of an axial extrusion.
                // A vertical wall or a different feature must not change it.
                f=s.doc.activeFeatures.reversed().first{op in
                    guard (op.id==pick.id || op.target==pick.id),op.extruded,!op.skip,
                          let depth=op.p["depth"] else{return false}
                    let plane=SketchPlane(op)
                    let u=SIMD3(basis[3],basis[4],basis[5]),v=SIMD3(basis[6],basis[7],basis[8])
                    let pos=SIMD3(basis[0],basis[1],basis[2])-plane.origin
                    let end=(op.p["startOffset"] ?? 0)+depth*(op.p["midplane"]==1 ? 0.5:1)
                    return abs(simd_dot(simd_normalize(simd_cross(u,v)),plane.normal))>0.999999 &&
                        abs(simd_dot(pos,plane.normal)-end)<1e-5
                }
            }
            guard let candidate=f,s.showing.contains(where:{$0.id==candidate.id || $0.id==candidate.target}) else{return nil}
        }
        guard let f,!f.skip,["pad","surface","cut"].contains(f.kind),!f.limited,
              !(f.kind=="cut" && (f.p["through"] ?? 1)==1),
              !s.doc.equationDrives(f.id,"depth") else{return nil}
        return f
    }
    var depthHandle:DepthHandle?{
        guard let f=depthFeature else{return nil}
        let p=f.p,plane=SketchPlane(f),view=projection
        let origin=plane.world(f.sketchOffset)+plane.normal*(p["startOffset"] ?? 0)
        let start=view.project(origin)
        let span=p["midplane"]==1 ? view.scale*0.5:view.scale
        var dx=simd_dot(plane.normal,view.right)*span,dy=simd_dot(plane.normal,view.up)*span
        if hypot(dx,dy)<span*0.01 {dx=0;dy=span}
        let depth=p["depth"] ?? 10
        let extensionLength=(depth<0 ? -32.0:32.0)/hypot(dx,dy)
        let end=CGPoint(x:start.x+dx*(depth+extensionLength),y:start.y+dy*(depth+extensionLength))
        return DepthHandle(origin:start,tip:end,vector:CGVector(dx:dx,dy:dy),initial:depth)
    }
    func beginDepthDrag(_ point:CGPoint)->Bool{
        guard let h=depthHandle,hypot(point.x-h.tip.x,point.y-h.tip.y)<16,
              let f=depthFeature else{return false}
        depthDrag=DepthDrag(handle:h,feature:f,direct:studio?.draft==nil,initialPoint:point)
        return true
    }
    func updateDepthDrag(_ point:CGPoint){
        guard let drag=depthDrag,let s=studio,!s.busy else{return}
        let offset=CGPoint(x:point.x-drag.initialPoint.x,y:point.y-drag.initialPoint.y)
        guard drag.changed || hypot(offset.x,offset.y)>2 else{return}
        let tip=drag.handle.tip
        let depth=drag.handle.depth(CGPoint(x:tip.x+offset.x,y:tip.y+offset.y))
        if !drag.changed && drag.direct{
            let visible=s.treeVisible,manager=s.manager
            s.edit(drag.feature)
            s.treeVisible=visible;s.manager=manager
        }
        guard s.draft?.id==drag.feature.id else{return}
        depthDrag?.changed=true
        s.draft?.p["depth"]=depth
        guides.needsDisplay=true
    }
    func finishDepthDrag(commit:Bool){
        defer{depthDrag=nil;guides.needsDisplay=true}
        guard let drag=depthDrag,drag.changed,let s=studio,s.draft?.id==drag.feature.id else{return}
        if drag.direct{
            if commit && s.draft?.p["depth"] != drag.feature.p["depth"]{s.commitDraft()}
            else{s.cancel()}
        }else if !commit{s.draft?.p["depth"]=drag.feature.p["depth"]}
    }
}
