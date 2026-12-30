import SwiftUI
import Cocoa

struct Caption:View {
    let t:String
    init(_ t:String){self.t=t}
    var body:some View{Text(t).font(.system(size:11.5,weight:.semibold)).foregroundStyle(infoGray).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)}
}
struct Inspector:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    @FocusState var field:Bool
    func number(_ k:String)->Binding<Double>{Binding(get:{f.p[k] ?? 0},set:{v in f.p[k]=["count","rows","sides"].contains(k) ? v.rounded():v})}
    func param(_ k:String)->some View{
        Scalar(title:k=="r" && f.kind=="chamfer" ? "距离 1":k=="r" && f.p["variable"]==1 ? "起点半径":k=="d" && f.profileIndex==6 ? "槽宽":k=="d" && f.profileIndex==7 ? "外接圆直径":k=="h" && ["sheet","strip"].contains(f.kind) ? "折弯线长度":k=="w" && ["sheet","strip"].contains(f.kind) ? "底部直段":dimNames[k] ?? k,value:number(k))
            .equationStatus(s.doc,f.id,k)
    }
    func check(_ k:String,_ label:String)->some View{
        Toggle(label,isOn:Binding(get:{f.p[k]==1},set:{v in f.p[k]=v ? 1:0})).toggleStyle(.checkbox).font(.system(size:12))
    }
    func options(_ k:String,_ values:[String])->some View {
        Picker("",selection:Binding<Int>(get:{Int(f.p[k] ?? 0)},set:{v in f.p[k]=Double(v)})){
            ForEach(values.indices,id:\.self){i in Text(values[i]).tag(i)}
        }.labelsHidden()
    }
    func cell(_ i:Int,_ j:Int)->Binding<Double>{
        Binding(get:{f.points.indices.contains(i) && f.points[i].indices.contains(j) ? f.points[i][j]:0},set:{v in
            if f.points.indices.contains(i) && f.points[i].indices.contains(j){f.points[i][j]=v}
        })
    }
    @ViewBuilder var pointsEditor:some View{
        let loft=f.kind=="loft"
        Caption(loft ? "截面 · Z 高度 / 中心 U / 中心 V":"控制点 · U / V / 法向")
        ForEach(f.points.indices,id:\.self){i in
            VStack(spacing:4){
                HStack(spacing:4){
                    Text("\(i+1)").foregroundStyle(teal).monospacedDigit().frame(width:12)
                    ForEach(0..<(loft ? 3:min(3,f.points[i].count)),id:\.self){j in Scalar(title:"",value:cell(i,j),small:true)}
                    Button{if f.points.indices.contains(i){f.points.remove(at:i);f.relations=nil;s.sketchFreedom=nil}}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain)
                }
                if loft{
                    HStack(spacing:4){
                        Button((f.points[i].last ?? 2)>0 ? "椭圆":"矩形"){
                            if f.points[i].count>=6{f.points[i][5]=f.points[i][5]==0 ? 2:0}
                        }.controlSize(.small)
                        Scalar(title:"宽",value:cell(i,3),small:true)
                        Scalar(title:"高",value:cell(i,4),small:true)
                    }
                }
            }.padding(6).background(paper,in:RoundedRectangle(cornerRadius:6))
        }
        Button(loft ? "＋ 添加截面":"＋ 添加控制点"){
            if loft{
                var item=f.points.last ?? [0,0,0,25,25,2];item[0]+=18;f.points.append(item)
            }else{f.points.append([(f.points.last?.first ?? -10)+10,0,0])}
        }.controlSize(.small)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{CommandIcon(id:s.sketching ? (s.sketchCommand.isEmpty ? "sketch":s.sketchCommand):f.kind,size:20);Text(s.sketching ? s.entityTitle:tool(f.kind+(f.p["subtract"]==1 ? "Cut":"")).title).font(.headline);Spacer()}.padding(9).background(barColor)
            HStack{AcceptCancel(s:s);Spacer();Text(s.sketching ? f.planeTitle:"mm").font(.caption).foregroundStyle(.secondary)}.padding(.horizontal,9).frame(height:32)
            Divider()
            ScrollView{
                if s.sketching && s.drawingLine{
                    LineManager(s:s)
                }else if s.sketching && circleCommands.contains(s.sketchCommand){
                    CircleManager(s:s,f:$f)
                }else if f.surfaceSpec != nil{
                    VStack(alignment:.leading,spacing:7){SurfacePanel(s:s,f:$f)}.font(.system(size:12)).controlSize(.small).padding(9)
                }else if f.arraySpec != nil{
                    VStack(alignment:.leading,spacing:7){ArrayPanel(s:s,f:$f)}.padding(9)
                }else if f.mirrorSpec != nil{
                    VStack(alignment:.leading,spacing:7){MirrorPanel(s:s,f:$f)}.padding(9)
                }else if f.kind=="shell"{
                    VStack(alignment:.leading,spacing:9){ShellPanel(s:s,f:$f)}.padding(9)
                }else if s.sketching && rectangleTools.contains(s.sketchCommand){
                    VStack(alignment:.leading,spacing:2){RectangleManager(s:s,f:$f)}.padding(8)
                }else if f.supportsRegions && !s.sketching{
                    ExtrusionManager(s:s,f:$f)
                }else{
                VStack(alignment:.leading,spacing:8){
                    if !s.sketching{TextField("特征名",text:$f.name).textFieldStyle(.roundedBorder)}
                    if !f.target.isEmpty,let target=s.parts.first(where:{$0.id==f.target}){Text("对象   "+target.name).lineLimit(1).font(.caption).foregroundStyle(teal)}
                    if f.kind=="paint"{FinishEditor(f:$f)}
                    if f.isProfile && s.sketching {
                        if let source=s.nativeReplay,f.kind=="sketch" {
                            NativeSketchDimensions(s:s,source:source,sketch:f)
                        }
                        if let inner=f.convertInner {
                            Caption("几何关系")
                            HStack {
                                Label(inner ? "在边线上 · 所有环":"在边线上 · 外环",systemImage:"link")
                                    .foregroundStyle(teal).lineLimit(1)
                                Spacer()
                                Button("解除关系"){s.unlinkBoundary()}.controlSize(.small)
                            }
                            Text("随模型重建。直接修改轮廓会解除整组边线关系。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Caption(s.sketchCommand.isEmpty ? "草图实体":"类型")
                        HStack(spacing:1){
                            ForEach(s.sketchToolGroup,id:\.self){id in
                                Button{s.chooseTool(id)}label:{CommandIcon(id:id,size:20).frame(width:28,height:28)}
                                    .buttonStyle(ToolButtonStyle(active:s.sketchCommand==id)).help(tool(id).title)
                            }
                        }
                        if !s.sketchBlank{
                            if let net=f.net{
                                Text("\(net.edges.count) 条曲线  ·  \(net.relationCount+(f.convertInner==nil ? 0:1)) 项关系")
                                HStack{
                                    Button("添加关系"){s.trigger("addRelation")}
                                    Button("构造线"){s.trigger("construction")}.disabled(s.curves.picks.isEmpty)
                                    Button("删除"){s.modifySelectedCurve(delete:true)}.disabled(s.curves.picks.isEmpty)
                                }.controlSize(.small)
                            }else{
                                Toggle("构造几何体",isOn:Binding(get:{f.construction},set:{_ in s.trigger("construction")})).toggleStyle(.checkbox)
                            }
                            if f.linkedOffset{LinkedDistanceEditor(s:s,distance:f.detail?.distance ?? 0).id(f.detail?.id)}
                        }
                        if !(f.contours ?? []).isEmpty{
                            ContourList(s:s,f:s.displaySketch ?? f)
                        }
                    }else if f.isProfile{
                        if let id=f.sketchID{
                            let source=s.doc.features.first{$0.id==id} ?? s.stagedSketch
                            Caption("所选轮廓")
                            Text(source?.name ?? "草图").frame(maxWidth:.infinity,alignment:.leading).padding(6).background(selectionBlue).border(blueInk)
                        }else{
                            options("profile",["矩形","圆","椭圆","折线","闭合样条","三点圆弧","直槽口","多边形"])
                            Button("编辑草图"){s.sketching=true;s.tab=6;s.previewMesh=nil}.controlSize(.small)
                        }
                        if ["pad","cut","surface"].contains(f.kind) {
                            ExtrudeDirections(s:s,f:$f)
                        }
                        if f.kind=="revolve"{RevolveDirections(s:s,f:$f)}
                        if ["pad","cut","revolve"].contains(f.kind){ThinOptions(f:$f)}
                    }
                    if f.kind=="reference" {
                        Caption("第一参考")
                        if f.basis.isEmpty{options("axis",["上视基准面","前视基准面","右视基准面"])}
                        else{Text("所选平面");Button("改用基准面"){f.basis=[]}}
                        Button("反向"){f.p["distance"] = -(f.p["distance"] ?? 10)}
                    }
                    if f.kind=="scale"{check("fromOrigin","以原点为中心");check("copy","保留原件")}
                    if f.usesGuideEditor{GuideManager(s:s,f:$f)}
                    if f.manualPath {options("spline",["折线","插值样条","三点圆弧"])}
                    if !f.linkedOffset && f.sketchID==nil && ((f.isProfile && (f.p["profile"] ?? 0)==0) || f.constrained) && !s.sketchBlank {RelationInspector(s:s,f:$f)}
                    if f.manualPath || f.manualSections || (f.isProfile && f.sketchID==nil && f.isPointProfile){pointsEditor}
                    if f.pattern{PatternSource(s:s,f:$f)}
                    if f.kind=="boolean"{options("op",["并集","从第一实体扣除第二实体","相交部分"])}
                    if f.edgeTreatment{
                        if f.kind=="fillet"{BlendTypeButtons(s:s,feature:f)}
                        if f.faceBlend{BlendFaceChoices(s:s,f:f)}
                        else{
                            SelectedEdgesPanel(s:s,f:$f)
                            EdgeTreatment(s:s,f:$f)
                            if !f.variableBlend{
                                options("edges",["选择边线","沿法向的直边","所选面的所有边","全部边"]).disabled(f.hasExtraEdges || s.sourceEdgeMode)
                                if let error=s.edgeError{Text(error).font(.caption).foregroundStyle(.red)}
                            }
                        }
                        BlendPreviewOption(s:s)
                    }
                    if f.kind=="strip"{StripPanel(f:$f)}
                    if f.kind=="sheet" {
                        Picker("折弯",selection:number("bends")){Text("L 型").tag(1.0);Text("U 型").tag(2.0)}.pickerStyle(.segmented)
                        check("flat","展开状态")
                        Text("展开  "+fmt(f.flatLength)+" mm\n折弯补偿  "+fmt(f.allowance)+" mm / 处").font(.system(size:12,design:.monospaced)).foregroundStyle(teal)
                    }
                    if f.kind=="mate"{
                        options("mode",["平面贴合 / 圆柱同轴","平行","垂直","法向夹角","参考点间距"])
                        if (f.p["mode"] ?? 0)==0{check("flip","反转初始方向")}
                        check("pin","固定第二个零件")
                        Text("优先采用已固定的零部件。未固定时，以首对的第二件为基准。").font(.caption).foregroundStyle(infoGray)
                    }
                    if ["hole","draft"].contains(f.kind){MachiningPanel(s:s,f:$f)}
                    if f.bodyOperation{BodyOperationPanel(s:s,f:$f)}
                    if f.kind=="loft"{check("ruled","直纹放样")}
                    if ["loft","sweep","revolve"].contains(f.kind) && f.p["subtract"] != 1 && f.p["thin"] != 1{check("solid","封闭为实体")}
                    if ["pad","loft","sweep","revolve"].contains(f.kind) && f.p["subtract"] != 1 && !f.target.isEmpty{check("merge","合并到所选实体")}
                    if f.kind=="move"{
                        check("copy","保留原件")
                        Text("在视图中拖动可调整位置。按 Enter 应用，Esc 取消。配合会在确认后重新求解。").font(.caption).foregroundStyle(infoGray)
                    }
                    let keys=f.dims.filter{!f.perEdgeRadii && !f.variableBlend && f.kind != "draft" && f.kind != "hole" && !(f.kind=="sweep" && $0=="d") && !(f.sketchID != nil && profileKeys.contains($0)) && !(f.isProfile && $0=="depth") && !((s.sketching || f.kind=="revolve") && ["angle","pivot"].contains($0))}
                    if !keys.isEmpty && !(s.sketching && f.linkedOffset) && (!s.sketchBlank || [6,7].contains(f.profileIndex)){
                        Caption(f.kind=="fillet" ? "圆角参数":"驱动尺寸")
                        ForEach(keys,id:\.self){param($0)}
                    }
                    if !s.sketching && (f.kind != "hole" || (s.holePage==1 && f.holeLocations==nil)) && f.hasPlacement && f.net==nil && f.planeID==nil && !f.linkedOffset && f.sketchID==nil && !s.sketchBlank {
                        Divider();Caption("位置与基准")
                        if !(f.contours ?? []).isEmpty {Text(f.planeTitle).font(.caption)}
                        else if f.basis.isEmpty{options("axis",["上视基准面 (XY)","前视基准面 (XZ)","右视基准面 (YZ)"])}
                        else {HStack{Text("选中面的中心").font(.caption);Spacer();Button("改用基准面"){f.useDatum(ReferencePlane(rawValue:Int(f.p["axis"] ?? 0)) ?? .top)}.controlSize(.small)};param("du");param("dv")}
                        ForEach(["x","y","z"],id:\.self){param($0)}
                    }
                    if s.sketching && !s.sketchBlank && f.net==nil && !f.linkedOffset{
                        Divider();Caption("参数")
                        let axis=Int(f.p["axis"] ?? 0)
                        if f.basis.isEmpty{param(axis==2 ? "y":"x");param(axis==0 ? "y":"z")}
                        else{param("du");param("dv")}
                    }
                    if !s.sketching && f.net==nil && f.kind != "split" && f.planeID != nil && f.sketchID==nil && !s.sketchBlank{
                        Caption("相对基准面位置");param("du");param("dv")
                    }
                    if ["pad","sphere","sheet","revolve","sweep","loft"].contains(f.kind){
                        DisclosureGroup("外观"){
                            HStack(spacing:5){
                                ForEach(palette,id:\.self){c in
                                    Button{f.color=c}label:{
                                        Circle().fill(Color(nsColor:rgb(s.doc.shading(c)))).frame(width:17,height:17)
                                            .overlay(Circle().stroke(.black.opacity(0.15)))
                                    }.buttonStyle(.plain).help(c==ModelShading.standard ? "使用文档上色颜色":"颜色 #"+c)
                                }
                            }
                        }.font(.system(size:12))
                    }
                    if f.kind=="push"{Text("正值拉伸，负值切除。请复核邻面。").font(.caption).foregroundColor(infoGray)}
                    if f.kind=="resize"{Text("仅改当前实体的完整圆柱面。").font(.caption).foregroundColor(infoGray)}
                    if f.kind=="delete"{Text("移除所选实体，可撤销。").foregroundStyle(.secondary)}
                }.padding(13)
                }
            }.background(Color(nsColor:rgb("F7F7F7")))
            Divider()
            if !s.problem.isEmpty{Text(s.problem).foregroundColor(.orange).font(.caption).padding(9)}
        }
    }
}
struct Properties:View{
    @ObservedObject var s:Studio
    func item(_ label:String,_ value:String)->some View{
        HStack{Text(label).foregroundColor(infoGray);Spacer();Text(value).monospacedDigit().textSelection(.enabled)}.font(.system(size:12))
    }
    var body:some View{
        VStack(spacing:0){
            HStack{Image(systemName:"slider.horizontal.3");Text("属性").font(.headline);Spacer();Text("mm").font(.caption).foregroundStyle(infoGray)}.padding(13)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:10){
                    if let part=s.selection{
                        Text(part.name).font(.headline).lineLimit(2)
                        Text(zip(part.hi,part.lo).map{fmt($0-$1,s.doc.documentProperties.lengthDigits)}.joined(separator:" × ")+" mm").font(.callout.monospacedDigit()).foregroundColor(teal)
                        if let k=s.info["type"] as? String {item("几何",k)}
                        ForEach(["diameter","length","faceArea","area","volume"],id:\.self){k in
                            if let val=s.info[k] as? Double{
                                let labels=["diameter":"直径 Ø","length":"最近边长","faceArea":"选面 mm²","area":"表面积 mm²","volume":"体积 mm³"]
                                item(labels[k] ?? k,fmt(val,s.doc.documentProperties.lengthDigits))
                            }
                        }
                        if let p=s.second{Text("第二项  "+(s.parts.first{$0.id==p.id}?.name ?? "")).font(.caption).lineLimit(2)}
                        if !s.measure.isEmpty{Text(s.measure).font(.system(size:12,weight:.medium)).foregroundStyle(teal).padding(9).frame(maxWidth:.infinity,alignment:.leading).background(teal.opacity(0.08),in:RoundedRectangle(cornerRadius:7)).textSelection(.enabled)}
                        if !s.ribbonVisible{HStack{Button("快捷尺寸"){s.trigger("dim")};Button("测量"){s.trigger("measure")}}}
                        Button("更改外观"){s.trigger("paint")}
                        Divider()
                    }
                    if let stats=s.mateInfo["stats"] as? Dict{
                        Caption("装配求解")
                        item("参与对象 / 配合","\(s.mateInfo["bodies"] ?? 0) / \(s.mateInfo["mates"] ?? 0)")
                        item("固定件","\(s.mateInfo["fixed"] ?? 0)")
                        item("剩余自由度","\(stats["dof"] ?? 0)")
                        item("最大残差",fmt(stats["residual"] as? Double ?? 0,7))
                        Divider()
                    }
                    Caption("模型范围")
                    ForEach(0..<3,id:\.self){i in item(["X","Y","Z"][i],fmt(s.visibleSize[i],s.doc.documentProperties.lengthDigits)+" mm")}
                    item("显示 / 合计","\(s.showing.count) / \(s.parts.count)")
                    Divider()
                    Caption("特征尺寸")
                    ForEach(Array(s.doc.features.suffix(8))){op in
                        Button{ s.edit(op) }label:{
                            HStack{Text(op.name).lineLimit(1);Spacer();Text(op.summary).monospacedDigit().foregroundStyle(teal).lineLimit(1)}
                        }.buttonStyle(.plain).font(.system(size:12)).disabled(op.kind=="import")
                    }
                }.padding(14)
            }
        }
    }
}
