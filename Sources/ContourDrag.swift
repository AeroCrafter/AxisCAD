import SwiftUI

/// Work from the drag's starting geometry, so snapping, undo and linked
/// contours are independent of how many mouse-move events AppKit coalesces.
struct ContourDrag {
    let source: Feature
    let start: CGPoint
    let tolerance: Double

    func change(to point: CGPoint, snap: Bool) throws -> Feature {
        var f=source
        let center=f.sketchOffset
        let grid=snap ? 1.0:0.01
        func rounded(_ v:Double)->Double { (v/grid).rounded()*grid }
        let dx=rounded(point.x-start.x),dy=rounded(point.y-start.y)
        let x=start.x-center.x,y=start.y-center.y
        let axis=Int(f.p["axis"] ?? 0)
        let horizontal=f.basis.isEmpty ? (axis==2 ? "y":"x"):"du"
        let vertical=f.basis.isEmpty ? (axis==0 ? "y":"z"):"dv"
        if hypot(x,y)<tolerance && hypot(x,y)<source.sketchDistance(start) {
            f.p[horizontal]=center.x+dx
            f.p[vertical]=center.y+dy
        } else if f.profileIndex==1 || f.profileIndex==7 {
            f.p["d"]=max(0.1,rounded(2*hypot(x+dx,y+dy)))
        } else if f.profileIndex==6 {
            let local=f.localXY(x+dx,y+dy)
            f.p["d"]=max(0.1,rounded(2*hypot(max(0,abs(local.x)-f.slotHalfLength),local.y)))
        } else if f.profileIndex==0 || f.profileIndex==2 {
            let w=f.p["w"] ?? 45,h=f.p["h"] ?? 28
            let width=abs(abs(x)-w/2), height=abs(abs(y)-h/2)
            let centered=f.p["center"]==1
            let multiplier=centered ? 2.0:1.0
            let corner=f.profileIndex==0 && max(width,height)<tolerance
            if corner || width<=height {
                let sign=x>=0 ? 1.0:-1.0
                let size=max(0.1,w+multiplier*dx*sign)
                f.p["w"]=size
                if !centered {f.p[horizontal]=center.x+sign*(size-w)/2}
            }
            if corner || height<width {
                let sign=y>=0 ? 1.0:-1.0
                let size=max(0.1,h+multiplier*dy*sign)
                f.p["h"]=size
                if !centered {f.p[vertical]=center.y+sign*(size-h)/2}
            }
        }
        guard f.p.values.allSatisfy({$0.isFinite && abs($0)<1e6}) else { throw StatusError("超出草图范围。") }
        if f.hasRounds { _=try f.cornerGeometry() }
        try f.resolveOffsets()
        return f
    }
}

extension SketchView {
    func dragContour(_ a: CGPoint,_ b: CGPoint,_ end: Bool) {
        defer {if end{contourDrag=nil}}
        let scale=projection.scale
        let start=projection.screen(a),current=projection.screen(b)
        guard contourDrag != nil || hypot(current.x-start.x,current.y-start.y)>3 else{return}
        if contourDrag==nil {
            guard let f=s.displaySketch,!s.sketchBlank,!f.isPointProfile else{return}
            guard !f.linkedOffset else{s.show("请拖动原始轮廓，或修改等距距离。");return}
            guard f.relations?.isEmpty != false else{s.show("请通过尺寸或几何关系修改此轮廓。");return}
            let tolerance=12/scale,o=f.sketchOffset
            guard hypot(a.x-o.x,a.y-o.y)<tolerance || f.sketchDistance(a)<tolerance else{return}
            contourDrag=ContourDrag(source:f,start:a,tolerance:tolerance)
            s.rememberSketch()
        }
        do {
            guard let drag=contourDrag else{return}
            s.draft=try drag.change(to:b,snap:s.snap)
            s.sketchFreedom=nil
            if end{s.show("已调整轮廓")}
        } catch {
            if end{s.show(error.localizedDescription)}
        }
    }
}
