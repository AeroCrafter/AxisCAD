#if AXIS_TEST
import AppKit

func mirrorSmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    var stage=0
    var raw=Project.mirrorPlate()
    raw.features.removeLast()
    let board=raw
    let blank=Feature("pad","四分之一",["x":20,"y":10,"w":40,"h":20,"depth":6],"","plate")
    let right=MirrorPlane(axis:2),front=MirrorPlane(axis:1)
    let value=Double.pi*8
    var cap = -1,hole = -1
    func volume()->Double{
        s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as! Double
    }
    func check(_ expected:Double,_ count:Int=1){
        precondition(abs(volume()-expected)<1e-4 && s.parts.count==count,String(volume())+" vs "+String(expected))
    }
    func save(_ name:String){
        let file=dir.appendingPathComponent(name+".axis")
        s.archive(to:file)
        let r=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),
                                "file":dir.appendingPathComponent(name+".step").path])
        precondition(r["error"]==nil && s.problem.isEmpty)
        let read=try! Project.readProject(file)
        precondition(read.revision==24 && read.features.last?.mirrorSpec==s.doc.features.last?.mirrorSpec)
    }
    func ready(){
        precondition(s.previewMesh?["verts"] != nil && s.edgeError==nil,s.edgeError ?? "preview missing")
    }
    func inspect(){
        for i in (s.parts[0].surf["ends"] as! [Int]).indices{
            let r=s.kernel.request(["action":"info","id":"plate","point":[0,0,8],"face":i])
            if let d=r["diameter"] as? Double,abs(d-8)<1e-6{hole=i}
            if let b=r["basis"] as? [Double],abs(b[2]-8)<1e-5{cap=i}
        }
        precondition(cap>=0 && hole>=0)
    }
    func clickCap(){
        let view=s.orbit!,win=view.window!
        let p=view.projection.project(SIMD3(8,3,8))
        precondition(view.hit(p)?.face==cap)
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
            let event=NSEvent.mouseEvent(with:type,location:view.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                 windowNumber:win.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!
            win.sendEvent(event)
        }
    }
    func tick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4){
            if s.busy{tick();return}
            print("MIRROR",stage,s.status,s.problem,s.edgeError ?? "");fflush(stdout)
            if stage != 7{precondition(s.problem.isEmpty)}
            switch stage{
            case 0:
                s.name="双向镜向安装板"
                s.selectFeature(s.doc.features[1]);s.trigger("mirror")
                precondition(s.draft?.mirrorSpec?.features==["bore"])
                s.choosePlane(.right)
            case 1:
                ready();check(32000-25*value)
                s.draft?.mirrorSpec?.planes.append(front)
                s.draft?.mirrorSpec?.geometry=true
            case 2:
                ready()
                precondition((s.previewMesh?["newFaces"] as? [Int])?.count==3)
                capture(dir,"mirror-preview");s.apply()
            case 3:
                check(32000-73*value)
                save("FourHoles");capture(dir,"four-holes")
                var changed=s.doc
                changed.features[1].p["d"]=10;changed.features[1].p["x"] = -27
                changed.features.insert(Feature("reference","辅助面",["axis":2,"distance":1],"","ref"),at:1)
                s.rebuild(changed)
            case 4:
                check(32000-109*value)
                save("ChangedHoles")
                s.edit(s.doc.features.last!);s.draft?.mirrorSpec?.seedOnly=true
                s.draft?.mirrorSpec?.geometry=false;s.apply()
            case 5:
                check(32000-84*value)
                save("SeedOnly")
                s.historyStep(false)
            case 6:
                check(32000-109*value)
                var suppressed=s.doc
                suppressed.features[2].skip=true
                s.rebuild(suppressed)
            case 7:
                precondition(!s.problem.isEmpty)
                check(32000-109*value)
                s.show("原镜向已保留")
                print("PASS two-plane seed, four mirrored positions, upstream changes, reordered history, undo and suppressed-source rollback")
                s.rebuild(board,mode:3,fit:true)
            case 8:
                inspect()
                s.trigger("mirror");s.choosePlane(.right);s.changeMirrorGroup(.faces)
                s.select(Pick(id:"plate",face:hole))
                precondition(s.draft?.mirrorSpec?.faces.first?.face==hole)
                s.setMirrorPreview(true)
            case 9:
                ready();s.apply()
            case 10:
                check(32000-41*value)
                precondition(s.doc.features.last?.shapeLinks?.count==1)
                save("FaceBore")
                s.rebuild(board,mode:3,fit:true)
            case 11:
                inspect();s.trigger("mirror");s.beginMirrorPick(.plane(0))
            case 12:
                clickCap()
                precondition(s.draft?.mirrorSpec?.planes.first?.face==cap)
                s.draft?.mirrorSpec?.merge=true
            case 13:
                ready();s.apply()
            case 14:
                check(2*(32000-25*value))
                save("Touching")
                precondition(s.doc.features.last?.shapeLinks?.count==1)
                var updated=s.doc;updated.features[0].p["depth"]=11;s.rebuild(updated)
            case 15:
                check(2*(44000-275*Double.pi))
                save("Taller")
                print("PASS face-only reflection, mouse-picked mirror face, merge, plane identity and depth change")
                var color=Feature("paint","蓝色",[:],"plate","paint")
                color.finish=Finish.library[5];color.color=Finish.library[5].color
                s.rebuild(Project(features:[blank,color]),mode:3,fit:true)
            case 16:
                s.trigger("mirror");s.selectMirrorPlane(right,at:0)
                s.draft?.mirrorSpec?.planes.append(front);s.apply()
            case 17:
                check(19200,4)
                let original=s.look(s.parts.first{$0.id=="plate"}!)
                precondition(s.parts.allSatisfy{s.look($0)==original})
                save("FourBodies");capture(dir,"four-bodies")
                s.edit(s.doc.features.last!)
                s.draft?.mirrorSpec?.merge=true;s.apply()
            case 18:
                check(19200)
                save("Joined")
                let datum=Feature("reference","基准面1",["axis":2,"distance":4],"","datum")
                s.rebuild(Project(features:[blank,datum]),mode:3,fit:true)
            case 19:
                s.selectFeature(s.doc.features[1]);s.trigger("mirror")
                precondition(s.draft?.mirrorSpec?.planes.first?.datum=="datum")
                s.draft?.p["mirrorOffset"] = -9;s.apply()
            case 20:
                check(9600,2)
                var list=s.doc
                list.features[1].p["distance"]=2
                s.rebuild(list)
            case 21:
                check(9600,2)
                let result=s.parts.first{$0.id != "plate"}!
                precondition(abs(result.lo[0]+54)<1e-5)
                save("Datum")
                s.rebuild(try! Project.readProject(dir.appendingPathComponent("FourHoles.axis")),mode:3,fit:true)
            case 22:
                check(32000-73*value)
                print("PASS reflected body appearance, merged quadrants, changed datum and save/reopen")
                print("MIRROR PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(72)
            }
            stage+=1;tick()
        }
    }
    s.rebuild(board,mode:3,fit:true);tick()
}
#endif
