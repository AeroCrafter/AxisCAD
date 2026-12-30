import SwiftUI
import AppKit

// A drawing is flat. Both plain middle drag and Command-middle drag pan.
struct DrawingPosition {
    var zoom:CGFloat=1
    var offset=CGSize.zero
    mutating func scale(to factor:CGFloat,about p:CGPoint = .zero){
        let next=max(0.12,min(24,factor))
        let ratio=next/zoom
        offset.width=p.x+(offset.width-p.x)*ratio
        offset.height=p.y+(offset.height-p.y)*ratio
        zoom=next
    }
}

final class DrawingMouseView:NSView {
    var position:Binding<DrawingPosition>!
    private var last:CGPoint?
    private var dragged=false
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    override func otherMouseDown(with e:NSEvent){
        guard e.buttonNumber==2 else{return}
        window?.makeFirstResponder(self)
        last=convert(e.locationInWindow,from:nil);dragged=false
    }
    override func otherMouseDragged(with e:NSEvent){
        guard e.buttonNumber==2,let start=last else{return}
        let p=convert(e.locationInWindow,from:nil)
        let dx=p.x-start.x,dy=p.y-start.y
        guard dragged || hypot(dx,dy)>2 else{return}
        dragged=true;last=p
        var next=position.wrappedValue
        if e.modifierFlags.contains(.shift){next.scale(to:next.zoom*exp(-dy*0.012))}
        else{next.offset.width+=dx;next.offset.height+=dy}
        position.wrappedValue=next
    }
    override func otherMouseUp(with e:NSEvent){
        guard e.buttonNumber==2,last != nil else{return}
        if !dragged && e.clickCount==2{position.wrappedValue=DrawingPosition()}
        last=nil
    }
    private func scale(_ amount:Double,_ event:NSEvent){
        let p=convert(event.locationInWindow,from:nil)
        let anchor=CGPoint(x:p.x-bounds.midX,y:p.y-bounds.midY)
        var next=position.wrappedValue
        next.scale(to:next.zoom*exp(amount),about:MouseOptions.centerZoom || amount<0 ? .zero:anchor)
        position.wrappedValue=next
    }
    override func scrollWheel(with e:NSEvent){scale(MouseOptions.wheel(e),e)}
    override func magnify(with e:NSEvent){scale(e.magnification,e)}
}

struct DrawingMouse:NSViewRepresentable {
    @Binding var position:DrawingPosition
    func makeNSView(context:Context)->DrawingMouseView{DrawingMouseView(frame:.zero)}
    func updateNSView(_ nsView:DrawingMouseView,context:Context){nsView.position=$position}
}
