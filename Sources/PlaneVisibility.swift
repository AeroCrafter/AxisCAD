import SwiftUI
import SceneKit

extension Studio {
    // A plane chosen for an active command must be consumed only once. In
    // particular, the second click must never toggle the new sketch off.
    func activateDatum(_ plane:ReferencePlane) {
        guard !busy,!hasCommand,!pickingMate,!pickingPair else{return}
        choosePlane(plane)
        if SketchGestures.current.normalOnly{goView(8)}else{trigger("sketch")}
    }
    func activateReference(_ f:Feature){
        guard !busy,!hasCommand,!f.skip,doc.activeFeatures.contains(where:{$0.id==f.id}) else{return}
        selectFeature(f)
        if SketchGestures.current.normalOnly{goView(8)}else{trigger("sketch")}
    }
    var sketchDatum:ReferencePlane?{
        guard sketching,let f=draft,f.basis.isEmpty,f.planeID==nil else{return nil}
        return ReferencePlane(rawValue:Int(f.p["axis"] ?? 0))
    }
    var supportTitle:String{
        if let id=draft?.planeID,let plane=doc.features.first(where:{$0.id==id}){return plane.name}
        return sketchDatum?.title ?? "草图基准面"
    }
    var supportVisible:Bool{
        if let plane=sketchDatum{return planeVisible(plane)}
        if let id=draft?.planeID{return referenceVisible(id)}
        return !hideSketchSupport
    }
    func setSupportVisible(_ visible:Bool){
        if let plane=sketchDatum{setPlane(plane,visible)}
        else if let id=draft?.planeID{setReference(id,visible)}
        else{hideSketchSupport = !visible}
    }
    func planeVisible(_ plane:ReferencePlane)->Bool{
        planeOverrides[plane] ?? (showPlanes || sketchDatum==plane)
    }
    func referenceVisible(_ key:String)->Bool{
        referenceOverrides[key] ?? ((showPlanes || (sketching && draft?.planeID==key)) && !doc.hidden.contains(key))
    }
    func setPlane(_ plane:ReferencePlane,_ visible:Bool){
        planeOverrides[plane]=visible
        if !visible && selectedPlane==plane{selectedPlane=nil}
        peekPlanes=false;orbit?.planeHover=nil
    }
    func setReference(_ id:String,_ visible:Bool){
        referenceOverrides[id]=visible
        if !visible && selectedFeature==id{clearSelection()}
        peekPlanes=false
    }
    func setPrimaryPlanes(_ visible:Bool){
        for p in ReferencePlane.allCases{setPlane(p,visible)}
    }
    func setAllPlanes(_ visible:Bool){
        showPlanes=visible;setPrimaryPlanes(visible)
        for f in doc.activeFeatures where f.kind=="reference"{setReference(f.id,visible)}
        hideSketchSupport = !visible
    }
    func planeMenu(_ plane:ReferencePlane)->NSMenu{
        let menu=NSMenu()
        if !hasCommand{
            menu.add("草图绘制"){[weak self] in self?.choosePlane(plane);self?.trigger("sketch")}
            menu.add("正视于    ⌘8"){[weak self] in self?.choosePlane(plane);self?.goView(8)}
            menu.add("等距基准面…"){[weak self] in self?.choosePlane(plane);self?.trigger("reference")}
        }
        menu.add(planeVisible(plane) ? "隐藏":"显示"){[weak self] in
            guard let self else{return}
            self.setPlane(plane,!self.planeVisible(plane))
        }
        return menu
    }
}

struct PlaneCommands:View{
    @ObservedObject var s:Studio
    var body:some View{
        if s.sketching{
            Toggle(s.supportTitle,isOn:Binding(get:{s.supportVisible},set:s.setSupportVisible))
        }
        Toggle("基准面",isOn:Binding(get:{s.showPlanes || ReferencePlane.allCases.contains(where:s.planeVisible)},set:s.setAllPlanes))
        Toggle("主要基准面",isOn:Binding(get:{ReferencePlane.allCases.allSatisfy(s.planeVisible)},set:s.setPrimaryPlanes))
        Menu("单独显示或隐藏"){
            ForEach(ReferencePlane.allCases){plane in
                Toggle(plane.title,isOn:Binding(get:{s.planeVisible(plane)},set:{s.setPlane(plane,$0)}))
            }
            ForEach(s.doc.activeFeatures.filter{$0.kind=="reference" && !$0.skip}){plane in
                Toggle(plane.name,isOn:Binding(get:{s.referenceVisible(plane.id)},set:{s.setReference(plane.id,$0)}))
            }
        }
    }
}

struct PlaneActionBar:View{
    @ObservedObject var s:Studio
    private func item(_ key:String,_ title:String,_ action:@escaping()->Void)->some View{
        Button(action:action){
            HStack(spacing:4){
                if key=="normal"{DeskGlyph("normal","viewfinder",17)}
                else{CommandIcon(id:key,size:17)}
                Text(title)
            }.padding(.horizontal,5).frame(height:25).contentShape(Rectangle())
        }.buttonStyle(ToolButtonStyle()).help(title).flowTarget("context."+key)
    }
    var body:some View{
        HStack(spacing:1){
            if let f=s.activeFeature,f.kind=="reference",!f.skip{
                item("reference","编辑基准面"){s.edit(f)}
            }
            item("sketch",s.selectedSketch==nil ? "草图绘制":"编辑草图"){s.trigger("sketch")}
            item("normal","正视于"){s.goView(8)}
            if s.selectedPlane != nil{item("reference","等距基准面"){s.trigger("reference")}}
            if s.selectedSketch != nil{
                item("pad","拉伸"){s.trigger("pad")}
                if !s.parts.isEmpty{item("cut","切除"){s.trigger("cut")}}
            }
        }.font(.system(size:12)).padding(2).background(Color.white.opacity(0.96)).border(lineColor)
    }
}
