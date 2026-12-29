import SwiftUI

extension Material {
    var valid:Bool {
        density.isFinite && density>0 && density<1e5 && !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
}

extension Project {
    func material(for key:String)->Material? {bodyMaterials?[key] ?? material}
    mutating func assign(_ value:Material?,to ids:Set<String>,replaceAll:Bool=false){
        if ids.isEmpty {
            material=value
            if replaceAll{bodyMaterials=nil}
        }else{
            var assigned=bodyMaterials ?? [:]
            for key in ids{assigned[key]=value}
            bodyMaterials=assigned.isEmpty ? nil:assigned
        }
    }
}

struct PropertyMarker:Equatable {
    let xyz:SIMD3<Double>
    let section:Bool
    init?(_ result:Dict){
        guard let p=result["center"] as? [Double],p.count==3,p.allSatisfy({$0.isFinite}) else{return nil}
        section=result["isSection"] as? Bool==true
        guard section || result["mass"] is Double else{return nil}
        xyz=SIMD3(p[0],p[1],p[2])
    }
}

extension Studio {
    var solidSelection:Set<String> {
        Set(parts.filter{selectedBodies.contains($0.id) && ($0.surf["solids"] as? Int) != 0}.map(\.id))
    }
    func editMaterial(_ targets:Set<String> = [],recalculate:Bool=false){
        guard modeling,!busy,!hasCommand else{return}
        materialTargets=targets
        materialRecompute=recalculate
        panel="material"
    }
    func applyMaterial(_ value:Material?,to ids:Set<String>,replaceAll:Bool=false){
        guard modeling,!hasCommand,!busy,value?.valid != false else{return}
        var next=doc
        next.assign(value,to:ids,replaceAll:replaceAll)
        if doc != next {
            // Density does not affect the B-rep. Keep the current selection,
            // camera and display meshes, and retain a normal undo step.
            history.append(doc)
            if history.count>60{history.removeFirst()}
            future=[]
            doc=next;dirty=true
            show("材质已更新")
        }
        if materialRecompute {
            let hidden=panelData["includeHidden"] as? Bool ?? false
            afterSheet={ [weak self] in self?.massProperties(includeHidden:hidden) }
        }
        materialRecompute=false
        panel=""
    }
    func massProperties(includeHidden:Bool=false){
        guard !hasCommand,!busy else{return}
        let selection=selectedBodies
        let solids=(includeHidden ? parts:showing).filter{
            (selection.isEmpty || selection.contains($0.id)) && ($0.surf["solids"] as? Int) != 0
        }
        guard !solids.isEmpty else{notice("请先选择或显示具有体积的实体。");return}
        let ids=solids.map(\.id)
        var densities=Params()
        for id in ids{densities[id]=doc.material(for:id)?.density}
        run(["action":"mass","keys":ids,"densities":densities],"正在计算质量属性…"){[self] result in
            var data=result
            data["keys"]=ids;data["count"]=ids.count;data["includeHidden"]=includeHidden
            data["selected"] = !selection.isEmpty
            displayProperties(data)
        }
    }
    func sectionProperties(){
        guard !hasCommand,!busy else{return}
        guard let first=focus,first.face>=0,boxIDs.isEmpty else{
            notice("请选择一个平面，或按住 Ctrl 再选择一个共面的平面。");return
        }
        var request:Dict=["action":"faceSection","id":first.id,"face":first.face]
        if let second,second.id != first.id || second.face != first.face {
            guard second.face>=0 else{notice("请选择同一平面上的面。");return}
            request["other"]=["id":second.id,"face":second.face] as Dict
        }
        let count=request["other"]==nil ? 1:2
        run(request,"正在计算截面属性…"){[self] result in
            var data=result;data["count"]=count
            displayProperties(data)
        }
    }
    private func displayProperties(_ data:Dict){
        panelData=data
        if propertyMarker != nil{propertyMarker=PropertyMarker(data)}
        panel="mass"
        show(data["isSection"] as? Bool==true ? "截面属性已更新":"质量属性已更新")
    }
}

struct MaterialPanel:View{
    @ObservedObject var s:Studio
    @State private var name=""
    @State private var input=""
    @State private var mode=0
    private var targets:Set<String>{mode==1 ? s.materialTargets:[]}
    private var entered:Material{
        let normalized=input.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
        return Material(name:name.trimmingCharacters(in:.whitespacesAndNewlines),density:Double(normalized) ?? 0)
    }
    private func setMaterial(_ value:Material){name=value.name;input=String(value.density)}
    private func update(_ scope:Int){
        let keys=scope==1 ? s.materialTargets:[]
        let current=keys.compactMap{s.doc.material(for:$0)}
        if keys.isEmpty{
            if let value=s.doc.material {setMaterial(value)}
            else{name="";input=""}
        }else if current.count==keys.count,let first=current.first,current.allSatisfy({$0==first}){
            setMaterial(first)
        }else{name="";input=""}
    }
    private var scopeLabel:String{
        if mode==2{return "替换当前配置中所有单独指定的材质。"}
        if mode==0{return "单独指定过材质的实体仍然使用各自的材质。"}
        let names=s.parts.filter{targets.contains($0.id)}.map(\.name)
        return names.prefix(3).joined(separator:"、")+(names.count>3 ? " 等 \(names.count) 个实体":"")
    }
    private func save(_ value:Material?){s.applyMaterial(value,to:targets,replaceAll:mode==2)}
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{CommandIcon(id:"material");Text("编辑材质").font(.headline);Spacer();Text(s.doc.configurationName).foregroundStyle(.secondary)}
            Divider()
            Picker("应用到",selection:$mode){
                if !s.materialTargets.isEmpty{Text("选定实体 (\(s.materialTargets.count))").tag(1)}
                Text("当前配置默认材质").tag(0)
                if s.doc.bodyMaterials?.isEmpty==false{Text("当前配置全部实体").tag(2)}
            }.onChange(of:mode){_,value in update(value)}
            Text(scopeLabel).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            HStack{ForEach(Material.examples,id:\.name){v in Button(v.name){setMaterial(v)}}}
            Grid(alignment:.leading,horizontalSpacing:10,verticalSpacing:10){
                GridRow{Text("名称");TextField("材质名称",text:$name)}
                GridRow{Text("密度");TextField("g/cm³",text:$input);Text("g/cm³")}
            }
            Text("示例密度供估算使用。请按实际牌号填写密度，显示外观保持不变。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack{
                Button(mode==1 ? "使用默认材质":"移除材质"){save(nil)}
                Spacer()
                Button("取消"){s.materialRecompute=false;s.panel=""}.keyboardShortcut(.cancelAction)
                Button("应用"){save(entered)}.disabled(!entered.valid).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width:442).background(barColor).onAppear{
            mode=s.materialTargets.isEmpty ? 0:1
            update(mode)
        }
    }
}

extension OrbitView {
    func drawPropertyMarker(){
        guard let studio,let marker=studio.propertyMarker,!studio.sectionView,!studio.sketching,
              studio.exploded==0,studio.draft==nil else{return}
        let p=projection.project(marker.xyz)
        guard bounds.insetBy(dx:-10,dy:-10).contains(p) else{return}
        let circle=NSBezierPath(ovalIn:CGRect(x:p.x-8,y:p.y-8,width:16,height:16))
        NSColor.white.setFill();circle.fill()
        let dark=marker.section ? rgb("075BAB"):rgb("242424")
        dark.setFill()
        for a:CGFloat in [0,180] {
            let sector=NSBezierPath()
            sector.move(to:p);sector.appendArc(withCenter:p,radius:7,startAngle:a,endAngle:a+90)
            sector.close();sector.fill()
        }
        dark.setStroke();circle.lineWidth=1.4;circle.stroke()
        let cross=NSBezierPath()
        for a:Double in [-1,1]{
            cross.move(to:CGPoint(x:p.x+8*a,y:p.y));cross.line(to:CGPoint(x:p.x+13*a,y:p.y))
            cross.move(to:CGPoint(x:p.x,y:p.y+8*a));cross.line(to:CGPoint(x:p.x,y:p.y+13*a))
        }
        cross.stroke()
    }
}
