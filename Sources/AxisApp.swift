import UniformTypeIdentifiers
import SwiftUI
import AppKit

struct QuickEdit:View {
    @ObservedObject var s:Studio
    @Binding var op:Feature
    var body:some View{
        VStack(spacing:7){
            Text(op.name+"   /   mm").font(.headline).frame(maxWidth:.infinity,alignment:.leading)
            if op.constrained,let rel=op.relations{
                ForEach(Array(rel.enumerated().filter{[3,4,5,9,14,15].contains($0.element.type)}),id:\.element.id){i,r in
                    Scalar(title:r.description,value:Binding(get:{op.relations?.first(where:{$0.id==r.id})?.goal ?? 0},set:{v in if op.relations?.indices.contains(i)==true{op.relations?[i].goal=v;s.sketchFreedom=nil}}))
                        .equationStatus(s.doc,op.id,"relation."+r.id)
                }
                Button("求解标注"){s.solveDraft()}
            }
            if op.linkedOffset && s.sketching{LinkedDistanceEditor(s:s,distance:op.detail?.distance ?? 0).id(op.detail?.id)}
            if let net=op.net,s.sketching {
                ForEach(net.links.filter{$0.kind.dimensional}){item in
                    CurveDimensionRow(s:s,item:item)
                        .equationStatus(s.doc,op.id,"link."+item.id.uuidString)
                }
                Button("添加几何关系或尺寸"){s.trigger("addRelation")}
            }
            if op.net==nil && op.dims.isEmpty && !op.constrained{Text("在完整属性中编辑控制点").font(.callout)}
            ForEach(op.dims.filter{!(op.linkedOffset && s.sketching) && (op.sketchID==nil || !profileKeys.contains($0))},id:\.self){key in
                Scalar(title:dimNames[key] ?? key,value:Binding(get:{op.p[key] ?? 0},set:{op.p[key]=$0}),
                       submit:s.sketching ? nil:{s.apply()})
                    .equationStatus(s.doc,op.id,key)
            }
        }.padding(14)
    }
}
struct Workspace:View{
    @ObservedObject var s:Studio
    var body:some View{
        Group {
            if let native=s.native,let book=s.book {
                NativeWorkspace(s:s,book:book,model:native).ignoresSafeArea(.container,edges:.top)
            }else if let file=s.drawingFile {
                DrawingWorkspace(s:s,file:file).ignoresSafeArea(.container,edges:.top).disabled(s.busy)
            } else {
                LayoutBody(s:s).ignoresSafeArea(.container,edges:.top).disabled(s.busy).foregroundStyle(ink).tint(teal)
            }
        }.frame(minWidth:920,minHeight:638).allowsHitTesting(s.chooser == nil).preferredColorScheme(.light)
        .navigationTitle(s.atStart ? "AxisCAD" : s.tabTitle+" — "+s.documentKind.rawValue+" · AxisCAD")
        .sheet(isPresented:Binding(get:{!s.panel.isEmpty},set:{if !$0{s.panel=""}}),onDismiss:{
            let action=s.afterSheet;s.afterSheet=nil;action?()
        }){
            if s.panel=="partTool"{PartToolWindow(s:s)}else if s.panel=="customize"{CustomizeCommands(s:s)}else if s.panel=="equations"{EquationPanel(s:s)}else if s.panel=="interference"{InterferencePanel(s:s)}else if s.panel=="mass"{MassPanel(s:s)}else if s.panel=="material"{MaterialPanel(s:s)}else if s.panel=="options"{DesktopOptions(s:s)}else if s.panel=="tree"{VStack{HStack{Text("设计");Spacer();Button("完成"){s.panel=""}};Tree(s:s)}.padding().frame(width:320,height:480)}else if s.panel=="flow3"{VolumePanel(s:s)}else if s.panel=="flow"{FlowPanel(s:s)}else if s.panel=="send"{SendPanel(s:s)}
        }
        .overlay{if let strip=s.commandStrip{ShortcutLayer(strip:strip).id(ObjectIdentifier(strip))}}
        .background(OwnerWindow(studio:s))
        .onDrop(of:[UTType.fileURL.identifier],isTargeted:nil){providers in
            guard let item=providers.first else{return false}
            item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier){data,_ in
                if let data,let u=URL(dataRepresentation:data,relativeTo:nil){DispatchQueue.main.async{s.open(u)}}
            };return true
        }
    }
}
final class AppDelegate:NSObject,NSApplicationDelegate{
    var launchWindow: LaunchWindow?
    weak var book:DocumentBook?
    var monitor:Any?
    var pending=[URL]()
    private var retryPending=false
    func bind(_ book:DocumentBook){
        if self.book != nil{return}
        self.book=book
        defer { finishLaunchingPanel() }
        let studio=book.current
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] e in
            guard let book=self?.book,let w=NSApp.keyWindow,w===(book.current.ownerWindow ?? NSApp.mainWindow),
                  e.window==nil || e.window===w,NSApp.modalWindow==nil else{return e}
            let s=book.current
            return s.handleKey(e,window:w) ? nil:e
        }
        // The initial Project is already empty. An asynchronous empty rebuild
        // would lose the Finder open event while the kernel reports busy.
        if !pending.isEmpty{deliverFiles();return}
        #if AXIS_TEST
        if let folder=ProcessInfo.processInfo.environment["AXIS_SMOKE"]{
            if ProcessInfo.processInfo.environment["AXIS_MOUSE_TEST"] != nil{mouseSmoke(book,folder:folder);return}
            if ProcessInfo.processInfo.environment["AXIS_SAVE_DIALOG_TEST"]=="1"{saveDialogSmoke(book,folder:folder);return}
            if ProcessInfo.processInfo.environment["AXIS_TABS_TEST"] != nil{tabsSmoke(book,folder:folder);return}
            // The legacy regression driver deliberately reuses a single Studio.
            studio.book=nil
            smoke(studio,folder:folder);return
        }
        #endif
        studio.show("选择文档类型，或打开已有文件")
        DispatchQueue.main.async {
            studio.openStartupPage()
        }
    }
    func application(_ application:NSApplication,open urls:[URL]){
        pending.append(contentsOf:urls.filter(\.isFileURL))
        deliverFiles()
    }
    // Finder can deliver a document before SwiftUI binds, or during a save
    // sheet. Leave it queued until the main workspace can accept the tab.
    func deliverFiles(){
        guard let book,!pending.isEmpty,!retryPending else{return}
        book.current.chooser?.finish()
        guard book.canSwitch else{
            retryPending=true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2){[weak self] in
                self?.retryPending=false
                self?.deliverFiles()
            }
            return
        }
        let files=pending
        pending=[]
        book.open(files)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        book?.terminate()==false ? .terminateCancel:.terminateNow
    }
}
#if AXIS_TEST
// Retain a real ordered window for hit testing, layout and bitmap capture.
// Test processes must never take mouse input or cover a user's document.
@MainActor private final class BackgroundChecks:NSObject {
    static let shared=BackgroundChecks()
    private var started=false
    private var verified=false

    func install() {
        guard !started,ProcessInfo.processInfo.environment["AXIS_SMOKE"] != nil else{return}
        started=true
        let app=NSApplication.shared
        if app.activationPolicy() != .accessory {app.setActivationPolicy(.accessory)}
        let center=NotificationCenter.default
        for event in [NSWindow.didUpdateNotification,NSWindow.didChangeOcclusionStateNotification,
                      NSWindow.didBecomeKeyNotification,NSWindow.didBecomeMainNotification,
                      NSWindow.didMoveNotification,NSWindow.didResizeNotification] {
            center.addObserver(self,selector:#selector(prepare(_:)),name:event,object:nil)
        }
        center.addObserver(self,selector:#selector(refresh),name:NSApplication.willUpdateNotification,object:app)
        refresh()
    }
    @objc private func prepare(_ note:Notification){
        if let window=note.object as? NSWindow {hide(window)}
    }
    @objc private func refresh(){
        for window in NSApp.windows {hide(window)}
    }
    private func hide(_ window:NSWindow){
        if !window.ignoresMouseEvents {window.ignoresMouseEvents=true}
        if window.alphaValue != 0 {window.alphaValue=0}
        if !verified,window.isVisible,window.frame.width>800 {
            precondition(NSApp.activationPolicy() == .accessory && window.alphaValue==0 && window.ignoresMouseEvents)
            verified=true
            print("TEST WINDOW accessory, transparent and mouse passthrough")
        }
    }
}
#endif

struct AxisApp:App{
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var book=DocumentBook()
    var studio:Studio{book.current}
    @AppStorage("AxisDirectD") var directD=false
    init(){
        #if AXIS_TEST
        BackgroundChecks.shared.install()
        #endif
        // Preserve an explicit D-key choice made before the bundle ID changed.
        if let prior=UserDefaults(suiteName:"studio.c81.AxisCAD")?.object(forKey:"AxisDirectD") as? Bool{
            UserDefaults.standard.register(defaults:["AxisDirectD":prior])
        }
    }
    var body:some Scene{
        Window("AxisCAD",id:"workspace"){
            Workspace(s:studio).id(studio.tabID).onAppear{delegate.bind(book)}
        }.windowStyle(.hiddenTitleBar).defaultSize(width:1360,height:862).windowResizability(.contentMinSize)
        .commands{
            CommandGroup(replacing:.newItem){
                Button("新建…"){studio.chooseDocument()}.keyboardShortcut("n")
                Button("打开项目或模型…"){studio.open()}.keyboardShortcut("o")
                Button("关闭当前文档"){book.close(studio)}.keyboardShortcut("w").disabled(studio.atStart || studio.working)
                Button("插入零部件…"){studio.open(append:true)}.keyboardShortcut("i").disabled(!studio.modeling)
            }
            CommandGroup(replacing:.saveItem){
                Button("保存"){studio.save()}.keyboardShortcut("s").disabled(studio.atStart)
                Button("另存为…"){studio.save(asCopy:true)}.keyboardShortcut("s",modifiers:[.command,.shift]).disabled(studio.atStart)
                Button("全部保存…"){book.saveAll()}.disabled(!book.canSaveAll)
                Button("存储可编辑工程副本…"){studio.archive(asCopy:true)}.disabled(!studio.modeling)
                Button("SOLIDWORKS 写入设置…"){studio.panel="send"}.disabled(!studio.modeling)
            }
            CommandGroup(replacing:.undoRedo){
                Button("撤销"){studio.historyStep(false)}.keyboardShortcut("z").disabled(!studio.modeling || (studio.sketching ? studio.sketchUndo.isEmpty:studio.history.isEmpty))
                Button("重做"){studio.historyStep(true)}.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(!studio.modeling || (studio.sketching ? studio.sketchRedo.isEmpty:studio.future.isEmpty))
            }
            CommandMenu("设计"){Toggle("D 直接打开快捷尺寸",isOn:$directD);Divider();ForEach(toolset[0]+toolset[1]){item in Button(item.title+"   "+item.key){studio.trigger(item.id)}.disabled(!studio.modeling)}}
            CommandMenu("Agent"){AgentCommands(s:studio,agent:studio.agent)}
            CommandMenu("文档"){Button("下一个文档"){book.advance(1)};Button("上一个文档"){book.advance(-1)};Divider();ForEach(book.tabs,id:\.tabID){tab in Button(tab.tabTitle){book.activate(tab)}}}
            CommandMenu("视图"){Button("适合窗口"){if let v=studio.native?.mouseView{v.fitMouseView()}else{studio.orient(5)}}.keyboardShortcut("f")
                Menu("隐藏/显示"){PlaneCommands(s:studio)}
                Button("线框叠加"){studio.drawEdges.toggle()}
                Button("爆炸 / 还原"){studio.trigger("explode")}}
            CommandGroup(replacing:.help){Button("欢迎使用 AxisCAD"){studio.presentHome()};Button("使用手册"){if let u=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(u)}}}
        }
    }
}
