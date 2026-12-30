import Foundation

/// Original SOLIDWORKS numbers remain stable across independent opens and saves.
/// The separate .brep is only a witness for the geometry check. No imported
/// solid or triangulation becomes part of the resulting feature history.
struct NativeReplay: Decodable {
    struct Ref: Decodable {
        let uv:[Double]?
        let edge:Int?

        func pick(in g:SketchNetwork,center:Bool=false)->SketchPick? {
            if let edge, g.edges.indices.contains(edge){
                if center,let node=g.edges[edge].center{return .vertex(node)}
                return .edge(edge)
            }
            guard let uv,uv.count==2 else{return nil}
            let pt=UV(uv[0],uv[1])
            // A curve seam is not a point reference. Do not bind coincident but
            // independent vertices by an arbitrary array index.
            let ids=g.nodes.indices.filter{(g.nodes[$0]-pt).mag<1e-6}
            guard ids.count==1,let id=ids.first else{return nil}
            return .vertex(id)
        }
    }

    struct Rule: Decodable {
        let kind:String
        let name:String?
        let value:Double?
        let picks:[Ref]

        func link(in g:SketchNetwork)->SketchLink? {
            let items=picks.compactMap{$0.pick(in:g,center:kind=="distance")}
            guard items.count==picks.count,!items.isEmpty,items.count<=3,Set(items).count==items.count else{return nil}
            let kinds:[String:LinkKind]=[
                "vertical":.vertical, "horizontal":.horizontal, "horizontal points":.horizontal,
                "vertical points":.vertical, "tangent":.tangent, "same length":.equal, "fixed":.fixed,
                "parallel":.parallel, "perpendicular":.perpendicular, "coincident":.coincident,
                "at middle":.midpoint, "concentric":.concentric, "at intersection":.intersection,
                "collinear":.collinear, "symmetric":.symmetric, "coradial":.coradial,
                "diameter":.radius, "radius":.radius, "angle":.angle
            ]
            let choices:[LinkKind]
            if kind=="distance"{choices=[.length,.distance,.dx,.dy]}
            else if let item=kinds[kind]{choices=[item]}
            else{return nil}
            for type in choices {
                guard let link=try? g.link(type,items) else{continue}
                if let value {
                    let factor=kind=="diameter" ? 2.0:1.0
                    guard abs(abs(link.value)*factor-abs(value))<1e-5 else{continue}
                }
                return link
            }
            return nil
        }
    }

    struct Step: Decodable {
        let number,name,kind:String
        let profile:String?
        let params:Params?
        let basis:[Double]?
        let edges:[[Double]]?
        let guides:[Bool]?
        let links:[Rule]?
        let pairs:[[[[Double]]]]?
        var id:String{"sw." + number}

        func sketch()throws->Feature{
            guard let basis,let edges,let guides,guides.count==edges.count else{
                throw SWFailure("原始草图几何不完整。")
            }
            var sketch=try NativeProfile.sketch(edges,guides,basis,name)
            sketch.id=id
            guard var graph=sketch.net else{throw SWFailure("缺少原始草图轮廓。")}
            for rule in links ?? [] {
                if let link=rule.link(in:graph),!graph.links.contains(where:{
                    $0.kind==link.kind && Set($0.picks)==Set(link.picks)
                }) {graph.links.append(link)}
            }
            try graph.validate()
            sketch.net=graph
            return sketch
        }
    }

    let steps:[Step]
    let fields:[NativeDepth.Field]
    let configuration:String
    var identities:[String]{steps.map{$0.number+"|"+$0.kind+"|"+$0.name+"|"+($0.profile ?? "")}}

    func verifiedProject(proof:URL,in folder:URL)throws->Project{
        guard (2...160).contains(steps.count),Set(steps.map(\.id)).count==steps.count else{
            throw SWFailure("原始特征编号缺失或重复。")
        }
        var features=[Feature](),owner="",pairs=[String:[[[[Double]]]]]()
        for step in steps {
            if step.kind=="sketch" {
                features.append(try step.sketch())
                continue
            }
            guard ["pad","cut","revolve","fillet","chamfer"].contains(step.kind),let params=step.params else{
                throw SWFailure("特征类型暂时不能重建。")
            }
            var f=Feature(step.kind,step.name,params,owner,step.id)
            if let profile=step.profile {
                guard let sketch=features.first(where:{$0.id=="sw."+profile && $0.kind=="sketch"}) else{
                    throw SWFailure("找不到原始草图。")
                }
                f.useSketch(sketch)
            }
            if let selection=step.pairs{pairs[f.id]=selection}
            if owner.isEmpty{owner=f.id}
            features.append(f)
        }
        var doc=Project(features:features,revision:18,assembly:false)
        let result=try Self.verify(&doc,proof:proof,in:folder,pairs:pairs)
        guard let resolved=result["resolved"] as? [String:[Int]],Set(resolved.keys)==Set(pairs.keys) else{
            throw SWFailure("无法核对原有边线。")
        }
        for i in doc.features.indices{
            guard let selected=resolved[doc.features[i].id],let first=selected.first,
                  let r=doc.features[i].p["r"] else{continue}
            doc.features[i].p["edge"]=Double(first)
            if selected.count>1{
                doc.features[i].extraEdges=selected.dropFirst().map{ExtraEdge(edge:$0,radius:r)}
            }
        }
        return doc
    }

    @discardableResult
    static func verify(_ doc:inout Project,proof:URL,in folder:URL,pairs:[String:[[[[Double]]]]]=[:])throws->Dict{
        var build=try doc.buildRequest(in:folder)
        build["action"]="verifyNativeHistory"
        build["proof"]=proof.path
        build["pairs"]=pairs
        let result=AxisKernel().request(build)
        if let reason=result["error"] as? String{throw SWFailure(reason)}
        guard result["overlap"] as? Double != nil else{throw SWFailure("缺少原始实体验证。")}
        return result
    }
}
