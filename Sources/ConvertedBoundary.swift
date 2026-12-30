import Foundation

// Store the role and centre separately from the editable geometry. A click on
// a different loop reorders the editor slots. Face rebuilds can reorder wires
// independently, so sketch-array indices cannot identify extrusion regions.
struct BoundaryLocation:Codable,Equatable {
    let outer:Bool
    let center:UV
    let family:Int
    init(_ loop:Feature,outer:Bool){
        self.outer=outer
        family=loop.profileIndex
        if let g=loop.net {
            let box=g.bounds
            center=UV(box.midX,box.midY)
        }else if loop.profileIndex==3{
            var bounds=CGRect.null
            for p in loop.points{bounds=bounds.union(CGRect(x:p[0],y:p[1],width:0,height:0))}
            center=UV(bounds.midX,bounds.midY)
        }else{center=UV(loop.sketchOffset)}
    }
    // Only accept a mutually unique closest centre. A deleted or ambiguous
    // hole must not silently redirect a downstream operation to its neighbour.
    func nearest(in locations:[Self])->Int? {
        let candidates=locations.indices.filter{locations[$0].outer==outer && (outer || locations[$0].family==family)}
        if outer{return candidates.count==1 ? candidates[0]:nil}
        let distances=candidates.map{($0,(locations[$0].center-center).mag)}.sorted{$0.1<$1.1}
        guard let best=distances.first,best.1.isFinite else{return nil}
        if distances.count>1 && best.1+1e-6>=distances[1].1{return nil}
        return best.0
    }
}


extension Feature {
    var usesBoundaryGeometry:Bool {
        if convertInner != nil {return true}
        func projected(_ net:SketchNetwork?)->Bool {
            net?.edges.contains{($0.source?.kind ?? 0)>=10}==true
        }
        return projected(net) || contours?.contains(where:{projected($0.net)})==true
    }

    // Switching the active loop permutes the list without modifying geometry.
    func sameBoundary(as previous:Feature)->Bool {
        guard previous.id==id,previous.supportID==supportID,previous.basis==basis,
              previous.p["supportFace"]==p["supportFace"] else{return false}
        if SketchContour(previous)==SketchContour(self) && previous.contours==contours{return true}
        var rest=[SketchContour(previous)]+(previous.contours ?? [])
        for loop in [SketchContour(self)]+(contours ?? []) {
            guard let i=rest.firstIndex(of:loop) else{return false}
            rest.remove(at:i)
        }
        return rest.isEmpty
    }

    private static func boundaryLoop(_ row:Dict,basis:[Double])throws->Feature {
        let bad=StatusError("模型边界缺少曲线或端点，请检查所选平面。")
        guard let params=row["p"] as? Params,let mode=params["profile"] else{throw bad}
        var f=Feature("sketch","",params)
        f.basis=basis
        if mode==3{
            guard let points=row["points"] as? [[Double]],points.count>=3 else{throw bad}
            f.points=points
        }else if mode==8{
            guard let chain=row["chain"] as? [[Double]],!chain.isEmpty,chain.count<=4096 else{throw bad}
            var graph=SketchNetwork()
            for e in chain{
                guard e.allSatisfy({$0.isFinite && abs($0)<1e6}) else{throw bad}
                switch e.count {
                case 4:graph.append(PlanarCurve(a:UV(e[0],e[1]),b:UV(e[2],e[3])))
                case 6:graph.append(try PlanarCurve.arc(UV(e[0],e[1]),UV(e[2],e[3]),UV(e[4],e[5])))
                case 7...8195:
                    let curve=CurveSpan(kind:Int(e[0]),data:Array(e.dropFirst(3)),start:e[1],end:e[2])
                    try curve.verify()
                    guard let a=curve.samples.first,let b=curve.samples.last else{throw bad}
                    graph.append(PlanarCurve(a:a,b:(b-a).mag<1e-7 ? a:b,source:curve))
                default:throw bad
                }
            }
            guard try graph.paths(allowOpen:false).count==1 else{throw bad}
            f.adopt(graph)
        }else if mode != 0 && mode != 1{throw bad}
        return f
    }

    mutating func setBoundary(_ rows:[Dict],inner:Bool)throws{
        guard !rows.isEmpty,rows.count<=101 else{throw StatusError("模型边界数量无效。")}
        var loops=try rows.map{try Self.boundaryLoop($0,basis:basis)}
        if supportID != nil {
            let prior=([detail]+(contours ?? []).map(\.detail)).compactMap{$0}.filter{$0.boundary != nil}
            let old=prior.compactMap(\.boundary)
            let locations=loops.indices.map{BoundaryLocation(loops[$0],outer:$0==0)}
            for i in loops.indices{
                var mark=SketchDetail()
                if let j=locations[i].nearest(in:old),old[j].nearest(in:locations)==i{
                    mark.id=prior[j].id
                }
                mark.boundary=locations[i]
                loops[i].detail=mark
            }
        }
        guard kind=="sketch",let first=loops.first else{
            throw StatusError("找不到可转换的封闭轮廓。")
        }
        let index=p["supportFace"]
        p=first.p
        if supportID != nil{p["supportFace"]=index}
        points=first.points;net=first.net
        relations=nil;detail=first.detail
        contours=loops.count>1 ? loops.dropFirst().map(SketchContour.init):nil
        convertInner=supportID==nil ? nil:inner
    }

    mutating func refreshBoundary(in kernel:AxisKernel,prefix:[Dict])throws{
        guard let inner=convertInner else{return}
        guard kind=="sketch",let owner=supportID,planeID==nil,sketchID==nil,
              let index=p["supportFace"],index>=0,index.rounded()==index,basis.count==9 else{
            throw StatusError(name+" · 转换实体引用的支撑面无效。")
        }
        var sketch:Dict=["id":id,"kind":kind,"name":name,"basis":basis,"supportID":owner,
                         "target":target,"p":["supportFace":index]]
        sketch["shapeLinks"]=try shapeLinkRecords()
        let result=kernel.request(["action":"deriveBoundary","features":prefix,
                                   "boundary":sketch,"inner":inner,"trackSelections":true])
        guard let frame=result["basis"] as? [Double],frame.count==9,
              let links=result["links"] as? [String:Dict],let rows=result["loops"] as? [Dict] else{
            let why=result["error"] as? String ?? "原面或边界已丢失。"
            throw StatusError(name+" · 转换实体引用 · "+why)
        }
        basis=frame
        _=attachLinks(links)
        try setBoundary(rows,inner:inner)
    }
}

extension Studio {
    var displayedFreedom:Int?{
        if sketching && !sketchBlank && draft?.convertInner != nil && draft?.sketchPins?.isEmpty != false{return 0}
        return sketchFreedom
    }
    func unlinkBoundary(){
        guard sketching,draft?.convertInner != nil else{return}
        rememberSketch()
        draft?.convertInner=nil;sketchFreedom=nil
        show("已解除在边线上的关系。草图仍跟随支撑平面。")
    }
}

extension Project {
    static func linkedStrip()->Project {
        var body=Feature("pad","导向条",["profile":6,"span":42,"rotation":25,"d":22,"depth":8],"","base")
        body.contours=[SketchContour(Feature("sketch","",["profile":1,"d":8]))]
        var sketch=Feature("sketch","草图1",[:],body.id,"converted")
        sketch.basis=[0,0,8,1,0,0,0,1,0]
        sketch.mount(on:Pick(id:body.id,face:6))
        sketch.convertInner=true
        var pad=Feature("pad","凸台-拉伸1",["depth":5,"merge":1],body.id,"raised")
        pad.useSketch(sketch)
        return Project(features:[body,sketch,pad],revision:22,assembly:false)
    }
}
