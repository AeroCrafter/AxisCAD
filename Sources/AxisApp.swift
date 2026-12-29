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
                }
                Button("求解标注"){s.solveDraft()}
            }
            if op.linkedOffset && s.sketching{LinkedDistanceEditor(s:s,distance:op.detail?.distance ?? 0).id(op.detail?.id)}
            if op.dims.isEmpty && !op.constrained{Text("在完整属性中编辑控制点").font(.callout)}
            ForEach(op.dims.filter{!(op.linkedOffset && s.sketching) && (op.sketchID==nil || !profileKeys.contains($0))},id:\.self){key in
                Scalar(title:dimNames[key] ?? key,value:Binding(get:{op.p[key] ?? 0},set:{op.p[key]=$0}))
            }
        }.padding(14)
    }
}
struct Workspace:View{
    @ObservedObject var s:Studio
    var body:some View{
        Group {
            if let file=s.drawingFile {
                DrawingWorkspace(s:s,file:file).ignoresSafeArea(.container,edges:.top).disabled(s.busy)
            } else {
                LayoutBody(s:s).ignoresSafeArea(.container,edges:.top).disabled(s.busy).foregroundStyle(ink).tint(teal)
            }
        }.frame(minWidth:920,minHeight:638).allowsHitTesting(s.chooser == nil).preferredColorScheme(.light)
        .navigationTitle(s.atStart ? "AxisCAD" : s.basename+(s.dirty ? " *":"")+" — "+s.documentKind.rawValue+" · AxisCAD")
        .sheet(isPresented:Binding(get:{!s.panel.isEmpty},set:{if !$0{s.panel=""}}),onDismiss:{
            let action=s.afterSheet;s.afterSheet=nil;action?()
        }){
            if s.panel=="interference"{InterferencePanel(s:s)}else if s.panel=="mass"{MassPanel(s:s)}else if s.panel=="material"{MaterialPanel(s:s)}else if s.panel=="options"{DesktopOptions(s:s)}else if s.panel=="tree"{VStack{HStack{Text("设计");Spacer();Button("完成"){s.panel=""}};Tree(s:s)}.padding().frame(width:320,height:480)}else if s.panel=="flow3"{VolumePanel(s:s)}else if s.panel=="flow"{FlowPanel(s:s)}else if s.panel=="send"{SendPanel(s:s)}
        }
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
    weak var s:Studio?
    var monitor:Any?
    var pending:URL?
    func bind(_ studio:Studio){
        if s != nil{return}
        s=studio
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] e in
            if let native=SWWindow.current, NSApp.modalWindow == nil, e.charactersIgnoringModifiers?.lowercased()=="s",
               e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control) {
                native.save();return nil
            }
            guard let s=self?.s,let w=NSApp.keyWindow,w===(s.ownerWindow ?? NSApp.mainWindow),
                  e.window==nil || e.window===w,NSApp.modalWindow==nil else{return e}
            return s.handleKey(e,window:w) ? nil:e
        }
        // The initial Project is already empty. An asynchronous empty rebuild
        // would lose the Finder open event while the kernel reports busy.
        if let file=pending {pending=nil;studio.open(file);return}
        #if AXIS_TEST
        if let folder=ProcessInfo.processInfo.environment["AXIS_SMOKE"]{
            smoke(studio,folder:folder);return
        }
        #endif
        studio.show("选择文档类型，或打开已有文件")
        DispatchQueue.main.async {
            if studio.atStart && !studio.busy && SWWindow.openWindows.isEmpty {studio.chooseDocument()}
        }
    }
    func application(_ application:NSApplication,open urls:[URL]){
        if let url=urls.first{if let s{s.open(url)}else{pending=url}}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        guard let s else{return .terminateNow}
        if s.busy || SWWindow.openWindows.contains(where: { $0.busy }) {return .terminateCancel}
        for editor in SWWindow.openWindows where !editor.changes.isEmpty {
            if let window=editor.window, !editor.windowShouldClose(window){return .terminateCancel}
        }
        if s.waiting != nil && !NSAlert.ask("仍在等待 SOLIDWORKS 写入","退出后请到共享目录取回结果。","退出"){return .terminateCancel}
        if s.canDiscard(){try? FileManager.default.removeItem(at:s.temp);return .terminateNow}
        return .terminateCancel
    }
}
struct AxisApp:App{
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var studio=Studio()
    @AppStorage("AxisDirectD") var directD=false
    init(){
        // Preserve an explicit D-key choice made before the bundle ID changed.
        if let prior=UserDefaults(suiteName:"studio.c81.AxisCAD")?.object(forKey:"AxisDirectD") as? Bool{
            UserDefaults.standard.register(defaults:["AxisDirectD":prior])
        }
    }
    var body:some Scene{
        Window("AxisCAD",id:"workspace"){
            Workspace(s:studio).onAppear{delegate.bind(studio)}
        }.windowStyle(.hiddenTitleBar).defaultSize(width:1360,height:862).windowResizability(.contentMinSize)
        .commands{
            CommandGroup(replacing:.newItem){
                Button("新建…"){studio.chooseDocument()}.keyboardShortcut("n")
                Button("打开项目或模型…"){studio.open()}.keyboardShortcut("o")
                Button("插入零部件…"){studio.open(append:true)}.keyboardShortcut("i").disabled(!studio.modeling)
            }
            CommandGroup(replacing:.saveItem){
                Button(studio.drawingFile != nil ? "保存 PDF…" : "保存为 SOLIDWORKS…"){studio.save()}.keyboardShortcut("s").disabled(studio.atStart)
                Button("另存为…"){studio.save(asCopy:true)}.keyboardShortcut("s",modifiers:[.command,.shift]).disabled(studio.atStart)
                Button("存储可编辑工程副本…"){studio.archive(asCopy:true)}.disabled(!studio.modeling)
                Button("SOLIDWORKS 写入设置…"){studio.trigger("group")}.disabled(!studio.modeling)
            }
            CommandGroup(replacing:.undoRedo){
                Button("撤销"){studio.historyStep(false)}.keyboardShortcut("z").disabled(!studio.modeling || (studio.sketching ? studio.sketchUndo.isEmpty:studio.history.isEmpty))
                Button("重做"){studio.historyStep(true)}.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(!studio.modeling || (studio.sketching ? studio.sketchRedo.isEmpty:studio.future.isEmpty))
            }
            CommandMenu("设计"){Toggle("D 直接打开快捷尺寸",isOn:$directD);Divider();ForEach(toolset[0]+toolset[1]){item in Button(item.title+"   "+item.key){studio.trigger(item.id)}.disabled(!studio.modeling)}}
            CommandMenu("Agent"){AgentCommands(s:studio,agent:studio.agent)}
            CommandMenu("视图"){Button("适合窗口"){studio.orient(5)}.keyboardShortcut("f")
                Button("线框叠加"){studio.drawEdges.toggle()}
                Button("爆炸 / 还原"){studio.trigger("explode")}}
            CommandGroup(replacing:.help){Button("欢迎使用 AxisCAD"){studio.presentHome()};Button("使用手册"){if let u=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(u)}}}
        }
    }
}
