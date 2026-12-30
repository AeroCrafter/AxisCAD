#if AXIS_TEST
import AppKit

func wizardSmoke(_ s:Studio,_ dir:URL,capture:@escaping(URL,String)->Void){
    let sample=Project.wizardPlate()
    let base=Project(features:Array(sample.features.prefix(3)))
    func catalog()throws{
        var count=0
        for drill in MetricDrill.list{
            for kind in [WizardType.clearance,.socket,.tap,.dowel] where kind != .socket || drill.counterbore != nil{
                for mode in 0..<(kind == .tap ? drill.threads.count:kind == .dowel ? 1:3){
                    var hole=Feature("hole","",["through":1],"plate")
                    let step=kind == .tap ? drill.threads[mode][0]:drill.pitch
                    let fit=kind == .tap ? 1:mode
                    try hole.applySize(WizardSize(type:kind,size:drill.size,fit:fit,pitch:step))
                    try hole.checkWizard()
                    let actual=hole.p["d"]!
                    if kind == .tap{precondition(actual<drill.size && actual==drill.threads[mode][1])}
                    else if kind == .dowel{precondition(actual==drill.size)}
                    else{precondition(actual==drill.clearance[fit] && actual>drill.size)}
                    if kind == .socket{precondition(hole.openingDiameter>actual && hole.actualRecess==drill.size)}
                    count+=1
                }
            }
        }
        var h=Feature("hole","",["through":1],"plate")
        try h.applySize(WizardSize(type:.clearance,size:6,fit:0))
        precondition(h.p["d"]==6.4)
        try h.applySize(WizardSize(type:.clearance,size:6,fit:2))
        precondition(h.p["d"]==7)
        h.p["d"]=6.8
        precondition(h.wizardWarning != nil)
        try h.applySize(WizardSize(type:.clearance,size:6,fit:2,overrideSize:true))
        precondition(h.p["d"]==6.8 && h.wizardWarning==nil)
        print("PASS",count,"specifications, manual override and fit changes")
        var wire=Feature("sketch","孔位",["axis":0],"","wire")
        var g=SketchNetwork()
        g.append(PlanarCurve(a:UV(-10,0),b:UV(10,0)))
        g.append(PlanarCurve(a:UV(10,0),b:UV(10,10)),guide:true)
        g.append(PlanarCurve(a:UV(6,12),b:UV(6,12),center:UV(0,12)))
        wire.adopt(g);wire.sketchPins=[UV(-10,0)]
        let simple=try HoleLocations(source:"wire").stations(in:wire)
        let all=try HoleLocations(source:"wire",construction:true,centers:true).stations(in:wire)
        precondition(simple.count==2 && all.count==4 && all.last?.xy==UV(0,12))
        var layout=HoleLocations(source:"wire");layout.skipped=["stale"]
        precondition((try? layout.stations(in:wire))==nil)
        var pins=Feature("sketch","定位",["profile":9],"","pins")
        pins.sketchPins=[UV(-15,0),UV.zero,UV(15,0)]
        var hole=Feature("hole","测试孔",["d":4,"through":1],"plate")
        try hole.positionHoles(HoleLocations(source:pins.id,skipped:["p1"]),sketch:pins)
        let skipped=hole.holeLocations!
        pins.sketchPins=[UV.zero,UV(-15,0),UV(15,0)]
        precondition((try? skipped.stations(in:pins))==nil)
        pins.sketchPins?.removeFirst()
        precondition((try? skipped.stations(in:pins))==nil)
        print("PASS deduplicated sketch pins, construction endpoints, circle centres, no seam, stale and reordered exclusions rejected")
    }
    try! catalog()
    var n=0
    let r=3.3,R=5.5
    func annulus(_ inner:Double,_ outer:Double)->Double{
        let d=outer-inner
        return Double.pi*d*d*(outer+2*inner)/3
    }
    func removed(_ h:Double)->Double{Double.pi*(r*r*h+(R*R-r*r)*6.5)+annulus(r,4.3)}
    let pilot=Double.pi*3.4*3.4*(12+3.4/tan(59*Double.pi/180)/3)+annulus(3.4,4.2)
    func check(_ expected:Double){
        let measured=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
        precondition(abs(measured-expected)<1e-4,"expected "+String(expected)+" received "+String(measured))
    }
    func ready(){
        precondition(s.previewMesh?["verts"] != nil && s.edgeError==nil,s.edgeError ?? "no cut preview")
    }
    func save(_ name:String){
        let file=dir.appendingPathComponent(name+".axis")
        s.archive(to:file)
        let result=s.kernel.request(["action":"export","format":"step","keys":["plate"],
                                     "file":dir.appendingPathComponent(name+".step").path])
        precondition(result["error"]==nil && s.problem.isEmpty)
        let restored=try! Project.readProject(file)
        precondition(restored.revision==26 && restored.features.last?.wizardSize==s.doc.features.last?.wizardSize)
    }
    func click(_ i:Int){
        let view=s.orbit!,window=view.window!
        let point=view.holeMarkers.first{$0.cell.i==i}!.point
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp]{
            let event=NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                         windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            window.sendEvent(event)
        }
    }
    func tick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.54){
            if s.busy{tick();return}
            print("WIZARD",n,s.status,s.problem,s.edgeError ?? "");fflush(stdout)
            if n != 10 && n != 16{precondition(s.problem.isEmpty)}
            switch n{
            case 0:
                s.name="异型孔安装板"
                s.selectFeature(s.doc.features[1]);s.trigger("hole")
                precondition(s.draft?.holeLocations?.source=="stations" && s.draft?.points.count==4)
                s.updateWizardSize(WizardSize(type:.socket))
                s.draft?.p["headGap"]=0.5;s.draft?.p["farBore"]=8.6;s.draft?.p["farAngle"]=90
            case 1:
                ready();check(96000)
                capture(dir,"wizard-type");s.holePage=1
            case 2:
                precondition(s.orbit?.holeMarkers.count==4);click(2)
                precondition(s.draft?.points.count==3)
            case 3:
                ready();capture(dir,"wizard-locations");click(2)
                precondition(s.draft?.points.count==4);click(2)
                precondition(s.draft?.points.count==3)
                s.apply()
            case 4:
                check(96000-3*removed(16));save("Skipped")
                var changed=s.doc
                changed.features[0].p["depth"]=20;changed.features[1].p["w"]=74;changed.features[1].p["h"]=42
                s.rebuild(changed)
            case 5:
                check(120000-3*removed(20));save("Adjusted")
                let op=s.doc.features[3]
                precondition(abs(op.basis[2]-20)<1e-6 && op.points.allSatisfy{abs($0[0])==37 && abs($0[1])==21})
                precondition(op.holeLocations?.skipped.count==1 && s.doc.absorbed.contains("stations"))
                s.historyStep(false)
            case 6:
                check(96000-3*removed(16));s.historyStep(true)
            case 7:
                check(120000-3*removed(20));s.edit(s.doc.features[3]);s.holePage=1
                s.detachLocations();precondition(s.draft?.holeLocations==nil)
                s.apply()
            case 8:
                var lose=s.doc
                lose.features[0].p["depth"]=22;lose.features[1].p["w"]=52
                s.rebuild(lose)
            case 9:
                let f=s.doc.features[3]
                precondition(f.holeLocations==nil && f.supportID=="plate" && abs(f.basis[2]-22)<1e-6 && abs(f.points[0][0])==37)
                check(132000-3*removed(22));save("Detached")
                print("PASS actual location marker, skip restore, width, height, support, undo redo and independent positions")
                var invalid=sample;invalid.features[1].skip=true
                s.rebuild(invalid)
            case 10:
                precondition(!s.problem.isEmpty);check(132000-3*removed(22));s.show("丢失定位草图时保留原模型")
                s.rebuild(sample,mode:3,fit:true)
            case 11:
                check(96000-4*removed(16)-pilot)
                s.name="异型孔安装板";s.url=nil
                capture(dir,"wizard-result");save("WizardPlate")
                s.edit(s.doc.features[4])
            case 12:
                ready();capture(dir,"wizard-tap")
                s.updateWizardSize(WizardSize(type:.tap,size:8,pitch:1))
                precondition(s.draft?.p["d"]==7 && s.draft?.p["threadDepth"]==9)
                s.apply()
            case 13:
                let bore=Double.pi*3.5*3.5*(12+3.5/tan(59*Double.pi/180)/3)+annulus(3.5,4.2)
                check(96000-4*removed(16)-bore);save("Fine")
                let prior=try! Project.readProject(dir.appendingPathComponent("WizardPlate.axis"))
                s.rebuild(prior,mode:3,fit:true)
            case 14:
                check(96000-4*removed(16)-pilot)
                s.edit(s.doc.features[4]);s.draft?.p["threadDepth"]=20
            case 15:
                precondition(s.draft?.wizardWarning != nil);s.apply()
            case 16:
                precondition(!s.problem.isEmpty);check(96000-4*removed(16)-pilot)
                s.show("深度保护");s.cancel()
                print("PASS coarse and fine blind tapping drills, independent dimensions, archive re-open and depth guard")
                s.rebuild(base,mode:3,fit:true)
            case 17:
                s.trigger("hole");s.holePage=1;s.selectFeature(s.doc.features[1])
                precondition(s.draft?.points.count==4)
                s.updateWizardSize(WizardSize(type:.dowel,size:5));s.apply()
            case 18:
                check(96000-4*16*6.25*Double.pi);save("Dowel")
                s.edit(s.doc.features[3]);s.updateWizardSize(WizardSize(type:.clearance,size:6,fit:2));s.apply()
            case 19:
                check(96000-4*16*12.25*Double.pi);save("LooseFit")
                print("PASS selected existing sketch from tree, dowel and loose clearance change")
                var two=base;two.features.insert(Feature("pad","另一个实体",["x":90,"w":12,"h":12,"depth":10],"","second"),at:1)
                s.rebuild(two,mode:3,fit:true)
            case 20:
                precondition(s.parts.count==2)
                s.selectFeature(s.doc.features[2]);s.trigger("hole")
                precondition(s.draft?.target=="plate" && s.draft?.points.count==4);s.apply()
            case 21:
                check(96000-4*16*4*Double.pi)
                let other=s.kernel.request(["action":"mass","keys":["second"]])["volume"] as! Double
                precondition(abs(other-1440)<1e-5)
                print("PASS multi-body placement uses the sketch support and leaves other stock intact")
                print("WIZARD PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:exit(89)
            }
            n+=1;tick()
        }
    }
    s.rebuild(base,mode:3,fit:true);tick()
}
#endif
