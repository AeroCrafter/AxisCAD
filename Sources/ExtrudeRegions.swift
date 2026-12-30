import SwiftUI
import AppKit
import simd

struct ExtrudeRegion: Identifiable {
    let id:String
    let parent:Int
    let area:Double
    let path:[SIMD3<Double>]
    init?(_ row:Dict){
        guard let key=row["key"] as? String,let owner=row["parent"] as? Int,
              let size=row["area"] as? Double,let points=row["path"] as? [[Double]],
              points.count>=3,points.allSatisfy({$0.count==3}) else{return nil}
        id=key;parent=owner;area=size
        path=points.map{SIMD3($0[0],$0[1],$0[2])}
    }
}

extension Feature {
    var supportsRegions:Bool{(kind=="pad" || kind=="cut") && sketchID != nil}
    func sharesSketchFrame(_ other:Feature)->Bool{
        other.kind=="sketch" && !other.skip && other.id != sketchID &&
        SketchPlane(self)==SketchPlane(other) && basis==other.basis &&
        planeID==other.planeID && other.supportID==nil
    }
    mutating func gatherSketches(_ source:Feature,prior:[Feature])throws{
        useSketch(source)
        guard let ids=extraSketchIDs else{return}
        guard supportsRegions,source.supportID==nil,Set(ids).count==ids.count else{
            throw StatusError("请重新选择同一基准面上的草图。")
        }
        var loops=contours ?? []
        for key in ids{
            guard let other=prior.first(where:{$0.id==key}),sharesSketchFrame(other) else{
                throw StatusError("其他草图已移除、压缩或更换基准面。")
            }
            loops.append(SketchContour(other))
            loops+=other.contours ?? []
        }
        guard loops.count<=100 else{throw StatusError("拉伸轮廓数量超限。")}
        contours=loops
    }
}

extension Project {
    // When the first explicit region is committed, give its driving loops durable
    // identities. Activating a different contour in the sketch swaps array slots.
    mutating func bindRegions(at index:Int){
        guard var keys=features[index].selectedRegions,keys.contains(where:{$0.hasPrefix("#")}) else{return}
        var slot=0
        func bind(_ detail:inout SketchDetail?){
            defer{slot+=1}
            let prefix="#\(slot)/"
            guard keys.contains(where:{$0.hasPrefix(prefix)}) else{return}
            if detail==nil{detail=SketchDetail()}
            for i in keys.indices where keys[i].hasPrefix(prefix){
                keys[i]=detail!.id.uuidString+"/"+String(keys[i].dropFirst(prefix.count))
            }
        }
        for id in features[index].linkedIDs{
            guard let i=features[..<index].firstIndex(where:{$0.id==id}) else{continue}
            bind(&features[i].detail)
            if var siblings=features[i].contours{
                for j in siblings.indices{bind(&siblings[j].detail)}
                features[i].contours=siblings
            }
        }
        features[index].selectedRegions=keys
    }
}

extension Studio {
    func updateRegions(previous:Feature?){
        guard let op=draft,op.supportsRegions,op.p["thin"] != 1,
              !(op.contours ?? []).isEmpty || op.hasNetwork else{
            if !regions.isEmpty || !regionProblem.isEmpty{regions=[];regionProblem="";orbit?.regionHover=nil}
            return
        }
        guard op.id != previous?.id || op.extraSketchIDs != previous?.extraSketchIDs ||
                op.p["thin"] != previous?.p["thin"] || op.contours != previous?.contours ||
                op.net != previous?.net else{return}
        orbit?.regionHover=nil
        do {
            let reply=AxisKernel().request(["action":"sketchRegions","feature":try op.request("")])
            if let error=reply["error"] as? String{throw StatusError(error)}
            regions=(reply["regions"] as? [Dict] ?? []).compactMap(ExtrudeRegion.init)
            regionProblem=""
        }catch{regions=[];regionProblem=error.localizedDescription}
    }
    var canPickRegion:Bool{
        !busy && !pickingLimit && !zoomBox && regions.count>1 && draft?.supportsRegions==true
    }
    var nestedPair:Bool{regions.count==2 && regions.contains{$0.parent>=0}}
    var regionOrder:[Int]{regions.indices.sorted{regions[$0].parent==regions[$1].parent ? $0<$1:regions[$0].parent<regions[$1].parent}}
    func regionName(_ i:Int)->String{
        if nestedPair{return regions[i].parent<0 ? "外框":"内部"}
        return "区域 "+String(i+1)
    }
    func setRegions(_ ids:[String]?){
        guard var op=draft,op.supportsRegions else{return}
        op.selectedRegions=ids?.isEmpty==true ? nil:ids
        draft=op;regionProblem="";orbit?.regionHover=nil
        show(op.selectedRegions==nil ? "按草图的内外轮廓拉伸":"已选择 \(op.selectedRegions!.count) 个区域 · 按住 ⌘ 或 Ctrl 加选")
    }
    func pickRegion(_ index:Int,adding:Bool){
        guard canPickRegion,regions.indices.contains(index) else{return}
        let key=regions[index].id
        var ids=adding ? draft?.selectedRegions ?? []:[]
        if ids.contains(key){ids.removeAll{$0==key}}else{ids.append(key)}
        setRegions(ids)
    }
    func toggleSketchSource(_ id:String){
        guard var op=draft,let primary=doc.activeFeatures.first(where:{$0.id==op.sketchID}) ?? stagedSketch else{return}
        var ids=op.extraSketchIDs ?? []
        if ids.contains(id){ids.removeAll{$0==id}}else{ids.append(id)}
        op.extraSketchIDs=ids.isEmpty ? nil:ids;op.selectedRegions=nil
        do{
            try op.gatherSketches(primary,prior:op.earlier(in:doc))
            draft=op
            show("已更新草图 · 选择要拉伸的区域")
        }catch{notice(error.localizedDescription)}
    }
}

extension OrbitView {
    private var regionPaths:[NSBezierPath]{
        guard let s=studio,s.canPickRegion else{return []}
        let view=projection
        return s.regions.map{r in
            let path=NSBezierPath()
            path.move(to:view.project(r.path[0]))
            for p in r.path.dropFirst(){path.line(to:view.project(p))}
            path.close();return path
        }
    }
    func regionAt(_ p:CGPoint)->Int?{
        guard let s=studio,s.canPickRegion,let f=s.draft,abs(simd_dot(f.supportNormal,projection.normal))>0.025 else{return nil}
        let paths=regionPaths
        let inside=paths.indices.filter{paths[$0].contains(p)}
        return inside.first{i in !inside.contains{s.regions[$0].parent==i}}
    }
    func drawRegionChoices(){
        guard let s=studio,s.canPickRegion else{return}
        let paths=regionPaths
        rgb("365B93").withAlphaComponent(0.85).setStroke()
        for p in paths{p.lineWidth=0.9;p.stroke()}
        guard let i=regionHover,paths.indices.contains(i) else{return}
        let cell=paths[i]
        for j in paths.indices where s.regions[j].parent==i{cell.append(paths[j])}
        cell.windingRule = .evenOdd
        rgb("FF9A18").withAlphaComponent(0.23).setFill();cell.fill()
        rgb("F28000").setStroke();cell.lineWidth=1.7;cell.stroke()
    }
}

struct RegionPicker:View {
    @ObservedObject var s:Studio
    let f:Feature
    var body:some View{
        let primary=s.doc.features.first{$0.id==f.sketchID} ?? s.stagedSketch
        let options=f.earlier(in:s.doc).filter{f.sharesSketchFrame($0)}
        let ids=f.selectedRegions ?? []
        PropertySection("所选轮廓"){
            HStack(spacing:5){
                CommandIcon(id:"treeSketch",size:16)
                Text(([primary?.name ?? "草图"]+options.filter{f.extraSketchIDs?.contains($0.id)==true}.map(\.name)).joined(separator:"、")).lineLimit(1)
                Spacer(minLength:1)
                if primary?.supportID==nil && !options.isEmpty{
                    Menu{
                        ForEach(options){other in
                            Toggle(other.name,isOn:Binding(get:{f.extraSketchIDs?.contains(other.id)==true},set:{_ in s.toggleSketchSource(other.id)}))
                        }
                    }label:{Text("添加草图")}.fixedSize().help("添加或移除同一基准面上的草图")
                }
            }.padding(4).background(selectionBlue).border(blueInk)
            if !s.regionProblem.isEmpty{Text(s.regionProblem).foregroundStyle(.red)}
            if s.regions.count>1{
                HStack(spacing:0){
                    if s.nestedPair{
                        ForEach(s.regionOrder,id:\.self){i in
                            option(s.regionName(i),[s.regions[i].id])
                        }
                    }
                    option("全部",s.regions.map(\.id))
                    Button("重置"){s.setRegions(nil)}.disabled(ids.isEmpty).padding(.horizontal,5)
                }.buttonStyle(.plain)
                if !s.nestedPair{
                    ForEach(s.regionOrder,id:\.self){i in
                        let r=s.regions[i]
                        Toggle(isOn:Binding(get:{ids.contains(r.id)},set:{_ in s.pickRegion(i,adding:true)})){
                            HStack{Text(s.regionName(i));Spacer();Text(fmt(r.area,2)+" mm²").foregroundStyle(.secondary)}
                        }.toggleStyle(.checkbox)
                    }
                }
                Text("点选图形区内的区域，⌘ 或 Ctrl 加选").font(.system(size:11)).foregroundStyle(.secondary)
            }
        }
    }
    func option(_ text:String,_ keys:[String])->some View{
        let active=f.selectedRegions.map{Set($0)==Set(keys)} ?? (s.nestedPair && text=="外框")
        return Button{s.setRegions(keys)}label:{
            Text(text).frame(maxWidth:.infinity).frame(height:23)
                .background(active ? selectionBlue:Color.white).border(active ? blueInk:lineColor)
                .contentShape(Rectangle())
        }
    }
}

struct ExtrusionManager:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var body:some View{
        VStack(alignment:.leading,spacing:4){
            ExtrudeDirections(s:s,f:$f)
            if !f.target.isEmpty && f.kind=="pad"{
                Toggle("合并结果",isOn:Binding(get:{f.p["merge"]==1},set:{f.p["merge"]=$0 ? 1:0}))
            }
            ThinOptions(f:$f).disabled(f.selectedRegions != nil || f.extraSketchIDs != nil || s.regions.count>1)
            RegionPicker(s:s,f:f)
            PropertySection("特征属性",open:false){
                TextField("特征名",text:$f.name)
                if !f.target.isEmpty,let target=s.parts.first(where:{$0.id==f.target}){
                    Text("对象   "+target.name).lineLimit(1)
                }
                if f.kind=="pad"{
                    HStack(spacing:6){
                        ForEach(palette,id:\.self){color in
                            Button{f.color=color}label:{
                                Circle().fill(Color(nsColor:rgb(color))).frame(width:16,height:16)
                                    .overlay(Circle().stroke(.white,lineWidth:f.color==color ? 3:0).padding(2))
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }
        }.font(.system(size:12)).controlSize(.small).toggleStyle(.checkbox).padding(8)
    }
}
