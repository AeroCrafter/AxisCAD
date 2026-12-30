import SwiftUI
import simd

extension Feature {
    mutating func clearMount(){
        convertInner=nil;supportID=nil
        p["supportFace"]=nil
        shapeLinks?.removeValue(forKey:"supportFace")
        if shapeLinks?.isEmpty==true {shapeLinks=nil}
    }
    mutating func mount(on hit:Pick){
        guard hit.face>=0,basis.count==9 else{return}
        clearMount();planeID=nil
        supportID=hit.id;p["supportFace"]=Double(hit.face)
    }
    // Standard planes store world x/y/z. Picked planes store local U/V.
    // Move every loop independently without changing its dimensions or point data.
    private func movedParameters(_ values:Params,to next:Feature)->Params {
        var result=values
        let xyz=SIMD3(values["x"] ?? 0,values["y"] ?? 0,values["z"] ?? 0)
        let axis=Int(values["axis"] ?? p["axis"] ?? 0)
        let u=basis.count==9 ? SIMD3(basis[3],basis[4],basis[5]) : (axis==2 ? SIMD3(0,1,0):SIMD3(1,0,0))
        let v=basis.count==9 ? SIMD3(basis[6],basis[7],basis[8]) : (axis==0 ? SIMD3(0,1,0):SIMD3(0,0,1))
        let du=simd_dot(xyz,u)+(values["du"] ?? 0),dv=simd_dot(xyz,v)+(values["dv"] ?? 0)
        let dest=Int(next.p["axis"] ?? 0)
        for key in ["x","y","z","du","dv"]{result[key]=nil}
        result["axis"]=Double(dest)
        if next.basis.isEmpty{
            result[dest==2 ? "y":"x"]=du;result[dest==0 ? "y":"z"]=dv
        }else{
            result["du"]=du;result["dv"]=dv
        }
        return result
    }
    mutating func moveProfile(to plane:Feature){
        let props=movedParameters(p,to:plane)
        let loops=contours?.map { source -> SketchContour in
            var loop=source
            loop.p=movedParameters(source.p,to:plane)
            return loop
        }
        contours=loops;p=props
        clearMount()
        basis=plane.basis;planeID=plane.planeID
        if let owner=plane.supportID{
            supportID=owner;p["supportFace"]=plane.p["supportFace"]
            if let mark=plane.shapeLinks?["supportFace"] {shapeLinks=["supportFace":mark]}
            target=owner
        }
    }
    mutating func useDatum(_ reference:ReferencePlane){
        var destination=Feature("sketch")
        destination.p["axis"]=Double(reference.rawValue)
        moveProfile(to:destination)
    }
}

struct SketchPlaneEdit {
    enum Scope:Int,CaseIterable {case current,all,specified}
    var scope:Scope = .current
    var names=Set<String>()
    var cleared=false
}

extension Project {
    // Rebuild each requested sibling in a private kernel. Nothing is committed
    // to the open project until every selected configuration has succeeded.
    func applyingPlane(_ replacement:Feature,to names:Set<String>,in folder:URL)throws->Project{
        let original=configurationName
        guard !names.isEmpty,names.isSubset(of:Set(configurationNames)) else{
            throw StatusError("请选择要修改的配置。")
        }
        var trial=self
        func place(_ feature:Feature,in part:inout Project)throws->Feature {
            guard let ix=part.activeFeatures.firstIndex(where:{$0.id==feature.id && $0.kind=="sketch" && !$0.skip}) else{
                throw StatusError("缺少该草图，或草图已压缩、已回退。")
            }
            part.features[ix].moveProfile(to:feature)
            let request=try part.buildRequest(in:folder)
            let result=AxisKernel().request(request)
            if let error=result["error"] as? String{throw StatusError(error)}
            _=part.acceptLinks(result)
            return part.features[ix]
        }
        // Obtain a geometric link in the configuration the user actually picked.
        // The same face can have different ordinals in another configuration.
        var master=self
        let source=try place(replacement,in:&master)
        if names.contains(original){trial=master}
        for name in names.sorted() where name != original {
            do{
                try trial.switchConfig(name)
                _=try place(source,in:&trial)
                try trial.switchConfig(original)
            }catch{throw StatusError("配置「"+name+"」 · "+error.localizedDescription)}
        }
        return trial
    }
    static func guideBush()->Project {
        let base=Feature("pad","底板",["w":80,"h":40,"depth":12],"","plate")
        var hole=Feature("hole","偏置通孔",["x":28,"d":8,"through":1],"plate","pilot")
        hole.skip=true
        var sketch=Feature("sketch","草图1",["axis":0,"profile":1,"d":20],"plate","profile")
        sketch.basis=[0,0,12,1,0,0,0,1,0]
        sketch.mount(on:Pick(id:"plate",face:5))
        sketch.contours=[SketchContour(Feature("sketch","",["profile":1,"d":8]))]
        var top=Feature("pad","凸台-拉伸1",["depth":6,"merge":1],"plate","boss")
        top.useSketch(sketch)
        return Project(features:[base,hole,sketch,top],revision:18)
    }
}

extension Studio {
    var supportDatums:[Feature]{
        guard let f=draft else{return []}
        return f.earlier(in:doc).filter{$0.kind=="reference"}
    }
    var currentSupport:String{
        guard let f=draft,planeEdit?.cleared != true else{return "选择平面或基准面"}
        if let owner=f.supportID,let index=f.p["supportFace"] {
            let name=doc.features.first{$0.id==owner}?.name ?? "实体"
            return "面<"+String(Int(index)+1)+"> @ "+name
        }
        if let id=f.planeID {return doc.features.first{$0.id==id}?.name ?? "基准面"}
        return f.planeTitle
    }
    func editSketchPlane(_ input:Feature){
        guard !busy,!hasCommand else{return}
        let id=input.sketchID ?? input.id
        guard let f=doc.activeFeatures.first(where:{$0.id==id && $0.kind=="sketch" && !$0.skip}) else{
            notice("请先解除草图压缩或将回退栏移到草图之后。");return
        }
        cancel();clearSelection()
        planeEdit=SketchPlaneEdit(names:[doc.configurationName])
        editing=f.id;manager=1;treeVisible=true;draft=f
        show("编辑草图平面 · 请选择基准面或平面")
    }
    func setSupport(_ source:Feature){
        guard planeEdit != nil,var f=draft,!busy else{return}
        f.moveProfile(to:source)
        planeEdit?.cleared=false;manager=1;draft=f
        show("草图基准面/面 · "+currentSupport)
    }
    func setSupportDatum(_ plane:ReferencePlane){
        clearSelection();selectedPlane=plane
        setSupport(Feature("sketch","",["axis":Double(plane.rawValue)]))
    }
    func setSupportDatum(_ datum:Feature){
        guard supportDatums.contains(where:{$0.id==datum.id}) else{
            notice("请选择草图之前且未压缩的基准面。");return
        }
        var next=Feature("sketch")
        next.planeID=datum.id;next.basis=datum.offsetBasis
        clearSelection();selectedFeature=datum.id;setSupport(next)
    }
    func pickSketchSupport(_ hit:Pick?){
        guard let hit,hit.face>=0,hit.edge==0,hit.vertex==0,let f=draft else{
            notice("请选择模型平面或基准面。");return
        }
        do{
            let (original,frame)=try priorReference(hit,for:f)
            guard frame.count==9 else{throw StatusError("请选择模型平面。")}
            var next=Feature("sketch")
            next.basis=frame;next.mount(on:original)
            clearSelection();focus=hit;setSupport(next)
        }catch{notice(error.localizedDescription)}
    }
    func confirmSketchPlane(){
        guard let edit=planeEdit,let f=draft,!busy else{return}
        guard !edit.cleared else{notice("请选择草图基准面或模型平面。");return}
        let names:Set<String>
        switch edit.scope{
        case .current:names=[doc.configurationName]
        case .all:names=Set(doc.configurationNames)
        case .specified:names=edit.names
        }
        guard !names.isEmpty else{notice("至少选择一个配置。");return}
        let source=doc
        if names==[doc.configurationName]{commitDraft();return}
        busy=true;show("检查所选配置…")
        let folder=temp
        queue.async{ [weak self] in
            let result=Result{try source.applyingPlane(f,to:names,in:folder)}
            DispatchQueue.main.async{ [weak self] in
                guard let self else{return}
                self.busy=false
                switch result{
                case .success(let model):self.rebuild(model)
                case .failure(let error):self.notice(error.localizedDescription);self.onDone?()
                }
            }
        }
    }
}

struct SketchPlaneManager:View {
    @ObservedObject var s:Studio
    @Binding var edit:SketchPlaneEdit
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:5){
                DeskGlyph("sketch","pencil.and.outline",20)
                Text("草图基准面").font(.system(size:13,weight:.medium));Spacer()
            }.padding(8)
            HStack{AcceptCancel(s:s);Spacer()}.padding(.horizontal,8).padding(.bottom,5)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:6){
                    Caption("草图基准面/面")
                    HStack(spacing:6){
                        DeskGlyph("reference","square.3.layers.3d",22)
                        HStack(spacing:3){
                            Menu{
                                ForEach(ReferencePlane.allCases){p in Button(p.title){s.setSupportDatum(p)}}
                                ForEach(s.supportDatums){d in Button(d.name){s.setSupportDatum(d)}}
                            }label:{Text(s.currentSupport).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)}
                            .menuStyle(.borderlessButton).frame(maxWidth:.infinity,alignment:.leading).help("选择基准面，也可直接单击模型平面")
                            if !edit.cleared{
                                Button{edit.cleared=true;s.clearSelection();s.previewMesh=nil}
                                label:{Image(systemName:"xmark").font(.system(size:10))}
                                .buttonStyle(.plain).help("清除选择")
                            }
                        }.padding(5).background(selectionBlue).border(blueInk)
                    }
                    if s.doc.configurationNames.count>1{
                        Caption("配置")
                        Picker("配置",selection:$edit.scope){
                            Text("此配置").tag(SketchPlaneEdit.Scope.current)
                            Text("所有配置").tag(SketchPlaneEdit.Scope.all)
                            Text("指定配置").tag(SketchPlaneEdit.Scope.specified)
                        }.labelsHidden().pickerStyle(.radioGroup)
                        if edit.scope == .specified{
                            VStack(alignment:.leading,spacing:3){
                                ForEach(s.doc.configurationNames,id:\.self){name in
                                    Toggle(name,isOn:Binding(get:{edit.names.contains(name)},set:{v in
                                        if v{edit.names.insert(name)}else{edit.names.remove(name)}
                                    }))
                                }
                            }.padding(6).frame(maxWidth:.infinity,alignment:.leading).border(lineColor)
                            HStack{
                                Button("所有"){edit.names=Set(s.doc.configurationNames)}
                                Button("重设"){edit.names=[s.doc.configurationName]}
                            }
                        }
                    }
                    if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
                }.padding(9)
            }
        }.font(.system(size:12))
    }
}
