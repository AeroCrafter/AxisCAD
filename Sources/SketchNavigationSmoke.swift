#if AXIS_TEST
import AppKit
import SceneKit
import simd

// Real window events, with the same content view, input surface and renderer
// as the app. The standalone run is useful when diagnosing camera regressions.
func sketchNavigationSmoke(_ s: Studio,_ dir: URL, input: @escaping (NSView)->SketchPointerView?,
                           capture: @escaping (URL,String)->Void, done: @escaping ()->Void) {
    var step=0
    var opening: OrbitView?
    var initialPlanes=[CGPoint]()
    var firstCorner=CGPoint.zero
    func run() {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
            guard !s.busy else {run();return}
            guard let window=s.ownerWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),
                  let root=window.contentView,let stage=s.orbit else{preconditionFailure("Missing modeling viewport")}
            root.layoutSubtreeIfNeeded()
            print("CAMERA",step,s.status,s.problem);fflush(stdout)
            precondition(s.problem.isEmpty)
            let surface=input(root)
            let sheet=s.sketchCamera.projection
            func mouse(_ v:NSView,_ kind:NSEvent.EventType,_ p:CGPoint,_ flags:NSEvent.ModifierFlags=[],_ count:Int=1) {
                let e=NSEvent.mouseEvent(with:kind,location:v.convert(p,to:nil),modifierFlags:flags,
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                    eventNumber:1,clickCount:count,pressure:1)!
                if [.otherMouseDown,.otherMouseDragged,.otherMouseUp].contains(kind),let cg=e.cgEvent {
                    // NSEvent.mouseEvent defaults to button zero even for OtherMouse events.
                    cg.setIntegerValueField(.mouseEventButtonNumber,value:2)
                    let middle=NSEvent(cgEvent:cg)!
                    precondition(middle.buttonNumber==2 && middle.windowNumber==window.windowNumber)
                    window.sendEvent(middle)
                }else{window.sendEvent(e)}
            }
            func click(_ p:CGPoint){
                let v=surface!
                mouse(v,.leftMouseDown,p);mouse(v,.leftMouseUp,p)
            }
            func drag(_ a:CGPoint,_ b:CGPoint) {
                let v=surface!
                mouse(v,.leftMouseDown,a);mouse(v,.leftMouseDragged,b);mouse(v,.leftMouseUp,b)
            }
            func middle(_ v:NSView,_ flags:NSEvent.ModifierFlags=[],_ delta:CGPoint=CGPoint(x:63,y:-43)){
                let a=CGPoint(x:v.bounds.midX,y:v.bounds.midY)
                mouse(v,.otherMouseDown,a,flags)
                let b=CGPoint(x:a.x+delta.x,y:a.y+delta.y)
                mouse(v,.otherMouseDragged,b,flags);mouse(v,.otherMouseUp,b,flags)
            }
            func checkMapping(_ uv:CGPoint) {
                let p=s.sketchCamera.projection
                let screen=p.screen(uv), q=p.plane(screen)!
                precondition(hypot(q.x-uv.x,q.y-uv.y)<1e-7)
                let world=SketchPlane(s.draft!).world(uv)
                let scene=stage.projectPoint(SCNVector3(world.x,world.y,world.z))
                let gap=hypot(scene.x-screen.x,stage.bounds.height-scene.y-screen.y)
                print("SCENE",scene.x,scene.y,screen,stage.bounds.size,gap);fflush(stdout)
                precondition(gap<0.5,"SceneKit and sketch must coincide")
            }
            switch step {
            case 0:
                var tilted=Feature("sketch","斜面",["x":1,"y":2,"z":3,"du":8,"dv":-5])
                tilted.basis=[20,15,-8, 1,1,0, -1,1,1]
                for plane in ReferencePlane.allCases.map(SketchPlane.init)+[SketchPlane(tilted)] {
                    stage.setAxes(normal:plane.normal,up:plane.v)
                    stage.tumble(-0.71,0.42)
                    let camera=stage.projection
                    let transform=camera.sheet(plane)
                    for point in [CGPoint.zero,CGPoint(x:31,y:12),CGPoint(x:-7,y:4)] {
                        let projected=camera.project(plane.world(point))
                        let q=transform.plane(CGPoint(x:projected.x,y:camera.size.height-projected.y))!
                        precondition(hypot(q.x-point.x,q.y-point.y)<1e-7)
                    }
                }
                stage.orient(0)
                print("PASS three basis planes and an oblique translated support")
                opening=stage
                s.trigger("sketch")
            case 1:
                precondition(stage.referencePlanes.count==3)
                initialPlanes=stage.referencePlanes.flatMap(\.corners)
                capture(dir,"planes-before")
                middle(stage)
            case 2:
                let planes=stage.referencePlanes
                precondition(planes.flatMap(\.corners) != initialPlanes)
                for plane in planes {
                    precondition(stage.planeAt(CGPoint(x:plane.label.midX,y:plane.label.midY))==plane.id)
                }
                capture(dir,"planes-after")
                let rect=planes.first{$0.id == .top}!.label
                let p=CGPoint(x:rect.midX,y:rect.midY)
                mouse(stage,.leftMouseDown,p);mouse(stage,.leftMouseUp,p)
                precondition(s.sketching && s.draft?.p["axis"]==0)
                s.trigger("centerRect")
            case 3:
                precondition(stage === opening && surface != nil)
                precondition(abs(sheet.foreshortening-1)<1e-8)
                checkMapping(CGPoint(x:24,y:-15))
                click(sheet.screen(.zero))
                precondition(s.sketchAnchor != nil)
                firstCorner=sheet.screen(CGPoint(x:30,y:18))
                middle(surface!,[],CGPoint(x:48,y:36))
            case 4:
                let corner=sheet.screen(CGPoint(x:30,y:18))
                precondition(hypot(firstCorner.x-corner.x,firstCorner.y-corner.y)>1 && sheet.foreshortening<0.98)
                checkMapping(CGPoint(x:30,y:18))
                click(corner)
                precondition(s.draft?.p["w"]==60 && s.draft?.p["h"]==36 && s.sketchAnchor==nil)
                let before=sheet.screen(.zero)
                middle(surface!,.control)
                let after=s.sketchCamera.projection.screen(.zero)
                precondition(hypot(after.x-before.x-63,after.y-before.y+43)<0.01)
                let scale=s.sketchCamera.projection.scale
                middle(surface!,.shift)
                precondition(scale != s.sketchCamera.projection.scale)
            case 5:
                checkMapping(CGPoint(x:-10,y:8))
                drag(sheet.screen(CGPoint(x:30,y:0)),sheet.screen(CGPoint(x:36,y:0)))
                precondition(s.draft?.p["w"]==72)
                s.historyStep(false);precondition(s.draft?.p["w"]==60)
                drag(sheet.screen(.zero),sheet.screen(CGPoint(x:5,y:-3)))
                precondition(s.draft?.sketchOffset==CGPoint(x:5,y:-3))
                s.historyStep(false);precondition(s.draft?.sketchOffset == .zero)
                let save=s.draft
                // A fixed off-sketch position can fall behind the heads-up toolbar
                // after panning and zooming in a small window. Dispatch through
                // the actual blank part of the canvas, without forcing Option.
                let canvas=surface!
                let safe=canvas.bounds.insetBy(dx:44,dy:62)
                let starts=[CGPoint(x:-40,y:25),CGPoint(x:-40,y:0),CGPoint(x:0,y:-30),CGPoint(x:-34,y:-26)]
                let blank=starts.compactMap{uv -> CGPoint? in
                    let p=sheet.screen(uv)
                    guard safe.contains(p),!s.onSketchGeometry(uv) else{return nil}
                    let hit=root.hitTest(canvas.convert(p,to:root.superview))
                    guard hit === canvas || hit?.isDescendant(of:canvas)==true else{return nil}
                    return p
                }
                guard let start=blank.first else{preconditionFailure("No visible unoccupied sketch canvas")}
                let end=CGPoint(x:start.x+31,y:start.y+43)
                print("BLANK DRAG",canvas.bounds.size,start,end,"first candidate",sheet.screen(starts[0]))
                drag(start,end)
                precondition(s.sketchCamera.projection==sheet && s.draft==save && stage.guides.rect==nil)
                print("PASS blank sketch drag is a selection box, never a rotation")
                s.trigger("solve");precondition(s.sketchFreedom==nil)
                s.trigger("relations");precondition(s.floatingBar=="relations");s.escapeCommand()
                let rect=s.draft!
                s.rememberSketch();s.draft?.rectangleRelations();s.solveDraft()
                precondition(s.sketchFreedom==0)
                let constrained=s.draft!
                s.removeRelation(constrained.relations![4].id)
                precondition(s.draft?.relations?.count==7 && (s.sketchFreedom ?? 0)>0)
                s.historyStep(false);precondition(s.draft==constrained)
                s.historyStep(false);precondition(s.draft==rect)
                print("PASS parametric status, relation removal and undo")
                s.goView(8)
            case 6:
                precondition(abs(sheet.foreshortening-1)<1e-8)
                let view=surface!
                let target=CGPoint(x:view.bounds.midX+60,y:view.bounds.midY+43)
                let picked=sheet.plane(target)!
                s.toggleZoomBox()
                drag(CGPoint(x:target.x-120,y:target.y-110),CGPoint(x:target.x+120,y:target.y+110))
                let zoomed=s.sketchCamera.projection.screen(picked)
                precondition(!s.zoomBox && hypot(zoomed.x-view.bounds.midX,zoomed.y-view.bounds.midY)<0.01)
                // projectPoint reads the last rendered SceneKit frame. Verify after
                // the next display pass, not in the same mouse-up callback.
            case 7:
                checkMapping(.zero)
                let view=surface!, target=CGPoint(x:view.bounds.midX,y:view.bounds.midY)
                mouse(view,.otherMouseDown,target,[],2);mouse(view,.otherMouseUp,target,[],2)
            case 8:
                checkMapping(.zero)
                precondition(hypot(sheet.screen(.zero).x-stage.bounds.midX,sheet.screen(.zero).y-stage.bounds.midY)<0.01)
                print("PASS off-center zoom area and double-middle fit")
                s.goView(2)
            case 9:
                precondition(!sheet.editable && sheet.plane(.zero)==nil)
                s.goView(0)
            case 10:
                checkMapping(CGPoint(x:12,y:9))
                let anchor=CGPoint(x:10,y:3)
                let location=sheet.screen(anchor)
                stage.anchoredZoom(0.1,CGPoint(x:location.x,y:stage.bounds.height-location.y))
                let result=s.sketchCamera.projection.screen(anchor)
                precondition(hypot(result.x-location.x,result.y-location.y)<0.01)
                stage.anchoredZoom(-0.1,CGPoint(x:location.x,y:stage.bounds.height-location.y))
                s.trigger("circle")
                click(sheet.screen(.zero));click(sheet.screen(CGPoint(x:6,y:0)))
                precondition(s.draft?.p["d"]==12 && s.draft?.contours?.count==1)
                s.goView(5)
            case 11:
                capture(dir,"sketch-orbit")
                s.trigger("pad");s.draft?.p["depth"]=8;s.apply()
            case 12:
                let mass=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
                let expected=(60*36-Double.pi*36)*8
                precondition(abs((mass["volume"] as? Double ?? 0)-expected)<0.001)
                print("PASS projected plane picks, middle orbit from top, pan, zoom, two-click anchor, edge-on safeguard, drag, undo and extruded volume",expected)
                s.goView(1)
            case 13:
                let p=CGPoint(x:stage.bounds.midX+stage.bounds.height*0.16,y:stage.bounds.midY)
                guard let hit=stage.hit(p) else{preconditionFailure("No top face")}
                s.select(hit);precondition(s.info["basis"] != nil)
                s.trigger("circle")
            case 14:
                precondition(stage === opening && stage.renderMemo.count==1)
                click(sheet.screen(CGPoint(x:16,y:0)));click(sheet.screen(CGPoint(x:20,y:0)))
                precondition(s.draft?.p["d"]==8)
                capture(dir,"face-before")
                middle(surface!)
            case 15:
                checkMapping(CGPoint(x:16,y:0))
                capture(dir,"face-after")
                precondition(s.draft?.p["d"]==8)
                s.trigger("cut");s.apply()
            case 16:
                let vol=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as? Double ?? 0
                precondition(abs(vol-(60*36-Double.pi*52)*8)<0.001)
                print("PASS face sketch remains registered to solid and cuts a second through hole",vol)
                capture(dir,"cut-after")
                done();return
            default:preconditionFailure()
            }
            step+=1;run()
        }
    }
    run()
}
#endif
