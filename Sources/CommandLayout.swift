import SwiftUI

struct CommandLayout:Codable,Equatable {
    static let storage="AxisCommandManagerLayout"
    #if AXIS_TEST
    static let testDomain="AxisToolbars-"+UUID().uuidString
    static let preferences=UserDefaults(suiteName:testDomain)!
    #else
    static let preferences=UserDefaults.standard
    #endif
    var order=tabOrder
    var hidden=Set<Int>()
    var size=0
    var custom=[Int:[String]]()
    static let catalog:[Tool]={
        var seen=Set<String>()
        return toolset.flatMap{$0}.filter{seen.insert($0.id).inserted}
    }()
    static let keys=Set(catalog.map(\.id))
    static let sizeNames=["小","中","大"]
    static var current:Self{decode(preferences.data(forKey:storage) ?? Data())}
    static func decode(_ data:Data)->Self{
        guard !data.isEmpty,let result=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
        return result.validated
    }
    var encoded:Data{(try? JSONEncoder().encode(validated)) ?? Data()}
    var validated:Self{
        var copy=self
        var seen=Set<Int>()
        let migrated=order==[0,6,1,2,3,4,5] ? tabOrder:order
        copy.order=(migrated+tabOrder).filter{tabOrder.contains($0) && seen.insert($0).inserted}
        copy.hidden=hidden.intersection(Set(tabOrder))
        if copy.hidden.count==tabOrder.count{copy.hidden.remove(0)}
        copy.size=min(2,max(0,size))
        copy.custom=[:]
        for (key,row) in custom where tabOrder.contains(key){
            var used=Set<String>()
            let ids=row.filter{Self.keys.contains($0) && used.insert($0).inserted}
            if !ids.isEmpty && ids != Self.standard(key){copy.custom[key]=ids}
        }
        return copy
    }
    var visible:[Int]{order.filter{!hidden.contains($0)}}
    func available(sketch:Bool)->[Int]{order.filter{!hidden.contains($0) || (sketch && $0==6)}}
    func adjacent(to current:Int,back:Bool,sketch:Bool)->Int{
        let pages=available(sketch:sketch)
        guard let i=pages.firstIndex(of:current) else{return pages.first ?? 0}
        return pages[(i+(back ? -1:1)+pages.count)%pages.count]
    }
    mutating func show(_ tab:Int,_ on:Bool){
        if on{hidden.remove(tab)}
        else if visible.count>1{hidden.insert(tab)}
    }
    mutating func move(_ tab:Int,by distance:Int){
        guard let i=order.firstIndex(of:tab),order.indices.contains(i+distance) else{return}
        order.swapAt(i,i+distance)
    }
    static func standard(_ tab:Int)->[String]{standardGroups(tab).flatMap{$0}.flatMap{$0}}
    func commands(_ tab:Int)->[String]{custom[tab] ?? Self.standard(tab)}
    mutating func put(_ id:String,on tab:Int,at position:Int?=nil){
        guard Self.keys.contains(id) else{return}
        var list=commands(tab).filter{$0 != id}
        let i=min(list.count,max(0,position ?? list.count))
        list.insert(id,at:i)
        custom[tab]=list
    }
    mutating func remove(_ id:String,on tab:Int){
        let items=commands(tab).filter{$0 != id}
        if !items.isEmpty{custom[tab]=items}
    }
    func groups(_ tab:Int)->[[[String]]]{
        let standard=Self.standardGroups(tab)
        guard let custom=custom[tab] else{return standard}
        // Retain the native stack of related commands whenever they are
        // adjacent. Reordering one button need not flatten the entire ribbon.
        var placement=[String:(Int,Int)]()
        for (i,group) in standard.enumerated(){
            for (j,col) in group.enumerated(){for id in col{placement[id]=(i,j)}}
        }
        var result=[[[String]]](),previous=(-1,-1)
        for (i,id) in custom.enumerated(){
            let position=placement[id] ?? (standard.count,i)
            if position.0 != previous.0{result.append([[id]])}
            else if position.1 != previous.1{result[result.count-1].append([id])}
            else{
                let last=result.count-1
                let column=result[last].count-1
                result[last][column].append(id)
            }
            previous=position
        }
        return result
    }
    // Measure the intrinsic trailing edge of each column. Large icons, long
    // translations and a narrowed window all move whole columns into the menu.
    static func fit(_ groups:[[[String]]],ends:[String:CGFloat],available:CGFloat)->(width:CGFloat,hidden:[[[String]]]){
        let width=max(0,available)
        guard let last=ends.values.max(),last+6>width else{return (width,[])}
        let stop=max(0,width-30)
        let visible=(ends.values.filter{$0<=stop}.max() ?? 0)
        let hidden=groups.map{group in
            group.map{column in column.filter{(ends[$0] ?? width)>stop}}.filter{!$0.isEmpty}
        }.filter{!$0.isEmpty}
        return (min(stop,visible+1),hidden)
    }
    static func standardGroups(_ tab:Int)->[[[String]]] {
        switch tab {
        case 0:return [[["pad"],["revolve"],["sweep","loft","surface"]],[["cut"],["hole"],["revolveCut"],["sweepCut","loftCut","push"]],[["fillet"],["linear"],["rib","draft","shell"],["intersect","mirror","chamfer"]],[["reference"],["curve","helix"]],[["instant"]],[["boolean","radial","scale"],["dome","split","heal"]]]
        case 1:return [[["surface"],["revolve"],["sweep","loft"]],[["planar"],["fillSurface"],["offsetSurface","offset"]],[["knit"],["heal"],["thicken","thickCut"]],[["helix","curve"],["sphere","section"]]]
        case 3:return [[["insert"],["mate"],["linear"],["move"]],[["duplicate","fix","isolate"],["hole","boolean","reference"]],[["explode"],["collision"],["bom"]],[["drawing"],["instant"]]]
        case 6:return [[["sketch"],["smart"]],[["line","rect","centerRect"],["circle","arc","ellipse"],["slot","centerSlot","polygon"],["spline","construction","snap"],["sketchFillet","sketchText","sketchPoint"]],[["trim"],["extend","sketchOffset","surfaceSketchOffset"],["convert","convertAll","solve"],["addRelation","relations","autoRelations"]],[["mirrorSketch","linearSketch","polarSketch"],["moveSketch","copySketch","rotateSketch"],["scaleSketch","repairSketch","shadedSketch"],["rapidSketch"],["instant2D"]],[["pad"],["cut"]],[["centerLine","midpointLine","perimeterCircle"],["corner3","center3","parallelogram"]]]
        default:return [toolset[tab].map{[$0.id]}]
        }
    }
}

struct CustomizeCommands:View {
    @ObservedObject var s:Studio
    @AppStorage(CommandLayout.storage,store:CommandLayout.preferences) private var settings=Data()
    @AppStorage("AxisCompactCommands",store:CommandLayout.preferences) private var compact=false
    @State private var draft=CommandLayout()
    @State private var gestures=SketchGestures.current
    @State private var useText=true
    @State private var mode=0
    @State private var tab=0
    @State private var category = -1
    @State private var query=""
    @State private var source:String?
    @State private var destination:String?
    @State private var prepared=false
    private var choices:[Tool]{
        let all=category<0 ? CommandLayout.catalog:toolset[category]
        return all.filter{query.isEmpty || ($0.title+" "+$0.id+" "+$0.key).localizedCaseInsensitiveContains(query)}
    }
    private func insert(_ key:String){
        if !draft.commands(tab).contains(key){draft.put(key,on:tab)}
        destination=key
    }
    private func drop(_ key:String){draft.remove(key,on:tab);destination=nil}
    private func move(_ step:Int){
        guard let selected=destination,let i=draft.commands(tab).firstIndex(of:selected) else{return}
        draft.put(selected,on:tab,at:i+step)
    }
    private func entry(_ key:String,_ title:String,selected:Bool)->some View{
        HStack(spacing:7){
            CommandIcon(id:key,size:18)
            Text(title).lineLimit(1)
            Spacer()
            Text(tool(key).key).font(.system(size:11)).foregroundStyle(.secondary)
        }.padding(.horizontal,6).frame(height:26).contentShape(Rectangle())
        .background(selected ? selectionBlue:Color.white)
    }
    private var tabsPanel:some View{
        HStack(alignment:.top,spacing:22){
            VStack(alignment:.leading,spacing:6){
                Text("命令管理器选项卡").fontWeight(.medium)
                VStack(spacing:0){
                    ForEach(draft.order,id:\.self){i in
                        HStack{
                            Toggle("",isOn:Binding(get:{!draft.hidden.contains(i)},set:{draft.show(i,$0)}))
                                .labelsHidden().toggleStyle(.checkbox)
                                .disabled(!draft.hidden.contains(i) && draft.visible.count==1)
                            Text(tabs[i])
                            Spacer()
                        }.padding(.horizontal,8).frame(height:30)
                            .background(tab==i ? selectionBlue:Color.white)
                            .contentShape(Rectangle()).onTapGesture{tab=i}
                    }
                }.background(.white).border(lineColor)
                HStack{
                    Button("上移"){draft.move(tab,by:-1)}.disabled(tab==draft.order.first)
                    Button("下移"){draft.move(tab,by:1)}.disabled(tab==draft.order.last)
                    Spacer();Button("编辑命令…"){mode=1}
                }
            }.frame(width:274)
            VStack(alignment:.leading,spacing:14){
                Text("按钮与文字").fontWeight(.medium)
                Toggle("使用带文字的大按钮",isOn:$useText).toggleStyle(.checkbox)
                Picker("图标大小",selection:$draft.size){
                    ForEach(CommandLayout.sizeNames.indices,id:\.self){i in
                        Text(CommandLayout.sizeNames[i]).tag(i)
                    }
                }.pickerStyle(.segmented)
                Divider()
                Text("预览").foregroundStyle(infoGray)
                preview
                Text("按 ⌘ fn ↑ 或 ⌘ fn ↓ 切换可见选项卡。编辑草图时会临时显示草图选项卡。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private var preview:some View{
        HStack(spacing:3){
            ForEach(Array(draft.commands(tab).prefix(4)),id:\.self){key in
                VStack(spacing:5){
                    CommandIcon(id:key,size:CGFloat(22+draft.size*6))
                    if useText{Text(tool(key).title).font(.system(size:11)).lineLimit(2).multilineTextAlignment(.center).frame(width:69,height:28,alignment:.top)}
                }
            }
        }.frame(maxWidth:.infinity,minHeight:86).background(Color(nsColor:rgb("F7F7F7"))).border(lineColor)
    }
    private var sourceList:some View{
        VStack(alignment:.leading,spacing:6){
            Picker("类别",selection:$category){
                Text("所有命令").tag(-1)
                ForEach(tabOrder,id:\.self){i in Text(tabs[i]).tag(i)}
            }.onChange(of:category){_,_ in source=nil}
            TextField("查找命令",text:$query).onChange(of:query){_,_ in source=nil}
            ScrollView{
                LazyVStack(spacing:0){
                    ForEach(choices){command in
                        entry(command.id,command.title,selected:source==command.id)
                            .onTapGesture(count:2){insert(command.id)}.onTapGesture{source=command.id}
                            .onDrag{NSItemProvider(object:command.id as NSString)}
                    }
                    if choices.isEmpty{Text("没有匹配的命令").foregroundStyle(.secondary).padding(10)}
                }
            }.background(.white).border(lineColor)
        }
    }
    private var selectedList:some View{
        let items=draft.commands(tab)
        let index=items.firstIndex(of:destination ?? "")
        return VStack(alignment:.leading,spacing:6){
            Picker("选项卡",selection:$tab){
                ForEach(draft.order,id:\.self){i in Text(tabs[i]+(draft.hidden.contains(i) ? "（已隐藏）":"")).tag(i)}
            }.onChange(of:tab){_,_ in destination=nil}
            ScrollViewReader{reader in
                ScrollView{
                    LazyVStack(spacing:0){
                        ForEach(items,id:\.self){id in
                            entry(id,tool(id).title,selected:destination==id).id(id)
                                .onTapGesture(count:2){drop(id)}.onTapGesture{destination=id}
                                .dropDestination(for:String.self){values,_ in
                                    guard let key=values.first,CommandLayout.keys.contains(key) else{return false}
                                    draft.put(key,on:tab,at:items.firstIndex(of:id));destination=key;return true
                                }
                        }
                    }
                }.background(.white).border(lineColor)
                    .onChange(of:destination){_,id in if let id{reader.scrollTo(id)}}
            }
            HStack{
                Button("上移"){move(-1)}.disabled((index ?? 0)==0)
                Button("下移"){move(1)}.disabled(index==nil || index==items.count-1)
                Spacer()
                Button("重置此选项卡"){draft.custom[tab]=nil;destination=nil}
            }
        }
    }
    private var commandsPanel:some View{
        HStack(spacing:13){
            sourceList
            VStack(spacing:12){
                Button("添加 →"){if let source{insert(source)}}.disabled(source==nil || draft.commands(tab).contains(source ?? ""))
                Button("← 移除"){if let destination{drop(destination)}}.disabled(destination==nil || draft.commands(tab).count<=1)
            }
            selectedList
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("自定义").font(.headline)
            Picker("",selection:$mode){Text("工具栏").tag(0);Text("命令").tag(1);Text("鼠标手势").tag(2)}
                .labelsHidden().pickerStyle(.segmented).frame(width:288)
            Group{
                if mode==0{tabsPanel}else if mode==1{commandsPanel}else{SketchGestureSettings(draft:$gestures)}
            }.padding(14).frame(maxWidth:.infinity,minHeight:350,maxHeight:350,alignment:.topLeading)
                .background(.white).border(lineColor)
            HStack{
                Button("重置全部"){draft=CommandLayout();gestures=SketchGestures();useText=true;source=nil;destination=nil}
                Spacer()
                Button("取消"){s.panel=""}.keyboardShortcut(.cancelAction)
                Button("确定"){
                    if gestures != SketchGestures.current{gestures.save()}
                    settings=draft.encoded;compact = !useText
                    let visible=draft.available(sketch:s.sketching)
                    if !visible.contains(s.tab){s.tab=visible.first ?? 0}
                    s.ribbonVisible=true;s.panel=""
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width:730).background(barColor).font(.system(size:12.5))
            .onAppear{
                if !prepared{
                    draft=CommandLayout.decode(settings);tab=s.tab;useText = !compact;prepared=true
                    #if AXIS_TEST
                    if ProcessInfo.processInfo.environment["AXIS_TOOLBAR_TEST"] != nil && s.panelData["commands"] as? Bool==true{mode=1}
                    #endif
                }
            }
    }
}
