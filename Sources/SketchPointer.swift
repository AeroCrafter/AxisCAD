import AppKit
import SwiftUI

/// The sketch canvas shares its drawing transform with this flipped event surface.
/// Keeping left-button delivery in AppKit lets contextual menus and trackpad zoom
/// coexist with both two-click drawing and click-drag drawing.
final class SketchPointerView:NSView {
    var point:((CGPoint,CGPoint,Bool)->Void)?
    var hover:((CGPoint)->Void)?
    weak var studio:Studio?
    private var rotating=false
    private var boxing=false
    private var middleDown=false
    private var camera: OrbitView? { studio?.orbit }
    private var sheet: SketchProjection? { studio?.sketchCamera.projection }
    private func pointOnSheet(_ e:NSEvent) -> CGPoint? { sheet?.plane(local(e)) }
    var menuAction:((String)->Void)?
    var anchor:CGPoint?
    private var tracking:NSTrackingArea?
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.crosshair)}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking{removeTrackingArea(tracking)}
        let next=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved],owner:self,userInfo:nil)
        addTrackingArea(next);tracking=next
    }
    func local(_ e:NSEvent)->CGPoint{convert(e.locationInWindow,from:nil)}
    override func mouseDown(with e:NSEvent){
        window?.makeFirstResponder(self)
        guard !middleDown,let studio,!studio.busy else{return}
        if studio.zoomBox,let camera {
            boxing=true;camera.last=camera.local(e);return
        }
        let free = !studio.trimming && !studio.pickingLinks && studio.sketchTool.isEmpty && !studio.smartDimension && !studio.adjustment.active && !studio.slotSizing
        let uv=pointOnSheet(e)
        rotating=e.modifierFlags.contains(.option) || (free && uv.map(studio.onSketchGeometry) != true)
        if rotating {
            camera?.last=camera?.local(e) ?? .zero
            camera?.dragged=false
            return
        }
        guard let start=uv else {
            studio.show("草图接近侧视，按 Ctrl + 8 正视后继续绘制。");return
        }
        anchor=start
        point?(start,start,false)
    }
    override func mouseDragged(with e:NSEvent){
        if boxing,let camera {camera.beginWindow(camera.local(e));return}
        if rotating {camera?.drag(e,pan:false);return}
        if let anchor,let p=pointOnSheet(e){point?(anchor,p,false)}
    }
    override func mouseUp(with e:NSEvent){
        if boxing{boxing=false;if studio?.zoomBox==true{camera?.finishZoomBox()};return}
        if rotating {rotating=false;return}
        guard let start=anchor else{return}
        anchor=nil
        point?(start,pointOnSheet(e) ?? start,true)
    }
    override func mouseMoved(with e:NSEvent){
        if anchor==nil,!rotating,!boxing,!middleDown,let p=pointOnSheet(e){hover?(p)}
    }
    override func magnify(with e:NSEvent){camera?.magnify(with:e)}
    override func scrollWheel(with e:NSEvent){camera?.scrollWheel(with:e)}
    override func otherMouseDown(with e:NSEvent){
        guard e.buttonNumber==2,!rotating,!boxing,anchor==nil else{return}
        middleDown=true;camera?.otherMouseDown(with:e)
    }
    override func otherMouseDragged(with e:NSEvent){
        if middleDown{camera?.otherMouseDragged(with:e)}
    }
    override func otherMouseUp(with e:NSEvent){
        if middleDown && e.buttonNumber==2{middleDown=false;camera?.otherMouseUp(with:e)}
    }
    override func rightMouseDown(with e:NSEvent){
        let menu=NSMenu()
        for (id,name) in [("select","选择"),("smart","智能尺寸"),("trim","剪裁实体"),("extend","延伸实体"),("addRelation","添加几何关系"),("normal","正视于草图"),("fit","整屏显示全图"),("sketch","退出草图"),("cancel","取消草图")]{
            menu.add(name){[weak self] in self?.menuAction?(id)}
        }
        NSMenu.popUpContextMenu(menu,with:e,for:self)
    }
}
struct SketchPointer:NSViewRepresentable{
    @ObservedObject var s:Studio
    let point:(CGPoint,CGPoint,Bool)->Void
    let hover:(CGPoint)->Void
    func makeNSView(context:Context)->SketchPointerView{SketchPointerView(frame:.zero)}
    func updateNSView(_ view:SketchPointerView,context:Context){
        view.point=point
        view.hover=hover
        view.studio=s
        view.menuAction={command in
            switch command{
            case "select":if s.trimming || s.pickingLinks || s.adjustment.active || s.smartDimension || !s.sketchTool.isEmpty{s.escapeCommand()}
            case "cancel":s.cancel()
            case "fit":s.goView(5)
            case "normal":s.goView(8)
            default:s.trigger(command)
            }
        }
    }
}
