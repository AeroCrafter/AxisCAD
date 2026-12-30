import CoreText
import SwiftUI
import AppKit

// Preserve quadratic and cubic glyph outlines as exact planar Bézier curves.
// CTLine supplies the layout and per-run font, including fallback for Chinese.
enum SketchOutlines {
    static func text(_ source:String,at origin:UV,height:Double)throws->SketchNetwork{
        guard !source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              source.count<=48,height.isFinite,height>0.1,height<10000 else{
            throw StatusError("请填写 1 至 48 个字符及有效的文字高度。")
        }
        let attributes:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:100)]
        let line=CTLineCreateWithAttributedString(NSAttributedString(string:source,attributes:attributes))
        let outline=CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let attrs=CTRunGetAttributes(run) as NSDictionary
            guard let value=attrs[kCTFontAttributeName] else{continue}
            let font=value as! CTFont
            let n=CTRunGetGlyphCount(run)
            var glyphs=Array(repeating:CGGlyph(0),count:n)
            var offsets=Array(repeating:CGPoint.zero,count:n)
            CTRunGetGlyphs(run,CFRange(location:0,length:0),&glyphs)
            CTRunGetPositions(run,CFRange(location:0,length:0),&offsets)
            for i in 0..<n{
                guard let path=CTFontCreatePathForGlyph(font,glyphs[i],nil) else{continue}
                outline.addPath(path,transform:CGAffineTransform(translationX:offsets[i].x,y:offsets[i].y))
            }
        }
        let bounds=outline.boundingBoxOfPath
        guard !bounds.isEmpty else{throw StatusError("所选文字没有可用的轮廓。")}
        let scale=height/bounds.height
        func position(_ point:CGPoint)->UV{origin+UV((point.x-bounds.minX)*scale,(point.y-bounds.minY)*scale)}
        var graph=SketchNetwork(),start=origin,cursor=origin
        func segment(_ to:UV,_ controls:[UV]=[]){
            defer{cursor=to}
            guard (cursor-to).mag>1e-7 else{return}
            let span=controls.isEmpty ? nil:CurveSpan(kind:9,data:([cursor]+controls+[to]).flatMap{[$0.x,$0.y]})
            graph.append(PlanarCurve(a:cursor,b:to,source:span))
        }
        outline.applyWithBlock{element in
            let p=element.pointee.points
            guard graph.edges.count<=1200 else{return}
            switch element.pointee.type {
            case .moveToPoint:cursor=position(p[0]);start=cursor
            case .addLineToPoint:segment(position(p[0]))
            case .addQuadCurveToPoint:segment(position(p[1]),[position(p[0])])
            case .addCurveToPoint:segment(position(p[2]),[position(p[0]),position(p[1])])
            case .closeSubpath:segment(start)
            @unknown default:break
            }
        }
        guard graph.edges.count<=1200 else{throw StatusError("文字轮廓太复杂，请分段插入。")}
        _=try graph.paths(allowOpen:false)
        return graph
    }
}
extension Studio {
    func appendText(_ graph:SketchNetwork){
        guard sketching,var shape=draft else{return}
        do{
            var combined=sketchBlank || shape.profileIndex==9 ? SketchNetwork():try shape.unifiedNetwork()
            for edge in graph.edges{combined.append(graph.curve(edge))}
            try combined.validate()
            rememberSketch();shape.adopt(combined)
            sketchBlank=false;draft=shape;endEntity()
            show("已插入文字轮廓 · "+String(graph.edges.count)+" 条曲线")
        }catch{notice(error.localizedDescription)}
    }
    func startPins(){
        guard sketching,sketchAnchor==nil,!slotSizing,transformEdit==nil,!trimming,!adjustment.active else{
            notice("先完成当前的草图操作。");return
        }
        clearSketchSelection();repeatSketchTool="";quick=false;smartDimension=false
        sketchTool="sketchPoint";show("点选草图位置放置点，按 Esc 结束。")
    }
    func placePin(_ p:UV){
        guard sketching,var shape=draft,abs(p.x)<1e6,abs(p.y)<1e6 else{return}
        var pins=shape.sketchPins ?? []
        guard pins.count<512,!pins.contains(where:{($0-p).mag<1e-7}) else{
            notice("该位置已有草图点，或点数达到上限。");return
        }
        rememberSketch();pins.append(p);shape.sketchPins=pins
        if sketchBlank && shape.contours?.isEmpty != false{
            shape.p["profile"]=9;shape.setPlaneOrigin();shape.net=nil;shape.points=[]
            sketchBlank=false
        }
        draft=shape;show("草图点 "+String(pins.count)+" · X "+fmt(p.x)+"  Y "+fmt(p.y))
    }
}
