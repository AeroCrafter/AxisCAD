#if AXIS_TEST
import AppKit
import SceneKit
import simd

// Deliver events through the window. In particular the flipped sketch view
// and SceneKit's native-file canvas must both see real OtherMouse events.
func mouseSmoke(_ book:DocumentBook,folder:String){
    let env=ProcessInfo.processInfo.environment
    let dir=URL(fileURLWithPath:folder,isDirectory:true)
    let files=["AXIS_MOUSE_FILE","AXIS_MOUSE_ASSEMBLY"].compactMap{env[$0]}.map{URL(fileURLWithPath:$0)}
    if env["AXIS_ORBIT_TEST"]=="1"{orbitSmoke(book,dir);return}
    var step=0
    func find<T:NSView>(_ type:T.Type,_ root:NSView)->T?{
        if let target=root as? T{return target}
        for child in root.subviews{if let target=find(type,child){return target}}
        return nil
    }
    func run(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
            let s=book.current
            if s.working{run();return}
            guard let w=s.ownerWindow ?? NSApp.mainWindow,let root=w.contentView else{preconditionFailure("Missing window")}
            root.layoutSubtreeIfNeeded()
            print("MOUSE",step,s.status,s.problem,s.native?.problem ?? "");fflush(stdout)
            precondition(s.problem.isEmpty && s.native?.problem.isEmpty != false)
            typealias Flags=NSEvent.ModifierFlags
            func event(_ v:NSView,_ type:NSEvent.EventType,_ p:CGPoint,_ flags:Flags=[],_ count:Int=1){
                let e=NSEvent.mouseEvent(with:type,location:v.convert(p,to:nil),modifierFlags:flags,
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,
                    eventNumber:1,clickCount:count,pressure:1)!
                if [.otherMouseDown,.otherMouseDragged,.otherMouseUp].contains(type),let cg=e.cgEvent{
                    cg.setIntegerValueField(.mouseEventButtonNumber,value:2)
                    w.sendEvent(NSEvent(cgEvent:cg)!)
                }else{w.sendEvent(e)}
            }
            func click(_ v:NSView,_ p:CGPoint,_ flags:Flags=[],_ count:Int=1){
                event(v,.leftMouseDown,p,flags,count);event(v,.leftMouseUp,p,flags,count)
            }
            func drag(_ v:NSView,_ a:CGPoint,_ b:CGPoint,_ button:Int=0,_ flags:Flags=[]){
                event(v,[NSEvent.EventType.leftMouseDown,.rightMouseDown,.otherMouseDown][button],a,flags)
                event(v,[NSEvent.EventType.leftMouseDragged,.rightMouseDragged,.otherMouseDragged][button],b,flags)
                event(v,[NSEvent.EventType.leftMouseUp,.rightMouseUp,.otherMouseUp][button],b,flags)
            }
            func key(_ text:String,_ code:UInt16,_ flags:Flags=[]){
                let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,
                   context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
                precondition(s.handleKey(e,window:w),"Shortcut not handled: \(text) \(code)")
            }
            func exercise(_ v:MouseViewport,_ p:CGPoint){
                let other=CGPoint(x:p.x+34,y:p.y+21)
                for flags:Flags in [.control,.command]{
                    let before=v.projection.project(.zero)
                    drag(v,p,other,2,flags)
                    let after=v.projection.project(.zero)
                    precondition(hypot(after.x-before.x-34,after.y-before.y-21)<0.01)
                }
                let forward=CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
                let back=CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:-1,wheel2:0,wheel3:0)!
                let screen=w.convertPoint(toScreen:v.convert(other,to:nil))
                forward.location=CGPoint(x:screen.x,y:NSScreen.screens[0].frame.height-screen.y)
                back.location=forward.location
                let original=v.projection
                v.scrollWheel(with:NSEvent(cgEvent:forward)!)
                precondition(v.projection.scale<original.scale && v.projection.focus==original.focus)
                v.scrollWheel(with:NSEvent(cgEvent:back)!)
                precondition(abs(v.projection.scale-original.scale)<1e-6)
                let scale=v.projection.scale
                drag(v,p,other,2,.shift)
                precondition(v.projection.scale>scale)
                let axis=v.projection.normal,up=v.projection.up
                drag(v,p,other,2,.option)
                precondition(simd_distance(axis,v.projection.normal)<1e-6 && simd_distance(up,v.projection.up)>0.01)
                drag(v,p,other,2)
                precondition(simd_distance(axis,v.projection.normal)>0.01)
                let normal=v.projection.normal
                event(v,.otherMouseDown,p,[],2);event(v,.otherMouseUp,p,[],2)
                precondition(simd_distance(normal,v.projection.normal)<1e-6 && v.pivot==nil)
                key("",124,.command)
                let n=v.projection.normal
                key("",123,.option);precondition(simd_distance(n,v.projection.normal)<1e-6)
                key("f",3)
            }
            let stage=s.orbit
            switch step{
            case 0:
                let left=Feature("pad","固定件",["w":24,"h":20,"depth":7,"x":-21],"","left")
                let right=Feature("pad","浮动件",["w":26,"h":18,"depth":8,"x":21],"","right")
                s.rebuild(Project(features:[left,right],assembly:true,fixed:["left":[]]),mode:3,fit:true)
            case 1:
                key("5",23,.command)
            case 2:
                let v=stage!,p=v.projection.project([-21,0,7]),q=v.projection.project([21,0,8])
                precondition(v.hit(p)?.id=="left" && v.hit(q)?.id=="right")
                click(v,p);click(v,q,.command)
                precondition(s.selectedBodies==["left","right"])
                click(v,q,.command);precondition(s.selectedBodies==["left"])
                key("a",0,.command);precondition(s.selectedBodies.count==2)
                s.clearSelection()
                drag(v,p,CGPoint(x:p.x+22,y:p.y))
                precondition(s.history.isEmpty && !s.busy)
                drag(v,q,CGPoint(x:q.x+10,y:q.y+20))
                precondition(s.busy)
            case 3:
                precondition(s.history.count==1 && s.doc.features.last?.kind=="move")
                let v=stage!,p=v.projection.project([21,0,8])
                drag(v,p,CGPoint(x:p.x+37,y:p.y+13),1)
                precondition(s.busy)
            case 4:
                precondition(s.history.count==2 && abs(s.doc.features.last?.p["ry"] ?? 0)>1)
                key("z",6,.command)
            case 5:
                precondition(s.history.count==1)
                key("y",16,.command)
            case 6:
                precondition(s.history.count==2)
                key("z",6,.command)
            case 7:
                let v=stage!,p=v.projection.project([-21,0,7])
                drag(v,p,CGPoint(x:p.x+47,y:p.y+v.bounds.height*0.34),0,.command)
                precondition(s.busy)
            case 8:
                precondition(s.parts.count==3 && s.history.count==2)
                print("PASS fixed protection, free move and rotate, Command-drag copy, selection toggle, undo/redo")
                let v=stage!,p=v.projection.project([-21,0,7])
                click(v,p)
                let positions=s.parts.filter{$0.id != "left"}.map{piece in
                    v.projection.project(SIMD3((piece.lo[0]+piece.hi[0])/2,(piece.lo[1]+piece.hi[1])/2,piece.hi[2]))
                }
                for q in positions{click(v,q,.command)}
                precondition(s.selectedBodies.count==3 && s.morePicks.count==1)
                click(v,positions[0],.command)
                precondition(s.selectedBodies.count==2 && s.morePicks.isEmpty)
                s.clearSelection()
                event(v,.otherMouseDown,p);event(v,.otherMouseUp,p)
                let pivot=v.pivot!.point
                let before=v.projection.project(pivot)
                let center=CGPoint(x:v.bounds.midX,y:v.bounds.midY)
                drag(v,center,CGPoint(x:center.x+62,y:center.y-32),2)
                let after=v.projection.project(pivot)
                precondition(hypot(after.x-before.x,after.y-before.y)<0.001 && v.pivot==nil)
                exercise(v,center)
                key("8",28,.command)
                precondition(abs(simd_reduce_max(abs(v.projection.normal))-1)<1e-6)
                drag(v,p,CGPoint(x:p.x,y:p.y-75),1,.option)
                precondition(s.orientation==4)
                print("PASS picked pivot, pan, roll, orbit, fit, keyboard and Option-right gesture")
                book.newModel(false)
            case 9:
                s.choosePlane(.top);s.trigger("sketch")
            case 10:
                let v=find(SketchPointerView.self,root)!
                let sheet=s.sketchCamera.projection
                func pt(_ x:Double,_ y:Double)->CGPoint{sheet.screen(CGPoint(x:x,y:y))}
                let c=pt(0,0)
                drag(v,c,CGPoint(x:c.x-70,y:c.y),1)
                precondition(s.sketchTool=="line")
                click(v,pt(-20,10));click(v,pt(20,10));click(v,pt(20,10),[],2)
                precondition(s.sketchTool=="line" && s.curves.placing.isEmpty && s.draft?.net?.edges.count==1)
                drag(v,pt(-20,-10),pt(20,-10),0,.command)
                precondition(s.draft?.net?.edges.count==2 && s.draft?.net?.links.count==1 && s.curves.placing.isEmpty)
                key("",53)
                let saved=s.draft
                drag(v,pt(-7,15),pt(7,5))
                precondition(s.curves.picks.isEmpty)
                drag(v,pt(7,15),pt(-7,5))
                precondition(s.curves.picks==[.edge(0)])
                click(v,pt(0,-10),.command)
                precondition(s.curves.picks.count==2 && saved==s.draft && sheet==s.sketchCamera.projection)
                key("",51)
                precondition(s.sketchBlank)
                key("z",6,.command)
                precondition(s.draft==saved)
                drag(v,c,CGPoint(x:c.x,y:c.y-68),1)
                precondition(s.smartDimension)
                print("PASS right-drag sketch tools, double-click end chain, Control suppression, crossing, multi-delete and undo")
                s.cancel();book.advance(-1)
            case 11:
                precondition(s.doc.assembly==true)
                key("]",30,[.command,.shift])
                precondition(book.current !== s)
                key("[",33,[.command,.shift])
                precondition(book.current === s)
                key("b",11,.command)
                precondition(s.busy)
            case 12:
                precondition(s.history.count==2)
                print("PASS Command-B rebuild, document switching and history preservation")
                s.trigger("drawing")
            case 13:
                let v=find(DrawingMouseView.self,root)!
                let p=CGPoint(x:v.bounds.midX,y:v.bounds.midY)
                drag(v,p,CGPoint(x:p.x+40,y:p.y+20),2)
                precondition(v.position.wrappedValue.offset.width==40)
                drag(v,p,CGPoint(x:p.x,y:p.y-30),2,.shift)
                precondition(v.position.wrappedValue.zoom>1)
                event(v,.otherMouseDown,p,[],2);event(v,.otherMouseUp,p,[],2)
                precondition(v.position.wrappedValue.offset == .zero && v.position.wrappedValue.zoom==1)
                print("PASS drawing middle pan, shift zoom and double-middle fit")
                if let file=files.first{book.open([file],original:true)}
            default:
                let i=step-14
                if i<files.count{
                    guard let view=s.native?.mouseView else{preconditionFailure("No native viewport")}
                    let center=CGPoint(x:view.bounds.midX,y:view.bounds.midY)
                    precondition(!view.allowsCameraControl)
                    var candidates=[center]
                    // A bearing can have an opening larger than the old 160 pt
                    // sampling square. Search outward, including the outer rim.
                    for ring in 1...12 {
                        for y in -ring...ring {
                            for x in -ring...ring where max(abs(x),abs(y))==ring {
                                candidates.append(CGPoint(x:center.x+CGFloat(x)*view.bounds.width/26,
                                                          y:center.y+CGFloat(y)*view.bounds.height/26))
                            }
                        }
                    }
                    guard let point=candidates.first(where:{view.entityPivot(at:$0) != nil}) else{preconditionFailure("No visible native part")}
                    click(view,point);precondition(s.native?.mouseSelection.count==1)
                    key("8",28,.command)
                    let face=view.projection.normal
                    key("8",28,.command)
                    precondition(simd_dot(view.projection.normal,face)<(-0.999))
                    exercise(view,center)
                    key("7",26,.command)
                    let data=view.snapshot().tiffRepresentation!
                    try! NSBitmapImageRep(data:data)!.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("mouse-native-\(i).png"))
                    let hash=try! NativeRequest.hash(files[i])
                    precondition(hash==s.native?.display?.file.sourceSHA256 && s.native?.hasNativeEdits==false)
                    print("PASS native display pick, pan, roll, rotation, zoom, fit, original file unchanged",files[i].lastPathComponent)
                    if i+1<files.count{book.open([files[i+1]],original:true)}
                }else{
                    print("MOUSE PASS",files.count,"native files");fflush(stdout);exit(0)
                }
            }
            step+=1;run()
        }
    }
    run()
}
#endif
