import Cocoa
import SwiftUI
import SceneKit
import simd

private struct SelectorPalette: View {
    let choose:(Int)->Void
    let change:(Int)->Void
    let dismiss:()->Void
    @State var style:Int
    private let icons=["front","back","left","right","top","bottom","iso","normal"]
    var body:some View{
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("方向").fontWeight(.medium)
                Spacer()
                Button(action:dismiss){Image(systemName:"xmark").frame(width:22,height:20)}
                    .buttonStyle(ToolButtonStyle()).help("关闭   Esc")
            }.padding(.horizontal,6).frame(height:28).background(barColor)
            Divider()
            LazyVGrid(columns:[GridItem(.flexible(),spacing:1),GridItem(.flexible(),spacing:1)],spacing:1){
                ForEach(icons.indices,id:\.self){i in
                    Button{choose(i)}label:{
                        HStack(spacing:3){
                            DeskGlyph(icons[i],i==7 ? "viewfinder":"cube",18)
                            Text(i==7 ? "正视于":Studio.viewNames[i]).lineLimit(1)
                        }.frame(width:70,height:29)
                    }.buttonStyle(ToolButtonStyle()).help(Studio.viewNames[i] + "    ⌘" + String(i+1))
                }
            }.padding(4)
            Divider()
            Picker("轴测投影",selection:Binding(get:{style},set:{v in style=v;change(v)})){
                Text("等轴测").tag(0);Text("二轴测").tag(1);Text("三轴测").tag(2)
            }.controlSize(.small).labelsHidden().frame(maxWidth:.infinity).padding(6)
        }.font(.system(size:12)).background(Color.white)
        .overlay(Rectangle().strokeBorder(lineColor)).preferredColorScheme(.light)
    }
}

@MainActor private struct ViewBookmark {
    let eye:Double, lift:Double, roll:Double, radius:Double
    let modelCenter:SIMD3<Double>
    let center:SCNVector3, span:Double, near:Double, far:Double
    init(_ stage:MouseViewport){
        modelCenter=stage.modelCenter
        eye=stage.eye;lift=stage.lift;roll=stage.roll;radius=stage.radius;center=stage.focusPoint
        let camera=stage.cameraNode.camera
        span=camera?.orthographicScale ?? 1;near=camera?.zNear ?? 0.01;far=camera?.zFar ?? 1000
    }
    func restore(_ stage:MouseViewport){
        stage.modelCenter=modelCenter
        stage.eye=eye;stage.lift=lift;stage.roll=roll;stage.focusPoint=center;stage.radius=radius
        let camera=stage.cameraNode.camera
        camera?.orthographicScale=span;camera?.zNear=near;camera?.zFar=far
        stage.locate()
    }
}

// The preview reuses immutable SceneKit geometry. It owns its camera and nodes
// and never rotates the document, edits materials, or rebuilds a B-rep.
@MainActor private final class DirectionPreview {
    private let renderer:SCNRenderer
    private let scene=SCNScene()
    private let camera:SCNNode
    private var cache=[String:NSImage]()
    private let center:SCNVector3
    private let radius:Double
    private let isNative:Bool
    init?(_ stage:MouseViewport){
        isNative=stage is NativeMouseView
        guard let device=stage.device ?? MTLCreateSystemDefaultDevice() else{return nil}
        renderer=SCNRenderer(device:device,options:nil)
        camera=stage.cameraNode.clone()
        camera.camera=stage.cameraNode.camera?.copy() as? SCNCamera
        camera.camera?.screenSpaceAmbientOcclusionIntensity=0
        camera.camera?.orthographicScale=stage.radius*1.06
        if let orbit=stage as? OrbitView{
            scene.rootNode.addChildNode(orbit.stage.clone())
            scene.rootNode.addChildNode(orbit.wires.clone())
        }else{
            for node in stage.scene?.rootNode.childNodes ?? [] where node !== stage.cameraNode && !node.isHidden{
                scene.rootNode.addChildNode(node.clone())
            }
        }
        scene.rootNode.addChildNode(camera)
        scene.background.contents=rgb("F6F8FB")
        scene.lightingEnvironment.contents=stage.scene?.lightingEnvironment.contents
        scene.lightingEnvironment.intensity=stage.scene?.lightingEnvironment.intensity ?? 1
        center=stage.focusPoint;radius=stage.radius
        renderer.scene=scene;renderer.pointOfView=camera
    }
    func image(for direction:ViewDirection,style:Int)->NSImage{
        let key=direction.code+String(style)
        if let cached=cache[key]{return cached}
        let (axis,up)=direction.axes(style:style,native:isNative)
        let start=SCNVector3(center.x+radius*6*axis.x,center.y+radius*6*axis.y,center.z+radius*6*axis.z)
        camera.position=start
        camera.look(at:center,up:SCNVector3(up.x,up.y,up.z),localFront:SCNVector3(0,0,-1))
        let image=renderer.snapshot(atTime:0,with:CGSize(width:328,height:232),antialiasingMode:.multisampling4X)
        cache[key]=image
        return image
    }
}

private extension ViewDirection {
    // The modeling kernel is Z-up. SOLIDWORKS display caches are Y-up.
    func axes(style:Int,native:Bool)->(SIMD3<Double>,SIMD3<Double>){
        func mapped(_ p:SIMD3<Double>)->SIMD3<Double>{native ? SIMD3(p.x,p.z,-p.y):p}
        return (mapped(normal(style:style)),mapped(up))
    }
}

final class ViewSelector: NSView {
    private weak var viewport:MouseViewport?
    private var initial:ViewBookmark
    private var choices: NSView?
    private var rear=false
    private var track:NSTrackingArea?
    private var watcher:Any?
    private var closed=false
    private var preview:DirectionPreview?
    private var rendered:NSImage?
    private var generation=0
    private var style=UserDefaults.standard.integer(forKey:"AxisAxonometric")
    private(set) var highlighted:ViewDirection?
    private var faces=[SelectorFace]()
    private var theme:DirectionTheme? { rear ? DirectionTheme.rear : DirectionTheme.normal }
    var cube:CGRect {
        let margin:CGFloat=choices==nil ? 50 : min(345,bounds.width*0.44)
        let available=max(120,min(bounds.width-margin,bounds.height-48))
        let h=min(553,available/1.09946),w=h*1.09946
        return CGRect(x:bounds.midX-w/2,y:bounds.midY-h/2,width:w,height:h)
    }
    private var sampleRect:CGRect {
        let w:CGFloat=bounds.width>750 ? 180:130
        return CGRect(x:bounds.maxX-w-42,y:bounds.maxY-w*0.71-58,width:w,height:w*0.71+23)
    }
    init(view:MouseViewport,palette:Bool){
        initial=ViewBookmark(view);viewport=view
        super.init(frame:view.bounds)
        autoresizingMask=[.width,.height]
        if palette {
            let box=NSHostingView(rootView:SelectorPalette(choose:{[weak self] index in
                guard let self else{return}
                if index==7 {
                    let s=(self.viewport as? OrbitView)?.studio ?? (self.viewport as? NativeMouseView)?.model?.owner
                    self.finish(nil);s?.goView(8)
                }else if ViewDirection.standard.indices.contains(index){self.finish(ViewDirection.standard[index])}
            },change:{[weak self] value in
                guard let self else{return}
                self.style=value;UserDefaults.standard.set(value,forKey:"AxisAxonometric")
                self.hover(self.highlighted,refresh:true)
            },dismiss:{[weak self] in self?.finish(nil)},style:style))
            box.frame=CGRect(x:12,y:bounds.height-230,width:164,height:196)
            box.autoresizingMask=[.minYMargin,.maxXMargin]
            choices=box;addSubview(box)
        }
        view.addSubview(self,positioned:.above,relativeTo:nil)
        if let view=view as? OrbitView{view.orient(0)}
        else if let view=view as? NativeMouseView{view.standardView(0)}
        preview=DirectionPreview(view)
        fitSelector()
        view.window?.makeFirstResponder(self)
        watcher=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.flagsChanged]){[weak self] e in
            guard let self,let window=self.window else{return e}
            if e.type == .flagsChanged {
                self.updateRear(e.modifierFlags.contains(.option),at:self.convert(window.mouseLocationOutsideOfEventStream,from:nil))
            }else if e.window===window && !self.bounds.contains(self.convert(e.locationInWindow,from:nil)) { self.finish(nil) }
            return e
        }
        let start=convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero,from:nil)
        hover(direction(at:start))
    }
    required init?(coder:NSCoder){fatalError()}
    override var acceptsFirstResponder:Bool{true}
    override func viewWillMove(toWindow newWindow:NSWindow?){
        if newWindow==nil && !closed {
            // Tab changes retain the underlying CAD viewport. Never leave a
            // detached overlay intercepting events when this tab becomes active.
            cleanup();isHidden=true
            if let viewport{initial.restore(viewport)}
            DispatchQueue.main.async { [weak self] in self?.removeFromSuperview() }
        }
        super.viewWillMove(toWindow:newWindow)
    }
    private func cleanup(){
        closed=true;generation+=1
        if let watcher{NSEvent.removeMonitor(watcher);self.watcher=nil}
        if let track{removeTrackingArea(track);self.track=nil}
        rendered=nil;preview=nil
    }
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let track{removeTrackingArea(track);self.track=nil}
        guard !closed else{return}
        let t=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self)
        addTrackingArea(t);track=t
    }
    private func fitSelector(){
        guard !closed,let stage=viewport,cube.height>0 else{return}
        faces=SelectorFace.build(cube,rear:rear)
        stage.cameraNode.camera?.orthographicScale=stage.radius*2.32*Double(max(bounds.height,1)/cube.height)
        (stage as? OrbitView)?.refreshEdges();stage.needsDisplay=true;needsDisplay=true
    }
    override func setFrameSize(_ value:NSSize){
        super.setFrameSize(value)
        if superview != nil { fitSelector() }
    }
    func direction(at pt:CGPoint)->ViewDirection?{
        if let choices,choices.frame.contains(pt){return nil}
        if let theme{return theme.direction(at:pt,in:cube)}
        return faces.reversed().first{$0.outline.contains(pt)}?.direction
    }
    func updateRear(_ active:Bool,at pt:CGPoint){
        guard rear != active else{return}
        rear=active;faces=SelectorFace.build(cube,rear:rear)
        hover(direction(at:pt),refresh:true)
    }
    func hover(_ direction:ViewDirection?,refresh:Bool=false) {
        guard !closed,refresh || highlighted != direction else{return}
        generation+=1
        highlighted=direction;rendered=nil;needsDisplay=true
        guard let direction else{return}
        let revision=generation
        DispatchQueue.main.asyncAfter(deadline:.now()+0.065){ [weak self] in
            guard let self,self.generation==revision,!self.closed else{return}
            self.rendered=self.preview?.image(for:direction,style:self.style)
            self.needsDisplay=true
        }
    }
    func finish(_ selected:ViewDirection?){
        guard !closed else{return}
        cleanup();removeFromSuperview()
        guard let stage=viewport else{return}
        if let selected{
            let (axis,up)=selected.axes(style:style,native:stage is NativeMouseView)
            stage.setAxes(normal:axis,up:up)
            let label=selected.rank==3 ? ["等轴测","二轴测","三轴测"][min(max(style,0),2)]:selected.name
            if let orbit=stage as? OrbitView{orbit.orient(5);orbit.studio?.show(label)}
            else if let native=stage as? NativeMouseView{native.fitMouseView();native.model?.status=label}
        }else{initial.restore(stage)}
        stage.window?.makeFirstResponder(stage)
    }
    override func mouseMoved(with event:NSEvent){hover(direction(at:convert(event.locationInWindow,from:nil)))}
    override func mouseExited(with event:NSEvent){hover(nil)}
    override func mouseDown(with event:NSEvent){
        let pt=convert(event.locationInWindow,from:nil)
        updateRear(event.modifierFlags.contains(.option),at:pt)
        finish(direction(at:pt))
    }
    override func rightMouseDown(with event:NSEvent){finish(nil)}
    override func cancelOperation(_ sender:Any?){finish(nil)}
    override func draw(_ dirtyRect:NSRect){
        guard !closed else{return}
        if let theme {theme.sprite(highlighted).draw(in:cube)}
        else{SelectorFace.draw(faces,selected:highlighted)}
        let caption="按住 ⌥ 选择背面    ·    Esc 取消"
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:11.5),.foregroundColor:rgb("3E5168")]
        let width=(caption as NSString).size(withAttributes:attrs).width
        (caption as NSString).draw(at:CGPoint(x:bounds.midX-width/2,y:5),withAttributes:attrs)
        guard let highlighted,let rendered else{return}
        let target=sampleRect
        NSColor.white.setFill();target.fill()
        let label=highlighted.rank==3 ? ["等轴测","二轴测","三轴测"][min(2,max(0,style))] : highlighted.name
        (label as NSString).draw(at:CGPoint(x:target.minX+7,y:target.maxY-18),withAttributes:attrs)
        rendered.draw(in:CGRect(x:target.minX+1,y:target.minY+1,width:target.width-2,height:target.height-24))
        rgb("9BA7B4").setStroke();NSBezierPath(rect:target).stroke()
    }
}

extension MouseViewport {
    var selector: ViewSelector? { subviews.first(where:{ !$0.isHidden && $0 is ViewSelector }) as? ViewSelector }
}

extension Studio {
    func toggleViewSelector(palette:Bool){
        if let view=native?.mouseView {
            if let selector=view.selector{selector.finish(nil);return}
            guard !working,native?.original==false else{return}
            _=ViewSelector(view:view,palette:palette)
            return
        }
        if let selector=orbit?.selector {selector.finish(nil);return}
        guard let stage=orbit,!hasCommand,!busy,!sketching,!stage.renderMemo.isEmpty || !visibleSketches.isEmpty else{
            pointerBar(views:true);return
        }
        shortcutPopover?.close();zoomBox=false
        _=ViewSelector(view:stage,palette:palette)
    }
}
