#if AXIS_TEST
import AppKit
import simd

private func checkSketchMath()throws{
    func near(_ a:Double,_ b:Double,line:UInt=#line){precondition(abs(a-b)<1e-5,"\(a) != \(b)",line:line)}
    func segment(_ x:Double,_ y:Double,_ X:Double,_ Y:Double)->PlanarCurve{PlanarCurve(a:UV(x,y),b:UV(X,Y))}
    func circle(_ x:Double,_ y:Double,_ r:Double)->PlanarCurve{PlanarCurve(a:UV(x+r,y),b:UV(x+r,y),center:UV(x,y))}
    let a=segment(-6,-5,-6,5),b=segment(7,-6,7,6),bar=segment(-15,0,15,0)
    var base=SketchNetwork()
    [a,b,bar].forEach{base.append($0)}
    var sample=Feature("sketch")
    sample.adopt(base)
    let pointPair=[DimensionPick.vertex(base.edges[0].a),.vertex(base.edges[1].b)]
    let horizontal=SmartDimension.make(sample,pointPair,UV(0,10))!
    let vertical=SmartDimension.make(sample,pointPair,UV(12,0))!
    let aligned=SmartDimension.make(sample,pointPair,UV(10,9))!
    precondition(horizontal.kind == .dx && vertical.kind == .dy && aligned.kind == .distance)
    near(horizontal.value,13);near(vertical.value,11);near(aligned.value,hypot(13,11))
    let angle=SmartDimension.make(sample,[.edge(0),.edge(2)],.zero)!
    let separation=SmartDimension.make(sample,[.edge(0),.edge(1)],.zero)!
    near(abs(angle.value),90);near(abs(separation.value),13)
    var angular=base
    try angular.constrain(.angle,angle.picks,goal:-65)
    let constraint=angular.links.last!.id
    try angular.constrain(.angle,angle.picks,goal:-60)
    precondition(angular.links.count==1 && angular.links.last?.id==constraint)
    near(try angular.link(.angle,angle.picks).value,-60)
    print("PASS point dimensions, parallel distance, angle edit and persistent link identity")
    var inner=base,outer=base,mid=base
    try inner.trim(2,at:.zero,choice:TrimChoice(mode:.inside,limits:[0,1]))
    try outer.trim(2,at:.zero,choice:TrimChoice(mode:.outside,limits:[0,1]))
    try mid.trim(2,at:.zero,choice:TrimChoice(mode:.closest,keep:true))
    near(inner.edges.dropFirst(2).map{inner.curve($0).length}.reduce(0,+),17)
    near(outer.curve(outer.edges[2]).length,13)
    near(mid.curve(mid.edges.first{$0.guide}!).length,13)
    var split=base
    try split.constrain(.horizontal,[.edge(2)])
    let direction=split.links[0].id
    try split.constrain(.length,[.edge(2)],goal:30)
    try split.trim(2,at:.zero,choice:TrimChoice(mode:.inside,limits:[0,1]))
    precondition(split.links.filter{$0.kind == .horizontal}.count==2 && split.links.contains{$0.id==direction})
    precondition(split.links.filter{$0.kind == .coincident}.count==2 && !split.links.contains{$0.kind == .length})
    precondition(Set(split.links.map(\.id)).count==split.links.count)
    let firstBound=split.edges[0],firstKept=split.edges[2]
    _=try split.solve(extra:[Relation(type:0,a:firstBound.a,goal:-4,aux:-5),
                             Relation(type:0,a:firstBound.b,goal:-4,aux:5)])
    near(split.nodes[firstKept.b].x,-4)
    near(split.nodes[firstKept.a].y,split.nodes[firstKept.b].y)
    var detached=base
    try detached.trim(2,at:.zero,choice:TrimChoice(mode:.outside,limits:[0,1]),automatic:false)
    precondition(detached.links.isEmpty)
    var drivenArc=SketchNetwork()
    drivenArc.append(circle(0,0,10));drivenArc.append(bar)
    try drivenArc.constrain(.radius,[.edge(0)],goal:10)
    try drivenArc.constrain(.fixed,[.vertex(drivenArc.edges[0].center!)])
    try drivenArc.constrain(.fixed,[.edge(1)])
    let radial=drivenArc.links[0].id
    try drivenArc.trim(0,at:UV(0,10),choice:TrimChoice(mode:.closest))
    precondition(drivenArc.links.contains{$0.id==radial} && drivenArc.links.filter{$0.kind == .coincident}.count==2)
    try drivenArc.constrain(.radius,[.edge(0)],goal:12)
    near(drivenArc.curve(drivenArc.edges[0]).length,12*Double.pi)
    near(drivenArc.nodes[drivenArc.edges[0].a].y,0);near(drivenArc.nodes[drivenArc.edges[0].b].y,0)
    var seam=SketchNetwork()
    seam.append(circle(0,0,10));seam.append(segment(10,0,12,3))
    precondition(seam.edges[0].a != seam.edges[1].a)
    seam.attach(seam.edges[1].a,to:[0])
    try seam.constrain(.fixed,[.edge(0)])
    _=try seam.solve(extra:[Relation(type:0,a:seam.edges[1].a,goal:8,aux:6)])
    near(seam.nodes[seam.edges[0].a].x,10)
    print("PASS retain split directions, drag boundary, resize trimmed arc, avoid circle seam and disable automatic links")
    var corner=SketchNetwork()
    corner.append(segment(-10,0,5,0));corner.append(segment(0,3,0,8))
    try corner.trim(1,at:UV(0,7),choice:TrimChoice(mode:.corner,limits:[0],first:UV(-4,0)))
    near(corner.curve(corner.edges[0]).length,10);near(corner.curve(corner.edges[1]).length,8)
    var extend=SketchNetwork()
    extend.append(segment(-10,0,1,0));extend.append(b)
    try extend.trim(0,at:.zero,choice:TrimChoice(mode:.extend))
    near(extend.curve(extend.edges[0]).length,17)
    var power=SketchNetwork()
    power.append(a);power.append(b);power.append(bar,guide:true)
    let n=try power.powerTrim([UV(-12,3),UV(12,3)],choice:TrimChoice())
    precondition(n==2 && power.edges.count==3 && power.edges[2].guide)
    near(power.curve(power.edges[0]).length,5);near(power.curve(power.edges[1]).length,6)
    var arc=SketchNetwork()
    arc.append(circle(0,0,10));arc.append(bar)
    try arc.trim(0,at:UV(10,1),choice:TrimChoice(mode:.closest))
    near(arc.curve(arc.edges[0]).length,Double.pi*10)
    precondition(arc.curve(arc.edges[0]).at(0.5).y<0)
    var lens=SketchNetwork()
    lens.append(circle(-5,0,10));lens.append(circle(5,0,10))
    try lens.trim(0,at:UV(-15,0),choice:TrimChoice(mode:.closest))
    try lens.trim(1,at:UV(15,0),choice:TrimChoice(mode:.closest))
    let paths=try lens.paths(allowOpen:false)
    precondition(paths.count==1 && paths[0].chain.count==2)
    print("PASS inside, outside, closest, corner, extend, construction, power, line/circle and circle/circle trim")
    for mode in [2,4] {
        var primitive=Feature("sketch","曲线",["profile":Double(mode),"w":20,"h":12])
        if mode==4{primitive.points=[[10,0],[0,6],[-10,0],[0,-6]]}
        var graph=try primitive.unifiedNetwork()
        graph.append(bar)
        try graph.trim(0,at:UV(0,-6),choice:TrimChoice(mode:.closest))
        guard let source=graph.edges[0].source else{preconditionFailure("Curve replaced by chord")}
        precondition(source.samples.count>100)
        try graph.trim(1,at:UV(-13,0),choice:TrimChoice(mode:.closest))
        try graph.trim(1,at:UV(13,0),choice:TrimChoice(mode:.closest))
        var item=Feature("pad","曲线拉伸",["depth":5],"","result")
        item.adopt(graph)
        let engine=AxisKernel(),rec=try item.request("")
        let output=engine.request(["action":"build","features":[rec]])
        if let message=output["error"] as? String{throw StatusError(message)}
        let volume=engine.request(["action":"mass","keys":["result"]])["volume"] as! Double
        if mode==2{near(volume,150*Double.pi)}else{precondition(volume>300 && volume<620)}
        print("PASS exact trimmed source",mode,volume)
    }
    var legacy=Feature("sketch","带位置的矩形",["w":22,"h":16,"x":12,"y":-3])
    legacy.rectangleRelations()
    var restored=try legacy.unifiedNetwork()
    let lockedCount=try restored.solve()
    precondition(lockedCount==0 && restored.pointRules?.count==8)
    near(restored.nodes[0].x,1);near(restored.nodes[0].y,-11)
    let copy=try JSONDecoder().decode(SketchNetwork.self,from:JSONEncoder().encode(restored))
    precondition(copy==restored)
    var perpendicular=SketchNetwork()
    perpendicular.append(segment(0,0,8,0));perpendicular.append(segment(0,3,8,3))
    try perpendicular.constrain(.perpendicular,[.edge(0),.edge(1)])
    near(perpendicular.curve(perpendicular.edges[0]).length,8)
    near(perpendicular.curve(perpendicular.edges[1]).length,8)
    near(simd_dot(perpendicular.nodes[1]-perpendicular.nodes[0],perpendicular.nodes[3]-perpendicular.nodes[2]),0)
    print("PASS legacy constraints at translated origin and perpendicular from parallel")
    var checked=Set<LinkKind>()
    func test(_ initial:SketchNetwork,_ kind:LinkKind,_ items:[SketchPick],_ value:Double?=nil)throws->SketchNetwork{
        var g=initial
        do{
            try g.constrain(kind,items,goal:value)
            let solved=g
            _=try g.solve()
            for (p,q) in zip(solved.nodes,g.nodes){near((p-q).mag,0)}
        }catch{print("FAILED",kind,error.localizedDescription);fflush(stdout);throw error}
        checked.insert(kind)
        return g
    }
    var g=SketchNetwork()
    g.append(segment(-10,1,10,3));g.append(segment(0,-7,3,12))
    g.append(circle(5,8,3));g.append(circle(-6,5,4))
    let line=SketchPick.edge(0),second=SketchPick.edge(1),firstArc=SketchPick.edge(2),secondArc=SketchPick.edge(3)
    for k in [LinkKind.horizontal,.vertical,.fixed,.length]{_=try test(g,k,[line],k == .length ? 25:nil)}
    for k in [LinkKind.perpendicular,.parallel,.angle,.collinear,.equal]{_=try test(g,k,[line,second],k == .angle ? 40:nil)}
    for k in [LinkKind.concentric,.coradial,.equal,.tangent]{_=try test(g,k,[firstArc,secondArc])}
    let tangent=try test(g,.tangent,[line,firstArc])
    let circleEdge=tangent.curve(tangent.edges[2]),straight=tangent.curve(tangent.edges[0])
    near(abs((circleEdge.center!-straight.a).cross2(straight.b-straight.a))/straight.length,circleEdge.radius)
    let radius=try test(g,.radius,[firstArc],7)
    near(radius.curve(radius.edges[2]).radius,7)
    near((radius.nodes[g.edges[2].center!]-g.nodes[g.edges[2].center!]).mag,0)
    for k in [LinkKind.coincident,.distance,.dx,.dy]{_=try test(g,k,[.vertex(0),.vertex(2)],k == .coincident ? nil:9)}
    _=try test(g,.midpoint,[line,.vertex(2)])
    _=try test(g,.coincident,[line,.vertex(2)])
    _=try test(g,.coincident,[firstArc,.vertex(2)])
    _=try test(g,.intersection,[line,second,.vertex(4)])
    _=try test(g,.symmetric,[line,.vertex(2),.vertex(3)])
    precondition(checked==Set(LinkKind.allCases))
    var locked=try test(g,.fixed,[line])
    let original=locked
    do{try locked.constrain(.length,[line],goal:123);preconditionFailure("Changed a fixed line")}catch{}
    precondition(locked==original)
    print("PASS",checked.count,"graph relation types, repeated solve and conflicting length rollback")
}

func sketchToolsSmoke(_ s:Studio,_ dir:URL,input:@escaping(NSView)->SketchPointerView?,capture:@escaping(URL,String)->Void){
    var step=0
    let file=dir.appendingPathComponent("剪裁半圆板.axis")
    let open=dir.appendingPathComponent("开放线段.axis")
    func run(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.34){
            if s.busy{run();return}
            guard let w=s.ownerWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),let root=w.contentView else{preconditionFailure("Window missing")}
            root.layoutSubtreeIfNeeded()
            print("TOOLS",step,s.status,s.problem);fflush(stdout)
            precondition(s.problem.isEmpty)
            func event(_ kind:NSEvent.EventType,_ p:UV){
                guard let v=input(root) else{preconditionFailure("Sketch pointer missing")}
                let local=s.sketchCamera.projection.screen(p.cg)
                let e=NSEvent.mouseEvent(with:kind,location:v.convert(local,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                w.sendEvent(e)
            }
            func click(_ x:Double,_ y:Double){event(.leftMouseDown,UV(x,y));event(.leftMouseUp,UV(x,y))}
            func line(_ a:UV,_ b:UV){event(.leftMouseDown,a);event(.leftMouseDragged,b);event(.leftMouseUp,b)}
            func mass()->Double{s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])["volume"] as? Double ?? 0}
            switch step {
            case 0:
                do{try checkSketchMath()}catch{preconditionFailure(error.localizedDescription)}
                s.choosePlane(.top);s.trigger("line")
            case 1:
                line(UV(-30,0),UV(30,0));s.escapeCommand()
                precondition(s.draft?.net?.edges.count==1 && s.draft?.net?.links.first?.kind == .horizontal)
                s.trigger("pad")
                precondition(!s.problem.isEmpty && s.sketching)
                s.show("保留开放线段");s.apply()
            case 2:
                precondition(s.doc.features.count==1 && s.outlines.count==1)
                s.url=open;s.archive();s.open(open)
            case 3:
                precondition(s.doc.revision==9 && s.doc.features[0].net?.edges.count==1)
                s.editSketch(s.doc.features[0]);s.trigger("arc")
            case 4:
                click(-20,0);click(0,20);click(20,0)
                precondition(s.draft?.net?.edges.count==2)
                precondition(s.draft!.net!.links.filter{$0.kind == .coincident}.count==2)
                s.trigger("trim")
            case 5:
                capture(dir,"trim-before")
                let saved=s.draft
                s.changeTrimMode(.closest);click(-25,0)
                precondition(s.draft != saved)
                s.escapeCommand();precondition(s.draft==saved)
                s.trigger("trim")
                event(.leftMouseDown,UV(-25,7));event(.leftMouseDragged,UV(-25,-6))
                event(.leftMouseDragged,UV(25,-6));event(.leftMouseUp,UV(25,7))
                precondition(s.draft?.net?.edges.count==2 && s.draft != saved)
                precondition(s.draft!.net!.links.map(\.kind)==[.horizontal])
                let trimmed=s.draft
                s.historyStep(false);precondition(s.draft==saved)
                s.historyStep(true);precondition(s.draft==trimmed)
                s.goView(0)
            case 6:
                capture(dir,"trim-after")
                s.apply();s.trigger("pad")
            case 7:
                precondition(!s.sketching && s.draft?.kind=="pad")
                s.draft?.p["depth"]=8;s.apply()
            case 8:
                print("VOLUME",mass());fflush(stdout)
                precondition(abs(mass()-1600*Double.pi)<1e-4)
                capture(dir,"semicircle")
                s.url=file;s.archive();s.open(file)
            case 9:
                precondition(s.doc.revision==9 && abs(mass()-1600*Double.pi)<1e-4)
                print("PASS window line, open sketch, real arc, cancel, power trim, undo redo, solid and reopen")
                s.newDocument(false)
            case 10:s.choosePlane(.front);s.trigger("circle")
            case 11:
                click(-18,0);click(-11,0);s.trigger("circle");click(18,0);click(28,0);s.trigger("addRelation")
            case 12:
                click(-18,7);click(18,10)
                precondition(s.curves.picks.count==2)
                s.applyLink(.equal)
                guard let net=s.draft?.net else{preconditionFailure(s.problem)}
                precondition(abs(net.curve(net.edges[0]).radius-net.curve(net.edges[1]).radius)<1e-6)
                s.applyLink(.radius,to:[.edge(0)],value:9)
                precondition(abs(s.draft!.net!.curve(s.draft!.net!.edges[1]).radius-9)<1e-5)
            case 13:
                capture(dir,"relations")
                let current=s.draft!
                s.unlink(current.net!.links[0].id)
                precondition(s.draft?.net?.links.count==1)
                s.historyStep(false);precondition(s.draft==current)
                s.escapeCommand();s.trigger("solve")
                s.trigger("pad");s.draft?.p["depth"]=5;s.apply()
            case 14:
                precondition(abs(mass()-810*Double.pi)<1e-4)
                s.url=dir.appendingPathComponent("等半径双圆.axis");s.archive();s.open(s.url)
            case 15:
                precondition(s.doc.features[0].net?.links.count==2 && abs(mass()-810*Double.pi)<1e-4)
                print("PASS select circles, equal radius, driving dimension, delete and undo, rebuild, save and reopen")
                s.newDocument(false)
            case 16:
                s.choosePlane(.right);s.trigger("sketch")
            case 17:
                var graph=SketchNetwork()
                graph.append(PlanarCurve(a:UV(-10,-12),b:UV(-10,12)))
                graph.append(PlanarCurve(a:UV(10,-12),b:UV(10,12)))
                graph.append(PlanarCurve(a:UV(-20,0),b:UV(20,0)))
                s.setNetwork(graph)
                for mode in [TrimMode.inside,.outside]{
                    s.trigger("trim");s.changeTrimMode(mode)
                    click(-10,8);click(10,8);click(0,0)
                    guard let changed=s.draft?.net else{preconditionFailure("missing boundaries")}
                    precondition(changed.edges.count==(mode == .inside ? 4:3))
                    s.escapeCommand();precondition(s.draft?.net==graph)
                }
                s.trigger("trim");s.changeTrimMode(.corner)
                click(-10,9);click(17,0)
                precondition(s.draft?.net?.edges.count==3 && s.draft?.net != graph)
                s.escapeCommand()
                s.trigger("trim");s.changeTrimMode(.closest);s.curves.trim.keep=true
                click(0,0);precondition(s.draft?.net?.edges.filter(\.guide).count==1)
                s.escapeCommand()
                graph=SketchNetwork()
                graph.append(PlanarCurve(a:UV(-20,0),b:UV(0,0)))
                graph.append(PlanarCurve(a:UV(10,-10),b:UV(10,10)))
                s.setNetwork(graph)
                s.trigger("trim")
                line(.zero,UV(9,0))
                precondition(s.draft!.net!.curve(s.draft!.net!.edges[0]).length==30)
                s.apply()
                print("PASS window inside, outside, corner, construction and power extend")
                s.trigger("smart");click(-5,0);click(-5,12)
            case 18:
                guard let editor=w.firstResponder as? NSTextView else{preconditionFailure("No dimension editor")}
                editor.selectAll(nil)
                editor.insertText("34",replacementRange:editor.selectedRange())
                let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)!
                w.sendEvent(key)
            case 19:
                let changed=s.draft!.net!
                precondition(abs(changed.curve(changed.edges[0]).length-34)<1e-5)
                s.historyStep(false)
                precondition(abs(s.draft!.net!.curve(s.draft!.net!.edges[0]).length-30)<1e-5)
                precondition(s.draft!.net!.links.contains{$0.kind == .coincident})
                if s.smartDimension{s.escapeCommand()}
                line(UV(10,7),UV(14,7))
                let moved=s.draft!.net!
                precondition(abs(moved.curve(moved.edges[0]).length-34)<1e-5)
                s.historyStep(false)
                precondition(abs(s.draft!.net!.curve(s.draft!.net!.edges[0]).length-30)<1e-5)
                print("PASS dimension field submission, drag connected boundary and undo")
                let project=Project(features:[s.draft!])
                try! project.archiveData().write(to:dir.appendingPathComponent("延伸与边界联动.axis"))
                s.cancel();s.newDocument(false)
            case 20:
                s.choosePlane(.top);s.trigger("circle")
            case 21:
                click(0,0);click(10,0);s.trigger("line")
                line(UV(10,0),UV(24,0));s.escapeCommand()
                guard let g=s.draft?.net,let circle=g.edges.first else{preconditionFailure("Missing linked circle")}
                precondition(g.edges.count==2 && circle.circle && g.links.contains{$0.kind == .coincident})
                s.applyLink(.radius,to:[.edge(0)],value:14)
                let solved=s.draft!.net!
                precondition(abs(solved.curve(circle).radius-14)<1e-5)
                precondition(solved.curve(circle).distance(solved.nodes[solved.edges[1].a])<1e-5)
                s.historyStep(false);precondition(s.draft!.net==g)
                print("PASS circle followed by line, snapped endpoint tracks driven radius, undo")
                print("TOOLS PASS");fflush(stdout);try? FileManager.default.removeItem(at:s.temp);exit(0)
            default:preconditionFailure()
            }
            step+=1;run()
        }
    }
    s.rebuild(Project(),mode:3,fit:true){run()}
}
#endif
