import SwiftUI

struct SurfaceRef:Codable,Equatable,Identifiable{
    var id=UUID()
    var owner:String
    var index:Int
    var edge=false
    var key:String{"surface."+id.uuidString}
    var record:Dict{["id":id.uuidString,"body":owner,edge ? "edge":"face":index]}
}
struct SurfaceRecipe:Codable,Equatable{
    var items=[SurfaceRef]()
    var bodies=[String]()
    var method="repair"
    var loop=true
    var keep=false
    var merge=true
    var both=false
    var solid=false
    func record(_ f:Feature)throws->Dict{
        guard surfaceTools.contains(f.kind),items.count<=4096,Set(items.map(\.id)).count==items.count,
              items.allSatisfy({!$0.owner.isEmpty && ((($0.edge ? 1:0))..<10000000).contains($0.index)}),
              Set(bodies).count==bodies.count,["remove","repair","fill"].contains(method),
              f.sketchID==nil || f.kind=="planar" else{throw StatusError("曲面操作或引用无效。")}
        return ["faces":items.filter{!$0.edge}.map(\.record),"edges":items.filter(\.edge).map(\.record),
                "method":method,"loop":loop,"keep":keep,"merge":merge,"solid":solid,"both":both,"bodies":bodies]
    }
}
let surfaceTools:Set<String>=["planar","fillSurface","knit","offsetSurface","thickCut","thicken","heal"]
extension Piece{
    var sheetBody:Bool{(surf["solids"] as? Int)==0 && !(surf["ends"] as? [Int] ?? []).isEmpty}
}
extension Feature {
    var edgeBoundary:Bool{kind=="planar" || kind=="fillSurface"}
    var surfaceHidden:Set<String>{
        guard let spec=surfaceSpec else{return []}
        switch kind{
        case "heal":return [target]
        case "knit":return spec.keep ? []:Set(spec.bodies)
        case "thicken":return spec.keep ? []:[target]
        case "thickCut":return spec.keep ? [other]:[other,target]
        default:return []
        }
    }
    mutating func clearSurfaceSelection(){
        for ref in surfaceSpec?.items ?? []{shapeLinks?[ref.key]=nil}
        surfaceSpec?.items=[]
    }
    mutating func setSurfaceSketch(_ sketch:Feature){
        clearSurfaceSelection()
        useSketch(sketch);target=""
    }
    mutating func selectSurface(_ hit:Pick){
        guard var recipe=surfaceSpec else{return}
        if kind=="knit"{
            if let i=recipe.bodies.firstIndex(of:hit.id){recipe.bodies.remove(at:i)}
            else{recipe.bodies.append(hit.id)}
            target=recipe.bodies.first ?? ""
        }else if kind=="thicken" || kind=="thickCut"{
            target=hit.id
        }else{
            let edge=edgeBoundary,index=edge ? hit.edge:hit.face
            guard index >= (edge ? 1:0) else{return}
            if let i=recipe.items.firstIndex(where:{$0.owner==hit.id && $0.index==index && $0.edge==edge}){
                shapeLinks?[recipe.items[i].key]=nil;recipe.items.remove(at:i)
            }else{
                if (!edge && hit.id != target) || (edge && recipe.loop){
                    clearSurfaceSelection();recipe.items=[]
                }
                if edge{sketchID=nil;planeID=nil;net=nil;contours=nil;detail=nil;relations=nil;points=[];basis=[]}
                target=hit.id;recipe.items.append(SurfaceRef(owner:hit.id,index:index,edge:edge))
            }
        }
        surfaceSpec=recipe
    }
}
extension Studio{
    func beginSurface(_ id:String){
        guard !hasCommand else{notice("请先完成当前操作。");return}
        let sheets=showing.filter(\.sheetBody)
        let src=focus?.id ?? (id=="heal" ? parts.first?.id:sheets.first?.id) ?? ""
        var f=Feature(id,nextName(tool(id).title),[:],src)
        f.surfaceSpec=SurfaceRecipe()
        if id=="planar",let sketch=selectedSketch{
            f.setSurfaceSketch(sketch)
        }else if id=="knit"{
            f.surfaceSpec?.bodies=sheets.map(\.id).filter(selectedBodies.contains)
            f.target=f.surfaceSpec?.bodies.first ?? ""
        }else if id=="thicken" || id=="thickCut"{
            guard let source=sheets.first(where:{$0.id==src}) ?? sheets.first else{notice("请选择开放或封闭曲面。");return}
            f.target=source.id;f.p["thickness"]=1
            if id=="thickCut"{
                let solids=showing.filter{!$0.sheetBody}
                guard let base=solids.first(where:{selectedBodies.contains($0.id)}) ?? solids.first else{notice("请选择要切除的实体。");return}
                f.other=base.id
            }
        }else{
            if id=="offsetSurface"{f.p["t"]=1}
            let picked=[focus,second].compactMap{$0}+morePicks
            if f.edgeBoundary{f.surfaceSpec?.loop=picked.filter{$0.edge>0}.count<=1}
            for hit in picked where f.edgeBoundary ? hit.edge>0:hit.face>=0 && hit.id==src{f.selectSurface(hit)}
            if id=="heal" && sheets.contains(where:{$0.id==src}){f.surfaceSpec?.method="remove"}
        }
        if id=="knit" || f.edgeBoundary || id=="heal"{f.p["sewTolerance"]=0.00001}
        showSurfacePreview=f.sketchID != nil || id=="thicken" || id=="thickCut" || id=="knit" && (f.surfaceSpec?.bodies.count ?? 0)>1 || !(f.surfaceSpec?.items.isEmpty ?? true)
        manager=1;treeVisible=true;editing=nil;draft=f
        show(f.name+" · 选择对象，检查预览后确认")
    }
    func pickSurface(_ hit:Pick?){
        guard var f=draft,f.surfaceSpec != nil,let hit,let body=parts.first(where:{$0.id==hit.id}) else{return}
        if f.kind=="thickCut" && !body.sheetBody{f.other=body.id;draft=f;return}
        if ["knit","thicken"].contains(f.kind) && !body.sheetBody{notice("请选曲面实体。");return}
        if f.edgeBoundary && hit.edge<=0{notice("请单击开口边线。");return}
        f.selectSurface(hit);draft=f
    }
    func surfacePreview(_ on:Bool){
        showSurfacePreview=on;previewMesh=nil;surfaceStats="";refreshPreview()
    }
}
struct SurfacePanel:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var recipe:SurfaceRecipe{f.surfaceSpec ?? SurfaceRecipe()}
    var sheets:[Piece]{s.parts.filter{$0.sheetBody && $0.id != f.id}}
    func flag(_ path:WritableKeyPath<SurfaceRecipe,Bool>)->Binding<Bool>{
        Binding(get:{recipe[keyPath:path]},set:{v in f.surfaceSpec?[keyPath:path]=v})
    }
    func value(_ key:String,_ label:String,_ n:Double)->some View{
        Scalar(title:label,value:Binding(get:{f.p[key] ?? n},set:{f.p[key]=$0})).equationStatus(s.doc,f.id,key)
    }
    func row(_ name:String,_ on:Bool,_ action:@escaping()->Void)->some View{
        Button(action:action){
            HStack{Image(systemName:on ? "checkmark.square.fill":"square");Text(name).lineLimit(1);Spacer()}
                .padding(4).frame(maxWidth:.infinity).background(on ? selectionBlue:Color.white).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func title(_ id:String)->String{s.parts.first{$0.id==id}?.name ?? s.doc.features.first{$0.id==id}?.name ?? id}
    @ViewBuilder var boundaries:some View{
        if f.kind=="planar"{
            Caption("边界草图")
            Picker("草图",selection:Binding(get:{f.sketchID ?? ""},set:{id in
                if let profile=f.earlier(in:s.doc).first(where:{$0.id==id}){
                    var op=f;op.setSurfaceSketch(profile);f=op;s.surfacePreview(true)
                }else{
                    var op=Feature(f.kind,f.name,["sewTolerance":0.00001],sheets.first?.id ?? "",f.id)
                    op.surfaceSpec=SurfaceRecipe();op.color=f.color;f=op;s.surfacePreview(false)
                }
            })){
                Text("选择边线").tag("")
                ForEach(f.earlier(in:s.doc).filter{$0.kind=="sketch"}){item in Text(item.name).tag(item.id)}
            }.labelsHidden()
        }
        if f.sketchID==nil{
            Caption(f.edgeBoundary ? "边界边线":"要操作的面")
            if f.edgeBoundary{
                Toggle("自动选择开口环",isOn:Binding(get:{recipe.loop},set:{v in
                    var op=f;op.clearSurfaceSelection();op.surfaceSpec?.loop=v;f=op;s.surfacePreview(false)
                }))
            }
            if f.kind != "heal" && (f.edgeBoundary && recipe.loop || f.kind=="offsetSurface") && !sheets.isEmpty{
                Picker("曲面实体",selection:Binding(get:{f.target},set:{id in
                    var op=f;op.clearSurfaceSelection();op.target=id;f=op
                })){
                    if !sheets.contains(where:{$0.id==f.target}){Text("选择曲面").tag(f.target)}
                    ForEach(sheets){item in Text(item.name).tag(item.id)}
                }.labelsHidden()
            }
            Button("在图形区选取"){s.surfacePreview(false)}
            VStack(spacing:1){
                if recipe.items.isEmpty{
                    Text(f.edgeBoundary ? (recipe.loop ? "单个开口可直接预览，多个开口请选择一条边。":"依次选择围成闭合环的边线。"):f.kind=="heal" ? "点击一个或多个面。":"选择实体面或整个曲面。").padding(5)
                }
                ForEach(recipe.items){item in
                    row((item.edge ? "边线":"面")+"<"+String(item.index+(item.edge ? 0:1))+">",true){
                        var op=f;op.shapeLinks?[item.key]=nil
                        op.surfaceSpec?.items.removeAll{$0.id==item.id};f=op
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).background(.white).border(blueInk)
            if !recipe.items.isEmpty{Button("清除选择"){f.clearSurfaceSelection();s.surfacePreview(false)}}
        }
    }
    @ViewBuilder var bodies:some View{
        Caption(f.kind=="knit" ? "要缝合的曲面":"要加厚的曲面")
        let keys=sheets.map(\.id)
        let saved=f.kind=="knit" ? recipe.bodies:[f.target]
        ForEach(keys+saved.filter{!keys.contains($0) && !$0.isEmpty},id:\.self){id in
            row(title(id),saved.contains(id)){f.selectSurface(Pick(id:id))}
        }
        if f.kind=="thickCut"{
            Picker("切除对象",selection:$f.other){
                ForEach(s.parts.filter{!$0.sheetBody}){piece in Text(piece.name).tag(piece.id)}
            }
        }
        if f.kind != "thickCut"{Toggle("形成实体",isOn:flag(\.solid)).help("曲面须完全封闭")}
        if f.kind != "knit" && !recipe.solid{
            Picker("方向",selection:Binding(get:{recipe.both ? 1:f.p["reverse"]==1 ? 2:0},set:{i in
                var op=f;op.surfaceSpec?.both=i==1;op.p["reverse"]=i==2 ? 1:0;f=op
            })){
                Text("一侧").tag(0);Text("两侧").tag(1);Text("另一侧").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            value("thickness",recipe.both ? "每侧厚度":"厚度",1)
        }
        Toggle("保留原曲面",isOn:flag(\.keep))
    }
    var body:some View{
        if f.kind=="heal"{
            Caption("选项")
            Picker("删除方式",selection:Binding(get:{recipe.method},set:{f.surfaceSpec?.method=$0})){
                Text("删除").tag("remove");Text("删除并修补").tag("repair");Text("删除并填充").tag("fill")
            }.pickerStyle(.radioGroup).labelsHidden()
        }
        if f.edgeBoundary || f.kind=="heal" || f.kind=="offsetSurface"{boundaries}else{bodies}
        if f.kind=="offsetSurface"{
            value("t","等距距离",1)
            Toggle("反向",isOn:Binding(get:{f.p["reverse"]==1},set:{f.p["reverse"]=$0 ? 1:0}))
            Button("复制曲面"){f.p["t"]=0}
        }
        if f.kind=="knit" || (f.kind=="heal" && recipe.method=="fill"){Toggle("合并相邻的同类面",isOn:flag(\.merge))}
        if f.p["sewTolerance"] != nil && f.sketchID==nil && !(f.kind=="heal" && recipe.method=="repair"){
            value("sewTolerance","公差",0.00001)
        }
        Toggle("显示预览",isOn:Binding(get:{s.showSurfacePreview},set:s.surfacePreview))
        if let error=s.edgeError{Text(error).foregroundStyle(.red)}
        else if s.showSurfacePreview{Text(s.surfaceStats).foregroundStyle(blueInk)}
    }
}
extension Project{
    static func sealedCase()->Project{
        let source=Feature("pad","安装板",["w":80,"h":40,"depth":10],"","block")
        var opening=Feature("heal","删除面1",["sewTolerance":0.00001],"block","open")
        opening.surfaceSpec=SurfaceRecipe(items:[SurfaceRef(owner:"block",index:5)],method:"remove")
        var lid=Feature("planar","平面区域1",["sewTolerance":0.00001],"block","lid")
        lid.surfaceSpec=SurfaceRecipe()
        var closed=Feature("knit","缝合曲面1",["sewTolerance":0.00001],"block","closed")
        closed.surfaceSpec=SurfaceRecipe(bodies:["block","lid"],solid:true)
        return Project(features:[source,opening,lid,closed],revision:27,assembly:false)
    }
}
