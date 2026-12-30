import AppKit
import SceneKit
import simd

enum MouseOptions {
    static var speed:Double {
        let value = UserDefaults.standard.double(forKey:"AxisRotationSpeed")
        return 0.008 * (value > 0 ? min(3,max(0.2,value)) : 1)
    }
    static var arrowDegrees:Double {
        let value=UserDefaults.standard.double(forKey:"AxisArrowDegrees")
        return value.isFinite && value>0 ? min(180,max(0.1,value)):15
    }
    static var fitStandard:Bool { !UserDefaults.standard.bool(forKey:"AxisKeepViewScale") }
    static var detail:Int { min(2,max(0,UserDefaults.standard.object(forKey:"AxisMotionDetail") as? Int ?? 1)) }
    static var transition:Int {
        let u=UserDefaults.standard
        if u.object(forKey:"AxisViewAnimation") as? Bool == false{return 0}
        return min(6,max(1,u.object(forKey:"AxisTransitionSpeed") as? Int ?? 4))
    }
    static var centerZoom:Bool { UserDefaults.standard.bool(forKey:"AxisCenterZoom") }
    static var dragComponents:Bool { !UserDefaults.standard.bool(forKey:"AxisDisableComponentDrag") }

    // Hardware wheel direction is independent of macOS natural scrolling.
    // Continuous trackpad gestures keep their macOS direction and precision.
    static func wheel(_ event:NSEvent)->Double {
        let trackpad = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        let value = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.011 : event.deltaY * 0.15
        let sign:Double = trackpad ? 1 : (event.isDirectionInvertedFromDevice ? 1 : -1)
        let reverse:Double = !trackpad && UserDefaults.standard.bool(forKey:"AxisReverseWheel") ? -1 : 1
        let amount = value * sign * reverse * (event.modifierFlags.contains(.shift) ? 2 : 1)
        return min(0.85,max(-0.85,amount))
    }
}

struct OrbitPivot {
    let point:SIMD3<Double>
    var axis:SIMD3<Double>?
}

// All orthographic displays use the same event handling, including the
// transparent sketch surface. Camera movement never changes a part's pose.
class MouseViewport:SCNView {
    var cameraNode=SCNNode()
    let guides=ViewGuides()
    var eye=0.66,lift=0.65,roll=0.0,radius=90.0
    var focusPoint=SCNVector3()
    var modelCenter=SIMD3<Double>.zero
    var last=CGPoint.zero,dragged=false
    private var middle:CGPoint?
    private var rotatingAbout:OrbitPivot?
    private var dragSpeed=0.008
    private var scrollEnd:Timer?
    private(set) var navigating=false
    func navigationChanged(){}
    private func setNavigating(_ active:Bool){
        guard active != navigating else{return}
        navigating=active
        navigationChanged()
        if !active {
            frameLink?.invalidate();frameLink=nil
            if pendingFrame{locate()}
            needsDisplay=true;guides.needsDisplay=true
        }
    }

    // Integrate every input delta, but touch the scene graph only once per
    // screen refresh. Mouse-up and cancellation flush the last pose inline.
    private var frameLink:CADisplayLink?
    private var pendingFrame=false
    private func presentDrag(){
        guard rotatingAbout != nil,window != nil else{locate();return}
        if frameLink==nil {
            let link=displayLink(target:self,selector:#selector(renderDrag))
            let rate=Float(max(1,window?.screen?.maximumFramesPerSecond ?? 60))
            link.preferredFrameRateRange=CAFrameRateRange(minimum:rate,maximum:rate,preferred:rate)
            link.add(to:.main,forMode:.common)
            frameLink=link
        }
        pendingFrame=true
        if frameLink?.isPaused==true{frameLink?.isPaused=false}
    }
    @objc private func renderDrag(){
        if pendingFrame{locate()}else{frameLink?.isPaused=true}
    }
    private func scrollActivity(){
        setNavigating(true)
        let deadline=Date(timeIntervalSinceNow:0.14)
        if let scrollEnd {scrollEnd.fireDate=deadline;return}
        let timer=Timer(fire:deadline,interval:0,repeats:false){[weak self] _ in
            guard let self else{return}
            self.scrollEnd=nil
            if self.rotatingAbout==nil {self.setNavigating(false)}
        }
        scrollEnd=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{
            scrollEnd?.invalidate();scrollEnd=nil
            middle=nil;rotatingAbout=nil;right=nil;pivot=nil;hideWheel()
            setNavigating(false)
        }
    }
    private var right:CGPoint?
    private var gesturing=false
    private var fired=false
    var pivot:OrbitPivot? {didSet{guides.needsDisplay=true}}
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override init(frame:CGRect,options:[String:Any]?=nil){
        super.init(frame:frame,options:options)
        allowsCameraControl=false
        guides.wantsLayer=true
        guides.viewport=self;guides.frame=bounds;guides.autoresizingMask=[.width,.height]
        addSubview(guides)
    }
    required init?(coder:NSCoder){fatalError()}
    func local(_ e:NSEvent)->CGPoint{convert(e.locationInWindow,from:nil)}
    func locate(){
        pendingFrame=false
        SCNTransaction.begin()
        SCNTransaction.disableActions=true
        let axes=cameraAxes
        let offset=axes.columns.2 * (radius*6)
        cameraNode.position=SCNVector3(focusPoint.x+offset.x,focusPoint.y+offset.y,focusPoint.z+offset.z)
        cameraNode.simdOrientation=simd_quatf(vector:SIMD4<Float>(simd_quatd(axes).vector))
        cameraDidMove()
        SCNTransaction.commit()
        needsDisplay=true
        guides.cameraMoved()
    }
    func cameraDidMove(){}
    func fitMouseView(){}
    func clearHover(){}
    func entityPivot(at point:CGPoint)->OrbitPivot?{nil}
    func surfacePivot(at point:CGPoint)->OrbitPivot?{entityPivot(at:point)}
    func invokeGesture(_ direction:Int){}
    func contextClick(_ event:NSEvent){}
    var sketchGestures:Bool{false}

    private func scaleCamera(_ amount:Double){
        guard let c=cameraNode.camera else{return}
        c.orthographicScale=min(radius*100,max(radius/500,c.orthographicScale*exp(-amount)))
    }
    func zoom(_ amount:Double){scaleCamera(amount);locate()}
    func pan(_ dx:Double,_ dy:Double){
        let p=projection
        let origin=p.focus-(p.right*dx+p.up*dy)/p.scale
        focusPoint=SCNVector3(origin.x,origin.y,origin.z)
    }
    func anchoredZoom(_ amount:Double,_ point:CGPoint){
        let before=projection.scale
        scaleCamera(amount)
        let factor=1-projection.scale/before
        pan((point.x-bounds.midX)*factor,(point.y-bounds.midY)*factor)
        locate()
    }
    override func scrollWheel(with e:NSEvent){
        let amount=MouseOptions.wheel(e)
        guard amount != 0 else{return}
        scrollActivity()
        clearHover()
        let p=local(e)
        guard amount>0,!MouseOptions.centerZoom,bounds.contains(p) else{zoom(amount);return}
        // The indicated area approaches the center as the wheel rolls in.
        // Zooming out always keeps the screen center stationary.
        let before=projection.scale
        scaleCamera(amount)
        let factor=before/projection.scale-projection.scale/before
        pan((p.x-bounds.midX)*factor,(p.y-bounds.midY)*factor)
        locate()
    }
    override func magnify(with e:NSEvent){scrollActivity();anchoredZoom(e.magnification,local(e))}

    func rotate(about center:OrbitPivot,dx:Double,dy:Double,rollOnly:Bool=false){
        let axes=cameraAxes,step=navigating ? dragSpeed:MouseOptions.speed
        let offset=axes.transpose*(projection.focus-center.point)
        if rollOnly{
            roll+=dx*step
        }else if let axis=center.axis{
            let local=axes.transpose*axis
            let motion=local.x*dy-local.y*dx
            let angle=abs(local.z)>0.95 ? dx : motion/hypot(local.x,local.y)
            let next=simd_double3x3(simd_quatd(angle:angle*step,axis:axis))*axes
            setAxes(normal:next.columns.2,up:next.columns.1)
        }else{tumble(dx*step,dy*step)}
        let focus=center.point+cameraAxes*offset
        focusPoint=SCNVector3(focus.x,focus.y,focus.z)
        presentDrag()
    }
    override func otherMouseDown(with e:NSEvent){
        guard e.buttonNumber==2,right==nil else{return}
        window?.makeFirstResponder(self)
        middle=local(e);rotatingAbout=nil;clearHover()
    }
    override func otherMouseDragged(with e:NSEvent){
        guard e.buttonNumber==2,let start=middle else{return}
        let point=local(e),dx=point.x-start.x,dy=point.y-start.y
        if rotatingAbout==nil{
            guard hypot(dx,dy)>=2 else{return}
            var anchor=pivot
            if anchor==nil && !sketchGestures && !e.modifierFlags.cadModifier && !e.modifierFlags.contains(.shift) {
                let center=CGPoint(x:bounds.midX,y:bounds.midY)
                let projected=projection.project(modelCenter)
                let r=radius*projection.scale
                if r*2>min(bounds.width,bounds.height) || !bounds.insetBy(dx:r,dy:r).contains(projected){
                    if let hit=surfacePivot(at:center) ?? surfacePivot(at:start){
                        anchor=OrbitPivot(point:hit.point)
                    }
                }
            }
            rotatingAbout=anchor ?? OrbitPivot(point:modelCenter)
            dragSpeed=MouseOptions.speed
            setNavigating(true)
        }
        middle=point
        if e.modifierFlags.contains(.shift){scaleCamera(dy*0.012);presentDrag()}
        else if e.modifierFlags.cadModifier{pan(dx,dy);presentDrag()}
        else if let anchor=rotatingAbout{
            if anchor.point != modelCenter && pivot==nil{pivot=anchor}
            rotate(about:anchor,dx:dx,dy:dy,rollOnly:e.modifierFlags.contains(.option))
        }
    }
    override func otherMouseUp(with e:NSEvent){
        guard e.buttonNumber==2,middle != nil else{return}
        defer{middle=nil;rotatingAbout=nil;setNavigating(false)}
        pivot=nil
        guard rotatingAbout==nil else{return}
        if e.clickCount==2{fitMouseView()}
        else if !sketchGestures,e.modifierFlags.intersection([.shift,.control,.command,.option]).isEmpty{
            pivot=entityPivot(at:local(e))
        }
    }

    func beginWindow(_ pt:CGPoint){
        guides.crossing=pt.x<last.x
        guides.rect=CGRect(x:min(pt.x,last.x),y:min(pt.y,last.y),width:abs(pt.x-last.x),height:abs(pt.y-last.y))
        guides.needsDisplay=true
    }
    func clearWindow(){guides.rect=nil;guides.needsDisplay=true}
    override func rightMouseDown(with e:NSEvent){
        guard middle==nil else{return}
        window?.makeFirstResponder(self)
        clearHover();right=local(e);gesturing=false;fired=false
        if sketchGestures{guides.sketchLayout = .current}
    }
    override func rightMouseDragged(with e:NSEvent){
        guard let origin=right,!fired else{return}
        if sketchGestures && !guides.sketchLayout.enabled{return}
        let p=local(e),dx=p.x-origin.x,dy=p.y-origin.y,distance=hypot(dx,dy)
        guard gesturing || distance>6 else{return}
        gesturing=true
        let direction=sketchGestures ? guides.sketchLayout.index(dx,dy):(abs(dx)>abs(dy) ? (dx>0 ? 0:2):(dy>0 ? 1:3))
        guides.wheel=origin
        guides.active=distance<14 ? nil:direction
        guides.needsDisplay=true
        // Passing through the icon fires exactly once, even on a fast flick.
        if distance >= (sketchGestures ? guides.sketchLayout.radius-5:46){
            fired=true;hideWheel()
            invokeGesture(direction)
        }
    }
    private func hideWheel(){guides.wheel=nil;guides.active=nil;guides.needsDisplay=true}
    override func rightMouseUp(with e:NSEvent){
        guard right != nil else{return}
        defer{right=nil;hideWheel()}
        if !gesturing{contextClick(e)}
    }
    @discardableResult func cancelMouse()->Bool {
        guard pivot != nil || middle != nil || right != nil || guides.rect != nil else{return false}
        pivot=nil;middle=nil;rotatingAbout=nil;right=nil;setNavigating(false);hideWheel();clearWindow()
        return true
    }
}

extension MouseViewport {
    func nudge(_ code:UInt16,pan:Bool,quarter:Bool){
        let dx:Double=code==123 ? -1:code==124 ? 1:0,dy:Double=code==125 ? -1:code==126 ? 1:0
        if pan{
            let u=(cameraNode.camera?.orthographicScale ?? 1)*0.08
            let q=cameraNode.convertVector(SCNVector3(-dx*u,-dy*u,0),to:nil)
            focusPoint=SCNVector3(focusPoint.x+q.x,focusPoint.y+q.y,focusPoint.z+q.z)
        }else{
            let step=(quarter ? 90:MouseOptions.arrowDegrees)*Double.pi/180
            tumble(dx*step,dy*step)
        }
        locate()
    }
}

extension MouseViewport {
    private static let axes:[SIMD3<Double>]=[[1,0,0],[0,1,0],[0,0,1]]
    var displayAxes:[SIMD3<Double>]{self is OrbitView ? [[1,0,0],[0,0,1],[0,-1,0]]:Self.axes}
    func alignNormal(_ axis:SIMD3<Double>?){
        let axes=Self.axes + Self.axes.map{-$0}
        let direction=projection.normal,up=projection.up
        let target:SIMD3<Double>
        if let axis,simd_length(axis)>0.00001{
            let n=simd_normalize(axis)
            target=simd_dot(n,direction)>0.999999 ? -n:n
        }else{
            target=axes.max{simd_dot($0,direction)<simd_dot($1,direction)}!
        }
        let allowed=axes.filter{abs(simd_dot($0,target))<0.999}
        let vertical=allowed.max{simd_dot($0,up)<simd_dot($1,up)}!
        setAxes(normal:target,up:vertical)
        fitMouseView()
    }
    // Use the same projected endpoints that are drawn by ViewGuides.
    func selectTriad(_ p:CGPoint,flags:NSEvent.ModifierFlags)->Bool{
        guard guides.showTriad else{return false}
        let q=UV(p)-UV(62,62)
        guard q.mag<56 else{return false}
        let axes=cameraAxes
        let distances=displayAxes.map{ axis -> Double in
            let v=axes.transpose*axis
            let d=UV(v.x,v.y)
            return min((q-d*36).mag,(q-d*47).mag)
        }
        guard let i=distances.indices.min(by:{distances[$0]<distances[$1]}),distances[i]<8 else{return false}
        let axis=displayAxes[i]
        if !flags.intersection([.option,.shift]).isEmpty{
            let angle=(flags.cadModifier ? 1.0 : -1.0)*(flags.contains(.shift) ? 90:MouseOptions.arrowDegrees)*Double.pi/180
            let next=simd_double3x3(simd_quatd(angle:angle,axis:axis))*axes
            setAxes(normal:next.columns.2,up:next.columns.1)
            locate()
        }else{alignNormal(axis)}
        return true
    }
}
