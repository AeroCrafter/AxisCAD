import AppKit
import SwiftUI

/// The sketch surface is flipped. Forward navigation in window coordinates
/// and convert sketch points only through the current sheet projection.
final class SketchPointerView:NSView {
    var point:((CGPoint,CGPoint,Bool)->Void)?
    var hover:((CGPoint)->Void)?
    var editDimension:((CGPoint)->Bool)?
    weak var studio:Studio?
    private var middleDown=false
    private var controlClick=false
    private var start:CGPoint?
    private var anchor:CGPoint?
    private enum Mode {case zoom,box,select,tool}
    private var mode:Mode = .tool
    private var moving=false
    private var camera: OrbitView? { studio?.orbit }
    private var sheet: SketchProjection? { studio?.sketchCamera.projection }
    private func pointOnSheet(_ e:NSEvent) -> CGPoint? { sheet?.plane(local(e)) }
    private var tracking:NSTrackingArea?
    var arrowCursor=false{didSet{if arrowCursor != oldValue{window?.invalidateCursorRects(for:self)}}}
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:arrowCursor ? .arrow:.crosshair)}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking{removeTrackingArea(tracking)}
        let next=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved],owner:self,userInfo:nil)
        addTrackingArea(next);tracking=next
    }
    func local(_ e:NSEvent)->CGPoint{convert(e.locationInWindow,from:nil)}
    private func modifiers(_ e:NSEvent){
        studio?.squareModifier=e.modifierFlags.contains(.shift)
        let suppress=controlClick || e.modifierFlags.cadModifier
        if studio?.curves.suppressRelations != suppress{studio?.curves.suppressRelations=suppress}
    }
    // Coalesce only absolute preview positions. Clicks, release coordinates,
    // power trim strokes and tangent gestures must consume the full input.
    private var frameLink:CADisplayLink?
    private var pending:((CGPoint)->Void)?
    private var pendingPoint=CGPoint.zero
    private func preview(_ position:CGPoint,_ action:@escaping (CGPoint)->Void){
        guard let studio,window != nil else{action(position);return}
        if frameLink==nil{
            let link=displayLink(target:self,selector:#selector(presentPreview))
            link.add(to:.main,forMode:.common)
            frameLink=link
        }
        let tool=studio.sketchTool,id=studio.draft?.id,origin=studio.sketchAnchor
        pendingPoint=position
        pending={ [weak studio] p in
            guard let studio,studio.sketching,!studio.busy,studio.sketchTool==tool,
                  studio.draft?.id==id,studio.sketchAnchor==origin else{return}
            action(p)
        }
        frameLink?.isPaused=false
    }
    @objc private func presentPreview(){
        let action=pending
        pending=nil;frameLink?.isPaused=true
        action?(pendingPoint)
    }
    private func discardPreview(){
        pending=nil;frameLink?.isPaused=true
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{discardPreview();frameLink?.invalidate();frameLink=nil}
    }
    override func mouseDown(with e:NSEvent){
        discardPreview()
        window?.makeFirstResponder(self)
        guard !middleDown,let studio,!studio.busy,let camera else{return}
        if studio.transformEdit != nil{return}
        if e.clickCount==2,!studio.editingSketchOperation || studio.smartDimension,
           let p=pointOnSheet(e),editDimension?(p)==true{
            start=nil;anchor=nil;return
        }
        if e.clickCount==2 && studio.drawingCurve{
            studio.endChain();return
        }
        camera.endMotion(finish:true)
        moving=false;start=local(e);anchor=pointOnSheet(e)
        camera.last=camera.local(e)
        if studio.zoomBox{mode = .zoom;return}
        if e.clickCount==2,studio.selectingInSketch,!studio.editingSketchOperation,
           !e.modifierFlags.cadModifier,let p=anchor,!studio.onSketchGeometry(p){
            start=nil;anchor=nil
            studio.finishSketch()
            return
        }
        if !studio.repeatSketchTool.isEmpty,let anchor,!studio.onSketchGeometry(anchor),!e.modifierFlags.cadModifier{
            studio.chooseTool(studio.repeatSketchTool)
        }
        if studio.selectingInSketch{
            mode=anchor.map(studio.onSketchGeometry)==true ? .select:.box
            return
        }
        guard let anchor else{
            start=nil;studio.show("草图接近侧视，按 ⌘8 正视后继续绘制。");return
        }
        mode = .tool;modifiers(e)
        point?(anchor,anchor,false)
    }
    override func mouseDragged(with e:NSEvent){
        guard let start,let studio else{return}
        let p=local(e)
        let first = !moving && hypot(p.x-start.x,p.y-start.y)>3
        if first{moving=true}
        if mode == .zoom || mode == .box{
            if moving,let camera{camera.beginWindow(camera.local(e))}
            return
        }
        guard let anchor,let q=pointOnSheet(e) else{return}
        if mode == .select{
            guard moving else{return}
            if first{studio.repeatSketchTool="";studio.clearSketchSelection();point?(anchor,anchor,false)}
        }
        modifiers(e)
        if studio.trimming || studio.drawingCurve || first{point?(anchor,q,false)}
        else{preview(q){[weak self] p in self?.point?(anchor,p,false)}}
    }
    override func mouseUp(with e:NSEvent){
        discardPreview()
        guard let start,let studio,let camera else{return}
        defer{self.start=nil;anchor=nil;if studio.curves.suppressRelations{studio.curves.suppressRelations=false}}
        if mode == .zoom{if studio.zoomBox{camera.finishZoomBox()};return}
        let adding=controlClick || e.modifierFlags.cadModifier
        if mode == .box || (mode == .select && !moving){
            defer{camera.clearWindow()}
            if !moving && camera.selectTriad(camera.local(e),flags:e.modifierFlags){return}
            if moving && camera.guides.rect==nil{return} // cancelled
            let p=local(e)
            if moving{
                let rect=CGRect(x:min(p.x,start.x),y:min(p.y,start.y),width:abs(p.x-start.x),height:abs(p.y-start.y))
                studio.sketchWindow(rect,crossing:p.x<start.x,adding:adding)
            }else if let anchor{
                studio.sketchClick(anchor,adding:adding)
            }
            return
        }
        guard let anchor else{return}
        modifiers(e)
        point?(anchor,pointOnSheet(e) ?? anchor,true)
    }
    override func mouseMoved(with e:NSEvent){
        guard start==nil,!middleDown,let studio,let p=pointOnSheet(e) else{return}
        modifiers(e)
        if studio.smartDimension && !studio.dimensionPicks.isEmpty{studio.dimensionCursor.move(UV(p))}
        else if studio.drawingCurve{hover?(p)}
        else if studio.slotSizing || studio.sketchAnchor != nil{
            preview(p){[weak self] p in self?.hover?(p)}
        }
    }
    override func magnify(with e:NSEvent){camera?.magnify(with:e)}
    override func scrollWheel(with e:NSEvent){camera?.scrollWheel(with:e)}
    override func otherMouseDown(with e:NSEvent){
        guard e.buttonNumber==2,start==nil else{return}
        discardPreview();middleDown=true;camera?.otherMouseDown(with:e)
    }
    override func otherMouseDragged(with e:NSEvent){
        if middleDown{camera?.otherMouseDragged(with:e)}
    }
    override func otherMouseUp(with e:NSEvent){
        if middleDown && e.buttonNumber==2{middleDown=false;camera?.otherMouseUp(with:e)}
    }
    override func rightMouseDown(with e:NSEvent){
        guard start==nil,!middleDown else{return}
        controlClick=e.modifierFlags.contains(.control) && e.buttonNumber==0
        if controlClick{mouseDown(with:e)}else{camera?.rightMouseDown(with:e)}
    }
    override func rightMouseDragged(with e:NSEvent){
        if controlClick{mouseDragged(with:e)}else{camera?.rightMouseDragged(with:e)}
    }
    override func rightMouseUp(with e:NSEvent){
        if controlClick{mouseUp(with:e);controlClick=false}else{camera?.rightMouseUp(with:e)}
    }
}

struct SketchPointer:NSViewRepresentable{
    @ObservedObject var s:Studio
    let point:(CGPoint,CGPoint,Bool)->Void
    let hover:(CGPoint)->Void
    let editDimension:(CGPoint)->Bool
    func makeNSView(context:Context)->SketchPointerView{SketchPointerView(frame:.zero)}
    func updateNSView(_ view:SketchPointerView,context:Context){
        view.point=point;view.hover=hover;view.editDimension=editDimension;view.studio=s
        view.arrowCursor=s.selectingInSketch
    }
}
