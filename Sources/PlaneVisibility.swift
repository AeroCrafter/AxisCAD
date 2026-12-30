import SwiftUI
import SceneKit

extension Studio {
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
