import AppKit

struct EdgeCallout {
    let index:Int
    let anchor:CGPoint
    let frame:CGRect
    let radius:Double
    var label:String{"R"+fmt(radius,3)}
    func draw(){
        let accent=rgb("17609A")
        let path=NSBezierPath()
        path.move(to:anchor);path.line(to:CGPoint(x:frame.midX,y:frame.midY))
        path.lineWidth=1;accent.setStroke();path.stroke()
        let dot=NSBezierPath(ovalIn:CGRect(x:anchor.x-3,y:anchor.y-3,width:6,height:6))
        accent.setFill();dot.fill()
        let border=NSBezierPath(roundedRect:frame,xRadius:2,yRadius:2)
        rgb("FAFCFF").setFill();border.fill()
        rgb("6492B7").setStroke();border.stroke()
        let style:[NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium),.foregroundColor:rgb("183C60")]
        let size=(label as NSString).size(withAttributes:style)
        (label as NSString).draw(at:CGPoint(x:frame.midX-size.width/2,y:frame.midY-size.height/2),withAttributes:style)
    }
}

final class RadiusInput:NSTextField,NSTextFieldDelegate{
    weak var sceneView:OrbitView?
    let featureID:String
    let index:Int
    var finishing=false
    init(_ mark:EdgeCallout,view:OrbitView,id:String){
        featureID=id;index=mark.index;sceneView=view
        super.init(frame:CGRect(x:mark.frame.midX-38,y:mark.frame.midY-12,width:76,height:24))
        font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
        stringValue=fmt(mark.radius,6)
        alignment = .center;isEditable=true;isSelectable=true;isBezeled=true;drawsBackground=true
        toolTip="半径 (mm) · 回车确认，Esc 取消";setAccessibilityLabel("边线半径，毫米")
        delegate=self
    }
    required init?(coder:NSCoder){return nil}
    func finish(_ raw:String?){
        guard !finishing else{return}
        guard let v=sceneView else{removeFromSuperview();return}
        if let raw,let s=v.studio,var f=s.draft,f.id==featureID,f.perEdgeRadii,!s.busy{
            let number=raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
            guard let x=Double(number),x.isFinite,x>=0.0005,x<1e6 else{
                textColor = .systemRed;currentEditor()?.selectAll(nil)
                s.show("请输入大于零的圆角半径，单位为毫米。");return
            }
            if f.firstEdge==index{f.p["r"]=x}
            else if let i=f.extraEdges?.firstIndex(where:{$0.edge==index}){f.extraEdges?[i].radius=x}
            finishing=true
            s.draft=f;s.show("边线<"+String(index)+">  半径 "+fmt(x)+" mm")
        }
        finishing=true
        delegate=nil
        if currentEditor() != nil{window?.makeFirstResponder(v)}
        removeFromSuperview()
        if v.radiusInput===self{v.radiusInput=nil}
        v.guides.needsDisplay=true
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool{
        if command == #selector(NSResponder.cancelOperation(_:)){finish(nil);return true}
        if command == #selector(NSResponder.insertNewline(_:)){finish(textView.string);return true}
        return false
    }
    func controlTextDidEndEditing(_ obj:Notification){finish(nil)}
}

extension OrbitView{
    var edgeCallouts:[EdgeCallout]{
        guard let s=studio,let f=s.draft,f.perEdgeRadii,!s.sourceEdgeMode,!s.sectionView,s.exploded==0,
              let marks=s.previewMesh?["blendMarkers"] as? [Dict] else{return []}
        let viewport=bounds.insetBy(dx:6,dy:8)
        var result=[EdgeCallout]()
        for mark in marks{
            guard let edge=mark["edge"] as? Int,let values=mark["point"] as? [Double],values.count==3,
                  let r=mark["radius"] as? Double else{continue}
            let p=projection.project(SIMD3(values[0],values[1],values[2]))
            guard viewport.contains(p) else{continue}
            let width=max(54.0,24+8*Double(fmt(r,3).count))
            let outward:CGFloat=p.y>=bounds.midY ? 1:-1
            let x=min(max(p.x,viewport.minX+max(44,width/2)),viewport.maxX-max(44,width/2))
            for distance:CGFloat in [48,76,-48,-76,104,-104,132,-132]{
                let area=CGRect(x:x-width/2,y:p.y+outward*distance-11,width:width,height:22)
                guard viewport.contains(area),area.maxY<bounds.maxY-44,
                      !result.contains(where:{$0.frame.insetBy(dx:-4,dy:-4).intersects(area)}) else{continue}
                result.append(EdgeCallout(index:edge,anchor:p,frame:area,radius:r))
                break
            }
        }
        return result
    }
    func editCallout(at point:CGPoint)->Bool {
        guard let s=studio,!s.busy,let f=s.draft,let mark=edgeCallouts.first(where:{$0.frame.contains(point)}) else{return false}
        let key=mark.index==f.firstEdge ? "r":f.extraEdges?.first(where:{$0.edge==mark.index})?.dimension
        guard let key else{return false}
        if s.doc.equations?.contains(where:{!$0.disabled && $0.target==EquationTarget(f.id,key)})==true{
            s.show("此半径由方程式驱动，请在「工具 → 方程式」中修改。")
            return true
        }
        radiusInput?.finish(nil)
        let field=RadiusInput(mark,view:self,id:f.id)
        radiusInput=field
        addSubview(field)
        if window?.makeFirstResponder(field)==true{
            field.currentEditor()?.selectAll(nil)
        }else{field.finish(nil)}
        return true
    }
}
