#if AXIS_TEST
import AppKit

func boundarySmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    func transforms(_ f:Feature)throws{
        let input=try f.unifiedNetwork()
        for k in [SketchTransform.mirror,.move,.scale,.rotate,.copy,.linear,.polar]{
            var edit=SketchTransformEdit(kind:k,feature:f,graph:input,picks:[])
            edit.x = -45;edit.y=13;edit.dx=62;edit.dy=9;edit.turn=k == .polar ? 360:39
            edit.factor=1.3;edit.count=4
            let updated=try edit.result()
            let next=updated.net!
            let count=input.edges.count
            let expected=edit.keepSource ? count*edit.total:count
            precondition(next.edges.count==expected)
            let last=expected-count
            for index in input.edges.indices{
                let a=input.curve(input.edges[index]),b=next.curve(next.edges[last+index])
                for t in [0.0,0.1,0.31,0.77,1.0] {
                    let p=a.at(t),v=p-UV(-45,13)
                    let target:UV
                    switch k{
                    case .mirror:target=UV(-90-p.x,p.y)
                    case .scale:target=UV(-45,13)+v*1.3
                    case .rotate,.polar,.linear:
                        let angle=(k == .polar ? 270.0:39.0)*Double.pi/180
                        let u=k == .linear ? UV(62*3,0):v
                        target=(k == .linear ? p:UV(-45,13))+u*cos(angle)+u.turn*sin(angle)
                    default:target=p+UV(62,9)
                    }
                    precondition((target-b.at(t)).mag<1e-6,"transform "+k.title)
                }
            }
        }
    }
    func initialChecks()throws{
        var strip=Project.linkedStrip()
        let engine=AxisKernel()
        let response=engine.request(try strip.buildRequest(in:s.temp,referenceKernel:engine))
        precondition(response["error"]==nil && strip.features[1].net?.edges.count==4)
        let measured=engine.request(["action":"mass","keys":["base"]])["volume"] as! Double
        precondition(abs(measured-13*(924+105*Double.pi))<1e-4)
        let outerID=strip.features[1].detail!.id
        let holeID=strip.features[1].contours![0].detail!.id
        strip.features[2].selectedRegions=[outerID.uuidString+"/0"]
        strip.features[0].p["span"]=68
        strip.features[0].contours?[0].p["d"]=12
        let rebuilt=engine.request(try strip.buildRequest(in:s.temp,referenceKernel:engine))
        precondition(rebuilt["error"]==nil && strip.features[1].contours?[0].detail?.id==holeID)
        let selected=engine.request(["action":"mass","keys":["base"]])["volume"] as! Double
        precondition(abs(selected-13*(68*22+85*Double.pi))<1e-4)
        strip.features[2].selectedRegions=[outerID.uuidString+"/0",holeID.uuidString+"/0"]
        let filled=engine.request(try strip.buildRequest(in:s.temp,referenceKernel:engine))
        precondition(filled["error"]==nil)
        let capped=engine.request(["action":"mass","keys":["base"]])["volume"] as! Double
        precondition(abs(capped-selected-180*Double.pi)<1e-4)
        var missing=strip;missing.features[0].contours=nil
        let failed=try? missing.buildRequest(in:s.temp,referenceKernel:engine)
        if let failed{precondition(engine.request(failed)["error"] != nil)}
        let intact=engine.request(["action":"mass","keys":["base"]])["volume"] as! Double
        precondition(abs(intact-capped)<1e-7)
        var multi=strip.features[1]
        func simulate(_ offsets:[Double])throws{
            var rows:[Dict]=[["p":["profile":0.0,"w":100.0,"h":40.0]]]
            rows+=offsets.map{["p":["profile":1.0,"d":4.0,"du":$0]]}
            try multi.setBoundary(rows,inner:true)
        }
        try simulate([-10,10]);let originalIDs=multi.contours!.map{$0.detail!.id}
        try simulate([12,-9])
        precondition(multi.contours!.map{$0.detail!.id}==Array(originalIDs.reversed()))
        try simulate([1.5])
        precondition(!originalIDs.contains(multi.contours!.first!.detail!.id))
        print("PASS converted selected regions keep identity after resizing and reordering, reject lost and ambiguous references")
        var sketch=Feature("sketch","椭圆",["profile":2,"w":8,"h":18])
        try transforms(sketch)
        var graph=SketchNetwork()
        graph.append(try .arc(UV(0,4),UV(4,0),UV(0,-4)))
        sketch.adopt(graph)
        let mirror=SketchTransformEdit(kind:.mirror,feature:sketch,graph:graph,picks:[])
        let ring=try mirror.result().net!
        precondition(ring.edges.count==2)
        precondition(abs(ring.curve(ring.edges[1]).at(0.5).x+4)<1e-6)
        let path=CurveSpan(kind:9,data:[-10,0,-8,12,9,9,10,0],start:0.13,end:0.94)
        var letter=SketchNetwork()
        letter.append(PlanarCurve(a:path.point(0),b:path.point(1),source:path))
        sketch.adopt(letter);try transforms(sketch)
        print("PASS built-in converted strip, ellipse transforms, opposite semicircle and trimmed cubic transforms")
    }
    try! initialChecks()
    var step=0
    var stock=Feature("pad","凸台-拉伸1",["profile":6,"span":42,"rotation":25,"d":22,"depth":8],"","base")
    stock.contours=[SketchContour(Feature("sketch","",["profile":1,"d":8]))]
    let file=dir.appendingPathComponent("Follow.axis")
    let prefix=Project(features:[stock],assembly:false)
    var original=prefix
    func choose(_ z:Double){
        let body=s.parts[0]
        for index in (body.surf["ends"] as! [Int]).indices{
            s.select(Pick(id:body.id,face:index))
            if let b=s.info["basis"] as? [Double],abs(b[2]-z)<1e-6,abs(b[5])+abs(b[8])<1e-6{return}
        }
        preconditionFailure("no top face")
    }
    func volume()->Double{
        s.kernel.request(["action":"mass","keys":["base"]])["volume"] as! Double
    }
    func check(_ span:Double,_ d:Double,_ hole:Double,_ depth:Double){
        let sketch=s.doc.features[1]
        precondition(s.parts.count==1 && sketch.convertInner==true && sketch.supportID=="base")
        precondition(sketch.net?.edges.count==4 && sketch.contours?.count==1)
        precondition(sketch.shapeLinks?["supportFace"]?.owner=="base" && abs(sketch.basis[2]-depth)<1e-6)
        precondition(s.doc.features[2].net==sketch.net && s.doc.fileRevision==22)
        precondition(abs((sketch.contours?[0].p["d"] ?? 0)-hole)<1e-6)
        let exact=(span*d+Double.pi*(d*d-hole*hole)/4)*(depth+5)
        precondition(abs(volume()-exact)<1e-4,"volume "+String(volume())+" vs "+String(exact))
    }
    func save(_ name:String){
        s.archive(to:dir.appendingPathComponent(name+".axis"))
        let response=s.kernel.request(["action":"export","format":"step","keys":["base"],"file":dir.appendingPathComponent(name+".step").path])
        precondition(response["error"]==nil && s.problem.isEmpty)
    }
    func tick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.36){
            if s.busy{tick();return}
            print("BOUNDARY",step,s.status,s.problem);fflush(stdout)
            if step != 10{precondition(s.problem.isEmpty)}
            switch step{
            case 0:
                s.name="带孔导向条"
                choose(8);s.trigger("convert")
                precondition(s.draft?.convertInner==false && s.draft?.net?.edges.count==4 && s.draft?.contours==nil)
                s.historyStep(false)
                precondition(s.sketchBlank)
                s.trigger("convertAll")
                precondition(s.draft?.convertInner==true && s.draft?.contours?.count==1)
                s.activateContour(0)
                precondition(s.draft?.convertInner==true && s.draft?.p["d"]==8)
                s.rememberSketch();s.draft?.p["d"]=9
                precondition(s.draft?.convertInner==nil)
                s.historyStep(false)
                precondition(s.draft?.convertInner==true && s.draft?.p["d"]==8)
                s.activateContour(0);s.unlinkBoundary()
                precondition(s.draft?.convertInner==nil && s.draft?.supportID=="base")
                s.historyStep(false)
                precondition(s.draft?.convertInner==true)
                print("PASS convert both modes, activate inner ring, break relation, undo and restore")
            case 1:
                precondition(s.manager==1 && s.displayedFreedom==0 && s.status.contains("在边线上"))
                capture(dir,"convert-linked")
                s.trigger("pad");s.draft?.p["depth"]=5;s.apply()
            case 2:
                check(42,22,8,8)
                save("Initial")
                original=s.doc
                capture(dir,"before-change")
                var updated=s.doc
                updated.features[0].p["depth"]=13
                updated.features[0].p["span"]=62
                updated.features[0].p["d"]=26
                updated.features[0].contours?[0].p["d"]=12
                s.rebuild(updated,fit:true)
            case 3:
                check(62,26,12,13)
                save("Follow")
                capture(dir,"changed")
                let saved=try! Project.readProject(file)
                precondition(saved.revision==22 && saved.features[1].convertInner==true)
                print("PASS upstream width, length, thickness and bore regenerate converted sketch and child pad")
                s.historyStep(false)
            case 4:
                check(42,22,8,8);s.historyStep(true)
            case 5:
                check(62,26,12,13);s.rebuild(try! Project.readProject(file),mode:3,fit:true)
            case 6:
                check(62,26,12,13)
                var reduced=s.doc;reduced.rollbackBefore=reduced.features[2].id
                reduced.features[0].p["depth"]=17
                s.rebuild(reduced)
            case 7:
                precondition(s.doc.activeCount==2 && abs(s.doc.features[1].basis[2]-17)<1e-6)
                precondition(abs(volume()-17*(62*26+Double.pi*133))<1e-4)
                var revised=s.doc;revised.rollbackBefore=nil
                try! revised.switchConfig("初始",create:true)
                revised.features=original.features
                s.rebuild(revised)
            case 8:
                check(42,22,8,8)
                var other=s.doc;try! other.switchConfig("默认")
                s.rebuild(other)
            case 9:
                check(62,26,12,17)
                print("PASS undo, redo, file reopen, rollback and configuration changes preserve edge references")
                var invalid=s.doc
                invalid.features[0].skip=true
                s.rebuild(invalid)
            case 10:
                precondition(!s.problem.isEmpty)
                check(62,26,12,17)
                s.show("原模型已保留")
                s.editSketch(s.doc.features[1])
                s.trigger("relations")
                precondition(s.floatingBar=="relations" && s.currentSupport.contains("凸台"))
                s.unlinkBoundary()
                precondition(s.displayedFreedom==nil)
                s.escapeCommand();s.finishSketch()
            case 11:
                precondition(s.doc.features[1].convertInner==nil && s.doc.features[1].supportID=="base")
                var free=s.doc
                free.features[0].p["depth"]=10
                free.features[0].p["span"]=76
                free.features[0].p["d"]=32
                s.rebuild(free,fit:true)
            case 12:
                precondition(abs(s.doc.features[1].basis[2]-10)<1e-6)
                let expected=10*(76*32+Double.pi*220)+5*(62*26+Double.pi*133)
                precondition(abs(volume()-expected)<1e-4)
                save("Detached");capture(dir,"detached")
                print("PASS rejected lost source, detached outline retains former dimensions on new support height")
                let smooth=Feature("pad","椭圆台",["profile":2,"w":18,"h":38,"depth":7],"","base")
                s.rebuild(Project(features:[smooth]),mode:3,fit:true)
            case 13:
                choose(7);s.trigger("convert")
                precondition(s.draft?.net?.edges.first?.source?.kind==10)
                s.trigger("pad");s.draft?.p["depth"]=3;s.apply()
            case 14:
                precondition(abs(volume()-1710*Double.pi)<1e-5)
                try! transforms(s.doc.features[1]);save("Oval")
                var smooth=Feature("pad","样条台",["profile":4,"depth":5],"","base")
                smooth.points=[[-12,0],[-4,-10],[8,-5],[15,4],[3,12],[-6,7]]
                s.rebuild(Project(features:[smooth]),mode:3,fit:true)
            case 15:
                choose(5);s.trigger("convert")
                precondition(s.draft?.net?.edges.first?.source?.kind==11)
                s.trigger("pad");s.draft?.p["depth"]=4;s.apply()
            case 16:
                try! transforms(s.doc.features[1]);save("Spline")
                let fresh=try! Project.readProject(dir.appendingPathComponent("Spline.axis"))
                precondition(fresh.features[1].net?.edges.first?.source?.kind==11)
                print("PASS ellipse and periodic spline conversion, extrusion, save and neutral export")
                print("BOUNDARY PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(63)
            }
            step+=1;tick()
        }
    }
    s.rebuild(prefix,mode:3,fit:true);tick()
}
#endif
