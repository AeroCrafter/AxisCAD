import AppKit
import SwiftUI
import Combine

// One window, one Studio per tab. A draft, kernel, history or camera is never
// serialized into another document merely to change the active tab.
final class DocumentBook:ObservableObject {
    @Published private(set) var tabs:[Studio]
    @Published private(set) var current:Studio
    private var observation:AnyCancellable?
    private var counters=[String:Int]()
    @Published var savingAll=false

    init(){
        let initial=Studio()
        current=initial;tabs=[initial]
        initial.book=self
        observe()
    }
    private func observe(){
        observation=current.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
    }
    var canSwitch:Bool{current.chooser==nil && current.panel.isEmpty && current.ownerWindow?.attachedSheet==nil && NSApp.modalWindow==nil}
    func activate(_ tab:Studio) {
        guard tab !== current,canSwitch,tabs.contains(where:{$0===tab}) else{return}
        let old=current
        old.ownerWindow?.makeFirstResponder(nil)
        old.shortcutPopover?.close();old.commandStrip?.close()
        old.welcomePage=nil
        old.agent.enable(false,in:old)
        if let view=old.orbit{old.cachedView=view}
        tab.ownerWindow=old.ownerWindow ?? NSApp.mainWindow
        if let writer=old.writer,old.writerConnected{tab.writer=writer}
        current=tab
        observe()
    }
    func advance(_ direction:Int){
        guard tabs.count>1,let i=tabs.firstIndex(where:{$0===current}) else{return}
        activate(tabs[(i+direction+tabs.count)%tabs.count])
    }
    private func fresh()->Studio {
        if current.atStart && !current.busy {
            current.atStart=false;current.welcomePage=nil
            return current
        }
        let tab=Studio()
        tab.book=self
        tab.atStart=false
        tabs.append(tab)
        activate(tab)
        return tab
    }
    func newModel(_ assembly:Bool) {
        guard canSwitch else{return}
        let kind=assembly ? "装配体":"零件"
        repeat {counters[kind,default:0]+=1}
        while tabs.contains(where:{!$0.atStart && $0.basename==kind+String(counters[kind]!)})
        let name=kind+String(counters[kind]!)
        let next=fresh()
        next.name=name
        next.createModel(assembly,name:name)
    }
    func sample(_ index:Int){
        guard canSwitch,Studio.samples.indices.contains(index) else{return}
        let sample=Studio.samples[index]
        let next=fresh()
        next.name=sample.name
        next.rebuild(sample.make(),mode:3,fit:true)
    }
    func open(_ files:[URL],drawing:Bool=false,as kind:DocumentKind?=nil,original:Bool=false){
        current.chooser?.finish()
        guard canSwitch else{return}
        for file in files{
            let url=file.standardizedFileURL.resolvingSymlinksInPath()
            let solidWorks=NativeSWEngine.formats.contains(file.pathExtension.lowercased())
            if let old=tabs.first(where:{ tab in
                guard (tab.drawingFile != nil) == drawing else { return false }
                if solidWorks && (original ? tab.native == nil : tab.inspectOriginal) {return false}
                let stored=tab.url ?? tab.nativeTarget?.main ?? tab.openedFrom
                return stored?.standardizedFileURL.resolvingSymlinksInPath()==url
            }){
                activate(old)
                continue
            }
            let tab=fresh()
            tab.name=file.deletingPathExtension().lastPathComponent
            tab.openedFrom=file
            if solidWorks {
                tab.openNativeFile(file,original:original)
            }else{
                tab.loadFile(file,forDrawing:drawing,as:kind)
            }
        }
    }
    func restoreDesign(_ source:NativeDocument){
        guard canSwitch,!source.busy,current.native===source else{return}
        let file=source.source
        source.busy=true
        source.problem=""
        source.status="正在核对设计记录和外部引用…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result{try MacSolidWorks.restore(file)}
            DispatchQueue.main.async {
                source.busy=false
                source.status=""
                guard self.current.native===source,self.canSwitch else{return}
                do{
                    let model=try result.get()
                    let next=self.fresh()
                    next.name=file.deletingPathExtension().lastPathComponent+" · 设计"
                    next.rebuild(model,mode:3,fit:true,failure:{message in
                        self.close(next)
                        self.activate(source.owner ?? self.current)
                        source.problem=message
                    },success:{
                        next.dirty=true
                        next.show("已恢复 AxisCAD 设计 · \(model.features.count) 项特征")
                    })
                }catch{source.problem=error.localizedDescription}
            }
        }
    }
    func close(_ tab:Studio){
        guard canSwitch,!tab.working,let index=tabs.firstIndex(where:{$0===tab}) else{return}
        if tab.unsaved || tab.waiting != nil {
            activate(tab)
            guard tab.confirmClose(close:true) else{return}
        }
        if tabs.count==1 {
            let blank=Studio()
            blank.book=self
            tabs.append(blank)
        }
        if current === tab{activate(tabs[index>0 ? index-1:1])}
        tabs.removeAll{$0===tab}
        tab.dispose()
        if current.atStart {
            DispatchQueue.main.async{[weak self] in
                if let self,self.current.atStart{self.current.chooseDocument()}
            }
        }
    }
    func terminate()->Bool{
        guard !tabs.contains(where:{$0.working}) else{return false}
        current.chooser?.finish()
        for tab in tabs where tab.unsaved || tab.waiting != nil {
            activate(tab)
            guard current===tab,tab.confirmClose() else{return false}
        }
        tabs.forEach{$0.dispose()}
        return true
    }
}

extension Studio {
    var saveExtension:String{native?.source.pathExtension.uppercased() ?? doc.nativeExtension}
    var working:Bool{busy || native?.busy==true}
    var unsaved:Bool{dirty || draftChanged || native?.changes.isEmpty==false || native?.hasNativeEdits==true || native?.treeInputs.isEmpty==false}
    var tabTitle:String {
        let name=native?.source.lastPathComponent ?? url?.lastPathComponent ?? nativeTarget?.main.lastPathComponent ?? openedFrom?.lastPathComponent ?? basename
        if inspectOriginal && native != nil { return name+" · 原始记录"+(unsaved ? " *":"") }
        if let source=native?.source, let book, book.tabs.contains(where: { $0 !== self && $0.native?.source.lastPathComponent == name }) {
            return name + " · " + source.deletingLastPathComponent().lastPathComponent + (unsaved ? " *" : "")
        }
        return name+(drawingFile==nil ? "":" · 工程图")+(unsaved ? " *":"")
    }
    func confirmClose(close:Bool=false)->Bool{
        if waiting != nil && !NSAlert.ask("仍在等待 SOLIDWORKS 写入","关闭后请到共享目录取回结果。","关闭"){return false}
        return canDiscard(close:close)
    }
    func dispose(){
        agent.reset();cachedView=nil;previewJob?.cancel();shortcutPopover?.close();commandStrip?.close()
        try? FileManager.default.removeItem(at:temp)
    }
}

private struct DocumentTab:View {
    @ObservedObject var s:Studio
    let book:DocumentBook
    let active:Bool
    @State private var hover=false
    var body:some View{
        HStack(spacing:4){
            Button{book.activate(s)}label:{
                HStack(spacing:6){
                    if s.working{ProgressView().controlSize(.mini).frame(width:16)}
                    else{DeskGlyph(s.documentKind.localIcon,s.documentKind == .assembly ? "square.stack.3d.up":s.documentKind == .drawing ? "doc":"cube",16)}
                    Text(s.tabTitle).lineLimit(1).truncationMode(.middle).fontWeight(active ? .medium:.regular)
                }.padding(.leading,10).padding(.trailing,5).frame(height:28).contentShape(Rectangle())
            }.help(s.openedFrom?.path ?? s.tabTitle)
            Button{book.close(s)}label:{
                Image(systemName:"xmark").font(.system(size:9,weight:.medium))
                    .frame(width:20,height:22).contentShape(Rectangle()).foregroundStyle(active || hover ? ink:Color.secondary)
            }.disabled(s.working).accessibilityLabel("关闭 "+s.tabTitle).help("关闭文档  ⌘W")
        }.frame(maxWidth:225).padding(.trailing,3)
        .background(active ? Color.white:hover ? Color.white.opacity(0.5):.clear,ignoresSafeAreaEdges:[])
        .overlay(alignment:.bottom){if active{Rectangle().fill(teal).frame(height:2)}}
        .overlay(alignment:.trailing){Divider().padding(.vertical,5)}
        .contextMenu{
            if let file=s.native{
                Button("恢复 AxisCAD 设计历史…"){book.activate(s);book.restoreDesign(file)}.disabled(s.working)
            }else if let file=s.nativeFileURL{
                Button("查看 SOLIDWORKS 原始特征和属性"){book.open([file],original:true)}.disabled(s.working)
            }
        }
        .onHover{hover=$0}
    }
}

struct DocumentTabs:View {
    @ObservedObject var book:DocumentBook
    var body:some View {
        HStack(spacing:0){
            ScrollViewReader{reader in
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:0){
                        ForEach(book.tabs,id:\.tabID){tab in
                            DocumentTab(s:tab,book:book,active:book.current===tab).id(tab.tabID)
                        }
                    }
                }.onChange(of:book.current.tabID,initial:true){_,id in reader.scrollTo(id)}
            }
            Divider()
            Button{book.current.chooseDocument()}label:{Image(systemName:"plus").frame(width:31,height:28).contentShape(Rectangle())}
                .help("新建文档  ⌘N").accessibilityLabel("新建文档")
            Menu{
                ForEach(book.tabs,id:\.tabID){tab in
                    Button{book.activate(tab)}label:{
                        if book.current===tab{Label(tab.tabTitle,systemImage:"checkmark")}else{Text(tab.tabTitle)}
                    }
                }
            }label:{Image(systemName:"chevron.down").frame(width:25,height:26)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("切换文档  ⇧⌘[ / ⇧⌘]")
        }.buttonStyle(.plain).font(.system(size:12)).frame(height:29)
            .background(Color(nsColor:rgb("E6E8EB")),ignoresSafeAreaEdges:[]).overlay(alignment:.top){Divider()}
    }
}

extension DocumentBook {
    func openNativeProfile(_ source:NativeDocument, title:String, project:Project, extrusion:NativeSimpleExtrusion?=nil){
        guard current.native===source,canSwitch,!source.busy,let sketch=project.features.first else{return}
        let tab=fresh()
        tab.name=title+(extrusion == nil ? " · 轮廓副本" : " · 拉伸副本")
        tab.rebuild(project,mode:3,fit:true,failure:{reason in
            self.close(tab)
            if let previous=source.owner{self.activate(previous)}
            source.problem=reason
        },success:{
            if let extrusion {
                let mass = tab.kernel.request(["action":"mass","keys":tab.parts.map(\.id)])
                guard tab.parts.count == 1, let volume = mass["volume"] as? Double,
                      abs(volume-extrusion.volume) <= max(1e-9,extrusion.volume*1e-8) else {
                    self.close(tab)
                    if let previous=source.owner { self.activate(previous) }
                    source.problem="重建后的实体体积与原件不一致。"
                    return
                }
                tab.dirty=true
                tab.show(MacSolidWorks.profiles2024.contains(extrusion.kind)
                         ? "草图和拉伸已核对 · 可另存为 SOLIDWORKS 2024 · 未复制原约束和属性"
                         : "草图和拉伸已核对 · 未复制原约束和属性")
                return
            }
            tab.dirty=true
            if project.features.count==1{tab.editSketch(sketch)}
            tab.show("独立草图副本 · 源件及原装配未改动")
        })
    }
}
