#if AXIS_TEST
import AppKit

func arraySmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    let input=Project.patternPlate()
    let plate=input.features[0],drill=input.features[1]
    let skipped=ArrayCell(i:2,j:1),moved=ArrayCell(i:1,j:2)
    var stage=0
    let expected:(Int)->Double={8*(7000-9*Double($0)*Double.pi)}
    func check(_ volume:Double,_ count:Int=1){
        let v=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as! Double
        precondition(s.parts.count==count && abs(volume-v)<1e-4,"expected "+String(volume)+" measured "+String(v))
    }
    func ready(){
        precondition(s.edgeError==nil && s.previewMesh?["verts"] != nil,s.edgeError ?? "missing array preview")
    }
    func save(_ name:String){
        let file=dir.appendingPathComponent(name+".axis")
        s.archive(to:file)
        let result=s.kernel.request(["action":"export","format":"step","keys":s.parts.map(\.id),"file":dir.appendingPathComponent(name+".step").path])
        precondition(s.problem.isEmpty && result["error"]==nil)
        let doc=try! Project.readProject(file)
        precondition(doc.revision==25 && doc.features.last?.arraySpec==s.doc.features.last?.arraySpec)
    }
    func click(_ cell:ArrayCell){
        let view=s.orbit!,window=view.window!
        let mark=view.arrayMarkers.first{$0.cell==cell}!
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
            let e=NSEvent.mouseEvent(with:type,location:view.convert(mark.point,to:nil),modifierFlags:[],
                       timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                       eventNumber:1,clickCount:1,pressure:1)!
            window.sendEvent(e)
        }
    }
    func repeatTest(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.46){
            if s.busy{repeatTest();return}
            print("ARRAY",stage,s.status,s.problem,s.edgeError ?? "");fflush(stdout)
            if stage != 10{precondition(s.problem.isEmpty)}
            switch stage{
            case 0:
                s.name="定位孔阵列板"
                s.selectFeature(s.doc.features[1]);s.trigger("linear")
                precondition(s.draft?.usesCutter==true && s.draft?.arraySpec?.features==["drill"])
                s.draft?.p["spacing"]=20;s.draft?.p["rows"]=3;s.draft?.p["pitch"]=16
                s.draft?.arraySpec?.second=ArrayDirection(axis:1)
                s.chooseArrayPick(.skip)
            case 1:
                ready()
                let view=s.orbit!
                precondition(view.arrayMarkers.count==11)
                func verifyMark(_ z:Double){
                    let ref=view.projection.project(SIMD3(10,0,z))
                    let actual=view.arrayMarkers.first{$0.cell==skipped}!.point
                    precondition(hypot(actual.x-ref.x,actual.y-ref.y)<0.1,"array handle is off the bore rim")
                }
                verifyMark(8)
                let front=view.projection
                view.setAxes(normal:-front.normal,up:front.up)
                verifyMark(0)
                view.setAxes(normal:front.normal,up:front.up)
                verifyMark(8)
                print("PASS oblique bore marker coincides with both front and rear openings")
                click(skipped)
                precondition(s.draft?.arrayTotal==11)
            case 2:
                ready()
                precondition(s.orbit!.arrayMarkers.filter(\.skipped).count==1)
                capture(dir,"array-skip");click(skipped)
                precondition(s.draft?.arrayTotal==12)
            case 3:
                click(skipped);s.chooseArrayPick(.vary)
            case 4:
                click(moved)
                precondition(s.arrayStation==moved)
                s.draft?.arraySpec?.adjust(moved,first:3,second:2)
            case 5:
                ready();capture(dir,"array-vary")
                check(expected(1));s.apply()
            case 6:
                check(expected(11));save("VariedGrid")
                capture(dir,"array-result")
                var wider=s.doc
                wider.features[0].p["w"]=124
                wider.features[2].p["count"]=5
                s.rebuild(wider,fit:true)
            case 7:
                check(8*(124*70-14*9*Double.pi));save("WiderGrid")
                precondition(s.doc.features[2].arraySpec?.changes.count==2)
                s.historyStep(false)
            case 8:
                check(expected(11));s.historyStep(true)
            case 9:
                check(8*(124*70-14*9*Double.pi))
                var invalid=s.doc;invalid.features[2].p["count"]=2;s.rebuild(invalid)
            case 10:
                precondition(!s.problem.isEmpty);check(8*(124*70-14*9*Double.pi));s.show("保留上个阵列")
                s.rebuild(try! Project.readProject(dir.appendingPathComponent("VariedGrid.axis")),mode:3,fit:true)
            case 11:
                check(expected(11))
                print("PASS actual marker clicks skip, restore, local displacement, row identity, undo redo and invalid layout rollback")
                s.edit(s.doc.features[2])
                s.draft?.arraySpec?.changes=[];s.draft?.arraySpec?.seedOnly=true
                s.draft?.arraySpec?.geometry=true
                s.apply()
            case 12:
                check(expected(6));save("SeedGrid")
                var boss=Feature("pad","定位柱",["profile":1,"d":6,"x":-30,"y":-16,"z":8,"depth":4,"merge":1],"plate","boss")
                boss.color=ModelShading.standard
                s.rebuild(Project(features:[plate,boss]),mode:3,fit:true)
            case 13:
                s.selectFeature(s.doc.features[1]);s.trigger("linear")
                precondition(s.draft?.arraySpec?.features==["boss"])
                s.draft?.p["spacing"]=20;s.draft?.arraySpec?.geometry=true
                s.apply()
            case 14:
                check(56000+4*4*9*Double.pi);save("Bosses")
                s.edit(s.doc.features[2]);s.draft?.p["spacing"]=18;s.cancel()
                check(56000+4*4*9*Double.pi)
                print("PASS seed-only second direction and merged boss array, cancel restores committed body")
                let disc=Feature("pad","偏心圆盘",["profile":1,"x":3,"y":-6,"d":72,"depth":8],"","plate")
                let bore=Feature("hole","圆周定位孔",["x":23,"y":-6,"through":1,"d":6],"plate","drill")
                s.rebuild(Project(features:[disc,bore]),mode:3,fit:true)
            case 15:
                s.url=nil;s.name="偏心圆盘"
                var index = -1
                for i in (s.parts[0].surf["ends"] as! [Int]).indices{
                    let r=s.kernel.request(["action":"info","face":i,"id":"plate","point":[0,0,8]])
                    if (r["diameter"] as? Double ?? 0)>70{index=i;break}
                }
                precondition(index>=0)
                s.selectFeature(s.doc.features[1]);s.trigger("radial")
                s.draft?.p["count"]=8
                s.chooseArrayPick(.direction(0,false))
                s.select(Pick(id:"plate",face:index));s.chooseArrayPick(.skip)
            case 16:
                ready();precondition(s.orbit!.arrayMarkers.count==7)
                capture(dir,"array-circle");s.apply()
            case 17:
                check(8*Double.pi*(1296-72));save("Eccentric")
                precondition(s.doc.features.last?.shapeLinks?.count==1)
                s.edit(s.doc.features.last!)
                s.draft?.p["count"]=3;s.draft?.p["angle"]=45;s.draft?.arraySpec?.equal=false
                s.draft?.arraySpec?.second=ArrayDirection(axis:1);s.draft?.arraySpec?.symmetric=true
                s.apply()
            case 18:
                check(8*Double.pi*(1296-45));save("Symmetric")
                print("PASS circular axis follows selected curved surface, symmetric pitch avoids a double seed")
                let blank=Feature("pad","小方块",["w":8,"h":6,"depth":3],"","plate")
                s.rebuild(Project(features:[blank]),mode:3,fit:true)
            case 19:
                s.trigger("linear")
                s.draft?.p["spacing"]=18
                s.draft?.arraySpec?.first=ArrayDirection(axis:0,reversed:true)
                s.draft?.arraySpec?.toggle(ArrayCell(i:1,j:0))
                s.apply()
            case 20:
                check(3*8*6*3,3);save("SpacedBodies")
                let ids=Set(s.parts.map(\.id))
                precondition(ids.contains(s.doc.features[1].id+"_2") && !ids.contains(s.doc.features[1].id+"_1"))
                s.rebuild(Project.patternPlate(),mode:3,fit:true)
            case 21:
                check(expected(11))
                var prior=s.doc.features[2].arraySpec!
                let retained=ArrayCell(i:1,j:0),clear=ArrayCell(i:2,j:0)
                prior.adjust(retained,first:1,second:2);prior.adjust(clear,second:1)
                prior.removeSecond()
                precondition(prior.changes==[ArrayEdit(cell:retained,first:1)])
                print("PASS reversed body array, secondary toggle and built-in editable plate")
                print("ARRAY PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(87)
            }
            stage+=1;repeatTest()
        }
    }
    s.rebuild(Project(features:[plate,drill]),mode:3,fit:true);repeatTest()
}
#endif
