import SwiftUI
import AppKit

struct ViewCommands:View {
    @ObservedObject var s:Studio
    var body:some View{
        ForEach(Studio.directions.indices,id:\.self){i in
            Button(Studio.viewNames[i]+"    ⌘"+String(i+1)){s.goView(Studio.directions[i])}
        }
        Button("整屏显示全图    F"){s.goView(5)}
        Button("视图选择器    ⌥空格"){s.toggleViewSelector(palette:false)}
        Button("方向    空格"){s.toggleViewSelector(palette:true)}
        if s.native==nil{Button(s.zoomBox ? "取消局部放大":"局部放大"){s.toggleZoomBox()}}
        if s.sketching {Toggle("草图网格",isOn:$s.grid)}
    }
}
struct AcceptCancel:View {
    @ObservedObject var s:Studio
    var corner=false
    var body:some View{
        let exit=s.sketching && !s.editingSketchOperation
        HStack(spacing:corner ? 1:5){
            if !s.choosingPlane{
                Button{s.confirmOperation()}label:{
                    Group{
                        if exit{DeskGlyph("exitSketch","pencil.and.outline",corner ? 31:19)}
                        else{Image(systemName:"checkmark").font(.system(size:corner ? 26:17,weight:.heavy)).foregroundStyle(Color(nsColor:rgb("229C45")))}
                    }.frame(width:corner ? 36:24,height:corner ? 36:24).contentShape(Rectangle())
                }.help(exit ? "退出草图":s.editingEntity ? "确定当前工具并继续编辑草图  Enter":"确定  Enter")
                    .accessibilityLabel(exit ? "退出草图":"确定").flowTarget(corner ? "corner.ok":"left.ok")
            }
            Button{s.cancelOperation()}label:{
                DeskGlyph("cancel","xmark",corner ? 30:18).frame(width:corner ? 34:24,height:corner ? 34:24).contentShape(Rectangle())
            }.help(s.editingSketchOperation ? "取消当前工具  Esc":"取消").accessibilityLabel("取消")
        }.buttonStyle(.plain).padding(corner ? 5:2)
    }
}
struct Tree:View {
    @ObservedObject var s:Studio
    @State var bodies:Bool?
    var expandedBodies:Bool{bodies ?? (s.doc.assembly==true)}
    @State var expanded=Set<String>()
    @State var root=true
    @State var renameID:String?
    @State var name=""
    func matches(_ name:String)->Bool{s.search.isEmpty || name.localizedCaseInsensitiveContains(s.search)}
    func row(_ title:String,_ icon:String,level:Int=1,selected:Bool=false,muted:Bool=false,open:Bool?=nil,_ fold:(()->Void)?=nil)->some View{
        HStack(spacing:3){
            if let open,let fold {
                Button(action:fold){Image(systemName:open ? "chevron.down":"chevron.right").font(.system(size:9,weight:.bold)).frame(width:14,height:20)}.buttonStyle(.plain)
            }else{Color.clear.frame(width:14,height:18)}
            if icon.hasPrefix("."){
                let key=[".clock.arrow.circlepath":"history",".text.bubble":"annotation",".square.stack.3d.up":"material",".folder.fill":"bodyFolder",".cube":"body",".move.3d":"origin",".gauge":"sensors"][icon] ?? ""
                DeskGlyph(key,String(icon.dropFirst()),16).frame(width:17)
            }else{CommandIcon(id:icon,size:17)}
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength:1)
        }.opacity(muted ? 0.52:1).padding(.leading,CGFloat(level*14+3)).frame(height:22)
            .contentShape(Rectangle()).background(selected ? selectionBlue:.clear)
    }
    func fold(_ id:String){if !expanded.insert(id).inserted{expanded.remove(id)}}
    func feature(_ f:Feature,_ i:Int)->some View{
        let child=s.doc.features.first{$0.id==f.sketchID}
        let canFold=(f.isProfile && f.kind != "sketch") || !f.linkedIDs.isEmpty
        let isOpen=s.expandedProfiles.contains(f.id) || !s.search.isEmpty
        let linked=child?.name ?? "草图 ("+f.name+")"
        return VStack(spacing:0){
            row(f.name,f.kind,selected:s.selectedFeature==f.id || s.editing==f.id || (s.selectedFeature==nil && s.focus?.id==f.id),muted:f.skip,open:canFold ? isOpen:nil){
                if !s.expandedProfiles.insert(f.id).inserted{s.expandedProfiles.remove(f.id)}
            }
                .onTapGesture(count:2){
                    if f.kind=="reference"{s.activateReference(f)}else{s.edit(f)}
                }.onTapGesture{s.selectFeature(f)}
                .help(f.name+"   "+f.summary)
                .contextMenu{
                    Button(f.kind=="sketch" ? "编辑草图":"编辑特征"){s.edit(f)}.disabled(f.kind=="import")
                    if f.isProfile && f.kind != "sketch"{Button("编辑草图"){s.editSketch(f)}}
                    if f.kind=="sketch" || child != nil{
                        Button("编辑草图平面"){s.editSketchPlane(child ?? f)}.disabled((child ?? f).skip || s.hasCommand)
                    }
                    if f.kind=="sketch"{
                        Button("拉伸凸台/基体"){s.selectFeature(f);s.trigger("pad")}
                        Button("拉伸切除"){s.selectFeature(f);s.trigger("cut")}
                        if f.canDriveHelix { Button("螺旋线/涡状线"){s.selectFeature(f);s.trigger("helix")} }
                        if f.usableOutline != nil { Button("放样"){s.selectFeature(f);s.trigger("loft")} }
                    }
                    if f.kind=="helix" || f.kind=="curve" {
                        Button("扫描"){s.selectFeature(f);s.trigger("sweep")}
                    }
                    if f.kind=="reference"{
                        if !f.skip && !s.hasCommand{
                            Button("草图绘制"){s.selectFeature(f);s.trigger("sketch")}
                            Button("正视于"){s.selectFeature(f);s.goView(8)}
                        }
                        Button(s.referenceVisible(f.id) ? "隐藏":"显示"){s.setReference(f.id,!s.referenceVisible(f.id))}
                    }
                    if f.isProfile && !f.skip && !s.hasCommand{
                        Button("正视于"){s.selectFeature(f);s.goView(8)}
                    }
                    Button("重新命名…"){renameID=f.id;name=f.name}
                    Divider()
                    Button("回退到此特征之前"){s.roll(to:i)}.disabled(!s.canRoll)
                    if s.doc.rollbackBefore != nil {
                        Button("滚动到末尾"){s.roll(to:s.doc.features.count)}.disabled(!s.canRoll)
                    }
                    Menu("调整顺序"){
                        Button("上移一项"){s.moveInTree(i,by:-1)}.disabled(!s.canRoll || i==0)
                        Button("下移一项"){s.moveInTree(i,by:1)}.disabled(!s.canRoll || i+1>=s.doc.activeCount)
                    }
                    Divider()
                    Button(f.skip ? "解除压缩":"压缩"){s.change(i)}
                    Button("删除",role:.destructive){s.change(i,delete:true)}
                }
            if canFold && isOpen && (f.usesGuideEditor || f.extraSketchIDs != nil) {
                ForEach(f.linkedIDs,id:\.self){ id in
                    if let input=s.doc.features.first(where:{$0.id==id}){
                        row(input.name,input.kind,level:2,selected:s.selectedFeature==input.id)
                            .onTapGesture(count:2){s.edit(input)}.onTapGesture{s.selectFeature(input)}
                            .contextMenu{
                                Button(input.kind=="sketch" ? "编辑草图":"编辑特征"){s.edit(input)}
                                if input.kind=="sketch"{Button("编辑草图平面"){s.editSketchPlane(input)}.disabled(input.skip || s.hasCommand)}
                            }
                        if let cid=input.guides?.profile,let base=s.doc.features.first(where:{$0.id==cid}){
                            row(base.name,base.kind,level:3,selected:s.selectedFeature==cid)
                                .onTapGesture(count:2){s.edit(base)}.onTapGesture{s.selectFeature(base)}
                        }
                    }
                }
            } else if canFold && isOpen {
                row(linked,"sketch",level:2,selected:child != nil && s.selectedFeature==child?.id)
                    .onTapGesture(count:2){s.editSketch(f)}.onTapGesture{s.selectFeature(child ?? f)}
                    .contextMenu{
                        Button("编辑草图"){s.editSketch(f)}
                        if let child{Button("编辑草图平面"){s.editSketchPlane(child)}.disabled(child.skip || s.hasCommand)}
                    }
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            if s.displayOptions.treeFilter {
                HStack(spacing:5){DeskGlyph("filterTree","line.3.horizontal.decrease",17)
                    TextField("",text:$s.search).textFieldStyle(.plain).help("过滤设计树").accessibilityLabel("过滤设计树")
                    if !s.search.isEmpty{Button{s.search=""}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}
                }.padding(.horizontal,8).frame(height:25).background(.white).border(lineColor)
            }
            Divider()
            ScrollView{
                LazyVStack(alignment:.leading,spacing:0){
                    row(s.basename+" ("+s.doc.configurationName+")"+(s.dirty ? " *":""),s.doc.assembly==true ? "asm":"part",level:0,open:root){root.toggle()}
                        .fontWeight(.medium).onTapGesture{s.clearSelection()}
                        .contextMenu{Button("文档属性…"){s.openOptions(.model)}}
                    if root{
                        if matches("历史记录"){
                            row("历史记录",".clock.arrow.circlepath",open:expanded.contains("history")){fold("history")}
                                .onTapGesture{fold("history")}
                            if expanded.contains("history"){
                                ForEach(s.doc.features.suffix(5).reversed()){f in row(f.name,f.kind,level:2).onTapGesture{s.selectFeature(f)}}
                            }
                        }
                        if matches("传感器"){
                            row("传感器",".gauge",open:expanded.contains("sensors")){fold("sensors")}
                                .onTapGesture{fold("sensors")}
                            if expanded.contains("sensors"){
                                row("可见实体  \(s.showing.count)",".cube",level:2)
                                row("质量属性","mass",level:2).onTapGesture{s.massProperties()}
                            }
                        }
                        if matches("方程式"),s.doc.equations?.isEmpty==false{
                            row("方程式","equations",open:expanded.contains("equations")){fold("equations")}
                                .onTapGesture{fold("equations")}
                                .contextMenu{Button("管理方程式…"){s.trigger("equations")}}
                            if expanded.contains("equations"){EquationTree(s:s)}
                        }
                        if matches("注解"){
                            row("注解",".text.bubble",open:expanded.contains("dimensions")){fold("dimensions")}
                                .onTapGesture{fold("dimensions")}
                            if expanded.contains("dimensions"){
                                ForEach(s.doc.activeFeatures.filter{!$0.dims.isEmpty}){f in
                                    row(f.name+"   "+f.summary,"smart",level:2).onTapGesture{s.selectFeature(f);s.trigger("dim")}
                                }
                            }
                        }
                        if !s.parts.isEmpty{
                            row((s.doc.assembly==true ? "零部件 (":"实体 (")+String(s.parts.count)+")",".folder.fill",open:expandedBodies){bodies = !expandedBodies}
                                .onTapGesture{bodies = !expandedBodies}
                                .contextMenu{Button("显示全部"){s.showAll()}}
                            if expandedBodies || !s.search.isEmpty{
                                ForEach(s.parts){p in
                                    if matches(p.name){
                                        row((s.isFixed(p.id) ? "(固定) ":"")+p.name+(s.doc.bodyMaterials?[p.id].map{" <"+$0.name+">"} ?? ""),s.doc.hidden.contains(p.id) ? ".eye.slash":s.isFixed(p.id) ? ".pin.fill":".cube",level:2,selected:s.selectedBodies.contains(p.id),muted:s.doc.hidden.contains(p.id))
                                            .onTapGesture{s.selectPointer(Pick(id:p.id),adding:NSEvent.modifierFlags.cadModifier || NSEvent.modifierFlags.contains(.shift))}
                                            .contextMenu{
                                                if s.doc.assembly==true{
                                                    Button(s.isFixed(p.id) ? "浮动":"固定"){s.toggleFixed(p.id)}
                                                    Button("移动 / 旋转…"){s.select(Pick(id:p.id));s.trigger("move")}.disabled(s.isFixed(p.id))
                                                    Button("复制零部件…"){s.duplicateComponent(p.id)}
                                                    Divider()
                                                }
                                                if (p.surf["solids"] as? Int) != 0 {
                                                    Button("编辑材质…"){s.editMaterial(s.selectedBodies.contains(p.id) ? s.solidSelection:[p.id])}
                                                    Button("质量属性…"){
                                                        if !s.selectedBodies.contains(p.id){s.select(Pick(id:p.id))}
                                                        s.massProperties(includeHidden:s.doc.hidden.contains(p.id))
                                                    }
                                                    Divider()
                                                }
                                                Button("编辑外观…"){s.select(Pick(id:p.id));s.trigger("paint")}
                                                if s.hasAppearance(p){
                                                    Button("移除实体及面外观"){s.removeAppearances(p.id)}
                                                }
                                                Divider()
                                                Button(s.doc.hidden.contains(p.id) ? "显示":"隐藏"){s.visibility(p.id)}
                                                Button("隔离"){s.solo=p.id;s.viewID+=1;s.orient(5)}
                                                Button("移除实体"){s.select(Pick(id:p.id));s.trigger("delete")}
                                            }
                                    }
                                }
                            }
                        }
                        if matches("材质"){
                            row("材质 <"+(s.doc.material?.name ?? "未指定")+">",".square.stack.3d.up")
                                .onTapGesture(count:2){s.editMaterial()}
                                .contextMenu{
                                    Button("编辑材质…"){s.editMaterial()}
                                    Button("质量属性…"){s.trigger("mass")}
                                }
                        }
                        ForEach(ReferencePlane.allCases){plane in
                            if matches(plane.title){
                                Button{s.choosePlane(plane)}label:{
                                    row(plane.title,"plane",selected:(s.sketching ? s.sketchDatum:s.selectedPlane)==plane)
                                }.buttonStyle(.plain).accessibilityLabel(plane.title)
                                    .simultaneousGesture(TapGesture(count:2).onEnded{s.activateDatum(plane)})
                                    .help(SketchGestures.current.normalOnly ? "双击正视于此基准面":"双击绘制草图，Ctrl+8 正视于此基准面")
                                    .flowTarget("plane."+String(plane.rawValue))
                                    .onHover{inside in
                                        s.orbit?.planeHover=inside ? plane:nil;s.orbit?.guides.needsDisplay=true
                                    }
                                    .contextMenu{
                                        if !s.hasCommand{
                                            Button("草图绘制"){s.choosePlane(plane);s.trigger("sketch")}
                                            Button("正视于"){s.choosePlane(plane);s.goView(8)}
                                            Button("等距基准面…"){s.choosePlane(plane);s.trigger("reference")}
                                        }else if s.sketchDatum==plane{Button("正视于草图"){s.goView(8)}}
                                        Button(s.planeVisible(plane) ? "隐藏":"显示"){s.setPlane(plane,!s.planeVisible(plane))}
                                    }
                            }
                        }
                        if matches("原点"){row("原点",".move.3d").onTapGesture{s.orbit?.centerOrigin()}.help("将原点移到屏幕中央")}
                        FeatureHistory(s:s){ i,f,inactive in
                            if inactive {
                                row(f.name,f.kind,muted:true)
                                    .onTapGesture(count:2){s.roll(to:i+1)}
                                    .help("已回退，双击将此特征纳入重建")
                                    .contextMenu{
                                        Button("向前滚动至此处"){s.roll(to:i+1)}.disabled(!s.canRoll)
                                        Button("滚动到末尾"){s.roll(to:s.doc.features.count)}.disabled(!s.canRoll)
                                    }
                            }else{
                                feature(f,i)
                            }
                        }
                        if s.sketching,let sketch=s.draft,s.editing==nil{
                            row((s.displayedFreedom==0 ? "":"(-) ")+sketch.name,"sketch",selected:false)
                                .onTapGesture{s.manager=1}.help("显示当前草图属性")
                        }
                    }
                }.padding(.vertical,4)
            }
            if !s.measure.isEmpty{Divider();Text(s.measure).textSelection(.enabled).padding(8).foregroundStyle(teal)}
        }.font(.system(size:12.5)).background(.white)
        .alert("重新命名",isPresented:Binding(get:{renameID != nil},set:{if !$0{renameID=nil}})){
            TextField("特征名",text:$name)
            Button("取消",role:.cancel){}
            Button("确定"){
                var next=s.doc
                if let i=next.features.firstIndex(where:{$0.id==renameID}),!name.trimmingCharacters(in:.whitespaces).isEmpty{
                    next.features[i].name=name;next.rewriteDimensionNames();s.rebuild(next)
                }
            }
        }
    }
}
struct Manager:View {
    @ObservedObject var s:Studio
    var bound:Binding<Feature>{Binding(get:{s.draft ?? Feature("pad")},set:{s.draft=$0})}
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:0){
                ForEach([0,1,3,4,2],id:\.self){i in
                    Button{s.manager=i}label:{
                        DeskGlyph(["tree","panel","displayTab","config","dimXpert"][i],["list.bullet.indent","slider.horizontal.3","eye","square.stack.3d.up","scope"][i],18)
                            .frame(width:31,height:24).background(i==s.manager ? .white:Color(nsColor:rgb("E5E5E5"))).border(lineColor)
                    }.buttonStyle(.plain).help(["特征管理器设计树","属性管理器","显示管理器","配置管理器","DimXpert"][i])
                }
                Spacer()
                Button{s.treeVisible=false}label:{Image(systemName:"chevron.left").frame(width:20,height:22)}.buttonStyle(.plain).help("隐藏管理器  F9")
            }.background(barColor)
            if s.manager==0 {Tree(s:s)}
            else if s.manager==3{ConfigManager(s:s)}
            else if s.manager==4{DimensionManager(s:s)}
            else if s.manager==2{DisplayManager(s:s)}
            else if s.choosingPlane{SketchPlaneMessage(s:s)}
            else if s.startingAssembly {StartAssembly(s:s)}
            else if s.draft != nil {
                if let motion=s.transformEdit{TransformInspector(s:s,edit:motion)}
                else if let plane=s.planeEdit{
                    // SwiftUI may read a disappearing inspector after cancel.
                    SketchPlaneManager(s:s,edit:Binding(get:{s.planeEdit ?? plane},set:{
                        if s.planeEdit != nil{s.planeEdit=$0}
                    }))
                }
                else if s.trimming{TrimPanel(s:s)}
                else if s.adjustment.active{SketchAdjustPanel(s:s)}
                else if s.sketching && s.floatingBar=="relations"{SketchRelationsManager(s:s,f:bound)}
                else if s.quick{
                    HStack{Text("尺寸").bold();Spacer();AcceptCancel(s:s)}.padding(9)
                    Divider()
                    ScrollView{
                        QuickEdit(s:s,op:bound)
                        if let n=s.sketchFreedom{Text(n<0 ? "约束冲突":n==0 ? "完全约束":"剩余自由度 \(n)").font(.caption)}
                        Button("完整属性"){s.quick=false}
                    }
                }else{Inspector(s:s,f:bound)}
            }else{Properties(s:s)}
        }.frame(maxHeight:.infinity).background(.white)
    }
}
struct DisplayManager:View {
    @ObservedObject var s:Studio
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Button("编辑外观…"){s.taskPane="";s.trigger("paint")}.disabled(s.parts.isEmpty)
            if let piece=s.selection ?? s.parts.first {
                let surface=s.look(piece,preview:false)
                Text("材质    "+(s.doc.material(for:piece.id)?.name ?? "<未指定>"))
                Text("外观    "+(surface.body?.title ?? (surface.baseColor==s.doc.documentProperties.shading ? "<无>":"纯色")))
                if !surface.faces.isEmpty{Text("面外观    "+String(surface.faces.count))}
                if s.hasAppearance(piece){Button("移除实体及面外观"){s.removeAppearances(piece.id)}.disabled(s.hasCommand)}
            }
            Picker("显示样式",selection:$s.displayOptions.style){
                ForEach(DisplayStyle.allCases,id:\.self){mode in Text(mode.name).tag(mode)}
            }
            Button("模型显示…"){s.openOptions(.model)}
            Toggle("透明显示未选中实体",isOn:$s.ghost)
            Menu("隐藏/显示基准面"){PlaneCommands(s:s)}
            Toggle("参考网格",isOn:$s.grid)
            Divider()
            Button("显示全部"){s.showAll()}
            ScrollView{LazyVStack(alignment:.leading){
                ForEach(s.parts){p in
                    Toggle(p.name,isOn:Binding(get:{!s.doc.hidden.contains(p.id)},set:{_ in s.visibility(p.id)})).lineLimit(1)
                }
            }}
        }.padding(12).font(.system(size:12)).toggleStyle(.checkbox)
    }
}
struct HeadsUp:View{
    @ObservedObject var s:Studio
    func item(_ id:String,_ fallback:String,_ title:String,_ on:Bool=false,_ action:@escaping()->Void)->some View{
        Button(action:action){DeskGlyph(id,fallback,19).frame(width:26,height:25)}
            .buttonStyle(ToolButtonStyle(active:on)).help(title).accessibilityLabel(title)
    }
    func drop(_ id:String,_ symbol:String)->some View{
        HStack(spacing:1){DeskGlyph(id,symbol,19);TriangleMenuMark()}.padding(.horizontal,2)
    }
    var body:some View{
        HStack(spacing:0){
            item("fit","arrow.up.left.and.arrow.down.right","整屏显示全图  F"){s.goView(5)}
            if s.native==nil{item("area","plus.magnifyingglass","局部放大",s.zoomBox){s.toggleZoomBox()}}
            item("iso","rotate.3d","等轴测  ⌘7"){s.goView(0)}
            item("normal","viewfinder","正视于  ⌘8"){s.goView(8)}
            if s.native==nil{item("section","circle.lefthalf.filled","截面视图",s.sectionView){s.toggleSection()}}
            Menu{ViewCommands(s:s)}label:{drop("orient","cube")}.help("视图定向  空格")
            Menu{
                Picker("显示样式",selection:$s.displayOptions.style){
                    ForEach(DisplayStyle.allCases,id:\.self){mode in Text(mode.name).tag(mode)}
                }.pickerStyle(.inline).labelsHidden()
            }label:{drop(s.wireframe ? "wireframe":s.drawEdges ? "shadedEdges":"shaded","cube.fill")}.help("显示样式")
            Menu{
                if let model=s.native{
                    NativeVisibility(model:model)
                }else{
                    PlaneCommands(s:s)
                    Divider()
                    Toggle("网格",isOn:$s.grid)
                    Button("网格线/捕捉…"){s.openOptions(.grid)}
                    Toggle("透明显示未选中实体",isOn:$s.ghost)
                    Button("显示所有实体"){s.showAll()}
                    Button("显示管理器"){s.manager=2;s.treeVisible=true}
                }
            }label:{drop("hide","eye")}.help("隐藏/显示项目")
            if s.native==nil{item("appearance","paintpalette","编辑外观"){s.trigger("paint")}}
            Menu{
                Button("普通灰色"){s.sceneStyle=0}
                Button("纯白色"){s.sceneStyle=1}
                Button("渐变蓝色"){s.sceneStyle=2}
            }label:{drop("scene","photo")}.help("应用布景")
            Menu{
                if s.native==nil{Toggle("上色模式中显示阴影",isOn:$s.shadows)}
                Toggle("环境光遮蔽",isOn:$s.ambientOcclusion)
                Button("显示选项…"){s.openOptions(.display)}
                Toggle("显示边线",isOn:$s.drawEdges)
                Toggle("显示选择过滤器",isOn:$s.showFilters)
                Button("全屏   F11"){NSApp.mainWindow?.toggleFullScreen(nil)}
            }label:{drop("viewSettings","display")}.help("视图设定")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().font(.system(size:12))
    }
}

// Keep the selection path near the design tree without covering the view tools.
private struct SelectionPath:View{
    @ObservedObject var s:Studio
    let part:Piece
    let pick:Pick
    var body:some View{
        HStack(spacing:3){
            Button{s.clearSelection()}label:{CommandIcon(id:"pad",size:16).padding(3)}
                .help("返回 "+s.basename)
            Image(systemName:"chevron.right").foregroundStyle(infoGray)
            Button{s.select(Pick(id:part.id))}label:{
                HStack(spacing:4){
                    Image(systemName:"cube.fill").foregroundStyle(blueInk)
                    Text(part.name).lineLimit(1).truncationMode(.middle)
                }.padding(.horizontal,4).frame(height:22)
            }.help("选择整个实体")
            if let f=s.activeFeature,f.id != part.id{
                Image(systemName:"chevron.right").foregroundStyle(infoGray)
                Button{s.edit(f)}label:{
                    HStack(spacing:3){CommandIcon(id:f.kind,size:16);Text(f.name).lineLimit(1)}.padding(.horizontal,3).frame(height:22)
                }.help("编辑特征")
            }else if pick.face>=0{
                Image(systemName:"chevron.right").foregroundStyle(infoGray)
                Menu{
                    if s.info["basis"] != nil {
                        Button("正视于"){s.goView(8)}
                        Button("绘制草图"){s.trigger("sketch")}
                        Button("转换实体引用"){s.trigger("convert")}
                        Button("转换全部环"){s.trigger("convertAll")}
                        Divider()
                    }
                    Button("快捷尺寸"){s.trigger("dim")}
                    Button("测量"){s.trigger("measure")}
                }label:{Text((s.info["type"] as? String ?? "面")+" \(pick.face+1)")}
                    .menuStyle(.borderlessButton).fixedSize().padding(.horizontal,4)
            }
        }.buttonStyle(ToolButtonStyle()).font(.system(size:11.5))
            .padding(2).background(Color.white.opacity(0.9)).border(lineColor)
    }
}
struct CADCanvas:View{
    @ObservedObject var s:Studio
    var body:some View{
        ZStack(alignment:.top){
            Stage(studio:s)
            if s.sketching && s.draft != nil {SketchView(s:s)}
            if s.ribbonVisible{HeadsUp(s:s).padding(.top,1)}
            if s.choosingPlane{SketchPlaneTree(s:s).frame(maxWidth:.infinity,alignment:.leading)}
            if !s.hasCommand,!s.busy,s.selectedPlane != nil || (s.activeFeature?.kind=="reference" && s.activeFeature?.skip==false) || s.selectedSketch != nil {
                PlaneActionBar(s:s).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.leading,8).padding(.top,s.ribbonVisible ? 42:8)
            }
            if let hit=s.focus,let part=s.selection,!s.hasCommand,!s.busy,s.second==nil,s.boxIDs.isEmpty{
                SelectionPath(s:s,part:part,pick:hit).frame(maxWidth:340,alignment:.leading)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,8).padding(.top,s.ribbonVisible ? 42:8)
            }
            VStack{
                Spacer()
                if s.sectionView{SectionPlaneBar(s:s).padding(.horizontal,32)}
                if s.exploded>0{
                    HStack{Text("爆炸距离");Slider(value:$s.exploded,in:0.001...1.25);Button("还原"){s.exploded=0}}.padding(8).background(.white).frame(maxWidth:340)
                }
                if !s.solo.isEmpty {Button("退出隔离"){s.solo="";s.viewID+=1;s.orient(5)}}
                if s.busy{ProgressView(s.status).controlSize(.small).padding(8).background(.white)}
            }.padding(.bottom,12)
            if s.hasCommand && s.displayOptions.confirmationCorner {AcceptCancel(s:s,corner:true).frame(maxWidth:.infinity,alignment:.trailing).padding(6).padding(.trailing,30)}
        }.clipped()
    }
}
struct StartAssembly:View {
    @ObservedObject var s:Studio
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{
                DeskGlyph("insert","plus.square.on.square",20)
                Text("开始装配体").font(.headline)
                Spacer()
                Button{s.manager=0}label:{DeskGlyph("cancel","xmark",18)}.buttonStyle(.plain).help("关闭  Esc")
            }.padding(9).background(barColor)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:12){
                    Text("插入第一个零部件").fontWeight(.medium)
                    Text("选择零件或装配体。第一个零部件固定在文件原位，其他零部件可以移动和配合。")
                        .foregroundStyle(infoGray).fixedSize(horizontal:false,vertical:true)
                    Button("浏览…"){s.trigger("insert")}.frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityLabel("浏览并插入零部件")
                    Text("支持多选 STEP、IGES、BREP 和 AxisCAD 工程。").font(.caption).foregroundStyle(infoGray)
                    let files=s.recentFiles.filter{Studio.formats.contains($0.pathExtension.lowercased())}
                    if !files.isEmpty{
                        Divider();Text("最近的零部件").fontWeight(.medium)
                        ForEach(files.prefix(6),id:\.self){url in
                            Button{s.insertComponents([url])}label:{
                                HStack{DeskGlyph("part","cube",17);Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle);Spacer()}
                                    .padding(.vertical,3)
                            }.buttonStyle(ToolButtonStyle()).help(url.lastPathComponent)
                        }
                    }
                    Divider()
                    Button("打开定位轴装配示例"){s.openSample(1)}
                }.font(.system(size:12)).padding(12).frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}

struct TaskRail:View{
    @ObservedObject var s:Studio
    let titles=["资源","设计库","文件探索器","最近文档","外观","属性","快捷键","Agent"]
    let icons=["home","book","explorer","open","displayTab","paneProps","help","agent"]
    let symbols=["house","books.vertical","folder","clock","paintpalette","list.bullet.rectangle","keyboard","terminal"]
    var body:some View{
        HStack(alignment:.top,spacing:0){
            VStack(spacing:0){
                ForEach(titles.indices,id:\.self){i in
                    Button{s.taskPane=s.taskPane==titles[i] ? "":titles[i]}label:{
                        DeskGlyph(icons[i],symbols[i],19).frame(width:25,height:26)
                    }.buttonStyle(ToolButtonStyle(active:s.taskPane==titles[i])).help(titles[i]).accessibilityLabel(titles[i])
                    if i+1<titles.count{Divider().frame(width:25)}
                }
            }.background(barColor).border(lineColor).padding(.top,65)
            if !s.taskPane.isEmpty{
                VStack(spacing:0){
                    HStack(spacing:7){
                        Button{s.taskPane=""}label:{Image(systemName:"chevron.right.2")}.buttonStyle(.plain)
                        Text(s.taskPane).bold();Spacer()
                        Button{s.openOptions()}label:{DeskGlyph("options","gearshape",15)}.buttonStyle(.plain)
                        Button{s.taskPane=""}label:{Image(systemName:"xmark")}.buttonStyle(.plain)
                    }.padding(.horizontal,8).frame(height:25).background(Color(nsColor:rgb("D2D2D2")))
                    Divider()
                    if s.taskPane=="属性"{Properties(s:s)}
                    else if s.taskPane=="外观"{DisplayManager(s:s)}
                    else if s.taskPane=="快捷键"{ShortcutGuide()}
                    else if s.taskPane=="Agent"{AgentPanel(s:s,agent:s.agent)}
                    else{
                        ScrollView{
                            VStack(alignment:.leading,spacing:0){
                                if s.taskPane=="设计库"{
                                    ForEach(Studio.samples.indices.reversed().filter{$0 != 4},id:\.self){i in
                                        let e=Studio.samples[i]
                                        Button{s.openSample(i)}label:{
                                            HStack{CommandIcon(id:e.icon,size:20);Text(e.name);Spacer()}.padding(8)
                                        }
                                    }
                                }else if s.taskPane=="资源"{
                                    action("home","欢迎使用 AxisCAD"){s.presentHome()}
                                    Divider()
                                    action("book","学习和样例"){s.presentHome(2)}
                                    action("help","使用手册"){s.openGuide()}
                                    action("options","系统选项"){s.openOptions()}
                                }else if s.taskPane=="文件探索器"{
                                    action("open","浏览文件…"){s.open()}
                                    ForEach(s.recentFolders,id:\.self){url in
                                        action("plainFolder",url.lastPathComponent){s.open(inFolder:url)}
                                    }
                                }else{
                                    action("open","打开文件…"){s.open()}
                                    ForEach(s.recentFiles.prefix(16),id:\.self){url in
                                        action("part",url.lastPathComponent){s.open(url)}
                                    }
                                }
                            }.buttonStyle(ToolButtonStyle())
                        }
                    }
                    Spacer(minLength:0)
                }.frame(width:245).background(.white).border(lineColor)
            }
        }.font(.system(size:12))
    }
    func action(_ icon:String,_ title:String,_ block:@escaping()->Void)->some View{
        Button(action:block){HStack(spacing:6){
            DeskGlyph(icon,"folder",18);Text(title).lineLimit(1).truncationMode(.middle);Spacer()
        }.padding(8)}
    }
}

struct LayoutBody:View{
    @ObservedObject var s:Studio
    @AppStorage("AxisManagerWidth") private var managerWidth:Double=236
    @State private var initialWidth:Double?
    @ViewBuilder private var modelingArea:some View{
        if s.atStart || (s.welcomePage != nil && s.parts.isEmpty && s.doc.features.isEmpty){
            Color(nsColor:rgb("D5D6D8")).frame(maxWidth:.infinity,maxHeight:.infinity)
        }else{
            if s.ribbonVisible{CommandBar(s:s)}
            Divider()
            HStack(spacing:0){
                if s.treeVisible {
                    Manager(s:s).frame(width:managerWidth)
                    Rectangle().fill(lineColor).frame(width:1).padding(.horizontal,2).contentShape(Rectangle())
                        .onHover{inside in if inside{NSCursor.resizeLeftRight.push()}else{NSCursor.pop()}}
                        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{e in
                            if initialWidth==nil{initialWidth=managerWidth}
                            managerWidth=min(410,max(197,(initialWidth ?? managerWidth)+e.translation.width))
                        }.onEnded{_ in initialWidth=nil})
                }
                ZStack(alignment:.topTrailing){
                    CADCanvas(s:s)
                        .onGeometryChange(for:CGSize.self){$0.size}action:{_ in
                            if s.taskPane=="Agent" && !s.hasCommand{s.orient(5)}
                        }
                        .padding(.trailing,s.taskPane=="Agent" ? 245:0)
                    TaskRail(s:s)
                }.frame(minWidth:440,maxWidth:.infinity,maxHeight:.infinity)
            }
            if s.showFilters{SelectionBar(s:s)}
            DocumentStrip(s:s)
        }
        Divider()
        HStack(spacing:7){
            Button{s.treeVisible.toggle()}label:{Image(systemName:"sidebar.left")}.buttonStyle(.plain).help("切换设计树  F9")
            if !s.ribbonVisible {Button("工具栏  F10"){s.ribbonVisible=true}}
            Text(s.problem.isEmpty ? s.status:s.problem).foregroundStyle(s.problem.isEmpty ? ink:Color.red).lineLimit(1).help(s.problem.isEmpty ? s.status:s.problem)
            Spacer(minLength:1)
            if s.modeling{AgentStatus(s:s,agent:s.agent);Divider()}
            if s.sketching{Text(s.planeName);Divider();Text(s.displayedFreedom==0 ? "完全定义":s.sketchFreedom == -1 ? "过定义":"欠定义");Divider()}
            Text(s.atStart ? "" : s.sketching ? "正在编辑草图":s.doc.assembly==true ? "正在编辑装配体":"正在编辑零件")
            Divider()
            Button("MMGS  ▾"){s.openOptions(.units)}.buttonStyle(.plain).help("编辑文档单位…").disabled(s.atStart)
        }.font(.system(size:11.5)).frame(height:22).padding(.horizontal,9).background(barColor)
    }
    var body:some View{
        VStack(spacing:0){
            StandardBar(s:s).zIndex(10)
            if let book=s.book,!s.atStart{DocumentTabs(book:book)}
            if let native=s.native {
                NativeContent(s:s,model:native)
            }else if let file=s.drawingFile {
                DrawingWorkspace(s:s,file:file)
            }else{
                modelingArea
            }
        }.overlay{
            if s.welcomePage != nil{
                ZStack{
                    Color.black.opacity(0.035).contentShape(Rectangle()).onTapGesture{s.welcomePage=nil}
                    WelcomeDialog(s:s)
                }.padding(.top,31)
            }
        }
    }
}
private struct ShortcutGuide:View{
    let rows=[("旋转","中键"),("平移","⌘ 或 ⌃ + 中键"),("缩放","⇧ + 中键"),("滚转","⌥ + 中键"),("框选","左键拖动"),("手势","右键拖动"),
              ("快捷栏 / 视图","S / 空格"),("草图轮盘","⇧S"),("轮盘工具","⌥ + 数字"),("右键菜单","⇧F10"),
              ("尺寸 / 测量","⇧D / M"),("矩形 / 圆","S → 矩形 / C"),("临时显示基准面","Q"),("绘制正方形","按住 ⇧"),
              ("直线 / 样条","L / B"),("拉伸 / 切除","E / X"),("适合窗口","F"),
              ("等轴测 / 正视于","⌘7 / ⌘8"),("重建","⌘B / ⇧⌘B"),("切换文档","⇧⌘[ / ⇧⌘]"),("撤销 / 重做","⌘Z / ⇧⌘Z")]
    var body:some View{
        Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:10){
            ForEach(rows.indices,id:\.self){i in
                GridRow{Text(rows[i].0);Text(rows[i].1).gridColumnAlignment(.trailing).foregroundStyle(.secondary)}
            }
        }.font(.callout).padding(12)
    }
}
