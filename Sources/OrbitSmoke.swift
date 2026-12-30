#if AXIS_TEST
import AppKit
import SceneKit
import simd

// Exercise a complete window drag. Static start/end poses alone cannot detect
// a scene that stops advancing while another layer continues to redraw.
func orbitSmoke(_ book:DocumentBook,_ dir:URL){
    Task{@MainActor in
        let s=book.current
        let store=UserDefaults.standard
        let keys=["AxisMotionDetail","AxisKeepViewScale","AxisArrowDegrees","AxisDelayPreview","AxisTransitionSpeed","AxisViewAnimation"]
        let saved=keys.map{store.object(forKey:$0)}
        @MainActor func pause(_ ms:UInt64) async{try? await Task.sleep(nanoseconds:ms*1_000_000)}
        await pause(420)
        let base=Feature("pad","基体",["w":90,"h":50,"depth":10],"","base")
        let cut=Feature("cut","切除",["w":42,"h":20,"depth":12,"through":1],"base","cut")
        s.rebuild(Project(features:[base,cut]),mode:3,fit:true)
        await pause(700)
        for _ in 0..<200 where s.busy{await pause(40)}
        guard let v=s.orbit,let w=v.window,let piece=s.parts.first else{preconditionFailure("Missing body")}
        let mass=s.kernel.request(["action":"mass","keys":[piece.id]])
        precondition(abs((mass["volume"] as! Double)-36600)<1e-5 && abs(piece.lo[2])<1e-5)
        let original=s.doc
        let history=s.history.count
        s.setPlane(.top,true);v.update(s);v.orient(0);v.zoom(-0.18)
        await pause(250)
        let center=CGPoint(x:v.bounds.midX,y:v.bounds.midY)
        @MainActor func send(_ kind:NSEvent.EventType,_ x:Double=0,_ y:Double=0){
            let p=CGPoint(x:center.x+x,y:center.y+y)
            let event=NSEvent.mouseEvent(with:kind,location:v.convert(p,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
            let cg=event.cgEvent!
            cg.setIntegerValueField(.mouseEventButtonNumber,value:2)
            w.sendEvent(NSEvent(cgEvent:cg)!)
        }
        guard let draw=v.planeNodes.first,let node=v.partNodes[piece.id] else{preconditionFailure("Missing scene nodes")}
        let geometry=draw.frame.geometry
        var worst=0.0
        @MainActor func checkFrame(_ number:Int){
            precondition(v.planeNodes.count==1 && v.planeNodes[0]===draw && draw.frame.geometry===geometry)
            precondition(draw.frame.parent===v.scene?.rootNode)
            let plane=v.referencePlanes[0]
            precondition(plane.id == .top && plane.baseline.x>=0)
            for (i,corner) in plane.corners.enumerated(){
                let local=SCNVector3(i==0 || i==3 ? -0.8:0.8,i<2 ? -0.5:0.5,0)
                let world=draw.frame.convertPosition(local,to:nil)
                precondition(abs(world.z)<1e-5)
                let q=v.projectPoint(world)
                worst=max(worst,hypot(q.x-corner.x,q.y-corner.y))
            }
            for x:Double in [-45,45] {
                for y:Double in [-25,25] {
                    let local=draw.frame.convertPosition(SCNVector3(x,y,0),from:node)
                    precondition(abs(local.z)<1e-5)
                }
            }
            let p=CGPoint(x:plane.label.midX,y:plane.label.midY)
            precondition(v.planeAt(p) == .top)
            if [0,6,12,18,24].contains(number) {
                let bit=NSBitmapImageRep(data:v.snapshot().tiffRepresentation!)!
                try! bit.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("orbit-\(number).png"))
            }
        }
        var settings=OptionsDraft(s)
        settings.system.motionDetail=0;settings.system.arrowDegrees=22.5
        settings.system.fitStandard=false;settings.system.transition=0
        settings.system.delayPreview=true;settings.commit(s)
        precondition(MouseOptions.transition==0 && MouseOptions.detail==0 && DesktopPreferences(s).delayPreview)
        let scale=v.projection.scale
        s.goView(1);await pause(150)
        precondition(v.motionTimer==nil && abs(v.projection.scale-scale)<1e-6)
        let old=v.projection.normal
        v.nudge(124,pan:false,quarter:false)
        precondition(abs(simd_dot(old,v.projection.normal)-cos(.pi/8))<1e-6)
        checkFrame(0)
        send(.otherMouseDown)
        var advanced=0,previous=v.cameraNode.simdTransform
        for i in 1...24 {
            let t=Double(i)*Double.pi/12
            send(.otherMouseDragged,166*sin(t*2),176*sin(t))
            await pause(42)
            if v.cameraNode.simdTransform != previous{advanced+=1}
            previous=v.cameraNode.simdTransform
            precondition(v.navigating && !v.reducedEdges)
            checkFrame(i)
        }
        send(.otherMouseUp)
        precondition(advanced>=20 && !v.navigating && worst<0.5,"Stalled frames or plane drift: \(advanced) / 24, \(worst) pt")
        settings.system.motionDetail=2;settings.commit(s)
        send(.otherMouseDown);send(.otherMouseDragged,35,17)
        precondition(v.reducedEdges)
        send(.otherMouseUp,35,17)
        precondition(!v.reducedEdges && !v.navigating && !v.rendersContinuously)
        send(.otherMouseDown);send(.otherMouseDragged,-36,48)
        precondition(v.cancelMouse() && !v.reducedEdges && !v.navigating)
        v.orient(1)
        precondition(v.hit(v.projection.project([30,0,10]))?.id==piece.id && v.hit(center)==nil)
        s.setPlane(.top,false);v.update(s)
        precondition(v.planeNodes.isEmpty && draw.frame.parent==nil && draw.title.parent==nil)
        settings.reset(.view);settings.reset(.performance)
        precondition(settings.system.motionDetail==1 && settings.system.transition==4 &&
                     settings.system.fitStandard && settings.system.arrowDegrees==15 && !settings.system.delayPreview)
        precondition(s.doc==original && s.history.count==history)
        for (key,value) in zip(keys,saved){store.set(value,forKey:key)}
        print("ORBIT PASS",advanced,"poses, max projection error",worst,"pt; cut, pick, quality restore, cancel, settings and history")
        fflush(stdout);exit(0)
    }
}
#endif
