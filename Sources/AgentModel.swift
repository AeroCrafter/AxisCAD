import Foundation

private extension Feature {
    // The editable keys match QuickEdit. A linked feature's profile belongs to
    // its sketch, and solved dimensions belong to their relations.
    var agentEditable: Params {
        guard !skip,!constrained,!linkedOffset else{return [:]}
        let keys=dims.filter{!profileKeys.contains($0) || sketchID==nil}
        return p.filter{keys.contains($0.key)}
    }
    var agentInfo: Dict {
        var item:Dict=["id":id,"kind":kind,"name":name,"suppressed":skip,"parameters":p,"editable":agentEditable]
        if !target.isEmpty{item["target"]=target}
        if !other.isEmpty{item["other"]=other}
        item["sketch"]=sketchID
        if kind=="sketch" && !points.isEmpty{item["points"]=points}
        return item
    }
}

extension Studio {
    func agentSnapshot(full:Bool=false)->Dict {
        var data:Dict=["document":basename,"type":documentKind.rawValue,"configuration":doc.configurationName,
                       "revision":agent.revision,"featureCount":doc.features.count,
                       "bodies":parts.map{piece -> Dict in
                           ["id":piece.id,"name":piece.name,"min":piece.lo,"max":piece.hi,
                            "visible":!doc.hidden.contains(piece.id) && (solo.isEmpty || solo==piece.id),
                            "fixed":isFixed(piece.id)]
                       }]
        if doc.rollbackBefore != nil {
            data["rollbackBefore"]=doc.rollbackBefore;data["activeFeatureCount"]=doc.activeCount
        }
        if full {
            let stop=doc.activeCount
            data["features"]=doc.features.enumerated().map{ i,f -> Dict in
                var record=f.agentInfo
                if doc.equations?.isEmpty==false{
                    record["editable"]=f.agentEditable.filter{!doc.equationDrives(f.id,$0.key)}
                }
                if i>=stop{record["rolledBack"]=true;record["editable"]=Params()}
                return record
            }
        }
        return data
    }

    func agentBody(_ id:String?)throws->String {
        if let id,showing.contains(where:{$0.id==id}){return id}
        if id==nil,showing.count==1{return showing[0].id}
        throw StatusError("请用 inspect 查询可见实体，并指定正确的 target。")
    }

    // Build a proposed Project only. Studio.rebuild commits it and updates the
    // viewport, undo stack and dirty marker together, after OCCT succeeds.
    func agentChange(_ command:String,_ args:Dict)throws -> (project:Project,feature:Feature,detail:String) {
        func string(_ key:String)->String?{args[key] as? String}
        func number(_ key:String,_ fallback:Double=0)->Double{(args[key] as? NSNumber)?.doubleValue ?? fallback}
        func exclude(_ keys:[String])throws{
            if let key=keys.first(where:{args[$0] != nil}){throw StatusError("当前操作不适用参数 \(key)")}
        }
        let plane=string("plane") ?? "xy"
        let axis:Double=plane=="xz" ? 1:plane=="yz" ? 2:0
        let origin:Params=["axis":axis,"x":number("x"),"y":number("y"),"z":number("z")]
        func location()->String{["x","y","z"].map{fmt(number($0))}.joined(separator:", ")}
        func target()throws->String{try agentBody(string("target"))}

        var next=doc
        var f:Feature
        var detail:String
        switch command {
        case "sketch":
            let profile=string("profile") ?? ""
            let types:[String:Double]=["rectangle":0,"circle":1,"ellipse":2,"polyline":3,"slot":6,"polygon":7]
            let dimensions=["rectangle":["width","height"],"ellipse":["width","height"],"circle":["diameter"],
                            "polyline":["points"],"slot":["span","diameter"],"polygon":["sides","diameter"]]
            guard let index=types[profile],let required=dimensions[profile] else{throw StatusError("未知的草图轮廓")}
            try exclude(["width","height","diameter","span","sides","points"].filter{!required.contains($0)})
            for key in required where args[key]==nil{throw StatusError("\(profile) 需要 \(key)")}
            f=Feature("sketch",nextName("草图"),origin)
            f.p["profile"]=index
            for (key,param) in ["width":"w","height":"h","diameter":"d","span":"span","sides":"sides"] where args[key] != nil{
                f.p[param]=number(key)
            }
            if let points=args["points"] as? [[Double]]{f.points=points}
            let shape=SketchContour(f).name
            detail=plane.uppercased()+" · "+shape+" "+(f.points.isEmpty ? f.summary+" mm":"\(f.points.count) 点")
        case "extrude","revolve":
            let source=string("sketch")
            guard let sketch=doc.activeFeatures.last(where:{$0.kind=="sketch" && !$0.skip && (source==nil || $0.id==source)}) else{
                throw StatusError("缺少有效的驱动草图，请先调用 sketch。")
            }
            let op=string("operation") ?? "new"
            if op=="new"{try exclude(["target"])}
            let body=op=="new" ? "":try target()
            let cut=op=="cut"
            if command=="extrude"{
                let depth=number("depth")
                guard abs(depth)>=0.0005 else{throw StatusError("拉伸深度不能为零")}
                f=Feature(cut ? "cut":"pad",nextName(cut ? "拉伸切除":"拉伸凸台"),["depth":depth,"through":0],body)
                detail=sketch.name+" · "+fmt(depth)+" mm"
            }else{
                let angle=number("angle",360)
                f=Feature("revolve",nextName(cut ? "旋转切除":"旋转凸台"),
                          ["angle":angle,"pivot":number("pivot"),"solid":1,"subtract":cut ? 1:0],body)
                detail=sketch.name+" · "+fmt(angle)+"°"
            }
            if op=="join"{f.p["merge"]=1;detail+=" · 合并"}
            f.useSketch(sketch)
        case "hole":
            f=Feature("hole",nextName("孔"),origin,try target())
            f.p["d"]=number("diameter")
            f.p["through"]=args["depth"]==nil ? 1:0
            if args["depth"] != nil{f.p["depth"]=number("depth")}
            let depth=f.p["through"]==1 ? "贯穿":"深 "+fmt(number("depth"))+" mm"
            detail="Ø"+fmt(number("diameter"))+" · "+depth+" · ("+location()+")"
        case "fillet","chamfer":
            let all=string("edges")=="all"
            f=Feature(command,nextName(tool(command).title),["r":number("radius"),"edges":all ? 3:1,"axis":axis],try target())
            detail=(all ? "全部边":["Z","Y","X"][Int(axis)]+" 向边")+" · "+fmt(number("radius"))+" mm"
        case "pattern":
            guard let seed=doc.activeFeatures.first(where:{$0.id==string("source") && $0.cutter && !$0.skip}) else{
                throw StatusError("请指定孔或拉伸切除的特征 ID")
            }
            let kind=string("mode") ?? "linear"
            f=Feature(kind,"",origin,try agentBody(seed.target))
            f.selectSource(seed)
            f.p["count"]=number("count")
            if kind=="linear" {
                try exclude(["plane","x","y","z","angle"])
                for key in ["dx","dy","dz"]{f.p[key]=number(key)}
                detail="步距 "+["dx","dy","dz"].map{fmt(number($0))}.joined(separator:", ")
            }else{
                try exclude(["dx","dy","dz"])
                f.p["angle"]=number("angle",360)
                detail=fmt(number("angle",360))+"°"
            }
            detail+=" · 共 "+fmt(number("count"))+" 个"
        case "move":
            let id=try target()
            guard !isFixed(id) else{throw StatusError("请先浮动该零部件。")}
            f=Feature("move",nextName("移动旋转"),[:],id)
            for key in ["x","y","z","rx","ry","rz"]{f.p[key]=number(key)}
            guard f.p.values.contains(where:{$0 != 0}) else{throw StatusError("请指定移动距离或旋转角度")}
            detail="("+location()+") mm · "+["rx","ry","rz"].map{fmt(number($0))+"°"}.joined(separator:", ")
        case "combine":
            let op=string("operation") ?? "union"
            let index=op=="cut" ? 1:op=="intersect" ? 2:0
            f=Feature("boolean",nextName("组合"),["op":Double(index)],try target())
            f.other=try agentBody(string("other"))
            guard f.target != f.other else{throw StatusError("请选择两个不同的实体。")}
            detail=["合并","相减","相交"][index]
        case "edit":
            let key=string("dimension") ?? ""
            guard let i=doc.activeFeatures.firstIndex(where:{$0.id==string("feature")}),
                  !doc.equationDrives(doc.features[i].id,key),let old=doc.features[i].agentEditable[key] else{throw StatusError("请从 inspect 返回的 editable 里选择可编辑尺寸。")}
            let value=number("value")
            guard old != value else{throw StatusError("该尺寸没有变化。")}
            if ["count","rows","sides"].contains(key),value.rounded() != value{throw StatusError("数量必须是整数。")}
            f=doc.features[i]
            f.p[key]=value
            next.features[i]=f
            detail=(dimNames[key] ?? key)+" · "+fmt(old)+" → "+fmt(value)
            return (next,f,detail)
        default:throw StatusError("不支持的建模操作")
        }
        next.insertFeature(f)
        return (next,f,detail)
    }
}
