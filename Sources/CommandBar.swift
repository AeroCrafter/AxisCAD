import SwiftUI
import AppKit

let barColor=Color(nsColor:rgb("F2F3F5"))
let selectionBlue=Color(nsColor:rgb("CDE8FF"))
let lineColor=Color(nsColor:rgb("B5BBC1"))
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
            if ["construction","sketchFillet","convert","convertAll","slot","centerSlot","sketchOffset","polygon","pad","cut","hole","plane","sketch","revolve","fillet","chamfer","surface","smart","rect","centerRect","line","circle","arc","ellipse","loft","shell","sweep","mirror","linear","radial","rebuild"].contains(id){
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
        return toolset.flatMap{$0}.filter{seen.insert($0.id).inserted && ($0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query))}
    }
    func run(_ command:String){searching=false;query="";NSApp.keyWindow?.makeFirstResponder(nil);s.trigger(command)}
    func button(_ symbol:String,_ title:String,_ action:@escaping()->Void)->some View{
        Button(action:action){Image(systemName:symbol).font(.system(size:15)).foregroundStyle(blueInk).frame(width:28,height:26)}
            .help(title).accessibilityLabel(title)
    }
    var body:some View{
        HStack(spacing:1){
            Text("AxisCAD").italic().font(.system(size:18,weight:.bold)).foregroundStyle(Color(nsColor:rgb("AE2830"))).padding(.horizontal,11)
            Menu("文件"){
                Button("新建…     Ctrl+N"){s.panel="new"};Button("打开…     Ctrl+O"){s.open()}
                Button("保存     Ctrl+S"){s.save()};Button("另存为…"){s.save(asCopy:true)}
                Divider();ForEach(toolset[5]){t in Button(t.title){s.trigger(t.id)}}
            }.fixedSize()
            Menu("编辑"){
                Button("撤销"){s.historyStep(false)};Button("重做"){s.historyStep(true)}
                if let f=s.activeFeature{Button("编辑特征"){s.edit(f)};if f.isProfile{Button("编辑草图"){s.editSketch(f)}}}
                Button("重建模型"){s.rebuildCurrent()}
            }.fixedSize()
            Menu("视图"){
                ViewCommands(s:s);Divider()
                Toggle("设计树   F9",isOn:$s.treeVisible);Toggle("工具栏   F10",isOn:$s.ribbonVisible)
            }.fixedSize()
            Menu("插入"){ForEach([0,6,1,2,3],id:\.self){i in Menu(tabs[i]){ForEach(toolset[i]){t in Button(t.title){s.trigger(t.id)}}}}}.fixedSize()
            Menu("工具"){ForEach(toolset[4]){t in Button(t.title){s.trigger(t.id)}};Divider();Button("快捷键"){s.taskPane="快捷键"}}.fixedSize()
            Divider().padding(.horizontal,6)
            button("doc","新建  Ctrl+N"){s.panel="new"}
            button("folder","打开  Ctrl+O"){s.open()}
            button("externaldrive","保存  Ctrl+S"){s.save()}
            button("arrow.uturn.backward","撤销  Ctrl+Z"){s.historyStep(false)}.disabled(s.sketching ? s.sketchUndo.isEmpty:s.history.isEmpty)
            button("arrow.uturn.forward","重做  Ctrl+Y"){s.historyStep(true)}.disabled(s.sketching ? s.sketchRedo.isEmpty:s.future.isEmpty)
            Divider().padding(.horizontal,4)
            button("cursorarrow","选择  Esc"){s.escapeCommand()}
            Button{s.rebuildCurrent()}label:{CommandIcon(id:"rebuild",size:21).frame(width:28,height:26)}.help("重建  Ctrl+B")
            button("ruler","测量  M"){s.trigger("measure")}
            Spacer(minLength:2)
            HStack(spacing:4){
                Image(systemName:"magnifyingglass").foregroundStyle(infoGray)
                TextField("搜索命令",text:$query).textFieldStyle(.plain).focused($searching)
                    .onSubmit{if let t=results.first{run(t.id)}}
                    .onExitCommand{query="";searching=false}
            }.padding(.horizontal,6).frame(width:150,height:22).background(.white).border(lineColor)
            .overlay(alignment:.topLeading){
                if searching && !query.isEmpty{
                    VStack(alignment:.leading,spacing:0){
                        if results.isEmpty{Text("未找到命令").padding(6)}
                        ForEach(Array(results.prefix(10))){t in
                            Button{run(t.id)}label:{HStack{CommandIcon(id:t.id,size:16);Text(t.title);Spacer();Text(t.key)}.padding(5)}
                        }
                    }.frame(width:170).background(.white).border(lineColor).shadow(radius:4).offset(x:-20,y:24)
                }
            }
            button("questionmark.circle","使用说明"){if let url=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(url)}}
        }.buttonStyle(ToolButtonStyle()).menuStyle(.borderlessButton).menuIndicator(.hidden).font(.system(size:12))
            .padding(.trailing,6).frame(height:31).background(barColor)
    }
}

struct CommandBar:View {
    @ObservedObject var s:Studio
    @AppStorage("AxisCompactCommands") var compact=false
    var groups:[[[String]]] {
        switch s.tab {
        case 0:return [[["pad"],["revolve"],["sweep","loft","surface"]],[["cut"],["hole"],["revolveCut"],["sweepCut","loftCut","push"]],[["fillet"],["linear"],["chamfer","shell","mirror"]],[["boolean","radial","material"]],[["sketch"],["dim","measure","mass"]]]
        case 6:return [[["sketch"],["smart"]],[["line","rect","centerRect"],["circle","arc","ellipse"],["slot","centerSlot","polygon"],["spline","construction","snap"]],[["sketchFillet"],["convert","convertAll","solve"],["sketchOffset"],["relations"]],[["pad"],["cut"]]]
        default:return [toolset[s.tab].map{[$0.id]}]
        }
    }
    func item(_ id:String,_ small:Bool)->some View{
        let t=tool(id)
        let title=id=="sketch" ? (s.sketching ? "退出草图":s.tab==6 ? "草图绘制":"草图"):t.title
        let active = (s.draft?.kind==id && id != "sketch") || s.sketchTool==id || (id=="smart" && s.smartDimension)
            || (id=="snap" && s.snap) || id==s.adjustment.command || (id=="construction" && s.draft?.construction==true)
        let label=title.replacingOccurrences(of:"凸台/基体",with:"\n凸台/基体").replacingOccurrences(of:"显示/删除几何关系",with:"显示/删除\n几何关系")
        return Button{s.trigger(id)}label:{
            if compact{CommandIcon(id:id,size:21).frame(width:31,height:29)}
            else if small{HStack(spacing:4){CommandIcon(id:id,size:17);Text(title).lineLimit(1);Spacer(minLength:1)}.frame(width:["centerSlot","convert","convertAll"].contains(id) ? 100:76,height:21).padding(.leading,3)}
            else{VStack(spacing:2){CommandIcon(id:id,size:29);Text(label).multilineTextAlignment(.center).frame(height:30,alignment:.top)}.padding(.horizontal,5).frame(minWidth:50).frame(height:63)}
        }.buttonStyle(ToolButtonStyle(active:active)).help(title+"  "+t.key).accessibilityLabel(title)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:4){
                    ForEach(groups.indices,id:\.self){i in
                        if i>0{Divider().padding(.vertical,3)}
                        ForEach(groups[i],id:\.self){column in
                            if compact {ForEach(column,id:\.self){id in item(id,false)}}
                            else {VStack(alignment:.leading,spacing:0){ForEach(column,id:\.self){id in item(id,column.count>1)}}}
                        }
                    }
                }.padding(.horizontal,7)
            }.frame(height:compact ? 34:69).background(.white).border(lineColor)
            HStack(spacing:0){
                ForEach(tabOrder,id:\.self){i in
                    Button{s.tab=i}label:{
                        Text(tabs[i]).fontWeight(s.tab==i ? .medium:.regular).padding(.horizontal,15).frame(height:23)
                            .background(s.tab==i ? Color.white:barColor).border(lineColor)
                            .overlay(alignment:.top){if s.tab==i{Rectangle().fill(.white).frame(height:2).padding(.horizontal,1)}}
                    }.buttonStyle(.plain).offset(y:-1)
                }
                Spacer()
                Button{compact.toggle()}label:{Image(systemName:compact ? "chevron.down":"chevron.up").frame(width:23,height:20)}.buttonStyle(.plain).help("切换大按钮与紧凑工具栏")
            }.padding(.horizontal,5)
        }.font(.system(size:11.5)).background(barColor)
        .contextMenu{Toggle("紧凑按钮",isOn:$compact);Button("隐藏工具栏  F10"){s.ribbonVisible=false}}
    }
}
