#if AXIS_TEST
import AppKit
func supportSmoke(_ s:Studio,_ dir:URL,capture:@escaping (URL,String)->Void){
    var step=0
    let bore=Double.pi*16,ring=Double.pi*84*6
    func save(_ name:String){
        s.archive(to:dir.appendingPathComponent(name+".axis"))
        let result=s.kernel.request(["action":"export","format":"step","keys":["plate"],
                                     "file":dir.appendingPathComponent(name+".step").path])
        precondition(result["error"]==nil && s.problem.isEmpty)
    }
    func check(_ depth:Double,drilled:Bool=false){
        let measured=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
        let sketch=s.doc.features[2],boss=s.doc.features[3]
        precondition(s.parts.count==1 && s.doc.fileRevision==18 && sketch.supportID=="plate")
        precondition(sketch.shapeLinks?["supportFace"]?.owner=="plate" && sketch.basis==boss.basis)
        precondition(abs(sketch.basis[2]-depth)<1e-6 && abs(sketch.basis[0])<1e-6)
        precondition(abs(measured-((3200-(drilled ? bore:0))*depth+ring))<1e-4)
    }
    func tick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.40){
            if s.busy{tick();return}
            print("SUPPORT",step,s.parts.count,s.status,s.problem);fflush(stdout)
            precondition(s.problem.isEmpty)
            switch step{
            case 0:
                check(12)
                save("MountPlate")
                capture(dir,"mount-base")
                s.editSketchPlane(s.doc.features[3])
            case 1:
                precondition(s.planeEdit != nil && !s.sketching && s.draft?.kind=="sketch")
                precondition(s.previewMesh?["lines"] != nil)
                capture(dir,"mount-selection")
                s.choosePlane(.right)
                precondition(s.draft?.supportID==nil && s.draft?.planeTitle==ReferencePlane.right.title)
                s.cancelOperation()
                check(12)
                var p=s.doc
                p.features[0].p["depth"]=17
                p.features[1].skip=false
                s.rebuild(p)
            case 2:
                check(17,drilled:true)
                precondition(s.doc.features[2].p["supportFace"] != 5)
                capture(dir,"mount-raised")
                save("MountRaised")
                s.historyStep(false)
            case 3:
                check(12)
                s.historyStep(true)
            case 4:
                check(17,drilled:true)
                s.dirty=false
                s.open(dir.appendingPathComponent("MountRaised.axis"))
            case 5:
                check(17,drilled:true)
                print("PASS face-mounted ring tracks a moved plane, separate bore and face renumbering through undo, redo and reopen")
                s.dirty=false
                var part=Project.guideBush()
                part.features[0].p["depth"]=24
                part.features[2].p["supportFace"]=nil;part.features[2].supportID=nil
                part.features[2].basis=[]
                part.features[3].p["merge"]=0
                try! part.switchConfig("加厚",create:true)
                part.features[0].p["depth"]=30
                part.features[1].skip=false
                try! part.switchConfig("默认")
                s.rebuild(part,mode:3,fit:true)
            case 6:
                s.editSketchPlane(s.doc.features[2])
                s.planeEdit?.scope = .specified
                s.planeEdit?.names=["默认","加厚"]
                s.choosePlane(.front)
            case 7:
                let view=s.orbit!,win=view.window!
                let p=view.projection.project(SIMD3(19,-9,24))
                precondition(view.hit(p)?.id=="plate")
                for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
                    let event=NSEvent.mouseEvent(with:type,location:view.convert(p,to:nil),modifierFlags:[],timestamp:1,
                         windowNumber:win.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!
                    win.sendEvent(event)
                }
                precondition(s.draft?.supportID=="plate" && abs(s.draft!.basis[2]-24)<1e-6)
            case 8:
                capture(dir,"mount-config")
                s.confirmOperation()
            case 9:
                precondition(s.planeEdit==nil && s.doc.features[2].supportID=="plate")
                let second=s.doc.configurations!["加厚"]!.features
                precondition(second[2].basis==second[3].basis && second[2].basis[2]==30 && second[2].p["supportFace"] != 5)
                s.configure("加厚")
            case 10:
                precondition(s.doc.features[3].basis[2]==30)
                s.editSketchPlane(s.doc.features[2])
                s.choosePlane(.right)
                s.planeEdit?.scope = .specified;s.planeEdit?.names=["默认"]
                s.confirmOperation()
            case 11:
                precondition(s.doc.features[2].supportID=="plate" && s.doc.features[2].basis[2]==30)
                precondition(s.doc.configurations!["默认"]!.features[2].planeTitle==ReferencePlane.right.title)
                s.historyStep(false)
            case 12:
                precondition(s.doc.configurations!["默认"]!.features[2].supportID=="plate")
                s.editSketchPlane(s.doc.features[2])
                s.choosePlane(.top)
                s.planeEdit?.scope = .all
                s.confirmOperation()
            case 13:
                precondition(s.doc.features[2].supportID==nil && s.doc.configurations!["默认"]!.features[2].supportID==nil)
                print("PASS replace sketch plane by window pick, all and selected configurations, cancel and undo")
                var f=Feature("sketch","轮廓",["axis":1,"x":9,"z":4])
                f.contours=[SketchContour(Feature("sketch","孔",["axis":1,"x":2,"z":3]))]
                f.useDatum(.right)
                precondition(f.p["y"]==9 && f.p["z"]==4 && f.contours![0].p["y"]==2 && f.contours![0].p["z"]==3)
                let reference=Feature("reference","基准面1",["distance":32],"","datum")
                let blank=Feature("pad","底座",["w":80,"h":40,"depth":12],"","plate")
                s.rebuild(Project(features:[blank,reference]),mode:3,fit:true)
            case 14:
                s.select(Pick(id:"plate",face:5,point:[0,0,12]))
                s.trigger("hole")
                precondition(s.draft?.supportID=="plate" && s.draft?.p["supportFace"]==5)
                s.cancel()
                s.select(Pick(id:"plate",face:5,point:[0,0,12]))
                s.trigger("sketch")
                precondition(s.sketching && s.draft?.supportID=="plate")
                s.sketchBlank=false
                s.draft?.p["profile"]=1;s.draft?.p["d"]=12
                s.finishSketch()
            case 15:
                precondition(s.doc.features.last?.shapeLinks?["supportFace"] != nil)
                s.editSketchPlane(s.doc.features.last!)
                s.selectFeature(s.doc.features[1])
                precondition(s.draft?.planeID=="datum")
                s.confirmOperation()
            case 16:
                precondition(s.doc.features[2].supportID==nil && s.doc.features[2].basis[2]==32)
                var p=s.doc;p.features[1].p["distance"]=46
                s.rebuild(p)
            case 17:
                precondition(s.doc.features[2].basis[2]==46)
                var invalid=s.doc
                try! invalid.switchConfig("无草图",create:true)
                invalid.features.removeLast()
                try! invalid.switchConfig("默认")
                let copy=invalid
                do{
                    _=try invalid.applyingPlane(invalid.features.last!,to:["默认","无草图"],in:s.temp)
                    preconditionFailure("Configuration missing the source must fail")
                }catch{precondition(invalid==copy)}
                print("PASS automatic hole and sketch references, reference plane offsets, loop coordinates, failed configuration isolation")
                print("SMOKE PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(42)
            }
            step+=1;tick()
        }
    }
    s.dirty=false;s.openSample(22);tick()
}
#endif
