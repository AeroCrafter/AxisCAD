#if AXIS_TEST
import AppKit
import simd

func planeRegionSmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    var step=0,settling=0
    var starting:SketchViewpoint?
    var moved=false
    let saved=dir.appendingPathComponent("内框.axis")
    func checkMass(_ expected:Double){
        let volume=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as? Double ?? 0
        print("VOLUME",volume,"expected",expected);fflush(stdout)
        precondition(abs(volume-expected)<1e-5)
    }
    func run(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.43){
            guard !s.busy else{run();return}
            guard let window=s.ownerWindow ?? NSApp.mainWindow,let root=window.contentView,let stage=s.orbit else{preconditionFailure("Missing canvas")}
            root.layoutSubtreeIfNeeded()
            // A Retina snapshot blocks the main thread. Let the next display
            // tick run before testing final pose or dispatching a mouse event.
            if stage.motionTimer != nil{
                settling+=1;precondition(settling<5,"View did not settle")
                run();return
            }
            settling=0
            print("PLANE REGION",step,s.status,s.problem,s.regionProblem);fflush(stdout)
            precondition(s.problem.isEmpty && s.regionProblem.isEmpty)
            func click(_ v:NSView,_ point:CGPoint,_ flags:NSEvent.ModifierFlags=[]){
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                    let e=NSEvent.mouseEvent(with:type,location:v.convert(point,to:nil),modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                    window.sendEvent(e)
                }
            }
            func key(_ title:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[]){
                let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:title,charactersIgnoringModifiers:title,isARepeat:false,keyCode:code)!
                precondition(s.handleKey(e,window:window))
            }
            func draw(_ x:Double,_ y:Double,_ flags:NSEvent.ModifierFlags=[]){
                click(findSketchInput(root)!,s.sketchCamera.projection.screen(CGPoint(x:x,y:y)),flags)
            }
            func normal(_ plane:ReferencePlane){
                precondition(stage.motionTimer==nil)
                precondition(s.sketchDatum==plane && stage.referencePlanes.map(\.id)==[plane])
                let frame=stage.referencePlanes[0]
                let center=stage.projection.project(.zero)
                precondition(abs(center.x-stage.bounds.midX)<0.001 && abs(center.y-stage.bounds.midY)<0.001)
                precondition(simd_dot(stage.projection.normal,plane.normal)>0.999999)
                precondition(frame.corners.allSatisfy{stage.bounds.contains($0)})
                precondition(stage.planeAt(CGPoint(x:frame.label.midX,y:frame.label.midY))==nil)
            }
            switch step{
            case 0:
                s.name="零件1"
                s.choosePlane(.top);s.trigger("sketch")
                DispatchQueue.main.asyncAfter(deadline:.now()+0.13){
                    if stage.motionTimer != nil{
                        moved=stage.projection.normal.z>0.55 && stage.projection.normal.z<0.999999
                        capture(dir,"01-turn")
                    }
                }
            case 1:
                normal(.top)
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && UserDefaults.standard.object(forKey:"AxisViewAnimation") as? Bool != false{precondition(moved)}
                capture(dir,"02-top")
                let menu=s.sketchContextMenu()
                precondition(menu.items[0].title=="隐藏上视基准面")
                menu.performActionForItem(at:0)
                precondition(stage.referencePlanes.isEmpty && s.sketching)
                s.setSupportVisible(true)
                key("q",12);precondition(stage.referencePlanes.count==3)
                key("",53);precondition(s.sketching && stage.referencePlanes.count==1)
                s.setPrimaryPlanes(true);s.setPlane(.front,false)
                precondition(Set(stage.referencePlanes.map(\.id))==[.right,.top])
                s.setAllPlanes(false);s.setPlane(.top,true)
                s.trigger("rect")
                print("PASS preselected top, animated normal, active plane, single and group visibility, Q and Esc")
            case 2:
                draw(-40,-20);draw(40,20)
                precondition(s.draft?.p["w"]==80 && s.draft?.p["h"]==40)
                s.draft?.p["rectGuides"]=2
            case 3:
                precondition(s.draft?.rectangleLines.count==2)
                capture(dir,"03-rectangle")
                draw(-20,-10);draw(20,10)
                precondition(s.draft?.contours?.count==1)
                key("\r",36)
                precondition(!s.editingEntity && s.sketching)
                s.trigger("pad")
            case 4:
                precondition(s.nestedPair && s.canPickRegion && s.previewMesh != nil)
                precondition(Set(s.regions.map(\.area).map{Int($0.rounded())})==[2400,800])
                capture(dir,"04-frame")
                click(stage,stage.projection.project(SIMD3(8,0,0)))
                precondition(s.draft?.selectedRegions==[s.regions.first{$0.parent>=0}!.id])
            case 5:
                precondition(s.previewMesh != nil)
                capture(dir,"05-inside")
                s.apply()
            case 6:
                checkMass(8000)
                precondition(s.doc.features.count==2 && s.doc.fileRevision==21)
                try! s.saveProject(saved,project:s.doc)
                let copy=try! Project.readProject(saved)
                precondition(copy.revision==21 && copy.features.last?.selectedRegions?.first?.hasPrefix("#")==false)
                s.rebuild(copy,mode:3,fit:true)
            case 7:
                checkMass(8000);s.edit(s.doc.features[1])
            case 8:
                let rim=stage.projection.project(SIMD3(30,0,0))
                print("REOPEN",stage.bounds,rim,stage.regionAt(rim) as Any,s.regions.count,s.draft?.selectedRegions as Any);fflush(stdout)
                precondition(stage.bounds.contains(rim) && stage.regionAt(rim) != nil)
                click(stage,rim,.command)
                precondition(s.draft?.selectedRegions?.count==2)
            case 9:
                capture(dir,"06-both");s.apply()
            case 10:
                checkMass(32000);s.edit(s.doc.features[1])
            case 11:
                click(stage,stage.projection.project(SIMD3(30,0,0)))
                precondition(s.draft?.selectedRegions==[s.regions.first{$0.parent<0}!.id])
                s.apply()
            case 12:
                checkMass(24000)
                var project=s.doc
                var loop=project.features[0]
                let old=SketchContour(loop),sibling=loop.contours![0]
                loop.p=sibling.p;loop.detail=sibling.detail;loop.contours=[old]
                project.features[0]=loop
                s.rebuild(project)
            case 13:
                checkMass(24000)
                print("PASS region click, modifier add, disk round-trip and reordered source contours")
                let outer=Feature("sketch","草图1",["w":100,"h":60],"","outer")
                let inner=Feature("sketch","草图2",["profile":1,"d":20],"","inner")
                s.rebuild(Project(features:[outer,inner]),mode:3,fit:true)
            case 14:
                s.selectFeature(s.doc.features[0]);s.trigger("pad")
                s.toggleSketchSource("inner")
                precondition(s.nestedPair)
                s.pickRegion(s.regions.firstIndex{$0.parent>=0}!,adding:false)
            case 15:
                capture(dir,"07-two-sketches");s.apply()
            case 16:
                checkMass(1000 * .pi)
                precondition(s.doc.absorbed==["outer","inner"])
                var resized=s.doc;resized.features[1].p["d"]=24
                s.rebuild(resized)
            case 17:
                checkMass(1440 * .pi)
                print("PASS separately linked coplanar sketches and upstream diameter edit")
                s.rebuild(Project(),mode:3,fit:true)
            case 18:
                s.choosePlane(.right);s.trigger("corner3")
            case 19:
                normal(.right);draw(-10,-15);draw(14,3);draw(8,11)
                precondition(s.draft?.points.count==4 && s.draft?.relations?.count==3)
                s.trigger("pad");s.apply()
            case 20:
                checkMass(3000)
                s.rebuild(Project(),mode:3,fit:true)
            case 21:
                starting=SketchViewpoint(stage);s.choosePlane(.front);s.trigger("center3")
            case 22:
                normal(.front);draw(0,0);draw(12,9);draw(8,18,.shift)
                precondition(s.draft?.points.count==4 && s.draft?.rectangleLines.count==2)
                let pts=s.draft!.points.map{UV($0[0],$0[1])}
                precondition(abs((pts[0]-pts[1]).mag-30)<1e-6 && abs((pts[1]-pts[2]).mag-30)<1e-6)
                capture(dir,"08-angled");s.cancel()
            case 23:
                precondition(abs(starting!.eye-stage.eye)<0.0001 && abs(starting!.span-stage.cameraNode.camera!.orthographicScale)<0.0001)
                s.choosePlane(.top);s.trigger("parallelogram")
            case 24:
                draw(-20,-10);draw(10,-10);draw(20,10)
                precondition(s.draft?.points.count==4 && s.draft?.relations?.count==2)
                s.trigger("pad");s.apply()
            case 25:
                checkMass(6000);s.rebuild(Project(),mode:3,fit:true)
            case 26:
                s.choosePlane(.top);s.trigger("rect")
            case 27:
                draw(0,0);draw(22,13,.shift)
                precondition(s.draft?.p["w"]==22 && s.draft?.p["h"]==22)
                s.confirmOperation();s.finishSketch()
            case 28:
                precondition(!s.sketching && simd_dot(stage.projection.normal,ReferencePlane.top.normal)>0.99999)
                s.editSketch(s.doc.features[0])
            case 29:
                normal(.top)
                key("7",26,.control)
            case 30:
                precondition(s.sketchCamera.projection.foreshortening<0.9);key("8",28,.command)
            case 31:
                normal(.top)
                print("PASS five rectangle tools, Shift square, three datums, keep, cancel, re-edit, Ctrl+7 and Command+8")
                print("PLANE REGION PASS");fflush(stdout);exit(0)
            default:preconditionFailure()
            }
            step+=1;run()
        }
    }
    s.rebuild(Project(),mode:3,fit:true){run()}
}
#endif
