import AppKit
import SwiftUI
import simd

// Pointer motion belongs to the temporary overlay, not to the document,
// its menus, feature tree, inspector or 3D scene.
final class SketchCursor:ObservableObject {
    @Published private(set) var point:UV?
    func move(_ next:UV?){if next != point{point=next}}
}

struct CurveEditing {
    var trim=TrimChoice()
    var line=LineSettings()
    var perimeterPoint:UV?
    var picks=[SketchPick]()
    var placing=[UV]()
    let pointer=SketchCursor()
    var cursor:UV?{
        get{pointer.point}
        nonmutating set{pointer.move(newValue)}
    }
    var dragStart:SketchNetwork?
    var dragPick:SketchPick?
    var automatic=true
    var suppressRelations=false
    var inferRelations:Bool{automatic && !suppressRelations}
    var dragLine=false
    var selection:SketchNetwork?
    var preview:SketchNetwork?
    mutating func clear(){
        let prior=automatic
        self=Self()
        automatic=prior
    }
}

extension Studio {
    var drawingCurve:Bool{drawingLine || sketchTool=="arc"}
    var pickingLinks:Bool{floatingBar=="relations" && curves.preview != nil}
    var trimming:Bool{curves.trim.active}
    var curveScale:Double{max(0.0001,sketchCamera.projection.scale)}
    var editableNetwork:SketchNetwork?{curves.preview ?? draft?.net}

    func beginTrim(_ mode:TrimMode){
        guard sketching,!adjustment.active,sketchAnchor==nil,!slotSizing else{notice("请先完成轮廓的绘制。");return}
        if trimming{changeTrimMode(mode);return}
        if sketchBlank,let i=draft?.contours?.indices.last{activateContour(i)}
        guard let f=draft,!sketchBlank else{notice("请先绘制草图实体。");return}
        do{
            let g=try f.unifiedNetwork()
            curves.clear()
            curves.preview=g
            curves.trim=TrimChoice(mode:mode,original:f,history:sketchUndo,redo:sketchRedo)
            sketchRedo=[]
            smartDimension=false;sketchTool="";quick=false;treeVisible=true;manager=1
            show(mode.prompt)
        }catch{notice(error.localizedDescription)}
    }
    func changeTrimMode(_ mode:TrimMode){
        curves.trim.mode=mode;curves.trim.limits=[];curves.trim.stroke=[];curves.trim.first=nil
        show(mode.prompt)
    }
    func finishTrim(cancel:Bool){
        guard trimming else{return}
        if cancel{
            draft=curves.trim.original;sketchUndo=curves.trim.history;sketchRedo=curves.trim.redo;sketchBlank=false
        }
        curves.clear();sketchFreedom=nil
        show(cancel ? "已取消剪裁":"剪裁完成，继续编辑草图。")
    }
    func setNetwork(_ g:SketchNetwork,undo:Bool=true,freedom:Int?=nil){
        guard var f=draft else{return}
        if undo{rememberSketch()}
        let others=curves.preview==nil ? f.contours:nil
        f.adopt(g);f.contours=others
        draft=f;sketchBlank=g.edges.isEmpty
        if trimming || pickingLinks{curves.preview=g}
        sketchFreedom=freedom;curves.picks=[]
    }
    func trimInput(_ first:UV,_ point:UV,end:Bool){
        guard var g=curves.preview else{return}
        if !end {
            if curves.trim.stroke.isEmpty{curves.trim.stroke=[first]}
            if let old=curves.trim.stroke.last,(old-point).mag*curveScale>=1{curves.trim.stroke.append(point)}
            return
        }
        var choice=curves.trim
        curves.trim.stroke=[]
        if choice.stroke.last != point{choice.stroke.append(point)}
        let mode=choice.mode,prior=g
        do{
            if mode == .power && choice.stroke.contains(where:{($0-first).mag*curveScale>3}){
                if let i=g.nearestEdge(first,skipGuides:choice.ignoreGuides),
                   g.curve(g.edges[i]).distance(first)*curveScale<5,
                   !g.curve(g.edges[i]).isCircle,
                   ((first-g.nodes[g.edges[i].a]).mag*curveScale<8 || (first-g.nodes[g.edges[i].b]).mag*curveScale<8),
                   !g.curve(g.edges[i]).contains(point),
                   g.curve(g.edges[i]).extensionDistanceForDrag(point,from:first) {
                    choice.mode = .extend
                    try g.trim(i,at:first,choice:choice,automatic:curves.automatic)
                }else{
                    let count=try g.powerTrim(choice.stroke,choice:choice,automatic:curves.automatic)
                    guard count>0 else{show("轨迹没有穿过可剪裁的曲线。");return}
                }
            }else{
                let need=mode == .corner ? 1:mode == .inside || mode == .outside ? 2:0
                let boundary=choice.limits.count<need
                guard let i=g.nearestEdge(point,ignoring:Set(choice.limits),skipGuides:(!boundary || mode == .corner) && choice.ignoreGuides),
                      g.curve(g.edges[i]).distance(point)*curveScale<14 else{show("请点选曲线。");return}
                if boundary {
                    curves.trim.limits.append(i);curves.trim.first=point
                    show(mode == .corner ? "点选第二条曲线要保留的一侧。":choice.limits.isEmpty ? "选择第二条边界。":"选择要剪裁的目标曲线。")
                    return
                }
                try g.trim(i,at:point,choice:choice,automatic:curves.automatic)
                if need==2 {
                    let shift=g.edges.count-prior.edges.count
                    curves.trim.limits=choice.limits.map{$0>i ? $0+shift:$0}
                }else{curves.trim.limits=[];curves.trim.first=nil}
            }
            guard g != prior else{show("所选部分已经到达边界。");return}
            setNetwork(g)
            let retained=Set(g.links.map(\.id))
            let lost=prior.links.filter{!retained.contains($0.id)}.count+(prior.pointRules?.count ?? 0)-(g.pointRules?.count ?? 0)
            show(lost>0 ? "已合并端点或解除失效关系，共 \(lost) 项。可撤销。":"剩余 \(g.edges.count) 条曲线 · 可继续剪裁或按 Enter 确定。")
        }catch{notice(error.localizedDescription)}
    }

    func beginLinks(){
        let selected=curves.selection==nil ? []:curves.picks
        curves.clear()
        guard let f=draft,!sketchBlank else{return}
        if let graph=try? f.unifiedNetwork(){curves.preview=graph;curves.picks=selected}
    }
    func selectCurve(_ p:UV,in g:SketchNetwork,edgeOnly:Bool=false)->SketchPick?{
        let view=sketchCamera.projection
        let q=view.screen(p.cg)
        func distance(_ a:UV)->Double{
            let b=view.screen(a.cg)
            return hypot(q.x-b.x,q.y-b.y)
        }
        if !edgeOnly {
            let ids=Set(g.edges.flatMap{$0.circle ? [$0.center!] : $0.indices})
            if let i=ids.min(by:{distance(g.nodes[$0])<distance(g.nodes[$1])}),distance(g.nodes[i])<8{return .vertex(i)}
        }
        if let i=g.nearestEdge(p),distance(g.curve(g.edges[i]).nearest(p))<12{return .edge(i)}
        return nil
    }
    func linkPick(_ p:UV){
        guard let g=curves.preview,let selected=selectCurve(p,in:g) else{curves.picks=[];show("选择直线、圆、弧或端点。");return}
        if let i=curves.picks.firstIndex(of:selected){curves.picks.remove(at:i)}
        else{
            if curves.picks.count==3{curves.picks=[]}
            curves.picks.append(selected)
        }
        show("已选 \(curves.picks.count) 个对象，点左侧关系应用。")
    }
    func applyLink(_ kind:LinkKind,to picks:[SketchPick]?=nil,value:Double?=nil){
        guard var g=editableNetwork else{return}
        do{
            let count=try g.constrain(kind,picks ?? curves.picks,goal:value)
            setNetwork(g,freedom:count)
            show("已应用"+kind.rawValue+" · 剩余 \(count) 个自由度")
        }catch{notice(error.localizedDescription)}
    }
    func unlinkPoint(_ id:String){
        guard var g=editableNetwork else{return}
        do{
            g.pointRules?.removeAll{$0.id==id}
            let n=try g.solve()
            setNetwork(g,freedom:n);show("已移除点约束。")
        }catch{notice(error.localizedDescription)}
    }
    func unlink(_ id:UUID){
        guard var g=editableNetwork else{return}
        do{
            g.links.removeAll{$0.id==id}
            let n=try g.solve()
            setNetwork(g,freedom:n);show("关系已删除")
        }catch{notice(error.localizedDescription)}
    }

    // Show the same snap targets as the commit path, including older
    // parametric contours. Convert those contours only on actual contact.
    var drawingNetwork:SketchNetwork{
        let current=draft?.net ?? SketchNetwork()
        guard curves.inferRelations,var all=draft,all.contours?.isEmpty==false else{return current}
        all.net=current
        return (try? all.unifiedNetwork()) ?? current
    }
    func drawPoint(_ p:UV,in g:SketchNetwork,from start:UV?=nil)->UV{
        let grid=sketchStep
        var q=UV((p.x/grid).rounded(),(p.y/grid).rounded())*grid
        guard curves.inferRelations else{return q}
        // Preserve the lowest-index tie break without sorting or allocating
        // a set of vertices on every pointer sample.
        var closest=Int.max,distance=Double.infinity
        func consider(_ index:Int){
            let d=simd_length_squared(g.nodes[index]-p)
            if d<distance || (d==distance && index<closest){closest=index;distance=d}
        }
        for edge in g.edges{
            if !edge.circle{consider(edge.a);consider(edge.b)}
            if let center=edge.center{consider(center)}
        }
        if closest != Int.max && sqrt(distance)*curveScale<8{return g.nodes[closest]}
        if p.mag*curveScale<7{return .zero}
        if let start,drawingLine && !curves.line.tangent{
            if abs(q.x-start.x)*curveScale<5{q.x=start.x}
            if abs(q.y-start.y)*curveScale<5{q.y=start.y}
        }
        if drawingCurve,let i=g.nearestEdge(q),g.edges[i].source==nil{
            let curve=g.curve(g.edges[i])
            let hit=curve.nearest(q)
            if (p-hit).mag*curveScale<6{return hit}
        }
        return q
    }
    func placeCurve(_ first:UV,_ last:UV,end:Bool){
        guard var f=draft else{return}
        var g=f.net ?? SketchNetwork()
        let dragged=(last-first).mag*curveScale>3
        if curves.placing.isEmpty && dragged && drawingLine{
            curves.dragLine=true;curves.placing=[drawPoint(first,in:drawingNetwork)]
        }
        if !end{curves.cursor=last;return}
        let targets=drawingNetwork
        let separate=curves.dragLine
        curves.dragLine=false
        let raw=drawPoint(last,in:targets,from:curves.placing.last)
        guard let start=curves.placing.first else{
            curves.placing=[raw];curves.cursor=raw;show("指定下一点。");return
        }
        guard let lastPoint=curves.placing.last,(raw-lastPoint).mag>1e-6 else{show("请指定不同的点。");return}
        if sketchTool=="arc" && curves.placing.count==1{curves.placing.append(raw);show("指定圆弧终点。");return}
        let segment:PlanarCurve
        do{segment=try nextSegment(start,raw,in:g)}catch{show(error.localizedDescription);return}
        let a=segment.a,q=segment.b
        guard segment.length>1e-6 else{show("请选择不同的端点。");return}
        if targets.edges.dropFirst(g.edges.count).contains(where:{edge in
            let c=targets.curve(edge)
            return c.distance(a)<1e-7 || c.distance(q)<1e-7 || c.center==a || c.center==q
        }){
            g=targets;f.contours=nil
        }
        let joined=g.edges.contains{e in !e.circle && (g.nodes[e.a]==q || g.nodes[e.b]==q)}
        do{
            let tangent=curves.line.tangent ? tangentSource(a,in:g):nil
            g.append(segment,guide:curves.line.construction)
            if let tangent{
                g.links.append(try g.link(.tangent,[.edge(tangent),.edge(g.edges.count-1)]))
            }else if segment.center==nil{
                if (curves.inferRelations || curves.line.direction != .free) && (abs(a.y-q.y)<1e-8 || abs(a.x-q.x)<1e-8){
                    let kind:LinkKind=abs(a.y-q.y)<1e-8 ? .horizontal:.vertical
                    let link=try g.link(kind,[.edge(g.edges.count-1)])
                    g.links.append(link)
                }
            }
            if drawingLine && !segment.infinite && (curves.line.dimension || (curves.line.direction != .free && curves.line.length>0)) && segment.center==nil{
                g.links.append(try g.link(.length,[.edge(g.edges.count-1)],goal:segment.length))
            }
            if curves.inferRelations,let last=g.edges.last{
                let previous=Array(g.edges.indices.dropLast())
                g.attach(last.a,to:previous)
                g.attach(last.b,to:previous)
            }
            let freedom=try g.solve()
            rememberSketch()
            let siblings=f.contours
            f.adopt(g);f.contours=siblings
            draft=f;sketchFreedom=freedom;sketchBlank=false
            curves.line.tangent=false;curves.line.away=false;curves.cursor=nil
            if displayOptions.singleCommand{endEntity()}
            else if joined || separate || curves.line.midpoint || segment.infinite{endChain()}
            else{curves.placing=[g.nodes[g.edges.last!.b]];show("单击继续，A 切换相切圆弧，双击结束链。")}
        }catch{notice(error.localizedDescription)}
    }
    func networkInput(_ a:UV,_ p:UV,end:Bool){
        guard var f=draft,let net=f.net else{return}
        if curves.dragPick==nil{
            guard let hit=selectCurve(a,in:net) else{curves.picks=[];return}
            curves.dragPick=hit;curves.picks=[hit]
        }
        defer{if end{curves.dragStart=nil;curves.dragPick=nil}}
        guard let pick=curves.dragPick,(p-a).mag*curveScale>3 || curves.dragStart != nil else{return}
        if curves.dragStart==nil{curves.dragStart=net;rememberSketch()}
        guard var g=curves.dragStart else{return}
        let delta=drawPoint(p,in:g)-drawPoint(a,in:g)
        let ids=g.fixedNodes([pick])
        for i in ids{g.nodes[i]+=delta}
        do{
            let locks=ids.map{Relation(type:0,a:$0,goal:g.nodes[$0].x,aux:g.nodes[$0].y)}
            _=try g.solve(extra:locks)
            let n=try g.solve()
            f.net=g;draft=f;sketchFreedom=n
            if end{show("已移动所选草图实体。")}
        }catch{if end{notice("移动受已有几何关系限制。")}}
    }
    func modifySelectedCurve(delete:Bool){
        let indices=curves.picks.compactMap{if case .edge(let i)=$0{return i};return nil}
        guard var f=draft,var net=curves.selection ?? f.net,!indices.isEmpty,indices.allSatisfy(net.edges.indices.contains) else{
            show("请先选择一条线或圆弧。");return
        }
        do {
            for i in indices.sorted(by:>){
                if delete{try net.removeEdge(i)}else{net.edges[i].infinite=nil;net.edges[i].guide.toggle()}
            }
            rememberSketch()
            if curves.selection != nil{f.adopt(net)}else{f.net=net}
            clearSketchSelection();draft=f;sketchFreedom=nil
            sketchBlank=net.edges.isEmpty
            if sketchBlank,let last=f.contours?.indices.last{activateContour(last)}
            show(delete ? "已删除线段。":"已切换构造几何体。")
        }catch{notice(error.localizedDescription)}
    }
}
