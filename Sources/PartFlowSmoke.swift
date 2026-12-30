import SwiftUI
import AppKit
import SceneKit

extension View{
    @ViewBuilder func flowTarget(_ name:String)->some View{
#if AXIS_TEST
        if ProcessInfo.processInfo.environment["AXIS_FLOW_TEST"] != nil{
            background(FlowMarker(name:name).allowsHitTesting(false))
        }else{self}
#else
        self
#endif
    }
}

#if AXIS_TEST
/// Record only the laid-out frame. Dispatch real down/drag/up events to
/// the hosting window so hit testing and SwiftUI button actions stay in play.
private struct FlowMarker:NSViewRepresentable{
    let name:String
    final class Frame:NSView{
        var key=""
        override func hitTest(_ point:NSPoint)->NSView?{nil}
    }
    func makeNSView(context:Context)->Frame{Frame()}
    func updateNSView(_ view:Frame,context:Context){view.key=name}
    static func locate(_ name:String,in root:NSView)->Frame?{
        if let v=root as? Frame,v.key==name,!v.isHiddenOrHasHiddenAncestor,!v.visibleRect.isEmpty{return v}
        for child in root.subviews{if let v=locate(name,in:child){return v}}
        return nil
    }
}

func partFlowSmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    let controls=AuditControls(s,dir)
    var step=ProcessInfo.processInfo.environment["AXIS_GESTURE_TEST"]==nil ? 0:67,tries=0
    var width:CGFloat=0
    let file=dir.appendingPathComponent("Plate.axis")
    func run(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.34){
            guard !s.busy,s.orbit?.motionTimer==nil else{
                tries+=1;precondition(tries<70,"Timed out settling");run();return
            }
            tries=0
            guard let w=s.ownerWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),let root=w.contentView else{preconditionFailure("No window")}
            root.layoutSubtreeIfNeeded()
            print("FLOW",step,s.status,s.problem,"active",s.sketchCommand,s.draft?.kind ?? "-");fflush(stdout)
            precondition(s.problem.isEmpty)
            func mouse(_ v:NSView,_ type:NSEvent.EventType,_ p:CGPoint,flags:NSEvent.ModifierFlags=[],count:Int=1){
                guard let window=v.window,window.alphaValue==0,window.ignoresMouseEvents else{preconditionFailure("Visible window")}
                let event=NSEvent.mouseEvent(with:type,location:v.convert(p,to:nil),modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:count,pressure:1)!
                // The hidden window does not receive AppKit tracking-area events.
                if type == .mouseMoved { v.mouseMoved(with:event) }
                else { window.sendEvent(event) }
            }
            func click(_ view:NSView,_ p:CGPoint,_ count:Int=1){
                mouse(view,.leftMouseDown,p,count:count);mouse(view,.leftMouseUp,p,count:count)
            }
            func press(_ name:String,_ window:NSWindow?=nil,twice:Bool=false){
                let target=window ?? w
                guard let host=target.contentView,let marker=FlowMarker.locate(name,in:host) else{
                    capture(dir,"missing-"+name);preconditionFailure("Missing "+name)
                }
                let p=CGPoint(x:marker.bounds.midX,y:marker.bounds.midY)
                print("CLICK",name,marker.bounds,marker.convert(p,to:nil));fflush(stdout)
                click(marker,p)
                if twice{click(marker,p,2)}
            }
            func key(_ c:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[]){
                let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!
                precondition(s.handleKey(event,window:w),"Unclaimed "+c)
            }
            func point(_ x:Double,_ y:Double){
                let v=findSketchInput(root)!
                let p=s.sketchCamera.projection.screen(CGPoint(x:x,y:y))
                precondition(v.visibleRect.contains(p));click(v,p)
            }
            func mass(_ expected:Double){
                let value=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as? Double ?? 0
                print("MASS",value,expected);fflush(stdout)
                precondition(abs(value-expected)<0.001)
            }
            let stage=s.orbit
            switch step{
            case 0:key("n",45,.control)
            case 1:
                guard let dialog=s.chooser else{preconditionFailure("New file dialog did not appear")}
                press("template.零件",dialog);press("new.ok",dialog)
            case 2:
                precondition(s.modeling && s.doc.assembly != true && s.doc.features.isEmpty)
                capture(dir,"01-empty")
                press("plane.0")
            case 3:
                precondition(s.selectedPlane == .top)
                press("tab.6")
            case 4:
                precondition(s.tab==6)
                press("tool.sketch")
            case 5:
                precondition(s.sketching && s.sketchDatum == .top && stage?.referencePlanes.count==1)
                width=stage!.bounds.width
                capture(dir,"02-ready")
                press("tool.rect")
            case 6:
                precondition(s.sketchTool=="rect" && abs(width-stage!.bounds.width)<0.01)
                point(-40,-20)
                let view=findSketchInput(root)!
                for x in 1...32{
                    mouse(view,.mouseMoved,s.sketchCamera.projection.screen(CGPoint(x:x,y:16)))
                }
                precondition(s.sketchBlank)
            case 7:
                precondition(s.draft?.p["w"]==72 && s.draft?.p["h"]==36)
                let view=findSketchInput(root)!
                mouse(view,.mouseMoved,s.sketchCamera.projection.screen(CGPoint(x:3,y:4)))
                point(40,20)
                precondition(s.draft?.p["w"]==80 && s.draft?.p["h"]==40)
                press("left.ok")
            case 8:
                precondition(s.sketching && !s.editingEntity)
                precondition(s.draft?.p["w"]==80 && s.draft?.p["h"]==40)
                print("PASS coalesced rectangle preview and exact final click")
                press("tool.smart")
            case 9:
                precondition(s.smartDimension);point(0,20)
                precondition(s.dimensionPicks.count==1 && !(w.firstResponder is NSTextView))
                point(0,31)
            case 10:try! controls.enter("90")
            case 11:
                precondition(s.draft?.p["w"]==90)
                key("",53);key("z",6,.control)
                precondition(s.draft?.p["w"]==80)
                key("y",16,.control)
                precondition(s.draft?.p["w"]==90)
                press("tool.sketch")
            case 12:
                precondition(!s.sketching && s.selectedSketch != nil)
                press("tool.pad")
            case 13:
                precondition(s.draft?.kind=="pad" && s.previewMesh != nil)
                capture(dir,"03-pad")
                try! controls.dragDepth(2,cancel:false)
            case 14:
                precondition(s.draft?.p["depth"]==12)
                press("left.ok")
            case 15:
                mass(43200)
                key("5",23,.control)
            case 16:
                let v=stage!
                click(v,v.projection.project(SIMD3(10,5,12)))
                precondition(s.info["basis"] != nil)
                key("c",8)
            case 17:
                precondition(s.sketching && s.sketchTool=="circle" && s.draft?.supportID != nil)
                point(0,0);point(6,0)
            case 18:
                precondition(s.draft?.p["d"]==12)
                capture(dir,"04-circle")
                press("left.ok")
            case 19:press("tab.0")
            case 20:press("tool.cut")
            case 21:
                precondition(s.draft?.kind=="cut" && s.previewMesh != nil)
                capture(dir,"05-cut")
                press("left.ok")
            case 22:
                mass(43200-432 * .pi)
                key("z",6,.command)
            case 23:mass(43200);key("z",6,[.shift,.command])
            case 24:
                mass(43200-432 * .pi)
                capture(dir,"06-hole")
                try! s.saveProject(file,project:s.doc)
                s.open(file)
            case 25:
                mass(43200-432 * .pi)
                print("PASS new part, plane, ribbon rectangle, smart dimension, depth drag, face click, circle, cut, undo, redo and reopen")
                let reply=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("Plate.step").path])
                precondition(reply["error"]==nil)
                key("n",45,.command)
            case 26:press("new.ok",s.chooser)
            case 27:press("plane.1")
            case 28:key("l",37)
            case 29:
                precondition(s.sketchDatum == .front && s.sketchTool=="line")
                point(-20,0);point(0,0)
            case 30:
                capture(dir,"07-line")
                key("a",0)
            case 31:
                let view=findSketchInput(root)!
                mouse(view,.mouseMoved,s.sketchCamera.projection.screen(CGPoint(x:10,y:10)))
                var changes=0
                let observer=s.objectWillChange.sink{changes+=1}
                for x in 10...109{
                    mouse(view,.mouseMoved,s.sketchCamera.projection.screen(CGPoint(x:Double(x)/10,y:10)))
                }
                observer.cancel()
                precondition(changes==0 && abs((s.curves.cursor?.x ?? 0)-10.9)<0.001)
                print("PASS 100 pointer samples without document notifications")
                capture(dir,"08-tangent")
                point(10,10)
                precondition(s.draft?.net?.edges.count==2 && s.draft?.net?.edges.last?.center != nil,"A broke line chain")
                guard let graph=s.draft?.net,let edge=graph.edges.last else{preconditionFailure()}
                let arc=graph.curve(edge)
                precondition(arc.center==UV(0,10) && abs(arc.radius-10)<1e-6 && graph.links.contains{$0.kind == .tangent})
                precondition(!s.curves.line.tangent && s.curves.placing==[UV(10,10)])
                point(-20,10);point(-20,0)
            case 32:
                precondition(s.draft?.net?.edges.count==4 && s.curves.placing.isEmpty)
                capture(dir,"09-closed")
                press("left.ok")
            case 33:press("tab.0")
            case 34:press("tool.pad")
            case 35:precondition(s.previewMesh != nil);press("left.ok")
            case 36:
                mass(10*(200+25 * .pi))
                let file=dir.appendingPathComponent("Arc.axis")
                try! s.saveProject(file,project:s.doc)
                let reply=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("Arc.step").path])
                precondition(reply["error"]==nil)
                s.open(file)
            case 37:
                mass(10*(200+25 * .pi))
                precondition(s.doc.features[0].net?.links.contains{$0.kind == .tangent}==true)
                capture(dir,"10-arc-solid")
                print("PASS A creates a tangent quarter circle, resumes line, makes a closed solid and preserves tangent relation")
                key("n",45,.control)
            case 38:press("new.ok",s.chooser)
            case 39:press("plane.2")
            case 40:key("c",8)
            case 41:press("circle.perimeterCircle")
            case 42:
                precondition(s.sketchTool=="perimeterCircle" && s.sketchDatum == .right)
                point(15,9);point(5,19);point(-5,9)
            case 43:
                precondition(s.draft?.sketchOffset==CGPoint(x:5,y:9) && s.draft?.p["d"]==20)
                capture(dir,"11-perimeter")
                try! controls.focusNumber(10)
            case 44:try! controls.enter("12")
            case 45:
                precondition(s.draft?.p["d"]==24 && s.draft?.sketchOffset==CGPoint(x:5,y:9))
                press("left.ok")
            case 46:press("tool.line")
            case 47:
                press("line.midpoint")
            case 48:
                precondition(s.curves.line.midpoint)
                press("line.construction")
            case 49:
                precondition(s.curves.line.construction)
                point(0,-16);point(12,-16)
            case 50:
                guard let g=s.draft?.net,let e=g.edges.first else{preconditionFailure()}
                precondition(e.guide && g.nodes[e.a]==UV(-12,-16) && g.nodes[e.b]==UV(12,-16))
                capture(dir,"12-midpoint")
                press("left.ok")
            case 51:press("tab.0")
            case 52:press("tool.pad")
            case 53:precondition(s.previewMesh != nil);press("left.ok")
            case 54:
                mass(1440 * .pi)
                let file=dir.appendingPathComponent("Circle.axis")
                try! s.saveProject(file,project:s.doc)
                let reply=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent("Circle.step").path])
                precondition(reply["error"]==nil)
                s.open(file)
            case 55:
                mass(1440 * .pi)
                print("PASS three point circle on right plane, radius editor, midpoint construction line ignored by solid")
                key("n",45,.control)
            case 56:press("new.ok",s.chooser)
            case 57:
                w.setContentSize(NSSize(width:940,height:650))
            case 58:press("plane.0")
            case 59:key("ㄠ",37)
            case 60:
                precondition(s.sketchTool=="line")
                press("line.infinite")
            case 61:
                precondition(s.curves.line.infinite)
                point(-8,-10);point(12,-10)
            case 62:
                guard let g=s.draft?.net,let e=g.edges.last else{preconditionFailure()}
                precondition(e.guide && e.infinite==true && g.curve(e).distance(UV(65,-10))<1e-6)
                capture(dir,"13-compact")
                key("",53)
                key("b",11,.control)
                precondition(s.sketching && !s.editingEntity)
                key("l",37)
            case 63:
                point(-20,10);point(0,10)
                let view=findSketchInput(root)!
                for x in [14.0,0.0,8.0]{
                    mouse(view,.mouseMoved,s.sketchCamera.projection.screen(CGPoint(x:x,y:10)))
                }
                precondition(s.curves.line.tangent)
                key("a",0);precondition(!s.curves.line.tangent)
                point(15,10);key("",53)
                key("7",26,.command)
            case 64:
                let v=stage!,o=v.sketchOrigin.node
                precondition(o.parent != nil)
                for a in [UV.zero,UV(19,0),UV(0,19)]{
                    let world=o.convertPosition(SCNVector3(a.x,a.y,0),to:nil)
                    let u=v.projectPoint(world)
                    let expected=s.sketchCamera.projection.screen((a/v.projection.scale).cg)
                    precondition(hypot(u.x-expected.x,v.bounds.height-u.y-expected.y)<0.25)
                }
                capture(dir,"14-view")
                key("8",28,.control)
            case 65:
                precondition(abs(s.sketchCamera.projection.foreshortening-1)<1e-6)
                key("",101);precondition(!s.treeVisible)
                key("",101);precondition(s.treeVisible)
                key("",109);precondition(!s.ribbonVisible)
                key("",109);precondition(s.ribbonVisible)
                key("c",8)
            case 66:
                point(0,0);point(5,0);key("",53)
                capture(dir,"15-shortcuts")
                precondition(s.draft?.p["d"]==10)
                print("PASS narrow window, IME key, infinite construction, automatic tangent toggle, rebuild in sketch, F9/F10 and common origin pose")
            case 67:
                s.cancel()
                s.rebuild(Project(),mode:3,fit:true)
            case 68:
                press("plane.0",twice:true)
            case 69:
                precondition(s.sketching && s.sketchDatum == .top && s.sketchBlank)
                key("S",1,.shift)
            case 70:
                let bar=s.commandStrip!
                precondition(bar.visibleIDs==["circle","smart","line","rect"] && bar.window===w)
                capture(dir,"16-gesture")
                let target=CGPoint(x:bar.bounds.midX,y:bar.bounds.midY-51)
                precondition(root.hitTest(bar.convert(target,to:root.superview))===bar)
                click(bar,target)
            case 71:
                precondition(s.sketchTool=="rect" && s.commandStrip==nil)
                point(-30,-15);point(30,15)
                key("2",19,.option)
            case 72:
                precondition(s.smartDimension && !s.sketchBlank)
                point(0,15)
                precondition(s.dimensionPicks == [.rectEdge(2)])
                mouse(findSketchInput(root)!,.mouseMoved,s.sketchCamera.projection.screen(CGPoint(x:3,y:28)))
            case 73:
                capture(dir,"17-preview")
                key("",53)
                precondition(s.dimensionPicks.isEmpty && s.smartDimension && s.draft?.p["w"]==60)
                point(-30,15);point(30,15);point(3,28)
            case 74:
                capture(dir,"18-modify")
                try! controls.enter("72,5")
            case 75:
                precondition(s.draft?.p["w"]==72.5 && s.draft?.placedDimensions.count==1)
                point(0,15);point(0,-15);point(50,0)
            case 76:try! controls.enter("36")
            case 77:
                precondition(s.draft?.p["w"]==72.5 && s.draft?.p["h"]==36)
                key("",53)
                let v=findSketchInput(root)!
                let p=s.sketchCamera.projection.screen(CGPoint(x:3,y:28))
                click(v,p);click(v,p,2)
            case 78:try! controls.enter("80")
            case 79:
                precondition(s.draft?.p["w"]==80 && s.draft?.placedDimensions.count==2)
                key("z",6,.command);precondition(s.draft?.p["w"]==72.5)
                key("y",16,.command);precondition(s.draft?.p["w"]==80)
                capture(dir,"19-placed")
                s.trigger("pad")
            case 80:
                precondition(s.draft?.kind=="pad");s.apply()
            case 81:
                mass(28800)
                let path=dir.appendingPathComponent("Placement.axis")
                try! s.saveProject(path,project:s.doc)
                s.rebuild(try! Project.readProject(path),mode:3,fit:true)
            case 82:
                mass(28800)
                precondition(s.doc.features[0].placedDimensions.count==2)
                s.selectFeature(s.doc.features[1]);key("8",28,.control)
            case 83:
                precondition(stage!.projection.normal.z>0.999)
                s.clearSelection();s.setPlane(.right,true);key("7",26,.control)
            case 84:
                let v=stage!,r=v.referencePlanes.first{$0.id == .right}!.label
                let p=CGPoint(x:r.midX,y:r.midY)
                click(v,p);click(v,p,2)
            case 85:
                precondition(s.sketching && s.sketchDatum == .right)
                s.cancel();s.clearSelection()
                var config=SketchGestures()
                for n in SketchGestures.counts{
                    config.count=n
                    for i in 0..<n{
                        let p=config.position(i,around:.zero)
                        precondition(config.index(p.x,p.y)==i)
                    }
                }
                config.normalOnly=true;config.count=8;config.save()
                precondition(SketchGestures.current==config)
                press("plane.1",twice:true)
            case 86:
                precondition(!s.hasCommand && s.selectedPlane == .front && stage!.projection.normal.y < -0.999)
                capture(dir,"20-context")
                press("context.sketch")
            case 87:
                precondition(s.sketching && s.sketchDatum == .front)
                key("S",1,.shift)
            case 88:
                precondition(s.commandStrip?.visibleIDs.count==8)
                capture(dir,"21-eight")
                key("",53);precondition(s.sketching && s.commandStrip==nil)
                s.cancel()
                SketchGestures().save()
                s.rebuild(Project(features:[Feature("pad","长槽",["profile":6,"span":24,"d":8,"rotation":37,"depth":10],"","slot")]),mode:3)
            case 89:
                let views=s.kernel.request(["action":"export","keys":["slot"],"format":"drawing"])["views"] as! Drawing
                try! dxf(views[0]).write(to:dir.appendingPathComponent("slot.dxf"),atomically:true,encoding:.utf8)
                try! printViews(views,"Slot",s.visibleSize,dir.appendingPathComponent("slot.pdf"))
                print("PASS double-click planes, gestures, dimensions, undo, rebuild, saved placement and normal view")
                print("PART FLOW PASS");fflush(stdout);exit(0)
            default:preconditionFailure()
            }
            step+=1;run()
        }
    }
    run()
}
#endif
