import AppKit
import SwiftUI

/// The sketch canvas shares its drawing transform with this flipped event surface.
/// Keeping left-button delivery in AppKit lets contextual menus and trackpad zoom
/// coexist with both two-click drawing and click-drag drawing.
final class SketchPointerView:NSView {
    var point:((CGPoint,CGPoint,Bool)->Void)?
    var hover:((CGPoint)->Void)?
    var scaleBy:((CGFloat)->Void)?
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
        let start=local(e)
        anchor=start
        point?(start,start,false)
    }
    override func mouseDragged(with e:NSEvent){
        if let anchor{point?(anchor,local(e),false)}
    }
    override func mouseUp(with e:NSEvent){
        guard let start=anchor else{return}
        anchor=nil
        point?(start,local(e),true)
    }
    override func mouseMoved(with e:NSEvent){if anchor==nil{hover?(local(e))}}
    override func magnify(with e:NSEvent){scaleBy?(max(0.01,1+e.magnification))}
    override func scrollWheel(with e:NSEvent){
        scaleBy?(exp(e.scrollingDeltaY*(e.hasPreciseScrollingDeltas ? 0.011:0.08)))
    }
    override func otherMouseDown(with e:NSEvent){if e.buttonNumber==2 && e.clickCount==2{menuAction?("fit")}}
    override func rightMouseDown(with e:NSEvent){
        let menu=NSMenu()
        for (id,name) in [("select","选择"),("smart","智能尺寸"),("sketch","退出草图"),("cancel","取消草图")]{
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
        view.scaleBy={factor in
            guard s.sketchAnchor==nil else{return}
            s.sketchZoom=min(40,max(0.05,s.sketchZoom*factor))
        }
        view.menuAction={command in
            switch command{
            case "select":if s.adjustment.active || s.smartDimension || !s.sketchTool.isEmpty{s.escapeCommand()}
            case "cancel":s.cancel()
            case "fit":s.sketchZoom=1
            default:s.trigger(command)
            }
        }
    }
}
