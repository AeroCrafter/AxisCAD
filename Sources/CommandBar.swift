import SwiftUI
import AppKit

let barColor=Color(nsColor:rgb("F1F1F1"))
let selectionBlue=Color(nsColor:rgb("CDE8FF"))
let lineColor=Color(nsColor:rgb("B2B3B4"))
let blueInk=Color(nsColor:rgb("24659D"))

struct ToolButtonStyle:ButtonStyle {
    var active=false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View{
        HoverSurface(pressed:configuration.isPressed || active){configuration.label}
            .opacity(enabled ? 1:0.38)
    }
}
struct HoverSurface<Content:View>:View{
    var pressed:Bool
    @ViewBuilder var content:()->Content
    @State private var over=false
    var body:some View{
        content().contentShape(Rectangle())
            .background(pressed ? selectionBlue:over ? Color(nsColor:rgb("E1F2FF")):.clear)
            .overlay(Rectangle().strokeBorder(pressed || over ? Color(nsColor:rgb("7BAED8")):.clear))
            .onHover{over=$0}
    }
}

// Original line art in a 32-point grid, shared by the toolbar and feature tree.
struct CommandIcon:View{
    let id:String
    var size:CGFloat=24
    var body:some View{
        Group{
            if let extra=NativeDocument.additional[id]{
                let name=["nativeTree":"tree","nativeDimensions":"smart","nativeRebuild":"rebuild","nativeProperties":"properties","nativeShowAll":"hide","editExisting":"edit"][id] ?? id
                DeskGlyph(name,extra.symbol,size)
            }else if let img=CommandImages.lookup(id=="reference" ? "plane":id=="duplicate" ? "componentPattern":id=="fix" ? "pin":id=="paint" ? "appearance":id,size){
                Image(nsImage:img).resizable().interpolation(.high).scaledToFit()
            }else if ["midpointLine","centerLine","perimeterCircle"].contains(id){
                Canvas{g,sz in
                    g.scaleBy(x:sz.width/32,y:sz.height/32)
                    var p=Path()
                    let marks:[CGPoint]
                    if id=="perimeterCircle"{
                        p.addEllipse(in:CGRect(x:4,y:4,width:24,height:24))
                        marks=[CGPoint(x:16,y:4),CGPoint(x:5.61,y:22),CGPoint(x:26.39,y:22)]
                    }else{
                        marks=[CGPoint(x:4,y:26),CGPoint(x:16,y:16),CGPoint(x:28,y:6)]
                        p.move(to:marks[0]);p.addLine(to:marks[2])
                    }
                    g.stroke(p,with:.color(Color(nsColor:rgb("3976A4"))),style:StrokeStyle(lineWidth:2.2,dash:id=="centerLine" ? [8,3,2,3]:[]))
                    for (i,q) in marks.enumerated() where i != 1 || id != "centerLine"{
                        let dot=Path(CGRect(x:q.x-2,y:q.y-2,width:4,height:4))
                        g.fill(dot,with:.color(id=="midpointLine" && i==1 ? .orange:.white))
                        g.stroke(dot,with:.color(ink),lineWidth:1)
                    }
                }.frame(width:size,height:size)
            }else if rectangleTools.dropFirst(2).contains(id){
                Canvas{g,sz in
                    g.scaleBy(x:sz.width/32,y:sz.height/32)
                    let points:[CGPoint]=id=="parallelogram" ? [.init(x:10,y:7),.init(x:30,y:7),.init(x:22,y:25),.init(x:2,y:25)]:
                        [.init(x:2,y:14),.init(x:23,y:4),.init(x:30,y:18),.init(x:9,y:28)]
                    var box=Path();box.addLines(points);box.closeSubpath()
                    g.stroke(box,with:.color(Color(nsColor:rgb("3F79A6"))),lineWidth:2.3)
                    let marks=id=="center3" ? [CGPoint(x:16,y:16),CGPoint(x:26.5,y:11),points[2]]:Array(points.prefix(3))
                    for p in marks{
                        let dot=Path(CGRect(x:p.x-2,y:p.y-2,width:4,height:4))
                        g.fill(dot,with:.color(.white));g.stroke(dot,with:.color(ink),lineWidth:1.05)
                    }
                }.frame(width:size,height:size)
            }else if id=="helix"{HelixGlyph().frame(width:size,height:size)}
            else if ["construction","sketchFillet","convert","convertAll","slot","centerSlot","sketchOffset","polygon","pad","cut","hole","plane","sketch","revolve","fillet","chamfer","surface","smart","rect","centerRect","line","circle","arc","ellipse","loft","shell","sweep","mirror","linear","radial","rebuild"].contains(id){
                Canvas{g,sz in
                    g.scaleBy(x:sz.width/32,y:sz.height/32)
                    let pen=Color(nsColor:rgb("324E66")),blue=Color(nsColor:rgb("3889CF"))
                    let light=Color(nsColor:rgb("D5E9FB")),side=Color(nsColor:rgb("81ACD5")),gold=Color(nsColor:rgb("FFBF43"))
                    let width=size<=18 ? 1.9:1.35
                    func draw(_ p:Path,_ color:Color?=nil,_ stroke:Color?=nil){
                        if let color{g.fill(p,with:.color(color))}
                        g.stroke(p,with:.color(stroke ?? pen),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
                    }
                    func line(_ a:[Double],_ color:Color?=nil,_ stroke:Color?=nil){
                        var p=Path();p.move(to:CGPoint(x:a[0],y:a[1]))
                        for i in stride(from:2,to:a.count,by:2){p.addLine(to:CGPoint(x:a[i],y:a[i+1]))}
                        if color != nil{p.closeSubpath()};draw(p,color,stroke)
                    }
                    func oval(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ color:Color?=nil,_ stroke:Color?=nil){
                        draw(Path(ellipseIn:CGRect(x:x,y:y,width:w,height:h)),color,stroke)
                    }
                    func block(_ x:Double,_ y:Double,_ r:Double,_ h:Double){
                        line([x-r,y,x,y+r/2,x,y+r/2+h,x-r,y+h],side)
                        line([x,y+r/2,x+r,y,x+r,y+h,x,y+r/2+h],blue)
                        line([x-r,y,x,y-r/2,x+r,y,x,y+r/2],light)
                    }
                    switch id{
                    case "convert","convertAll":
                        line([2,12,21,3,30,19,11,28,2,12],light,blue)
                        line([5,22,11,28,28,20],nil,.orange)
                        if id=="convertAll"{oval(11,11,9,8,.white,blue)}
                    case "slot","centerSlot":
                        draw(Path(roundedRect:CGRect(x:2,y:9,width:28,height:14),cornerRadius:7),light,blue)
                        line([5,16,27,16],nil,pen)
                        for x in id=="slot" ? [9.0,23] : [9.0,16,23]{oval(x-2,14,4,4,gold)}
                    case "polygon":
                        line([2,16,9,4,23,4,30,16,23,28,9,28,2,16],nil,blue)
                        oval(14,14,4,4,gold)
                    case "construction":
                        for i in [4.0,13,22]{line([i,31-i,i+5,26-i],nil,blue)}
                        oval(1,25,5,5,gold);oval(25,1,5,5,gold)
                    case "sketchFillet":
                        line([4,3,4,27,29,27],nil,side)
                        var fillet=Path();fillet.move(to:CGPoint(x:4,y:3))
                        fillet.addArc(tangent1End:CGPoint(x:4,y:27),tangent2End:CGPoint(x:29,y:27),radius:16)
                        fillet.addLine(to:CGPoint(x:29,y:27));draw(fillet,nil,blue)
                        oval(2,9,4,4,gold);oval(18,25,4,4,gold)
                    case "sketchOffset":
                        line([3,26,3,5,28,5],nil,blue);line([10,27,10,12,28,12],nil,pen)
                        line([16,17,16,27,26,27],nil,.orange)
                    case "rebuild":
                        draw(Path(roundedRect:CGRect(x:8,y:1,width:16,height:30),cornerRadius:3),pen)
                        for (i,c) in [Color.red,gold,Color.green].enumerated(){oval(12,3+Double(i)*9,8,8,c,c)}
                    case "plane","mirror","surface":
                        line([4,10,25,3,29,22,8,29],light.opacity(0.6),blue)
                        if id=="mirror"{block(7,12,6,9);block(25,17,6,9)}
                        if id=="surface"{line([4,10,8,29],nil,.orange)}
                    case "sketch":
                        line([4,5,24,5,24,27,4,27],.white,blue)
                        line([8,17,15,9,20,19,8,17],nil,blue)
                        line([12,29,14,23,26,11,30,15,18,27],gold)
                        line([12,29,14,23,18,27],pen)
                    case "smart":
                        line([5,26,5,8,17,8,17,26],nil,blue)
                        line([20,8,30,8]);line([20,26,30,26]);line([25,3,25,30])
                        line([22,14,25,8,28,14],pen);line([22,20,25,26,28,20],pen)
                    case "line","rect","centerRect","ellipse","circle","arc":
                        if id=="line"{line([4,26,27,5],nil,blue)}
                        else if id=="rect" || id=="centerRect"{line([3,7,29,7,29,25,3,25,3,7],nil,blue);if id=="centerRect"{line([3,7,29,25],nil,side);line([29,7,3,25],nil,side)}}
                        else if id=="arc"{var p=Path();p.addArc(center:CGPoint(x:16,y:18),radius:13,startAngle:.degrees(180),endAngle:.degrees(0),clockwise:false);draw(p,nil,blue)}
                        else{oval(3,id=="circle" ? 3:8,26,id=="circle" ? 26:16,nil,blue)}
                        if id=="line" || id=="rect"{oval(2,23,4,4,gold);oval(25,4,4,4,gold)}else{oval(14,14,4,4,gold)}
                    case "loft","revolve","sweep":
                        var p=Path();p.move(to:.init(x:3,y:24))
                        p.addQuadCurve(to:.init(x:10,y:6),control:.init(x:id=="loft" ? 10:18,y:16))
                        p.addLine(to:.init(x:22,y:6));p.addQuadCurve(to:.init(x:29,y:24),control:.init(x:18,y:20))
                        p.addQuadCurve(to:.init(x:3,y:24),control:.init(x:16,y:34))
                        draw(p,side);oval(10,3,12,6,light)
                        if id=="revolve"{line([16,1,16,31],nil,.orange);line([3,18,7,21,10,17],nil,pen)}
                        if id=="sweep"{line([5,30,16,18,16,6,25,1],nil,.orange)}
                    case "linear","radial":
                        for i in 0..<2{for j in 0..<2{block(8+Double(i)*16,6+Double(j)*15,6,6)}}
                        if id=="radial"{oval(5,5,22,22,nil,.orange);oval(14,14,4,4,gold)}
                    default:
                        block(16,14,14,9)
                        if id=="pad"{block(16,7,9,8)}
                        if id=="cut" || id=="shell" {line([7,14,16,9,25,14,16,19],pen);line([10,15,16,12,22,15,16,18],id=="cut" ? gold:blue)}
                        if id=="hole"{oval(9,10,14,8,pen);oval(11,13,10,5,side)}
                        if id=="fillet"{oval(10,10,13,9,gold)}
                        if id=="chamfer"{line([2,14,16,21,16,17,6,12],gold)}
                    }
                }
            }else{
                Image(systemName:tool(id).symbol).font(.system(size:size*0.83)).symbolRenderingMode(.palette).foregroundStyle(blueInk,Color.orange)
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct StandardBar:View{
    @ObservedObject var s:Studio
    @State private var query=""
    @FocusState private var searching:Bool
    private var results:[Tool]{
        var seen=Set<String>()
        var all=toolset.flatMap{$0}
        if let native=s.native{
            all=all.filter{native.supports($0.id)}+NativeDocument.additional.values.filter{native.supports($0.id)}.sorted{$0.id<$1.id}
        }
        return all.filter{seen.insert($0.id).inserted && ($0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query))}
    }
    func run(_ command:String){searching=false;query="";NSApp.keyWindow?.makeFirstResponder(nil);s.trigger(command)}
    func button(_ key:String,_ symbol:String,_ title:String,_ action:@escaping()->Void)->some View{
        Button(action:action){DeskGlyph(key,symbol,19).frame(width:26,height:27)}
            .help(title).accessibilityLabel(title)
    }
    private var search:some View{
        HStack(spacing:4){
            Image(systemName:"magnifyingglass").foregroundStyle(infoGray)
            TextField("搜索命令",text:$query).textFieldStyle(.plain).focused($searching)
                .onSubmit{if let t=results.first{run(t.id)}}
                .onExitCommand{query="";searching=false}
            Image(systemName:"arrowtriangle.down.fill").font(.system(size:6)).foregroundStyle(infoGray)
        }.padding(.horizontal,5).frame(minWidth:95,idealWidth:168,maxWidth:184,minHeight:21,maxHeight:21).background(.white).border(lineColor)
        .overlay(alignment:.topTrailing){
            if searching && !query.isEmpty{
                VStack(alignment:.leading,spacing:0){
                    if results.isEmpty{Text("未找到命令").padding(6)}
                    ForEach(Array(results.prefix(12))){t in
                        Button{run(t.id)}label:{HStack{CommandIcon(id:t.id,size:17);Text(t.title);Spacer();Text(t.key)}.padding(5)}
                    }
                }.frame(width:189).background(.white).border(lineColor).shadow(radius:4).offset(y:24)
            }
        }
    }
    private func buttons(_ wide:Bool)->some View{
        HStack(spacing:1){
            button("home","house","欢迎使用 AxisCAD"){s.presentHome()}
            button("new","doc","新建  ⌘N"){s.chooseDocument()}
            button("open","folder","打开  ⌘O"){s.open()}
            button("save","externaldrive","保存  ⌘S"){s.save()}
            if wide{
                Menu{
                    Button("另存为…"){s.save(asCopy:true)}
                    if s.modeling{ForEach(toolset[5]){t in Button(t.id=="group" ? "保存为 ."+s.saveExtension+"…":t.title){s.trigger(t.id)}}}
                }label:{TriangleMenuMark()}.fixedSize()
                if s.modeling{button("print","printer","生成可打印工程图"){s.startDrawing()}}
            }
            if s.modeling || s.native != nil{
                button("undo","arrow.uturn.backward","撤销  ⌘Z"){s.historyStep(false)}
                    .disabled(!s.canUndoAction)
                button("redo","arrow.uturn.forward","重做  ⇧⌘Z"){s.historyStep(true)}
                    .disabled(!s.canRedoAction)
                Divider().frame(height:21).padding(.horizontal,3)
                button("select","cursorarrow","选择   Esc"){s.escapeCommand()}
                button("rebuild","arrow.triangle.2.circlepath","重建  ⌘B"){s.rebuildCurrent()}
                if wide{
                    button("properties","list.bullet.rectangle","属性"){if let native=s.native{native.action("nativeProperties")}else{s.taskPane=s.taskPane=="属性" ? "":"属性"}}
                }
            }
            button("options","gearshape","选项"){s.openOptions()}
        }.fixedSize()
    }
    var body:some View{
        GeometryReader{geo in
            HStack(spacing:3){
                DesktopMenu(s:s)
                Divider().frame(height:28)
                buttons(geo.size.width>=1140)
                Text(s.atStart || (s.welcomePage != nil && s.doc.features.isEmpty) ? "AxisCAD":s.basename+(s.unsaved ? " *":""))
                    .lineLimit(1).truncationMode(.middle).frame(minWidth:26,maxWidth:.infinity)
                    .padding(.horizontal,4).frame(height:30).overlay(TitleDrag())
                if geo.size.width>1060 && s.drawingFile==nil{search.frame(width:geo.size.width>1200 ? 172:122)}
                button("help","questionmark.circle","帮助"){s.openGuide()}
                CaptionButtons(studio:s)
            }.frame(width:geo.size.width,height:30)
        }.frame(height:31).background(barColor)
        .buttonStyle(ToolButtonStyle()).menuStyle(.borderlessButton).menuIndicator(.hidden).font(.system(size:12))
    }
}

struct TriangleMenuMark:View{
    var body:some View{Image(systemName:"arrowtriangle.down.fill").font(.system(size:6)).foregroundStyle(ink).frame(width:11,height:15)}
}

private struct ButtonEnds:PreferenceKey{
    static var defaultValue:[String:CGFloat]{[:]}
    static func reduce(value:inout [String:CGFloat],nextValue:()->[String:CGFloat]){
        value.merge(nextValue(),uniquingKeysWith:{_,last in last})
    }
}
private extension View{
    func measureButton(_ keys:[String])->some View{
        background(GeometryReader{g in
            let end=g.frame(in:.named("command-buttons")).maxX
            Color.clear.preference(key:ButtonEnds.self,value:Dictionary(keys.map{($0,end)},uniquingKeysWith:{a,_ in a}))
        })
    }
}

struct CommandBar:View {
    @ObservedObject var s:Studio
    @AppStorage("AxisCompactCommands",store:CommandLayout.preferences) var compact=false
    @AppStorage(CommandLayout.storage,store:CommandLayout.preferences) private var settings=Data()
    @State private var ends=[String:CGFloat]()
    private var plan:CommandLayout{CommandLayout.decode(settings)}
    private func retainAvailableTab(){
        let visible=plan.available(sketch:s.sketching)
        if !visible.contains(s.tab){s.tab=visible.first ?? 0}
    }
    private func setVisible(_ i:Int,_ on:Bool){
        var next=plan;next.show(i,on)
        settings=next.encoded
        let visible=next.available(sketch:s.sketching)
        if !visible.contains(s.tab){s.tab=visible.first ?? 0}
    }
    func item(_ id:String,_ small:Bool,_ level:CGFloat)->some View{
        let t=NativeDocument.additional[id] ?? tool(id)
        let assemblyTitles=["insert":"插入\n零部件","linear":"线性零部件\n阵列","move":"移动\n零部件","duplicate":"复制零部件","fix":s.focus.map{s.isFixed($0.id) ? "浮动":"固定"} ?? "固定 / 浮动","isolate":"隔离","boolean":"组合","explode":"爆炸视图","collision":"干涉检查","bom":"材料\n明细表"]
        let title=id=="group" ? "保存为\n."+s.saveExtension:s.tab==3 ? (assemblyTitles[id] ?? t.title):id=="sketch" ? (s.sketching ? "退出草图":s.tab==6 ? "草图绘制":"草图"):t.title
        let active = (id=="mate" && s.pickingMate) || (s.draft?.kind==id && id != "sketch") || s.sketchCommand==id || (id=="smart" && s.smartDimension)
            || (s.trimming && id==(s.curves.trim.mode == .extend ? "extend":"trim"))
            || (id=="autoRelations" && s.curves.automatic) || (id=="relations" && s.floatingBar=="relations")
            || (id=="snap" && s.snap) || id==s.adjustment.command || (id=="construction" && s.draft?.construction==true)
        let titleOverride=["member":"结构构件","trimMember":"剪裁/延伸","meshLines":"显示网格","finishTag":"表面\n粗糙度","datumTag":"基准特征\n符号","capture3D":"捕获\n3D 视图","viewPDF":"发布到\nPDF","nativeSetup":"写入设置","noteList":"注解\n管理器"]
        let label=titleOverride[id] ?? title.replacingOccurrences(of:"异型孔向导",with:"异型孔\n向导").replacingOccurrences(of:"参考几何体",with:"参考\n几何体").replacingOccurrences(of:"凸台/基体",with:"\n凸台/基体").replacingOccurrences(of:"显示/删除几何关系",with:"显示/删除\n几何关系")
        return Button{s.trigger(id)}label:{
            if compact{CommandIcon(id:id,size:21+5*level).frame(width:31+5*level,height:29+5*level)}
            else if small{HStack(spacing:4){CommandIcon(id:id,size:17+3*level);Text(id=="helix" ? "螺旋线":title).lineLimit(1);Spacer(minLength:1)}.frame(width:3*level+(s.tab==3 ? 105 : ["centerSlot","convert","convertAll","relations","addRelation","autoRelations","corner3","center3","parallelogram"].contains(id) ? 112:76),height:21+3*level).padding(.leading,3)}
            else{VStack(spacing:3){CommandIcon(id:id,size:22+6*level);Text(label).multilineTextAlignment(.center).frame(height:31,alignment:.top)}.padding(.horizontal,4).frame(minWidth:48+4*level).frame(height:66+9*level)}
        }.buttonStyle(ToolButtonStyle(active:active || (id=="instant" && s.instant3D) || (id=="meshLines" && s.meshLines) || (id=="toggleNotes" && s.showMarks))).help(title+"  "+t.key).accessibilityLabel(title).flowTarget("tool."+id)
    }
    private func buttons(_ groups:[[[String]]],_ scale:CGFloat)->some View{
        HStack(spacing:4){
            ForEach(groups.indices,id:\.self){i in
                if i>0{Divider().padding(.vertical,3)}
                ForEach(groups[i],id:\.self){column in
                    if compact {ForEach(column,id:\.self){id in item(id,false,scale).measureButton([id])}}
                    else {VStack(alignment:.leading,spacing:0){ForEach(column,id:\.self){id in item(id,column.count>1,scale)}}.measureButton(column)}
                }
            }
        }.padding(.horizontal,7).fixedSize(horizontal:true,vertical:false)
        .coordinateSpace(name:"command-buttons")
        .onPreferenceChange(ButtonEnds.self){value in
            if !value.isEmpty && value != ends{ends=value}
        }
    }
    private func overflow(_ groups:[[[String]]])->some View{
        Menu{
            ForEach(groups.indices,id:\.self){i in
                if i>0{Divider()}
                ForEach(groups[i].flatMap{$0},id:\.self){id in
                    Button((NativeDocument.additional[id] ?? tool(id)).title){s.trigger(id)}
                }
            }
        }label:{
            Image(systemName:"chevron.right.2").font(.system(size:11,weight:.medium)).frame(width:23)
                .frame(maxHeight:.infinity).background(barColor)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:true,vertical:false)
        .help("查看其余“"+tabs[s.tab]+"”命令").accessibilityLabel("更多命令")
    }
    private var menu:some View{
        Group{
            Menu("选项卡"){
                ForEach(plan.order,id:\.self){i in
                    Toggle(tabs[i],isOn:Binding(get:{!plan.hidden.contains(i)},set:{setVisible(i,$0)}))
                        .disabled(!plan.hidden.contains(i) && plan.visible.count==1)
                }
            }
            Toggle("使用带文字的大按钮",isOn:Binding(get:{!compact},set:{compact = !$0}))
            Menu("图标大小"){
                ForEach(CommandLayout.sizeNames.indices,id:\.self){i in
                    Button{
                        var next=plan;next.size=i;settings=next.encoded
                    }label:{
                        if plan.size==i{Label(CommandLayout.sizeNames[i],systemImage:"checkmark")}
                        else{Text(CommandLayout.sizeNames[i])}
                    }
                }
            }
            Divider()
            Button("自定义…"){s.panel="customize"}
            Button("隐藏工具栏  F10"){s.ribbonVisible=false}
        }
    }
    var body:some View{
        let layout=plan
        let groups=s.native?.ribbonGroups(layout.groups(s.tab),tab:s.tab) ?? layout.groups(s.tab)
        let scale=CGFloat(layout.size)
        VStack(alignment:.leading,spacing:0){
            GeometryReader{bounds in
                if s.native==nil && s.tab==6 && !compact && layout.custom[6]==nil && bounds.size.width>=860+scale*60{
                    SketchRibbon(s:s,size:scale,available:bounds.size.width)
                }else{
                let fit=CommandLayout.fit(groups,ends:ends,available:bounds.size.width)
                HStack(spacing:0){
                    buttons(groups,scale)
                        .frame(width:fit.width,alignment:.leading)
                        .clipped().contentShape(Rectangle())
                    Spacer(minLength:0)
                    if !fit.hidden.isEmpty{
                        Divider()
                        overflow(fit.hidden).frame(width:26).background(barColor)
                    }
                }.frame(width:bounds.size.width,alignment:.leading)
                }
            }
            .frame(height:compact ? 34+5*scale:75+9*scale)
            .background(Color(nsColor:rgb("F7F7F7"))).border(lineColor)
            HStack(spacing:0){
                let pages=layout.available(sketch:s.sketching)
                let secondary=pages.filter{($0==3 && s.documentKind != .assembly || $0==5) && $0 != s.tab}
                ForEach(pages.filter{!secondary.contains($0)},id:\.self){i in
                    Button{s.tab=i}label:{
                        Text(tabs[i]).lineLimit(1).fixedSize().fontWeight(s.tab==i ? .medium:.regular).padding(.horizontal,6).frame(height:22)
                            .background(s.tab==i ? Color(nsColor:rgb("F7F7F7")):Color(nsColor:rgb("DEDEDE"))).border(lineColor)
                            .overlay(alignment:.top){if s.tab==i{Rectangle().fill(.white).frame(height:2).padding(.horizontal,1)}}
                    }.buttonStyle(.plain).offset(y:-1).flowTarget("tab."+String(i))
                }
                if !secondary.isEmpty{
                    Menu{
                        ForEach(secondary,id:\.self){i in Button(tabs[i]){s.tab=i}}
                        Divider()
                        Button("自定义…"){s.panel="customize"}
                    }label:{Image(systemName:"chevron.right.2").font(.system(size:9)).frame(width:20,height:19)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("其他命令选项卡")
                }
                Spacer(minLength:0)
                Button{compact.toggle()}label:{Image(systemName:compact ? "chevron.down":"chevron.up").frame(width:23,height:20)}
                    .buttonStyle(.plain).help("切换带文字的大按钮与紧凑工具栏")
            }.padding(.horizontal,5)
        }.font(.system(size:12)).background(barColor)
            .contextMenu{menu}
            .onAppear{retainAvailableTab()}
            .onChange(of:settings){_,_ in retainAvailableTab()}
            .onChange(of:s.sketching){_,_ in retainAvailableTab()}
            .onChange(of:s.tab){_,_ in retainAvailableTab()}
    }
}
