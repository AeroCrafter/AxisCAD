import SwiftUI

extension Feature {
    var profileIndex:Int { Int(exactly:p["profile"] ?? 0) ?? -1 }
    var isPointProfile:Bool { (3...5).contains(profileIndex) }
    var rotation:Double { (p["rotation"] ?? 0) * .pi / 180 }
    var slotHalfLength:Double { max(0,p["span"] ?? 20)/2 }
    var polygonSides:Int { Int(max(3,min(100,p["sides"] ?? 6))) }

    // Coordinates measured along the contour's two local axes.
    func localXY(_ x:Double,_ y:Double)->CGPoint {
        CGPoint(x:x*cos(rotation)+y*sin(rotation),y:y*cos(rotation)-x*sin(rotation))
    }
    func regularVertices()->[CGPoint]{
        let r=(p["d"] ?? 10)/2
        return (0..<polygonSides).map { i in
            let t=2*Double.pi*Double(i)/Double(polygonSides)
            return CGPoint(x:r*cos(t),y:r*sin(t))
        }
    }
}

extension SketchView {
    func drawProfile(_ f:Feature,_ inactive:Bool,_ center:CGPoint,_ scale:Double,_ path:inout Path,_ g:inout GraphicsContext){
        let r=max(0,(f.p["d"] ?? 10)/2)
        let t=CGAffineTransform(translationX:center.x,y:center.y).rotated(by:-f.rotation).scaledBy(x:scale,y:-scale)
        let a=f.slotHalfLength
        var shape=Path(),axis=Path()
        if f.profileIndex==6{
            shape.addRoundedRect(in:CGRect(x:-a-r,y:-r,width:2*(a+r),height:2*r),cornerSize:CGSize(width:r,height:r),style:.circular)
            axis.move(to:CGPoint(x:-a,y:0));axis.addLine(to:CGPoint(x:a,y:0))
        }else{
            shape.addLines(f.regularVertices());shape.closeSubpath()
            axis.addEllipse(in:CGRect(x:-r,y:-r,width:2*r,height:2*r))
        }
        path=shape.applying(t)
        g.stroke(projected(axis.applying(t)),with:.color(blueInk.opacity(0.7)),style:StrokeStyle(lineWidth:0.8,dash:[6,3,1,3]))
        for x in f.profileIndex==6 ? [-a,a] : [0] {
            let pt=projected(CGPoint(x:x,y:0).applying(t))
            g.fill(Path(ellipseIn:CGRect(x:pt.x-2,y:pt.y-2,width:4,height:4)),with:.color(blueInk))
        }
        guard !inactive else{return}
        let text=f.profileIndex==6 ? fmt(2*a)+" × "+fmt(2*r) : "\(f.polygonSides) 边   Ø "+fmt(2*r)
        g.draw(Text(text).font(.system(size:12,design:.monospaced)).foregroundColor(teal),at:projected(CGPoint(x:center.x,y:min(path.boundingRect.minY,center.y-r*scale)-18)))
    }
}

extension Studio {
    func convertFace(includeInner:Bool){
        guard !hasCommand || (sketching && sketchBlank && sketchAnchor==nil && draft?.contours?.isEmpty != false),
              let pick=focus,pick.face>=0,let basis=info["basis"] as? [Double],
              draft==nil || (draft?.basis==basis && editing==nil) else{
            notice("先选中模型平面，在空草图中转换该面的轮廓。");return
        }
        let result=kernel.request(["action":"convert","id":pick.id,"face":pick.face,
                                   "basis":basis,"inner":includeInner])
        guard let records=result["loops"] as? [Dict],let outer=records.first else{
            notice(result["error"] as? String ?? "找不到可转换的轮廓。");return
        }
        if draft==nil{startProfile("sketch")}
        guard sketching,var f=draft else{return}
        rememberSketch()
        let face=f.p["supportFace"]
        f.p=outer["p"] as? Params ?? [:]
        if f.supportID != nil{f.p["supportFace"]=face}
        f.points=outer["points"] as? [[Double]] ?? []
        f.contours=records.count==1 ? nil:records.dropFirst().map { loop in
            var other=Feature("sketch","",loop["p"] as? Params ?? [:])
            other.points=loop["points"] as? [[Double]] ?? []
            return SketchContour(other)
        }
        draft=f;sketchBlank=false;sketchTool="";smartDimension=false;sketchFreedom=nil
        show("已转换 \(records.count) 个独立轮廓，轮廓尺寸独立。")
    }
}
