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
    func offsetProfile(by distance:Double)throws->Feature{
        guard abs(distance)>=0.001 else{throw StatusError("请输入非零的等距距离。")}
        guard (contours?.count ?? 0)<100 else{throw StatusError("轮廓数量已达上限。")}
        var copy=self
        switch profileIndex {
        case 0:
            copy.p["w"]=(p["w"] ?? 45)+2*distance
            copy.p["h"]=(p["h"] ?? 28)+2*distance
        case 1,6,7:
            let ratio=profileIndex==7 ? cos(Double.pi/Double(polygonSides)):1
            copy.p["d"]=(p["d"] ?? 10)+2*distance/ratio
        default:throw StatusError("请选择矩形、圆、直槽口或正多边形。")
        }
        let keys=profileIndex==0 ? ["w","h"]:["d"]
        guard keys.allSatisfy({(0.001..<1e6).contains(copy.p[$0] ?? 0)}) else{throw StatusError("等距后轮廓消失或过大。")}
        copy.contours=(contours ?? [])+[SketchContour(self)]
        return copy
    }
}
extension Studio {
    func addOffset(_ distance:Double){
        guard let f=draft,sketching,!sketchBlank,sketchAnchor==nil,!slotSizing else{return}
        do{
            let result=try f.offsetProfile(by:distance)
            rememberSketch();draft=result;offsetting=false;sketchTool="";smartDimension=false
            show("已保留原轮廓并创建独立等距轮廓")
        }catch{notice(error.localizedDescription)}
    }
}
struct OffsetEditor:View {
    @ObservedObject var s:Studio
    @State private var distance=2.0
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            Caption("等距实体")
            Scalar(title:"距离 (mm)",value:$distance)
            Text("正值向外，负值向内。保留原轮廓。").font(.caption)
            HStack{
                Button("反向"){distance = -distance}
                Button("确定"){s.addOffset(distance)}
                Button("取消"){s.offsetting=false}
            }.controlSize(.small)
        }.padding(8).background(paper)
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
        g.stroke(axis.applying(t),with:.color(blueInk.opacity(0.7)),style:StrokeStyle(lineWidth:0.8,dash:[6,3,1,3]))
        for x in f.profileIndex==6 ? [-a,a] : [0] {
            let pt=CGPoint(x:x,y:0).applying(t)
            g.fill(Path(ellipseIn:CGRect(x:pt.x-2,y:pt.y-2,width:4,height:4)),with:.color(blueInk))
        }
        guard !inactive else{return}
        let text=f.profileIndex==6 ? fmt(2*a)+" × "+fmt(2*r) : "\(f.polygonSides) 边   Ø "+fmt(2*r)
        g.draw(Text(text).font(.system(size:12,design:.monospaced)).foregroundColor(teal),at:CGPoint(x:center.x,y:min(path.boundingRect.minY,center.y-r*scale)-18))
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
        f.p=outer["p"] as? Params ?? [:]
        f.points=outer["points"] as? [[Double]] ?? []
        f.contours=records.count==1 ? nil:records.dropFirst().map { loop in
            var other=Feature("sketch","",loop["p"] as? Params ?? [:])
            other.points=loop["points"] as? [[Double]] ?? []
            return SketchContour(other)
        }
        draft=f;sketchBlank=false;sketchTool="";smartDimension=false;sketchFreedom=nil
        show("已转换 \(records.count) 个独立轮廓，不随源面更新。")
    }
}
