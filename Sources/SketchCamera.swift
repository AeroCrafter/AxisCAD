import AppKit
import SceneKit
import SwiftUI
import simd

/// The same right-handed U,V frame as Plane in Kernel.mm. The active loop's
/// in-plane offset belongs to the loop, never to the camera or its siblings.
struct SketchPlane: Equatable {
    var origin: SIMD3<Double>
    var u: SIMD3<Double>
    var v: SIMD3<Double>
    var normal: SIMD3<Double> { simd_cross(u,v) }

    init(_ axis: ReferencePlane) {
        origin = .zero
        u = axis == .right ? SIMD3(0,1,0) : SIMD3(1,0,0)
        v = axis == .top ? SIMD3(0,1,0) : SIMD3(0,0,1)
    }
    init(_ f: Feature) {
        self.init(ReferencePlane(rawValue:Int(f.p["axis"] ?? 0)) ?? .top)
        let xyz = SIMD3(f.p["x"] ?? 0,f.p["y"] ?? 0,f.p["z"] ?? 0)
        let b = f.basis
        if b.count == 9 {
            origin = xyz + SIMD3(b[0],b[1],b[2])
            let first = SIMD3(b[3],b[4],b[5]), second = SIMD3(b[6],b[7],b[8])
            let n = simd_cross(first,second)
            guard simd_length(n) > 0.001 else { return }
            u = simd_normalize(first)
            v = simd_cross(simd_normalize(n),u)
        } else {
            origin = normal * simd_dot(xyz,normal)
        }
    }
    func world(_ uv: CGPoint) -> SIMD3<Double> { origin + u * uv.x + v * uv.y }
}

/// Orthographic scene in view points. AppKit's view is y-up, the SwiftUI
/// editing surface is y-down. Only the sheet transform crosses that boundary.
struct CameraProjection {
    let focus: SIMD3<Double>
    let right, up: SIMD3<Double>
    let size: CGSize
    let scale: Double
    var normal: SIMD3<Double> { simd_cross(right,up) }
    func project(_ point: SIMD3<Double>) -> CGPoint {
        let d = point - focus
        return CGPoint(x:size.width/2 + simd_dot(d,right)*scale, y:size.height/2 + simd_dot(d,up)*scale)
    }
    func sheet(_ plane: SketchPlane) -> SketchProjection {
        let o = project(plane.origin)
        let t = CGAffineTransform(a:simd_dot(plane.u,right), b:-simd_dot(plane.u,up),
                                  c:-simd_dot(plane.v,right), d:simd_dot(plane.v,up),
                                  tx:o.x,ty:size.height-o.y)
        return SketchProjection(transform:t,scale:scale)
    }
}

struct SketchProjection: Equatable {
    var transform = CGAffineTransform.identity
    var scale = 1.0
    var foreshortening: Double { abs(transform.a*transform.d - transform.c*transform.b) }
    var editable: Bool { foreshortening > 0.025 && scale > 0 }
    func screen(_ uv: CGPoint) -> CGPoint {
        CGPoint(x:uv.x*scale,y:-uv.y*scale).applying(transform)
    }
    func plane(_ screen: CGPoint) -> CGPoint? {
        guard editable else { return nil }
        let q = screen.applying(transform.inverted())
        return CGPoint(x:q.x/scale,y:-q.y/scale)
    }
}

/// Publish only to the sketch overlay. Pointer events always read the latest
/// matrix, including during a drag before SwiftUI's next layout pass.
final class SketchCamera: ObservableObject {
    private(set) var projection = SketchProjection()
    private(set) var frameNumber=0
    private var queued = false
    func update(_ value: SketchProjection) {
        guard projection != value else { return }
        projection = value;frameNumber &+= 1
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            self?.queued = false
            self?.objectWillChange.send()
        }
    }
}

extension MouseViewport {
    var cameraAxes: simd_double3x3 {
        let n = SIMD3(sin(eye)*cos(lift),-cos(eye)*cos(lift),sin(lift))
        let horizontal = SIMD3(cos(eye),sin(eye),0)
        let r = horizontal * cos(roll) + simd_cross(n,horizontal) * sin(roll)
        return simd_double3x3(columns:(r,simd_cross(n,r),n))
    }

    func setAxes(normal n: SIMD3<Double>, up: SIMD3<Double>) {
        eye = hypot(n.x,n.y) < 1e-10 ? 0 : atan2(n.x,-n.y)
        lift = atan2(n.z,hypot(n.x,n.y))
        let r = simd_normalize(simd_cross(up,n))
        let horizontal = SIMD3(cos(eye),sin(eye),0)
        roll = atan2(simd_dot(r,simd_cross(n,horizontal)),simd_dot(r,horizontal))
    }

    // Rotate about the current screen axes. No clamp or world-up singularity
    // at a top/bottom sketch, and the first drag works in either direction.
    func tumble(_ dx: Double,_ dy: Double) {
        let angle = hypot(dx,dy)
        guard angle > 0 else { return }
        let delta = simd_quatd(angle:angle,axis:SIMD3(dy,-dx,0)/angle)
        let next = cameraAxes * simd_double3x3(delta)
        setAxes(normal:next.columns.2,up:next.columns.1)
    }

    var projection: CameraProjection {
        let axes = cameraAxes
        let height = max(1,bounds.height)
        let span = max(1e-9,cameraNode.camera?.orthographicScale ?? 1)
        return CameraProjection(focus:SIMD3(focusPoint.x,focusPoint.y,focusPoint.z),
                                right:axes.columns.0,up:axes.columns.1,size:bounds.size,scale:height/(2*span))
    }

}

extension OrbitView {
    func updateSheet() {
        if let studio,studio.sketching,let f = studio.draft {
            studio.sketchCamera.update(projection.sheet(SketchPlane(f)))
        }
    }

    func enterSheet(_ plane: SketchPlane) {
        setAxes(normal:plane.normal,up:plane.v)
        focusPoint = SCNVector3(plane.origin.x,plane.origin.y,plane.origin.z)
        // Give a new sketch room to draw. An existing SOLIDWORKS sketch
        // should fill the editor even for a millimetre-scale part.
        fitSheet(plane,initial:true)
        let span=cameraNode.camera?.orthographicScale ?? 59
        sketchPlaneUnit=span*min(1.52,bounds.width/max(1,bounds.height))
    }

    func fitSheet(_ plane: SketchPlane,initial: Bool) {
        guard let studio,let f = studio.displaySketch else { return }
        let axes = cameraAxes
        var extent = SIMD3<Double>.zero, low = SIMD3<Double>(repeating:.infinity), high = -low
        func include(_ p: SIMD3<Double>) {
            let local = axes.transpose * (p - plane.origin)
            low = simd_min(low,local)
            high = simd_max(high,local)
            extent = simd_max(extent,abs(local))
        }
        for part in Array(renderMemo.values) + studio.visibleSketches where part.id != f.id {
            for i in 0..<8 {
                include(SIMD3((i & 1 == 0 ? part.lo : part.hi)[0],
                              (i & 2 == 0 ? part.lo : part.hi)[1],
                              (i & 4 == 0 ? part.lo : part.hi)[2]))
            }
        }
        let loops = (studio.sketchBlank ? [] : [f]) + (f.contours ?? []).map { $0.feature(f.basis) }
        for loop in loops {
            let box = loop.sheetBounds
            for x in [box.minX,box.maxX] {
                for y in [box.minY,box.maxY] {
                    let base=plane.world(CGPoint(x:x,y:y))
                    include(base)
                    if f.extruded{include(base+plane.normal*((f.p["depth"] ?? 10)+(f.p["startOffset"] ?? 0)))}
                }
            }
        }
        if let anchor = studio.sketchAnchor { include(plane.world(anchor)) }
        let aspect = max(1,bounds.height)/max(1,bounds.width)
        let minimum = max(59,72*aspect)
        var span = minimum
        var center = plane.origin
        if low.x.isFinite {
            let half = (high-low)/2
            if initial, studio.nativeFileURL != nil, studio.editing != nil,
               !studio.sketchBlank, half.x+half.y > 0.0001 {
                center += axes * ((low+high)/2)
                span = max(0.1,1.5*max(half.x*aspect,half.y))
            } else if !initial || max(extent.x*aspect,extent.y) > minimum*0.93 {
                center += axes * ((low+high)/2)
                span = max(initial ? minimum : 0.1,1.22*max(half.x*aspect,half.y))
                if !initial && half.x+half.y < 0.0001 { span = minimum }
            }
        }
        focusPoint = SCNVector3(center.x,center.y,center.z)
        modelCenter = center; pivot=nil
        radius = max(1,span,simd_length(extent))
        cameraNode.camera?.zNear = 0.0001*radius
        cameraNode.camera?.zFar = 1000*radius
        cameraNode.camera?.orthographicScale = span
        locate()
    }
}

extension Feature {
    var sheetBounds: CGRect {
        if let net{return net.bounds}
        let center = sketchOffset
        var dx = (p["w"] ?? 45)/2, dy = (p["h"] ?? 28)/2
        let r = (p["d"] ?? 20)/2
        switch profileIndex {
        case 1,7: dx = r; dy = r
        case 6:
            dx = r+slotHalfLength*abs(cos(rotation))
            dy = r+slotHalfLength*abs(sin(rotation))
        case 3...5:
            var box = CGRect.null
            for a in points where a.count >= 2 {
                box = box.union(CGRect(x:center.x+a[0],y:center.y+a[1],width:0,height:0))
            }
            if !box.isNull { return box }
        default: break
        }
        return CGRect(x:center.x-dx,y:center.y-dy,width:2*dx,height:2*dy)
    }
}

extension SketchView {
    func drawSketchGrid(_ g: inout GraphicsContext,_ size: CGSize) {
        let o=projection.screen(.zero), t=projection.transform
        let span=hypot(size.width,size.height)
        // Construct the visible parallel lines in screen space. Grid density
        // stays bounded near an edge-on view and at extreme zoom levels.
        func lines(_ vector: SIMD2<Double>,_ color: Color) {
            let length=simd_length(vector)
            guard length>0.0001 else{return}
            let dir=vector/length, sideways=SIMD2(-dir.y,dir.x)
            let middle=SIMD2(size.width/2,size.height/2)
            let distance=simd_dot(SIMD2(o.x,o.y)-middle,sideways)
            func segment(_ offset: Double,_ path: inout Path) {
                let c=middle+sideways*offset,a=c-dir*span,b=c+dir*span
                path.move(to:CGPoint(x:a.x,y:a.y));path.addLine(to:CGPoint(x:b.x,y:b.y))
            }
            if s.grid && projection.editable {
                let settings=s.doc.documentProperties
                var pitch=settings.step*projection.scale*projection.foreshortening/length
                guard pitch.isFinite,pitch>0 else{return}
                if pitch<8 {pitch*=Double(settings.subdivisions)}
                while pitch<8 {pitch*=10}
                var grid=Path()
                let start=distance.truncatingRemainder(dividingBy:pitch)
                for i in -Int(span/pitch+1)...Int(span/pitch+1) {
                    segment(start+Double(i)*pitch,&grid)
                }
                g.stroke(grid,with:.color(.gray.opacity(0.22)),lineWidth:0.65)
            }
        }
        let x=UV(t.a,t.b),y=UV(-t.c,-t.d)
        if s.grid{lines(x,.red);lines(y,teal)}
        func arrow(_ dir:UV){
            let root=UV(o),tip=root+dir*19,neck=tip-dir*5
            var p=Path()
            p.move(to:root.cg);p.addLine(to:tip.cg)
            p.move(to:(neck+dir.turn*2.5).cg);p.addLine(to:tip.cg);p.addLine(to:(neck-dir.turn*2.5).cg)
            g.stroke(p,with:.color(Color(nsColor:rgb("C72828"))),lineWidth:1.2)
        }
        arrow(x);arrow(y)
        g.fill(Path(ellipseIn:CGRect(x:o.x-1.8,y:o.y-1.8,width:3.6,height:3.6)),with:.color(.red))
    }
}

extension Studio {
    func onSketchGeometry(_ q:CGPoint)->Bool {
        guard let f=displaySketch else{return false}
        let loops=(sketchBlank ? []:[f])+(f.contours ?? []).map{$0.feature(f.basis)}
        let tolerance=12/sketchCamera.projection.scale
        return loops.contains { loop in
            if let net=loop.net{return net.nodes.contains(where:{($0-UV(q)).mag<tolerance}) || loop.sketchDistance(q)<tolerance}
            let o=loop.sketchOffset
            return loop.sketchDistance(q)<tolerance || hypot(o.x-q.x,o.y-q.y)<tolerance
        }
    }
}
