import AppKit
import SwiftUI

extension Feature{
    var wizardWarning:String?{
        do{try checkWizard();return nil}catch{return error.localizedDescription}
    }
    mutating func clearSink(_ side:String){
        p[side+"Bore"]=nil;p[side+"Angle"]=nil
    }
}

extension Studio {
    func updateWizardSize(_ spec:WizardSize){
        guard var f=draft,f.kind=="hole" else{return}
        do{try f.applySize(spec);draft=f;show(f.holeLabel)}
        catch{notice(error.localizedDescription)}
    }
    func linkHoleSketch(_ sketch:Feature){
        guard let draft,draft.kind=="hole",draft.earlier(in:doc).contains(where:{$0.id==sketch.id}) else{
            notice("请在孔之前选择一个可用草图。");return
        }
        setLocations(HoleLocations(source:sketch.id,centers:sketch.profileIndex==1))
    }
    func setLocations(_ layout:HoleLocations){
        guard var f=draft,f.kind=="hole",let source=f.earlier(in:doc).first(where:{$0.id==layout.source}) else{return}
        do{
            try f.positionHoles(layout,sketch:source)
            draft=f;show("定位草图  "+source.name+"    "+String(f.points.count)+" 个孔")
            orbit?.guides.needsDisplay=true
        }catch{notice(error.localizedDescription)}
    }
    func detachLocations(){
        guard var f=draft,let link=f.holeLocations else{return}
        guard !f.points.isEmpty else{notice("请恢复至少一个位置。");return}
        f.detachHoles(from:doc.features.first{$0.id==link.source})
        draft=f;orbit?.guides.needsDisplay=true;show("保留当前孔位，已取消草图关联。")
    }
    func toggleHoleLocation(_ id:String){
        guard var layout=draft?.holeLocations else{return}
        if let i=layout.skipped.firstIndex(of:id){layout.skipped.remove(at:i)}
        else{layout.skipped.append(id)}
        setLocations(layout)
    }
}
extension OrbitView {
    var holeMarkers:[InstanceMarker]{
        guard let s=studio,s.holePage==1,let f=s.draft,f.holeLocations != nil,
              let rows=try? f.holeRows(s.doc) else{return []}
        let plane=SketchPlane(f),proj=projection
        return rows.enumerated().compactMap{index,row in
            let point=proj.project(plane.world(row.xy.cg))
            guard bounds.contains(point) else{return nil}
            return InstanceMarker(cell:ArrayCell(i:index,j:0),point:point,skipped:row.skipped,active:false)
        }
    }
    func toggleHoleMark(_ point:CGPoint)->Bool{
        guard let s=studio,s.holePage==1,let f=s.draft,f.holeLocations != nil else{return false}
        func gap(_ m:InstanceMarker)->CGFloat{hypot(point.x-m.point.x,point.y-m.point.y)}
        guard let m=holeMarkers.min(by:{gap($0)<gap($1)}),gap(m)<10,
              let rows=try? f.holeRows(s.doc),rows.indices.contains(m.cell.i) else{return false}
        s.toggleHoleLocation(rows[m.cell.i].id);return true
    }
}

struct HolePositionPanel:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var sources:[Feature]{f.earlier(in:s.doc).filter{$0.kind=="sketch"}}
    func flag(_ key:WritableKeyPath<HoleLocations,Bool>)->Binding<Bool>{
        Binding(get:{f.holeLocations?[keyPath:key] ?? false},set:{value in
            guard var layout=f.holeLocations else{return}
            layout[keyPath:key]=value
            if !layout.geometry{layout.construction=false}
            if let source=sources.first(where:{$0.id==layout.source}){
                let old=layout.skipped;layout.skipped=[]
                let ids=Set(((try? layout.stations(in:source)) ?? []).map(\.id))
                layout.skipped=old.filter(ids.contains)
                layout.stationKeys=nil;layout.priorCenters=nil
            }
            s.setLocations(layout)
        })
    }
    var body:some View{
        if !sources.isEmpty || f.holeLocations != nil{
            Caption("孔位置")
            Picker("现有 2D 草图",selection:Binding(get:{f.holeLocations?.source ?? ""},set:{id in
                if let q=sources.first(where:{$0.id==id}){s.linkHoleSketch(q)}else{s.detachLocations()}
            })){
                Text("手动定位").tag("")
                ForEach(sources){item in Text(item.name).tag(item.id)}
            }.labelsHidden().help("现有 2D 草图")
            if f.holeLocations==nil{Text("选择现有 2D 草图或在设计树中点选草图。").font(.caption).foregroundStyle(infoGray)}
        }
        if let layout=f.holeLocations{
            Caption("草图选项")
            Toggle("在草图几何体上生成实例",isOn:flag(\.geometry))
            Toggle("包括构造几何体",isOn:flag(\.construction)).disabled(!layout.geometry)
            Toggle("包括圆心和圆弧中心",isOn:flag(\.centers))
            if let rows=try? f.holeRows(s.doc){
                Caption("要跳过的实例")
                Text("单击孔口标记可跳过或恢复该位置。").font(.caption).foregroundStyle(infoGray)
                HStack{
                    Text("保留 "+String(f.points.count)+" / "+String(rows.count));Spacer()
                    Button("全部恢复"){var q=layout;q.skipped=[];s.setLocations(q)}.disabled(layout.skipped.isEmpty)
                }
                ScrollView{
                    LazyVStack(spacing:1){
                        ForEach(rows){row in
                            Button{s.toggleHoleLocation(row.id)}label:{
                                HStack{
                                    Image(systemName:row.skipped ? "circle.slash":"circle.fill").foregroundStyle(row.skipped ? infoGray:blueInk)
                                    Text("("+fmt(row.xy.x)+", "+fmt(row.xy.y)+")").monospacedDigit()
                                    Spacer()
                                    if row.skipped{Text("跳过").foregroundStyle(infoGray)}
                                }.padding(3).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height:min(CGFloat(rows.count)*24+6,150)).background(.white).border(blueInk)
            }
            Button("取消关联并保留孔位"){s.detachLocations()}
        }
    }
}

extension Project{
    static func wizardPlate()->Project{
        let plate=Feature("pad","安装底板",["w":100,"h":60,"depth":16],"","plate")
        var points=Feature("sketch","孔位草图",["profile":0,"axis":0,"w":68,"h":36],"plate","stations")
        points.basis=[0,0,16,1,0,0,0,1,0]
        points.mount(on:Pick(id:"plate",face:5))
        var holes=Feature("hole","M6 柱形沉头孔",["through":1,"d":6.6,"head":11,"recess":6,
                          "headGap":0.5,"farBore":8.6,"farAngle":90],"plate","clearance")
        holes.wizardSize=WizardSize(type:.socket)
        holes.holeLocations=HoleLocations(source:points.id)
        holes.setHoleLayout(2)
        holes.basis=points.basis
        holes.points=[[-34,-18],[34,-18],[34,18],[-34,18]]
        var tap=Feature("hole","M8 × 1.25 螺纹孔",["through":0,"d":6.8,"depth":12,"drillPoint":1,
                           "threadDepth":9,"pointAngle":118,"nearBore":8.4,"nearAngle":90],"plate","tap")
        var center=Feature("sketch","中心点",["profile":9,"axis":0],"plate","center")
        center.basis=points.basis;center.mount(on:Pick(id:"plate",face:5));center.sketchPins=[UV.zero]
        tap.basis=points.basis;tap.holeLocations=HoleLocations(source:center.id)
        tap.setHoleLayout(2);tap.points=[[0,0]]
        tap.wizardSize=WizardSize(type:.tap,size:8,pitch:1.25)
        return Project(features:[plate,points,center,holes,tap],revision:26,assembly:false)
    }
}
