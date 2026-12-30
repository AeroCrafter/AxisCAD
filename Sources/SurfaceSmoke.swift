#if AXIS_TEST
import AppKit
func surfaceSmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    let demo=Project.sealedCase()
    let first=Project(features:[demo.features[0]])
    var phase=0
    func inspect(_ v:Double){
        let actual=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as! Double
        precondition(abs(actual-v)<1e-4,"expected "+String(v)+" actual "+String(actual))
    }
    func save(_ name:String){
        let url=dir.appendingPathComponent(name+".axis")
        s.archive(to:url)
        let result=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent(name+".step").path])
        precondition(result["error"]==nil && s.problem.isEmpty)
        let reopened=try! Project.readProject(url)
        precondition(reopened.revision==27 && reopened.features.last?.surfaceSpec==s.doc.features.last?.surfaceSpec)
    }
    func ready(){
        precondition(s.edgeError==nil && s.previewMesh?["verts"] != nil,s.edgeError ?? "surface preview missing")
    }
    func tick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.47){
            if s.busy{tick();return}
            print("SKIN",phase,s.status,s.problem,s.surfaceStats,s.edgeError ?? "");fflush(stdout)
            if phase != 12{precondition(s.problem.isEmpty)}
            switch phase{
            case 0:
                s.tab=1;s.name="曲面修补板"
                s.select(Pick(id:"block",face:5,point:[0,0,10]));s.trigger("heal");s.draft?.surfaceSpec?.method="remove"
            case 1:
                ready();inspect(32000)
                precondition(s.surfaceStats.contains("4 条开口边"))
                capture(dir,"sheet-remove");s.apply()
            case 2:
                precondition(s.parts.count==1 && s.parts[0].sheetBody && s.doc.features[1].shapeLinks?.count==1)
                capture(dir,"sheet-open")
                save("Open")
                s.trigger("planar");s.surfacePreview(true)
            case 3:
                ready();capture(dir,"sheet-cap");s.apply()
            case 4:
                precondition(s.parts.count==2 && s.parts.allSatisfy(\.sheetBody))
                s.trigger("knit")
                for piece in s.parts{s.select(Pick(id:piece.id))}
                precondition(s.draft?.surfaceSpec?.bodies.count==2)
                s.draft?.surfaceSpec?.solid=true;s.surfacePreview(true)
            case 5:
                ready();precondition(s.surfaceStats.contains("0 条开口边"))
                capture(dir,"sheet-knit");s.apply()
            case 6:
                inspect(32000);save("Sealed");capture(dir,"sheet-solid")
                var next=s.doc;next.features[0].p["w"]=96;next.features[0].p["depth"]=14
                s.rebuild(next)
            case 7:
                inspect(53760);save("Changed");s.historyStep(false)
            case 8:
                inspect(32000);s.historyStep(true)
            case 9:
                inspect(53760)
                let saved=try! Project.readProject(dir.appendingPathComponent("Sealed.axis"))
                s.rebuild(saved,mode:3,fit:true)
            case 10:
                inspect(32000);s.edit(s.doc.features.last!)
                s.draft?.surfaceSpec?.solid=false
            case 11:
                ready();s.cancel();inspect(32000)
                print("PASS delete, planar cap, knit to solid, tracked rebuild, undo redo, reopen and cancel")
                var invalid=s.doc;invalid.features[2].skip=true;s.rebuild(invalid)
            case 12:
                precondition(!s.problem.isEmpty);inspect(32000);s.show("保留原模型")
                s.rebuild(first,mode:3,fit:true)
            case 13:
                s.select(Pick(id:"block",face:5,point:[0,0,10]));s.trigger("offsetSurface")
                s.draft?.p["t"]=5
            case 14:
                ready();s.apply()
            case 15:
                precondition(s.parts.count==2)
                s.select(Pick(id:s.parts.first{$0.sheetBody}!.id));s.trigger("thicken")
                s.draft?.surfaceSpec?.both=true;s.draft?.p["thickness"]=1.5
            case 16:
                ready();capture(dir,"sheet-both");s.apply()
            case 17:
                inspect(41600);save("Double")
                print("PASS offset and thicken both sides, missed lid rollback")
                let profile=Feature("sketch","矩形",["w":20,"h":10,"z":5],"","outline")
                s.rebuild(Project(features:[demo.features[0],profile]),mode:3,fit:true)
            case 18:
                s.selectFeature(s.doc.features[1]);s.trigger("planar")
                precondition(s.draft?.sketchID=="outline");s.apply()
            case 19:
                s.trigger("thickCut");s.draft?.surfaceSpec?.both=true
                s.draft?.p["thickness"]=1.5;s.apply()
            case 20:
                inspect(31400);save("Void")
                var drilled=first
                var pair=Feature("hole","两孔",["positions":1,"through":1,"d":6],"block","pair")
                pair.points=[[-20,0],[20,0]];drilled.features.append(pair)
                s.rebuild(drilled,mode:3,fit:true)
            case 21:
                s.tab=1;s.trigger("heal")
                for i in 0..<8{
                    let info=s.kernel.request(["action":"info","id":"block","face":i,"point":[0,0,0]])
                    if info["diameter"] != nil{s.select(Pick(id:"block",face:i))}
                }
                precondition(s.draft?.surfaceSpec?.items.count==2)
                s.draft?.surfaceSpec?.method="fill";s.surfacePreview(true)
            case 22:
                ready();s.apply()
            case 23:
                inspect(32000);save("Repaired")
                print("PASS sketch-linked planar surface, two-sided internal cavity and two deleted hole walls")
                print("SKIN PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(92)
            }
            phase+=1;tick()
        }
    }
    s.rebuild(first,mode:3,fit:true);tick()
}
#endif
