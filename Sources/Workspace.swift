import SwiftUI
import AppKit

struct ViewCommands:View {
    @ObservedObject var s:Studio
    var body:some View{
        ForEach(Studio.directions.indices,id:\.self){i in
            Button(Studio.viewNames[i]+"    Ctrl+"+String(i+1)){s.goView(Studio.directions[i])}
        }
        Button("整屏显示全图    F"){s.goView(5)}
    }
}
struct NewDocument:View {
    @ObservedObject var s:Studio
    @State var mode=0
    let names=["零件","装配体","工程图"]
    let icons=["cube","square.stack.3d.up","doc.text"]
    func create(){
        s.panel=""
        let choice=mode
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){
            if choice==2{s.trigger("drawing")}else{s.newDocument(choice==1)}
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            Text("新建 AxisCAD 文件").font(.headline)
            HStack(spacing:12){
                ForEach(0..<3,id:\.self){i in
                    Button{mode=i}label:{
                        VStack(spacing:9){
                            Image(systemName:icons[i]).font(.system(size:40)).foregroundStyle(blueInk)
                            Text(names[i])
                        }.frame(width:138,height:110)
                    }.buttonStyle(ToolButtonStyle(active:mode==i))
                }
            }
            Text(["建立独立的三维零件。","插入零部件并添加装配配合。",s.showing.isEmpty ? "请先打开模型，再生成工程图。":"从当前模型生成三视图，可导出 PDF 与 DXF。"][mode])
            Divider()
            HStack{Spacer();Button("取消"){s.panel=""}.keyboardShortcut(.cancelAction)
                Button("确定"){create()}.keyboardShortcut(.defaultAction).disabled(mode==2 && s.showing.isEmpty)}
        }.padding(20).frame(width:496)
    }
}
struct AcceptCancel:View {
    @ObservedObject var s:Studio
    var corner=false
    var body:some View{
        HStack(spacing:corner ? 0:5){
            if !s.choosingPlane{
                Button{s.apply()}label:{
                    if s.sketching && !s.adjustment.active {CommandIcon(id:"sketch",size:corner ? 31:19)}
                    else{Image(systemName:"checkmark").foregroundStyle(Color(nsColor:rgb("228534")))}
                }.help(s.sketching && !s.adjustment.active ? "退出草图":"确定  Enter").accessibilityLabel(s.sketching && !s.adjustment.active ? "退出草图":"确定")
            }
            Button{if s.adjustment.active{s.endAdjustment()}else{s.cancel()}}label:{Image(systemName:"xmark").foregroundStyle(Color(nsColor:rgb("CF3432")))}.help("取消").accessibilityLabel("取消")
        }.buttonStyle(.plain).font(.system(size:corner ? 27:18,weight:.bold)).padding(corner ? 10:2)
    }
}
struct Tree:View {
    @ObservedObject var s:Studio
    @State var bodies=false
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
                Image(systemName:String(icon.dropFirst())).frame(width:17).foregroundStyle(icon==".folder.fill" ? Color(nsColor:rgb("D29924")):blueInk)
            }else{CommandIcon(id:icon,size:17)}
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength:1)
        }.opacity(muted ? 0.52:1).padding(.leading,CGFloat(level*14+3)).frame(height:22)
            .contentShape(Rectangle()).background(selected ? selectionBlue:.clear)
    }
    func fold(_ id:String){if !expanded.insert(id).inserted{expanded.remove(id)}}
    func feature(_ f:Feature,_ i:Int)->some View{
        let child=s.doc.features.first{$0.id==f.sketchID}
        let canFold=f.isProfile && f.kind != "sketch"
        let isOpen=expanded.contains(f.id) || !s.search.isEmpty
        let linked=child?.name ?? "草图 ("+f.name+")"
        return VStack(spacing:0){
            row(f.name,f.kind,selected:s.selectedFeature==f.id || s.editing==f.id || (s.selectedFeature==nil && s.focus?.id==f.id),muted:f.skip,open:canFold ? isOpen:nil){fold(f.id)}
                .onTapGesture(count:2){s.edit(f)}.onTapGesture{s.selectFeature(f)}
                .help(f.name+"   "+f.summary)
                .contextMenu{
                    Button(f.kind=="sketch" ? "编辑草图":"编辑特征"){s.edit(f)}.disabled(f.kind=="import")
                    if canFold{Button("编辑草图"){s.editSketch(f)}}
                    if f.kind=="sketch"{
                        Button("拉伸凸台/基体"){s.selectFeature(f);s.trigger("pad")}
                        Button("拉伸切除"){s.selectFeature(f);s.trigger("cut")}
                    }
                    Button("重新命名…"){renameID=f.id;name=f.name}
                    Divider()
                    Button(f.skip ? "解除压缩":"压缩"){s.change(i)}
                    Button("删除",role:.destructive){s.change(i,delete:true)}
                }
            if canFold && isOpen {
                row(linked,"sketch",level:2,selected:child != nil && s.selectedFeature==child?.id)
                    .onTapGesture(count:2){s.editSketch(f)}.onTapGesture{s.selectFeature(child ?? f)}
                    .contextMenu{Button("编辑草图"){s.editSketch(f)}}
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:5){Image(systemName:"line.3.horizontal.decrease").foregroundStyle(infoGray)
                TextField("过滤设计树",text:$s.search).textFieldStyle(.plain)
                if !s.search.isEmpty{Button{s.search=""}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}
            }.padding(.horizontal,8).frame(height:25).background(.white).border(lineColor)
            Divider()
            ScrollView{
                LazyVStack(alignment:.leading,spacing:0){
                    row(s.basename+" ("+s.doc.configurationName+")"+(s.dirty ? " *":""),s.doc.assembly==true ? ".square.stack.3d.up":"pad",level:0,open:root){root.toggle()}
                        .fontWeight(.medium).onTapGesture{s.clearSelection()}
                    if root{
                        if matches("历史记录"){
                            row("历史记录",".clock.arrow.circlepath",open:expanded.contains("history")){fold("history")}
                                .onTapGesture{fold("history")}
                            if expanded.contains("history"){
                                ForEach(s.doc.features.suffix(5).reversed()){f in row(f.name,f.kind,level:2).onTapGesture{s.selectFeature(f)}}
                            }
                        }
                        if matches("注解"){
                            row("注解",".text.bubble",open:expanded.contains("dimensions")){fold("dimensions")}
                                .onTapGesture{fold("dimensions")}
                            if expanded.contains("dimensions"){
                                ForEach(s.doc.features.filter{!$0.dims.isEmpty}){f in
                                    row(f.name+"   "+f.summary,"smart",level:2).onTapGesture{s.selectFeature(f);s.trigger("dim")}
                                }
                            }
                        }
                        if matches("材质"){
                            row("材质 <"+(s.doc.material?.name ?? "未指定")+">",".square.stack.3d.up")
                                .onTapGesture(count:2){s.trigger("material")}
                                .contextMenu{
                                    Button("编辑材质…"){s.trigger("material")}
                                    Button("质量属性…"){s.trigger("mass")}
                                }
                        }
                        if !s.parts.isEmpty{
                            row("实体 ("+String(s.parts.count)+")",".folder.fill",open:bodies){bodies.toggle()}
                                .onTapGesture{bodies.toggle()}
                                .contextMenu{Button("显示全部"){s.showAll()}}
                            if bodies || !s.search.isEmpty{
                                ForEach(s.parts){p in
                                    if matches(p.name){
                                        row(p.name,s.doc.hidden.contains(p.id) ? ".eye.slash":".cube",level:2,selected:s.selectedBodies.contains(p.id),muted:s.doc.hidden.contains(p.id))
                                            .onTapGesture{s.select(Pick(id:p.id),pair:!NSEvent.modifierFlags.intersection([.shift,.control]).isEmpty)}
                                            .contextMenu{
                                                Button(s.doc.hidden.contains(p.id) ? "显示":"隐藏"){s.visibility(p.id)}
                                                Button("隔离"){s.solo=p.id;s.viewID+=1;s.orient(5)}
                                                Button("移除实体"){s.select(Pick(id:p.id));s.trigger("delete")}
                                            }
                                    }
                                }
                            }
                        }
                        ForEach(ReferencePlane.allCases){plane in
                            if matches(plane.title){
                                row(plane.title,"plane",selected:s.selectedPlane==plane)
                                    .onTapGesture{s.choosePlane(plane)}
                                    .contextMenu{
                                        Button("草图绘制"){s.choosePlane(plane);if !s.sketching{s.trigger("sketch")}}
                                        Button("正视于"){s.choosePlane(plane);s.goView(8)}
                                    }
                            }
                        }
                        if matches("原点"){row("原点",".move.3d").onTapGesture{s.orbit?.centerOrigin()}.help("将原点移到屏幕中央")}
                        let absorbed=s.doc.absorbed
                        ForEach(Array(s.doc.features.enumerated()),id:\.element.id){i,f in
                            if !absorbed.contains(f.id) && (matches(f.name) || s.doc.features.contains(where:{$0.id==f.sketchID && matches($0.name)})){
                                feature(f,i)
                            }
                        }
                        if s.doc.features.isEmpty && s.choosingPlane{
                            Text("选择一个基准面以绘制草图。").foregroundStyle(infoGray).padding(12)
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
                    next.features[i].name=name;s.rebuild(next)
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
                ForEach([0,1,3,2],id:\.self){i in
                    Button{s.manager=i}label:{
                        Image(systemName:["list.bullet.indent","slider.horizontal.3","eye","square.stack.3d.up"][i])
                            .foregroundStyle(i==0 ? Color(nsColor:rgb("BB791C")):blueInk).font(.system(size:16))
                            .frame(width:38,height:27).background(i==s.manager ? .white:barColor).border(lineColor)
                    }.buttonStyle(.plain).help(["特征管理器设计树","属性管理器","显示管理器","配置管理器"][i])
                }
                Spacer()
                Button{s.treeVisible=false}label:{Image(systemName:"chevron.left").frame(width:20,height:22)}.buttonStyle(.plain).help("隐藏管理器  F9")
            }.background(barColor)
            if s.manager==0 {Tree(s:s)}
            else if s.manager==3{ConfigManager(s:s)}
            else if s.manager==2{DisplayManager(s:s)}
            else if s.draft != nil {
                if s.adjustment.active{SketchAdjustPanel(s:s)}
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
            Toggle("显示边线",isOn:$s.drawEdges)
            Toggle("线框图",isOn:$s.wireframe)
            Toggle("透明显示未选中实体",isOn:$s.ghost)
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
    func item(_ icon:String,_ title:String,_ on:Bool=false,_ action:@escaping()->Void)->some View{
        Button(action:action){Image(systemName:icon).frame(width:25,height:24)}.buttonStyle(ToolButtonStyle(active:on)).help(title).accessibilityLabel(title)
    }
    var body:some View{
        HStack(spacing:1){
            item("arrow.up.left.and.arrow.down.right","整屏显示全图  F"){s.goView(5)}
            item("plus.magnifyingglass","放大"){s.orbit?.zoom(0.24)}
            item("minus.magnifyingglass","缩小"){s.orbit?.zoom(-0.24)}
            Divider().frame(height:18)
            Menu{ViewCommands(s:s)}label:{Image(systemName:"cube")}.menuStyle(.borderlessButton).fixedSize().help("视图定向  空格")
            item("rotate.3d","等轴测  Ctrl+7"){s.goView(0)}
            item("viewfinder","正视于  Ctrl+8"){s.goView(8)}
            Divider().frame(height:18)
            Menu{
                Button("带边线上色"){s.wireframe=false;s.drawEdges=true}
                Button("上色"){s.wireframe=false;s.drawEdges=false}
                Button("线框图"){s.wireframe=true}
            }label:{Image(systemName:"cube.fill")}.menuStyle(.borderlessButton).fixedSize().help("显示样式")
            item("eye","显示管理器",s.manager==2){s.treeVisible=true;s.manager=s.manager==2 ? 0:2}
            item("circle.lefthalf.filled","透明显示未选件",s.ghost){s.ghost.toggle()}
            item("grid","参考网格",s.grid){s.grid.toggle()}
        }.foregroundStyle(blueInk).font(.system(size:15)).padding(.horizontal,5).frame(height:30)
            .background(Color.white.opacity(0.77)).border(lineColor.opacity(0.8))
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
            Stage(studio:s).padding(.trailing,30)
            if s.ribbonVisible{HeadsUp(s:s).padding(.top,5)}
            if let hit=s.focus,let part=s.selection,!s.hasCommand,!s.busy,s.second==nil,s.boxIDs.isEmpty{
                SelectionPath(s:s,part:part,pick:hit).frame(maxWidth:340,alignment:.leading)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,8).padding(.top,s.ribbonVisible ? 42:8)
            }
            if s.parts.isEmpty && s.outlines.isEmpty && s.draft==nil && !s.busy{
                PlaneChooser(s:s).frame(maxWidth:.infinity,maxHeight:.infinity).padding(.top,30)
            }
            VStack{
                Spacer()
                if s.exploded>0{
                    HStack{Text("爆炸距离");Slider(value:$s.exploded,in:0.001...1.25);Button("还原"){s.exploded=0}}.padding(8).background(.white).frame(maxWidth:340)
                }
                if !s.solo.isEmpty {Button("退出隔离"){s.solo="";s.viewID+=1;s.orient(5)}}
                if s.choosingPlane && !s.parts.isEmpty {HStack{ForEach(ReferencePlane.allCases){p in Button(p.title){s.choosePlane(p)}}}.padding(7).background(barColor)}
                if s.busy{ProgressView(s.status).controlSize(.small).padding(8).background(.white)}
            }.padding(.bottom,12)
            if s.hasCommand {AcceptCancel(s:s,corner:true).frame(maxWidth:.infinity,alignment:.trailing).padding(6).padding(.trailing,30)}
        }.clipped()
    }
}
struct PlaneChooser:View{
    @ObservedObject var s:Studio
    @State var hover:ReferencePlane?
    func pts(_ p:ReferencePlane)->[CGPoint]{
        let a:CGPoint=CGPoint(x:60,y:150),b=CGPoint(x:224,y:236),c=CGPoint(x:382,y:150),d=CGPoint(x:218,y:64)
        if p == .top{return [a,b,c,d]}
        let v=p == .front ? [CGPoint(x:65,y:107),CGPoint(x:340,y:250)]:[CGPoint(x:362,y:101),CGPoint(x:101,y:238)]
        return [v[0],v[1],CGPoint(x:v[1].x,y:v[1].y-140),CGPoint(x:v[0].x,y:v[0].y-140)].map{CGPoint(x:$0.x,y:$0.y+43)}
    }
    func shape(_ p:ReferencePlane)->Path{Path{q in q.addLines(pts(p));q.closeSubpath()}}
    var body:some View{
        VStack(spacing:8){
            if s.doc.assembly==true && !s.choosingPlane{Button("插入零部件…"){s.trigger("insert")}}
            else{
                ZStack{
                    ForEach(ReferencePlane.allCases){p in
                        let active=hover==p || s.selectedPlane==p
                        let c=active ? Color.orange:blueInk
                        shape(p).fill(c.opacity(active ? 0.15:0.035)).overlay(shape(p).stroke(c,lineWidth:active ? 2:1))
                            .contentShape(shape(p)).onHover{hover=$0 ? p:nil}.onTapGesture{s.choosePlane(p)}
                    }
                    ForEach(ReferencePlane.allCases){p in
                        Button(p.title){s.choosePlane(p)}.buttonStyle(.plain)
                            .foregroundStyle(s.selectedPlane==p || hover==p ? Color.orange:blueInk)
                            .onHover{hover=$0 ? p:nil}.position(x:p == .front ? 74:p == .right ? 350:380,y:p == .top ? 170:26)
                    }
                    Image(systemName:"plus").foregroundStyle(.red).position(x:221,y:150)
                }.frame(width:442,height:304)
                if !s.choosingPlane {
                    Button("草图绘制"){s.trigger("sketch")}
                }
            }
        }
    }
}
struct TaskRail:View{
    @ObservedObject var s:Studio
    let titles=["最近文档","设计库","属性","快捷键"]
    var body:some View{
        HStack(spacing:0){
            if !s.taskPane.isEmpty{
                VStack(spacing:0){
                    HStack{Text(s.taskPane).bold();Spacer();Button{s.taskPane=""}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}.padding(8).background(barColor)
                    Divider()
                    if s.taskPane=="属性"{Properties(s:s)}
                    else if s.taskPane=="快捷键"{ShortcutGuide()}
                    else{ScrollView{
                        VStack(alignment:.leading,spacing:0){
                            if s.taskPane=="设计库"{
                                ForEach([9,8,0,5,1,2,3,7,6],id:\.self){i in
                                    Button{s.openSample(i)}label:{
                                        HStack{CommandIcon(id:["pad","mate","loft","sheet","","sketch","mate","strip","radial","sketchFillet"][i],size:22)
                                            Text(["法兰安装板","定位轴装配","变截面放样","U 形折弯板","","全约束矩形","三层闭环装配","异向折弯支架","双槽联轴盘","圆角安装框"][i]);Spacer()
                                        }.padding(9)
                                    }
                                }
                            }else{
                                Button("打开文件…"){s.open()}.padding(9)
                                ForEach(NSDocumentController.shared.recentDocumentURLs.prefix(16),id:\.self){url in
                                    Button(url.lastPathComponent){s.open(url)}.lineLimit(1).padding(8)
                                }
                            }
                        }.buttonStyle(ToolButtonStyle())
                    }}
                    Spacer(minLength:0)
                }.frame(width:245).background(.white).border(lineColor)
            }
            VStack(spacing:0){
                ForEach(titles.indices,id:\.self){i in
                    Button{s.taskPane=s.taskPane==titles[i] ? "":titles[i]}label:{
                        Image(systemName:["house","books.vertical.fill","list.bullet.rectangle","keyboard"][i]).font(.system(size:16))
                            .foregroundStyle(i==1 ? Color(nsColor:rgb("BB771F")):blueInk).frame(width:30,height:34)
                    }.buttonStyle(ToolButtonStyle(active:s.taskPane==titles[i])).help(titles[i]).accessibilityLabel(titles[i])
                    Divider().frame(width:29)
                }
                Spacer()
            }.background(barColor).border(lineColor)
        }
    }
}
struct LayoutBody:View{
    @ObservedObject var s:Studio
    @AppStorage("AxisManagerWidth") private var managerWidth:Double=266
    @State private var initialWidth:Double?
    var body:some View{
        VStack(spacing:0){
            if s.ribbonVisible{
                StandardBar(s:s).zIndex(10)
                CommandBar(s:s)
            }
            Divider()
            HStack(spacing:0){
                if s.treeVisible {
                    Manager(s:s).frame(width:managerWidth)
                    Rectangle().fill(lineColor).frame(width:1).padding(.horizontal,2).contentShape(Rectangle())
                        .onHover{inside in if inside{NSCursor.resizeLeftRight.push()}else{NSCursor.pop()}}
                        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{e in
                            if initialWidth==nil{initialWidth=managerWidth}
                            managerWidth=min(410,max(248,(initialWidth ?? managerWidth)+e.translation.width))
                        }.onEnded{_ in initialWidth=nil})
                }
                ZStack(alignment:.topTrailing){
                    if s.sketching && s.draft != nil {SketchView(s:s)}
                    else{CADCanvas(s:s)}
                    TaskRail(s:s)
                }.frame(minWidth:440,maxWidth:.infinity,maxHeight:.infinity)
            }
            Divider()
            HStack(spacing:7){
                Button{s.treeVisible.toggle()}label:{Image(systemName:"sidebar.left")}.buttonStyle(.plain).help("切换设计树  F9")
                if !s.ribbonVisible {Button("工具栏  F10"){s.ribbonVisible=true}}
                Text(s.problem.isEmpty ? s.status:s.problem).foregroundStyle(s.problem.isEmpty ? ink:Color.red).lineLimit(1).help(s.problem.isEmpty ? s.status:s.problem)
                Spacer(minLength:1)
                if s.sketching{Text(s.planeName);Divider();Text(s.sketchFreedom==0 ? "完全定义":s.sketchFreedom == -1 ? "过定义":"欠定义");Divider()}
                Text(s.sketching ? "正在编辑草图":s.doc.assembly==true ? "正在编辑装配体":"正在编辑零件")
                Divider()
                Text("MMGS").help("毫米、克、秒")
            }.font(.system(size:11.5)).frame(height:22).padding(.horizontal,9).background(barColor)
        }
    }
}
private struct ShortcutGuide:View{
    let rows=[("旋转","中键"),("平移","Ctrl + 中键"),("缩放","Shift + 中键"),("框选","左键拖动"),("手势","右键拖动"),
              ("快捷栏 / 视图","S / 空格"),("尺寸 / 测量","⇧D / M"),("矩形 / 圆","S → 矩形 / C"),
              ("直线 / 样条","L / B"),("拉伸 / 切除","E / X"),("适合窗口","F"),
              ("等轴测 / 正视于","Ctrl 7 / 8"),("重建","Ctrl B / Q")]
    var body:some View{
        Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:10){
            ForEach(rows.indices,id:\.self){i in
                GridRow{Text(rows[i].0);Text(rows[i].1).gridColumnAlignment(.trailing).foregroundStyle(.secondary)}
            }
        }.font(.callout).padding(12)
    }
}
