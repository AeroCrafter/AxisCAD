#if AXIS_TEST
import AppKit

func shellSmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    var stage=0,top = -1,bottom = -1,right = -1
    let body=Feature("pad","外壳毛坯",["w":80,"h":40,"depth":12],"","plate")
    func volume()->Double{
        s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
    }
    func check(_ expected:Double) {
        precondition(s.parts.count==1 && abs(volume()-expected)<1e-4,"V "+String(volume())+" expected "+String(expected))
    }
    func save(_ name:String){
        s.archive(to:dir.appendingPathComponent(name+".axis"))
        let r=s.kernel.request(["action":"export","format":"step","keys":["plate"],"file":dir.appendingPathComponent(name+".step").path])
        precondition(s.problem.isEmpty && r["error"]==nil)
        let doc=try! Project.readProject(dir.appendingPathComponent(name+".axis"))
        precondition(doc.revision==23 && doc.features.last?.shellFaces==s.doc.features.last?.shellFaces)
    }
    func click(_ index:Int){
        let view=s.orbit!,win=view.window!
        var location:CGPoint?=nil
        for y in stride(from:50.0,to:view.bounds.height-20,by:9.0){
            for x in stride(from:20.0,to:view.bounds.width-20,by:9.0){
                let p=CGPoint(x:x,y:y)
                if view.hit(p)?.face==index && view.hit(CGPoint(x:x+4,y:y+4))?.face==index{
                    location=p;break
                }
            }
            if location != nil{break}
        }
        guard let location else{preconditionFailure("no face "+String(index))}
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
            let e=NSEvent.mouseEvent(with:type,location:view.convert(location,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            win.sendEvent(e)
        }
    }
    func tick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
            if s.busy{tick();return}
            print("SHELL",stage,s.status,s.problem,s.edgeError ?? "");fflush(stdout)
            if stage != 13{precondition(s.problem.isEmpty)}
            switch stage{
            case 0:
                s.name="多厚度壳体"
                for i in (s.parts[0].surf["ends"] as! [Int]).indices{
                    let q=s.kernel.request(["action":"info","id":"plate","point":[0,0,12],"face":i])
                    let b=q["basis"] as! [Double]
                    if abs(b[2]-12)<1e-6{top=i}
                    if abs(b[2])<1e-6{bottom=i}
                    if abs(b[0]-40)<1e-6{right=i}
                }
                precondition(top>=0 && bottom>=0 && right>=0)
                s.clearSelection();s.trigger("shell");s.draft?.p["t"]=2
            case 1:
                precondition(s.sourceWallMode && s.previewMesh?["edgeSource"] as? Bool==true)
                click(top)
                precondition(s.draft?.shellOpenings.map(\.face)==[top])
            case 2:
                s.chooseWallGroup(.overrides);s.shellEdit.newThickness=4
            case 3:
                s.select(Pick(id:"plate",face:right));s.shellEdit.newThickness=3;s.select(Pick(id:"plate",face:bottom))
                precondition(s.draft?.shellOverrides.count==2)
                s.select(Pick(id:"plate",face:top))
                precondition(!s.problem.isEmpty && s.draft?.shellFaces?.count==3)
                s.show("已指定两个不同的壁厚")
            case 4:
                capture(dir,"wall-selection")
                s.previewWall(true)
            case 5:
                precondition(!s.sourceWallMode && s.previewMesh?["verts"] != nil && s.edgeError==nil)
                check(38400);capture(dir,"wall-preview");s.apply()
            case 6:
                check(14424)
                precondition(s.doc.features[1].shapeLinks?.count==3 && s.doc.fileRevision==23)
                save("WallBox");capture(dir,"wall-box")
                print("PASS mouse-picked opening, local thicknesses, duplicate rejection, preview isolation and commit")
                var driven=s.doc
                let wall=driven.features[1].shellOverrides.first!
                driven.equations=[DesignRule(target:EquationTarget(driven.features[1].id,wall.dimension),input:"=2mm+3mm")]
                driven.features[0].p["w"]=92;driven.features[0].p["depth"]=18
                s.rebuild(driven,fit:true)
            case 7:
                check(92*40*18-85*36*15)
                precondition(s.doc.features[1].shellOverrides[0].thickness==5)
                save("DrivenBox")
                s.historyStep(false)
            case 8:
                check(14424);s.historyStep(true)
            case 9:
                check(92*40*18-85*36*15)
                s.rebuild(try! Project.readProject(dir.appendingPathComponent("WallBox.axis")),mode:3,fit:true)
            case 10:
                check(14424)
                s.edit(s.doc.features[1]);s.chooseWallGroup(.openings)
            case 11:
                precondition(s.sourceWallMode && s.previewMesh?["edgeSource"] as? Bool==true)
                click(top)
                precondition(s.draft?.shellOpenings.isEmpty==true)
                s.draft?.p["outward"]=1
                s.previewWall(true)
            case 12:
                precondition(s.previewMesh?["verts"] != nil && s.edgeError==nil)
                check(14424);s.draft?.p["outward"]=0;s.draft?.p["t"]=11;s.apply()
            case 13:
                precondition(!s.problem.isEmpty && s.draft?.kind=="shell")
                check(14424)
                s.escapeCommand();s.show("已取消无效抽壳")
                s.edit(s.doc.features[1])
                s.draft?.shellFaces=[]
                s.draft?.p["outward"]=1
                s.apply()
            case 14:
                check(20736)
                precondition(s.doc.features[1].shapeLinks==nil)
                save("ClosedOutside");capture(dir,"wall-closed")
                print("PASS shell equation, upstream dimensions, undo, redo, reopen, source selection, invalid edit and closed outward cavity")
                let round=Feature("pad","圆柱",["profile":1,"d":40,"depth":12],"","plate")
                s.rebuild(Project(features:[round]),mode:3,fit:true)
            case 15:
                var caps=[Int]()
                for i in (s.parts[0].surf["ends"] as! [Int]).indices{
                    let r=s.kernel.request(["action":"info","id":"plate","face":i,"point":[0,0,12]])
                    if r["basis"] != nil{caps.append(i)}else{right=i}
                }
                precondition(caps.count==2)
                s.select(Pick(id:"plate",face:caps[0]));s.selectPointer(Pick(id:"plate",face:caps[1]),adding:true)
                s.trigger("shell")
                precondition(s.draft?.shellOpenings.count==2 && s.shellEdit.preview)
                s.chooseWallGroup(.overrides);s.shellEdit.newThickness=3
                s.select(Pick(id:"plate",face:right))
                s.draft?.p["outward"]=1;s.previewWall(true)
            case 16:
                precondition(s.previewMesh?["verts"] != nil && s.edgeError==nil)
                s.apply()
            case 17:
                check(129*12*Double.pi)
                save("ThroughTube");capture(dir,"wall-tube")
                print("PASS multi-face preselection, open cylindrical sleeve and outside wall")
                print("SHELL PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(69)
            }
            stage+=1;tick()
        }
    }
    var example=Project.shellCase()
    let engine=AxisKernel()
    let response=engine.request(try! example.buildRequest(in:s.temp))
    precondition(response["error"]==nil)
    let v=engine.request(["action":"mass","keys":["plate"]])["volume"] as! Double
    precondition(abs(v-14424)<1e-6)
    print("PASS built-in multi-thickness housing")
    s.rebuild(Project(features:[body]),mode:3,fit:true);tick()
}
#endif
