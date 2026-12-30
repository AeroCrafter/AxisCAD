#if AXIS_TEST
import AppKit
import SceneKit
import PDFKit
func partToolsSmoke(_ s:Studio,_ folder:URL,capture:@escaping(URL,String)->Void){
    var n=0
    let stock=Feature("pad","Boss-Extrude1",["axis":1,"w":80,"h":40,"depth":10],"","stock")
    func solid(_ part:Feature)->Double{
        var doc=Project(features:[part])
        let engine=AxisKernel(),request=try! doc.buildRequest(in:s.temp)
        let result=engine.request(request)
        precondition(result["error"]==nil,String(describing:result["error"]))
        return engine.request(["action":"mass","keys":[part.id]])["volume"] as! Double
    }
    func checkMembers(){
        var size=MemberSizes()
        let areas=[244.0,76*Double.pi,126,202,202,1000]
        for i in areas.indices{
            size.type=i
            let v=solid(try! size.build())
            precondition(abs(v-180*areas[i])<0.0001,"profile "+String(i)+" area "+fmt(v/180))
        }
        size.type=0;size.wall=13;precondition((try? size.build())==nil)
        print("PASS six structural cross sections, measured volumes and invalid tube wall rejection")
    }
    func exercise(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
            if s.busy{exercise();return}
            print("PARTUI",n,s.status,s.problem);fflush(stdout)
            precondition(s.problem.isEmpty)
            switch n{
            case 0:
                precondition(partPages.map{tabs[$0]}==["特征","草图","曲面","钣金","焊件","网格建模","标注","评估","MBD Dimensions","SOLIDWORKS 插件","MBD"])
                s.name="01-Plate-80x40x10-SW24"
                s.tab=6;s.manager=0
            case 1:
                let viewport=s.orbit!
                let scene=viewport.projection
                let a=scene.project(SIMD3(-40,0,20))
                let b=scene.project(SIMD3(40,-10,-20))
                let ratio=abs(a.y-b.y)/viewport.bounds.height
                print("VIEW",viewport.bounds.size,scene.scale,"plate-height",ratio,viewport.eye,viewport.lift);fflush(stdout)
                precondition(ratio>0.70 && ratio<0.93,"Plate should fit with a modest margin")
                capture(folder,"plate-sketch")
                s.tab=7
            case 2:
                capture(folder,"plate-weld")
                s.tab=8;s.trigger("meshLines")
            case 3:
                let measure=FacetReport(s.parts)
                precondition(measure.count==12 && measure.degenerate==0 && abs(measure.totalArea-8800)<1e-4)
                let mesh=s.orbit!.partNodes["stock"]!.childNode(withName:"AxisCAD.Facets",recursively:false)
                precondition(mesh?.categoryBitMask != 0 && mesh?.geometry?.firstMaterial?.fillMode == .lines)
                capture(folder,"plate-mesh")
                s.trigger("meshLines");s.tab=10;s.trigger("boxDims")
            case 4:
                precondition(s.doc.marks?.count==3)
                s.tab=9;s.addMarks(["note3D"],caption:"加工基准 A")
            case 5:
                s.tab=12;s.trigger("capture3D")
            case 6:
                precondition(s.doc.views3D?.count==1 && s.doc.marks?.count==4)
                capture(folder,"plate-marked")
                let pdf=folder.appendingPathComponent("Plate.pdf")
                s.auditDestination=pdf;s.trigger("viewPDF");s.auditDestination=nil
                precondition(PDFDocument(url:pdf)?.pageCount==1)
                let file=folder.appendingPathComponent("Plate.axis")
                s.archive(to:file)
                let reopened=try! Project.readProject(file)
                precondition(reopened.marks==s.doc.marks && reopened.views3D==s.doc.views3D && reopened.revision==19)
                var p=reopened;p.features[0].p["w"]=95;s.rebuild(p)
            case 7:
                precondition(s.doc.marks?.first?.label(in:s.parts[0])=="95")
                s.presentPartView(s.doc.views3D![0])
                s.editMark(s.doc.marks![0].id,delete:true)
            case 8:
                precondition(s.doc.marks?.count==3)
                s.historyStep(false)
            case 9:
                precondition(s.doc.marks?.count==4)
                print("PASS part tabs, mesh area, saved view, 3D annotations, projected PDF, undo and dimension updates")
                s.rebuild(Project(),mode:3)
            case 10:
                s.choosePlane(.top);s.trigger("sketch")
                s.draft?.p["profile"]=1;s.draft?.p["d"]=10;s.draft?.p["x"] = -25;s.sketchBlank=false
                s.trigger("linearSketch")
                precondition(s.draft?.net?.edges.count==3)
                s.transformEdit?.rows=2;s.previewTransform()
            case 11:
                capture(folder,"sketch-array")
                s.confirmOperation();precondition(s.draft?.net?.edges.count==6)
                s.historyStep(false);precondition(s.draft?.net==nil)
                s.historyStep(true);precondition(s.draft?.net?.edges.count==6)
                s.trigger("moveSketch");s.cancelOperation()
                precondition(s.draft?.net?.edges.count==6)
                s.finishSketch("pad");s.draft?.p["depth"]=8;s.apply()
            case 12:
                let result=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
                precondition(abs((result["volume"] as? Double ?? 0)-1200*Double.pi)<1e-4)
                capture(folder,"array-solid")
                let file=folder.appendingPathComponent("Pattern.step")
                let result2=s.kernel.request(["action":"export","keys":s.parts.map(\.id),"file":file.path,"format":"step"])
                precondition(result2["error"]==nil)
                s.archive(to:folder.appendingPathComponent("Pattern.axis"))
                print("PASS two-row sketch pattern, cancel, undo, redo and six extruded cylinders")
                s.rebuild(Project(),mode:3)
            case 13:
                s.choosePlane(.top);s.trigger("sketch")
                let outline=try! SketchOutlines.text("O",at:.zero,height:16)
                s.appendText(outline)
                precondition(s.draft?.net?.edges.contains(where:{$0.source?.kind==9})==true)
                s.finishSketch("pad");s.draft?.p["depth"]=3;s.apply()
            case 14:
                precondition(s.doc.fileRevision==19 && s.parts.count==1)
                let v=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as! Double
                precondition(v>20 && v<700)
                s.orient(0)
            case 15:
                capture(folder,"letter")
                s.archive(to:folder.appendingPathComponent("Letter.axis"))
                let result=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":folder.appendingPathComponent("Letter.step").path])
                precondition(result["error"]==nil)
                s.rebuild(Project(features:[Feature("pad","板",["w":80,"h":40,"depth":10],"","plate")]),mode:3,fit:true)
            case 16:
                s.select(Pick(id:"plate",face:5,point:[0,0,10]));s.trigger("sketch")
                s.placePin(UV(-18,0));s.placePin(UV(18,0))
                precondition(s.draft?.sketchPins?.count==2)
                s.finishSketch()
            case 17:
                let sketch=s.doc.features.last!
                precondition(sketch.sketchPins?.count==2 && sketch.profileIndex==9)
                s.selectFeature(sketch);s.trigger("hole")
                precondition(s.draft?.points==[[-18,0],[18,0]])
                s.draft?.p["d"]=6;s.apply()
            case 18:
                precondition(s.parts.count==1)
                let volume=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
                precondition(abs(volume-(32000-180*Double.pi))<1e-4)
                s.archive(to:folder.appendingPathComponent("Pins.axis"))
                let result=s.kernel.request(["action":"export","format":"step","keys":["plate"],"file":folder.appendingPathComponent("Pins.step").path])
                precondition(result["error"]==nil)
                capture(folder,"pins")
                print("PASS analytic glyph outlines, exact extrusion and two zero-dimensional point references to hole placement")
                print("PART TOOLS PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(49)
            }
            n+=1;exercise()
        }
    }
    checkMembers()
    s.rebuild(Project(features:[stock]),mode:3,fit:true);exercise()
}
#endif
