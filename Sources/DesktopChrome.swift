import SwiftUI
import AppKit

// Optional per-user bitmap theme. A source build needs no external artwork.
// Read only known file names under the app's support directory, once per scale.
enum CommandImages {
    static let directory=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("studio.aerocrafter.AxisCAD/CommandImages/2025-SP05",isDirectory:true)
    private static let enabled=ProcessInfo.processInfo.environment["AXIS_BUILTIN_ICONS"] != "1"
    private static let cache=NSCache<NSString,NSImage>()
    private static var missing=Set<String>()
    static func lookup(_ key:String,_ points:CGFloat)->NSImage?{
        guard enabled,key.range(of:"^[A-Za-z0-9_]+$",options:.regularExpression) != nil else{return nil}
        let size=points<=16 ? 32:points<=22 ? 40:64
        let id="\(key)-\(size)"
        if let cached=cache.object(forKey:id as NSString){return cached}
        guard !missing.contains(id) else{return nil}
        let file=directory.appendingPathComponent(id+".png")
        guard let data=try? Data(contentsOf:file),data.count<=512000,let image=NSImage(data:data) else{
            missing.insert(id);return nil
        }
        image.size=NSSize(width:CGFloat(size)/2,height:CGFloat(size)/2)
        cache.setObject(image,forKey:id as NSString)
        return image
    }
}
struct DeskGlyph:View{
    let key:String,symbol:String
    var size:CGFloat=18
    init(_ key:String,_ symbol:String,_ size:CGFloat=18){self.key=key;self.symbol=symbol;self.size=size}
    var body:some View{
        Group{
            if let art=CommandImages.lookup(key,size){Image(nsImage:art).resizable().interpolation(.high).scaledToFit()}
            else{Image(systemName:symbol).font(.system(size:size*0.83)).symbolRenderingMode(.palette).foregroundStyle(blueInk,Color.orange)}
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

final class TitleDragView:NSView{
    override var mouseDownCanMoveWindow:Bool{true}
    override func mouseDown(with event:NSEvent){
        if event.clickCount==2{window?.performZoom(nil)}else{window?.performDrag(with:event)}
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        guard let window else{return}
        window.titlebarAppearsTransparent=true
        window.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton]{
            window.standardWindowButton(button)?.isHidden=true
        }
    }
}
struct TitleDrag:NSViewRepresentable{
    func makeNSView(context:Context)->TitleDragView{TitleDragView()}
    func updateNSView(_ view:TitleDragView,context:Context){}
}
struct CaptionButtons:View{
    @ObservedObject var studio:Studio
    @State private var hovered = -1
    var body:some View{
        HStack(spacing:0){
            ForEach(0...2,id:\.self){i in
                Button{
                    let win=studio.ownerWindow ?? NSApp.mainWindow
                    switch i{
                    case 0:win?.miniaturize(nil)
                    case 1:win?.performZoom(nil)
                    default:win?.performClose(nil)
                    }
                }label:{
                    Image(systemName:["minus","square","xmark"][i]).font(.system(size:i==1 ? 10:12,weight:.regular))
                        .foregroundStyle(hovered==i && i==2 ? Color.white:ink)
                        .frame(width:30,height:29).contentShape(Rectangle())
                        .background(hovered==i ? i==2 ? Color(nsColor:rgb("C42B1C")):Color.gray.opacity(0.14):Color.clear)
                }.buttonStyle(.plain).onHover{inside in hovered=inside ? i:-1}
                    .accessibilityLabel(["最小化","最大化或还原","关闭"][i])
                    .help(["最小化","最大化或还原","关闭"][i])
            }
        }
    }
}

struct DesktopMenu:View{
    @ObservedObject var s:Studio
    @AppStorage("AxisMenuPinned") var pinned=true
    @State var over=false
    @State var expanded=false
    var body:some View{
        HStack(spacing:0){
            Button{expanded.toggle()}label:{
                HStack(spacing:3){
                    Text("AxisCAD").italic().font(.system(size:18,weight:.bold)).foregroundStyle(Color(nsColor:rgb("BC2026")))
                    if !pinned{Image(systemName:"chevron.right").font(.system(size:9))}
                }.frame(height:28).padding(.horizontal,8)
            }.buttonStyle(.plain).focusable(false).help("菜单栏")
            if pinned || over || expanded{
                Menu("文件"){
                    Button("新建…     ⌘N"){s.chooseDocument()}
                    Button("打开…     ⌘O"){s.open()}
                    Menu("打开最近"){
                        ForEach(s.recentFiles.prefix(12),id:\.self){url in Button(url.lastPathComponent){s.open(url)}}
                        Divider()
                        Button("浏览最近文档…    R"){s.presentHome(1)}
                    }
                    Divider()
                    Button("保存     ⌘S"){s.save()};Button("另存为…     ⇧⌘S"){s.save(asCopy:true)}
                    Button("全部保存…"){s.book?.saveAll()}.disabled(s.book?.canSaveAll != true)
                    Button("存储可编辑工程副本…"){s.archive(asCopy:true)}
                    Menu("导出"){ForEach(toolset[5]){t in Button(t.id=="group" ? "保存为 ."+s.saveExtension+"…":t.title){s.trigger(t.id)}}}
                    Button("从零件或装配体制作工程图…"){s.startDrawing()}
                }
                Menu("编辑"){
                    Button("撤销     ⌘Z"){s.historyStep(false)}
                    Button("重做     ⇧⌘Z"){s.historyStep(true)}
                    if let f=s.activeFeature{Button("编辑特征"){s.edit(f)};if f.isProfile{Button("编辑草图"){s.editSketch(f)}}}
                    Button("重建模型    ⌘B"){s.rebuildCurrent()}
                }
                Menu("视图"){
                    ViewCommands(s:s);Divider()
                    Menu("隐藏/显示"){PlaneCommands(s:s);Toggle("网格",isOn:$s.grid)}
                    Toggle("设计树   F9",isOn:$s.treeVisible)
                    Toggle("工具栏   F10",isOn:$s.ribbonVisible)
                    Toggle("选择过滤器   F5",isOn:$s.showFilters)
                    Toggle("阴影",isOn:$s.shadows)
                    Toggle("环境光遮蔽",isOn:$s.ambientOcclusion)
                }
                Menu("插入"){
                    Menu("凸台/基体"){items(["pad","revolve","sweep","loft"])}
                    Menu("切除"){items(["cut","revolveCut","sweepCut","loftCut"])}
                    Menu("特征"){items(["hole","fillet","chamfer","rib","draft","shell","dome","split","intersect","boolean","move","heal","scale"])}
                    Menu("阵列/镜像"){items(["linear","radial","mirror"])}
                    Menu("曲线"){items(["helix","curve"])}
                    ForEach([6,1,2,3],id:\.self){i in Menu(tabs[i]){ForEach(toolset[i]){t in Button(t.title){s.trigger(t.id)}}}}
                }
                Menu("工具"){
                    ForEach(toolset[4]){t in Button(t.title){s.trigger(t.id)}}
                    Divider()
                    Button("快捷键"){s.taskPane="快捷键"}
                    Button("自定义…"){s.panel="customize"}
                    Button("选项…"){s.panel="options"}
                }
                Menu("窗口"){
                    Button("最小化"){s.ownerWindow?.miniaturize(nil)}
                    Button("最大化或还原"){s.ownerWindow?.performZoom(nil)}
                    Button("全屏   F11"){s.ownerWindow?.toggleFullScreen(nil)}
                }
                Menu("帮助"){
                    Button("欢迎使用 AxisCAD"){s.presentHome(0)}
                    Button("学习"){s.presentHome(2)}
                    Button("关于 AxisCAD…"){s.showAboutWindow()}
                    Button("使用手册"){s.openGuide()}
                }
                Button{pinned.toggle();expanded=false}label:{DeskGlyph(pinned ? "pinOn":"pin","pin",14).frame(width:19,height:26)}
                    .focusable(false).help("固定菜单栏")
            }
        }.menuStyle(.borderlessButton).tint(ink).menuIndicator(.hidden).fixedSize().buttonStyle(.plain)
            .onHover{inside in over=inside;if !inside{expanded=false}}
    }
    @ViewBuilder func items(_ ids:[String])->some View{
        ForEach(ids,id:\.self){id in Button(tool(id).title){s.trigger(id)}}
    }
}

struct DesktopOptions:View{
    @ObservedObject var s:Studio
    @AppStorage("AxisSkipWelcome") private var skip=false
    @AppStorage("AxisHideStartup") private var hideLogo=false
    @AppStorage("AxisStartupPage") private var initialPage=0
    @AppStorage("AxisMenuPinned") private var pinned=true
    @AppStorage("AxisCompactCommands",store:CommandLayout.preferences) private var compact=false
    @AppStorage("AxisDirectD") private var direct=false
    @AppStorage("AxisViewAnimation") private var motion=true
    @AppStorage("AxisAutoNormal") private var autoNormal=true
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Text("系统选项").font(.headline);Divider()
            Picker("启动时",selection:Binding(get:{initialPage==1 && skip ? 2:initialPage},set:{value in
                initialPage=value
                if value==1{skip=false}
            })){
                Text("新建文档窗口").tag(0)
                Text("欢迎对话框").tag(1)
                Text("空白工作区").tag(2)
            }.frame(maxWidth:310)
            Toggle("显示启动画面",isOn:Binding(get:{!hideLogo},set:{hideLogo = !$0}))
            Toggle("取消新建后显示欢迎对话框",isOn:Binding(get:{!skip},set:{skip = !$0}))
            Toggle("固定菜单栏",isOn:$pinned)
            Toggle("视图切换动画",isOn:$motion)
            Toggle("创建或编辑草图时自动正视基准面",isOn:$autoNormal)
            Toggle("紧凑工具栏",isOn:$compact)
            Toggle("D 直接打开快捷尺寸",isOn:$direct)
            Toggle("带边线上色",isOn:$s.drawEdges)
            Toggle("上色模式中显示阴影",isOn:$s.shadows)
            Toggle("环境光遮蔽",isOn:$s.ambientOcclusion)
            Toggle("显示选择过滤器",isOn:$s.showFilters)
            Divider()
            MousePreferences()
            Divider()
            HStack{Spacer();Button("确定"){s.panel=""}.keyboardShortcut(.defaultAction)}
        }.padding(20).frame(width:390).toggleStyle(.checkbox)
    }
}
