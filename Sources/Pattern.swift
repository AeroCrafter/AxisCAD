import SwiftUI

extension Feature {
    var pattern:Bool {kind=="linear" || kind=="radial"}
    var usesCutter:Bool {pattern && p["patternFeature"]==1}
    var cutter:Bool {kind=="hole" || kind=="cut"}
    func patternSources(in project:Project)->[Feature]{
        project.activeFeatures.prefix(while:{$0.id != id}).filter{$0.cutter && !$0.skip && $0.target==target}
    }

    // The persistent reference is a feature ID. Use its current dimensions,
    // including linked sketches, when rebuilding or previewing a pattern.
    func buildRecord(in project:Project,file:String="",previewTarget:Piece?=nil)throws->Dict{
        if !skip{try checkWizard()}
        var record=try modelingRecord(file)
        record["mirrorSpec"]=try mirrorRecord(project)
        record["arraySpec"]=try arrayRecord(project)
        try mergeGuideInputs(&record,project:project)
        if let previewTarget,cutter{record["previewBounds"]=[previewTarget.lo,previewTarget.hi]}
        if usesCutter && arraySpec==nil {
            guard let source=patternSources(in:project).first(where:{$0.id==other}) else{
                throw StatusError("阵列引用的孔或切除特征缺失、已压缩或顺序错误。")
            }
            if source.limited{throw StatusError("到面切除请先改用给定深度，再执行特征阵列。")}
            record["seed"]=try source.buildRecord(in:project,previewTarget:previewTarget)
        }
        return record
    }

    mutating func selectSource(_ source:Feature?){
        other=source?.id ?? ""
        p["patternFeature"]=source==nil ? 0:1
        if let source {
            name=(kind=="linear" ? "线性阵列":"圆周阵列")+" · "+source.name
        }else{name=tool(kind).title}
    }
}
struct PatternSource:View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var body:some View{
        let sources=f.patternSources(in:s.doc)
        Caption("要阵列的特征或实体")
        Picker("阵列对象",selection:Binding(get:{f.usesCutter ? f.other:""},set:{id in
            f.selectSource(sources.first{$0.id==id})
        })){
            Text("整个实体").tag("")
            ForEach(sources){feature in Text(feature.name+"   "+feature.summary).tag(feature.id)}
        }.labelsHidden().frame(maxWidth:.infinity)
        if f.usesCutter{Text("保留原特征，实例数包含原特征。").font(.caption).foregroundStyle(infoGray)}
        else{Text("将生成多个独立实体。").font(.caption).foregroundStyle(infoGray)}
    }
}
struct ExtrudeDirections:View {
    @State private var offset=false
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var endCondition:Binding<Int>{
        Binding(get:{
            if f.limited{return f.termination+3}
            if f.p["through"]==1{return f.p["oneWay"]==1 ? 3:1}
            return f.p["midplane"]==1 ? 2:0
        },set:{v in
            var p=f.p
            p["through"]=(v==1 || v==3) ? 1:0
            p["oneWay"]=v==3 ? 1:0
            p["midplane"]=v==2 ? 1:0
            if v != 0{p["secondDir"]=0}
            let previous=f.termination
            p["limitPlane"]=Double(max(0,v-3))
            f.p=p
            let reusePlane=(previous==1 || previous==2) && (v==4 || v==5)
            if !reusePlane{f.clearEndReference()}
            s.pickingLimit=(4...7).contains(v) && !f.hasEndReference
            if s.pickingLimit{s.show(f.endPrompt)}
            else{s.show("编辑拉伸终止条件")}
        })
    }
    private func step(_ delta:Double){
        let depth=f.p["depth"] ?? 10
        f.p["depth"]=(depth<0 ? -1:1)*max(0.1,abs(depth)+delta)
    }
    func field(_ key:String,_ title:String,_ fallback:Double=0)->some View{
        Scalar(title:title,value:Binding(get:{f.p[key] ?? fallback},set:{f.p[key]=$0}))
    }
    var body:some View{
        PropertySection("从"){
            Picker("起始条件",selection:Binding(get:{offset || (f.p["startOffset"] ?? 0) != 0},set:{on in
                offset=on
                if !on{f.p["startOffset"]=nil}
            })){
                Text("草图基准面").tag(false)
                Text("等距").tag(true)
            }.labelsHidden().frame(maxWidth:.infinity)
            if offset || (f.p["startOffset"] ?? 0) != 0{field("startOffset","起始等距")}
        }
        PropertySection("方向 1"){
        HStack{
            Button{f.p["depth"] = -(f.p["depth"] ?? 10)}label:{
                Image(systemName:(f.p["depth"] ?? 10)<0 ? "arrow.down":"arrow.up")
            }.help("反向").disabled((f.limited && f.termination<4) || [1,2].contains(endCondition.wrappedValue))
            Picker("终止条件",selection:endCondition){
                Text("给定深度").tag(0)
                if f.kind=="cut"{Text("完全贯穿").tag(3);Text("完全贯穿 - 两者").tag(1)}
                if f.kind=="cut"{Text("成形到下一面").tag(8)}
                Text("成形到一顶点").tag(6)
                Text("成形到一面").tag(4)
                Text("到离指定面指定的距离").tag(5)
                if f.kind != "surface"{Text("成形到实体").tag(7)}
                Text("两侧对称").tag(2)
            }.labelsHidden()
        }
        if f.limited{
            if f.termination==5{
                Text("切除到第一层材料的出口面。").font(.caption).foregroundStyle(infoGray)
            }else{
                let bodyName=s.parts.first{$0.id==f.other}?.name ?? ""
                let label=f.endLabel+(bodyName.isEmpty ? "":"@"+bodyName)
                Button{s.pickingLimit=true;s.show(f.endPrompt)}label:{
                    HStack{
                        CommandIcon(id:f.termination==3 ? "vertexFilter":f.termination==4 ? "body":"faceFilter",size:16)
                        Text(f.hasEndReference && !s.pickingLimit ? label:f.endPrompt)
                            .lineLimit(2).truncationMode(.middle)
                        Spacer(minLength:1)
                    }.padding(5).background(selectionBlue).border(blueInk)
                }.buttonStyle(.plain).contextMenu{
                    Button("清除选择"){f.clearEndReference();s.pickingLimit=true;s.show(f.endPrompt)}
                }
            }
            if f.p["limitPlane"]==2{
                field("surfaceGap","等距距离")
                Toggle("沿拉伸方向平移",isOn:Binding(get:{f.p["translateGap"]==1},set:{f.p["translateGap"]=$0 ? 1:0})).toggleStyle(.checkbox)
                Toggle("反向等距",isOn:Binding(get:{f.p["flipGap"]==1},set:{f.p["flipGap"]=$0 ? 1:0})).toggleStyle(.checkbox)
            }
        }else if f.p["through"] != 1 {
            HStack(spacing:4){
                Scalar(title:f.p["midplane"]==1 ? "总深度":"深度",value:Binding(get:{abs(f.p["depth"] ?? 10)},set:{v in
                    guard v>0 else{return}
                    f.p["depth"]=(f.p["depth"] ?? 10)<0 ? -v:v
                }))
                Text("mm").foregroundStyle(.secondary)
                Stepper("深度",onIncrement:{step(1)},onDecrement:{step(-1)}).labelsHidden()
            }
        }
        }
        if endCondition.wrappedValue==0{
            Divider()
            Toggle("方向 2",isOn:Binding(get:{f.p["secondDir"]==1},set:{enabled in
                f.p["secondDir"]=enabled ? 1:0
                if enabled && f.p["depth2"]==nil{f.p["depth2"]=5}
            })).toggleStyle(.checkbox)
            if f.p["secondDir"]==1{field("depth2","反向深度",5)}
        }
    }
}

extension Project {
    // Prevent earlier readers from interpreting a cutter pattern as a body array.
    var fileRevision:Int{
        if revision>=27 || features.contains(where:{$0.surfaceSpec != nil}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.surfaceSpec != nil})}){return 27}
        if revision>=26 || features.contains(where:{$0.usesHoleSpec}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.usesHoleSpec})}){return 26}
        if revision>=25 || features.contains(where:{$0.arraySpec != nil}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.arraySpec != nil})}){return 25}
        if revision>=24 || features.contains(where:{$0.mirrorSpec != nil}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.mirrorSpec != nil})}){return 24}
        if revision>=23 || features.contains(where:{$0.shellFaces != nil}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.shellFaces != nil})}){return 23}
        if revision>=22 || features.contains(where:{$0.usesBoundaryGeometry}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.usesBoundaryGeometry})}){return 22}
        func usesRegions(_ f:Feature)->Bool{f.selectedRegions != nil || f.extraSketchIDs != nil}
        if revision>=21 || features.contains(where:usesRegions) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:usesRegions)}) {return 21}
        if revision>=20 || properties != nil{return 20}
        if revision>=19 || marks?.isEmpty==false || views3D?.isEmpty==false ||
            features.contains(where:{$0.usesNewCurves}) ||
            (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.usesNewCurves})}){return 19}
        if revision>=18 || features.contains(where:{$0.supportID != nil}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.supportID != nil})}) {return 18}
        if revision>=17 || features.contains(where:{$0.faceBlend}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.faceBlend})}) {return 17}
        if revision>=16 || features.contains(where:{$0.hasExtraEdges}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.hasExtraEdges})}) {return 16}
        if revision>=15 || features.contains(where:{$0.hasBlendPoints}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.hasBlendPoints})}) {return 15}
        if revision>=14 || features.contains(where:{$0.hasRotationRefs}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.hasRotationRefs})}) {return 14}
        if revision>=13 || features.contains(where:{$0.advancedEnd}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.advancedEnd})}) {return 13}
        if revision>=12 || equations?.isEmpty==false ||
           (configurations ?? [:]).values.contains(where:{$0.equations?.isEmpty==false}) {return 12}
        if revision>=11 || bodyMaterials?.isEmpty==false ||
           (configurations ?? [:]).values.contains(where:{$0.bodyMaterials?.isEmpty==false}) {return 11}
        if revision>=10 || rollbackBefore != nil || (configurations ?? [:]).values.contains(where:{$0.rollbackBefore != nil}) {return 10}
        if revision >= 9 || features.contains(where:{$0.hasNetwork}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.hasNetwork})}) {return 9}
        if revision >= 8 || features.contains(where:{$0.bodyOperation}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.bodyOperation})}) { return 8 }
        if revision >= 7 || features.contains(where:{$0.machined}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.machined})}) { return 7 }
        if revision >= 6 || features.contains(where:{$0.hasGuides}) ||
           (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.hasGuides})}) { return 6 }
        func usesComponents(_ features:[Feature],_ fixed:[String:[Double]]?)->Bool{
            fixed?.isEmpty==false || features.contains{$0.finish != nil || $0.sourcePose != nil || ($0.kind=="import" && $0.p["component"]==1)}
        }
        if revision>=5 || usesComponents(features,fixed) ||
            (configurations ?? [:]).values.contains(where:{usesComponents($0.features,$0.fixed)}) {return 5}
        func newGeometry(_ feature:Feature)->Bool{
            feature.usesCutter || (feature.p["profile"] ?? 0)>=6 ||
            (feature.contours ?? []).contains{($0.p["profile"] ?? 0)>=6} ||
            ["oneWay","secondDir","startOffset"].contains{(feature.p[$0] ?? 0) != 0}
        }
        func usesDetails(_ f:Feature)->Bool{f.detail != nil || (f.contours ?? []).contains{$0.detail != nil}}
        if revision>=4 || features.contains(where:{$0.needsNewModeler}) || (configurations ?? [:]).values.contains(where:{$0.features.contains(where:{$0.needsNewModeler})}){return 4}
        if revision>=3 || features.contains(where:usesDetails) || (configurations ?? [:]).values.contains(where:{$0.features.contains(where:usesDetails)}){return 3}
        if revision==2 || features.contains(where:newGeometry){return 2}
        return (configurations ?? [:]).values.contains{$0.features.contains(where:newGeometry)} ? 2:1
    }
    static func coupling()->Project{
        var disc=Feature("sketch","草图1",["profile":1,"d":110],"","outline")
        disc.contours=[-36.0,36].map{x in
            SketchContour(Feature("sketch","",["profile":6,"span":14,"d":8,"x":x]))
        }
        var pad=Feature("pad","凸台-拉伸1",["depth":7,"secondDir":1,"depth2":3],"","disc")
        pad.useSketch(disc);pad.color="999B9F"
        let hub=Feature("pad","凸台-拉伸2",["profile":1,"d":46,"depth":9,"z":7,"merge":1],"disc","hub")
        let hex=Feature("sketch","草图2",["profile":7,"sides":6,"d":26,"rotation":30,"z":16],"disc","hex")
        var cut=Feature("cut","切除-拉伸1",["depth":-10,"through":1,"oneWay":1],"disc","cut")
        cut.useSketch(hex)
        let hole=Feature("hole","柱形沉头孔1",["x":45*cos(.pi/8),"y":45*sin(.pi/8),"z":7,
                                      "d":5.4,"through":1,"head":10,"recess":3],"disc","bolt")
        var pattern=Feature("radial","圆周阵列1",["count":8,"angle":360,"patternFeature":1],"disc","boltCircle")
        pattern.other=hole.id
        return Project(features:[disc,pad,hub,hex,cut,hole,pattern],revision:2)
    }
}
