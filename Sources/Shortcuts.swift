import AppKit
import simd

// App-local only. Never register a system hotkey or change macOS Mission Control.
final class CADItem:NSMenuItem {
    var invoke:(()->Void)?
    @objc func performCAD(){invoke?()}
}
extension NSMenu {
    func add(_ title:String,_ action:@escaping ()->Void){
        let item=CADItem(title:title,action:#selector(CADItem.performCAD),keyEquivalent:"")
        item.invoke=action;item.target=item;addItem(item)
    }
    func group(_ name:String)->NSMenu{
        let item=NSMenuItem(title:name,action:nil,keyEquivalent:"")
        let child=NSMenu(title:name);item.submenu=child;addItem(item);return child
    }
}
extension Studio {
    static let directions=[2,6,7,3,1,4,0,8]
    static let viewNames=["前视","后视","左视","右视","俯视","仰视","等轴测","正视于所选面"]
    static let numberCodes:[UInt16]=[18,19,20,21,23,22,26,28]
    var planeNormal:SIMD3<Double>? {
        if sketching,let draft{return SketchPlane(draft).normal}
        if let selectedPlane{return selectedPlane.normal}
        if let f=activeFeature,f.isProfile,!f.skip{return SketchPlane(f).normal}
        let basis=(info["basis"] as? [Double]) ?? draft?.basis ?? []
        guard basis.count==9 else{return nil}
        let n=simd_cross(SIMD3(basis[3],basis[4],basis[5]),SIMD3(basis[6],basis[7],basis[8]))
        return simd_length(n)>0.0001 ? simd_normalize(n):nil
    }
    var normalUp:SIMD3<Double>?{
        if sketching,let draft{return SketchPlane(draft).v}
        if let selectedPlane{return SketchPlane(selectedPlane).v}
        if let f=activeFeature,f.isProfile,!f.skip{return SketchPlane(f).v}
        guard let n=planeNormal else{return nil}
        if let hit=second,hit.face>=0,hit.edge==0,hit.vertex==0,
           let b=kernel.request(["action":"info","id":hit.id,"face":hit.face,"point":hit.point])["basis"] as? [Double],b.count==9{
            let up=simd_cross(SIMD3(b[3],b[4],b[5]),SIMD3(b[6],b[7],b[8]))
            let v=up-n*simd_dot(up,n)
            if simd_length(v)>1e-6{return simd_normalize(v)}
        }
        if let b=info["basis"] as? [Double],b.count==9{return SIMD3(b[6],b[7],b[8])}
        return nil
    }
    func goView(_ id:Int) {
        if let native {
            native.mouseView?.selector?.finish(nil)
            if id==5{native.mouseView?.fitMouseView()}else{native.mouseView?.standardView(id)}
            return
        }
        orbit?.selector?.finish(nil)
        if !sketching && !choosingPlane{orbit?.restoreAfterSketch=false}
        if id==8 && planeNormal==nil {orbit?.alignNormal(nil);return}
        animateViewRequest=true;orient(id)
    }
    func rebuildCurrent(){
        if let native{native.rebuildChanges();return}
        if sketching{
            guard sketchAnchor==nil,!slotSizing,!trimming,!adjustment.active else{show("请先结束当前绘制。");return}
            if !sketchBlank{solveDraft()}
            orbit?.needsDisplay=true
        }
        else if !hasCommand {rebuild(doc,mode:4)}
        else if draft?.constrained==true{solveDraft()}
        else{notice("请先完成或取消当前操作。")}
    }
    func showAll(){solo="";if !doc.hidden.isEmpty{doc.hidden=[];dirty=true};viewID+=1}
    func drawProfile(_ mode:Int) {
        chooseTool(["rect","circle","ellipse","line","spline","arc"][mode])
    }
    func shortcutMenu(_ kind:String)->NSMenu {
        let m=NSMenu()
        func tools(_ ids:[String],_ target:NSMenu){
            for key in ids{
                let t=tool(key)
                target.add(t.title+(t.key.isEmpty ? "":"    "+t.key)){[self] in trigger(key)}
            }
        }
        switch kind {
        case "views":
            for (index,title) in Self.viewNames.enumerated() {
                m.add(title+"    ⌘\(index+1)"){[self] in goView(Self.directions[index])}
            }
            m.add("适合窗口    F"){[self] in goView(5)}
        case "recent":
            for url in NSDocumentController.shared.recentDocumentURLs.prefix(12){
                m.add(url.lastPathComponent){[self] in open(url)}
                m.items.last?.toolTip=url.path
            }
            m.add("打开…    ⌘O"){[self] in open()}
        case "context":
            if !hasCommand,let selectedPlane{return planeMenu(selectedPlane)}
            if let d=draft {
                let exit=sketching && !editingSketchOperation
                m.add(exit ? "退出草图":"✓  确认 · "+(editingEntity ? entityTitle:d.name)){[self] in confirmOperation()}
                m.add(exit ? "取消草图":"取消    Esc"){[self] in cancelOperation()}
            }else if let hit=focus {
                if info["basis"] != nil {m.add("草图绘制"){[self] in trigger("sketch")};m.add("拉伸凸台/基体"){[self] in trigger("pad")};m.add("拉伸切除"){[self] in trigger("cut")};m.add((info["type"] as? String ?? "面")+"  \(hit.face+1) · 正视于"){[self] in goView(8)}}
                if let f=doc.features.first(where:{$0.id==hit.id && $0.kind != "import"}){
                    m.add(f.name+" · 编辑特征"){[self] in edit(f)}
                }
                if doc.assembly==true{
                    m.add(isFixed(hit.id) ? "浮动":"固定"){[self] in toggleFixed(hit.id)}
                    if !isFixed(hit.id){m.add("移动 / 旋转    G"){[self] in trigger("move")}}
                    m.add("复制零部件…"){[self] in duplicateComponent(hit.id)}
                    m.add("配合    J"){[self] in trigger("mate")}
                }
                m.add("隐藏所选实体"){[self] in
                    doc.hidden.formUnion(selectedBodies);dirty=true;clearSelection();viewID+=1
                }
                m.add((parts.first{$0.id==hit.id}?.name ?? "实体")+" · 隔离 / 还原"){[self] in trigger("isolate")}
            }
            if draft==nil{m.add("显示全部"){[self] in showAll()};m.add("整屏显示全图    F"){[self] in goView(5)}}
            m.add("快捷尺寸    ⇧D"){[self] in trigger("dim")}
        default:
            if !sketching{tools(["sketch"],m)}
            for (i,title) in ["矩形","圆    C","椭圆","多段线    L","闭合样条","三点圆弧    A"].enumerated(){
                m.add(title){[self] in drawProfile(i)}
            }
            tools(["slot","centerSlot","polygon","convert","sketchOffset","sketchFillet","construction"],m)
            m.addItem(.separator())
            tools(sketching ? ["dim","pad","cut","revolve","surface"] : tab==3 ? ["insert","mate","move","measure","collision"]:["dim","pad","cut","hole","fillet","measure"],m)
            m.addItem(.separator())
            for (i,title) in tabs.enumerated(){tools(toolset[i].map{$0.id},m.group(title))}
        }
        return m
    }
    func popup(_ kind:String){
        shortcutMenu(kind).popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }
    func handleKey(_ e:NSEvent,window:NSWindow)->Bool {
        if let strip=commandStrip{return strip.handle(e)}
        if let native,panel.isEmpty,window.attachedSheet==nil,chooser==nil,
           let field=window.firstResponder as? NSTextView,!field.hasMarkedText() {
            let flags=e.modifierFlags.cadKeys,key=e.charactersIgnoringModifiers?.lowercased()
            if key=="s" && (flags == .control || flags == [.control,.shift]){
                save(asCopy:flags.contains(.shift));return true
            }
            if native.editor != nil{
                if flags.isEmpty && e.keyCode==53{native.finishEdit(cancel:true);return true}
                if flags == .control && key=="b"{native.rebuildChanges();return true}
            }
        }
        guard !busy,panel.isEmpty,window.attachedSheet==nil,!(window is NSPanel),
              !(window.firstResponder is NSTextView) else{return false}
        let flags=e.modifierFlags.cadKeys
        let ctrl=flags.contains(.control),shift=flags.contains(.shift)
        let code=e.keyCode
        let typed=e.charactersIgnoringModifiers?.lowercased() ?? ""
        // A non-Latin input source can supply a composing character or an
        // empty string. Retain printed Latin keys and leave editors alone.
        let fallback:[UInt16:String]=[0:"a",1:"s",2:"d",3:"f",5:"g",6:"z",7:"x",8:"c",9:"v",11:"b",12:"q",13:"w",14:"e",15:"r",16:"y",31:"o",32:"u",35:"p",37:"l",38:"j",4:"h",45:"n",46:"m"]
        let key=typed.count==1 && typed.first?.isASCII==true ? typed:fallback[code] ?? typed
        guard chooser==nil,!flags.contains(.command) else{return false}
        if e.modifierFlags.contains(.command) && key=="q"{return false}
        if (flags == .control || flags == [.control,.shift]) && code==48 ||
            flags == [.control,.shift] && (code==30 || code==33){
            guard let book else{return false}
            book.advance(code==33 || (code==48 && shift) ? -1:1);return true
        }
        if flags == .control && key=="w",let book{book.close(self);return true}
        if native != nil,ctrl,!flags.contains(.option),key=="s"{save(asCopy:shift);return true}
        if welcomePage != nil{
            if code==53{welcomePage=nil;return true}
            if code==36 && welcomePage==0{newDocument(false);return true}
            if flags == .control && key=="o"{open();return true}
            if flags == .control && key=="n"{chooseDocument();return true}
            if flags.isEmpty && key=="r"{presentHome(1);return true}
            return false
        }
        if let selector=native?.mouseView?.selector ?? orbit?.selector{
            if code==53 || code==49 {if !e.isARepeat{selector.finish(nil)};return true}
            if code==36 || code==76 {selector.finish(selector.highlighted);return true}
            if ![55,56,58,59,60,61,62].contains(code){selector.finish(nil)}
        }
        if flags.isEmpty && (key=="s" || code==1) && !atStart{
            if !e.isARepeat{pointerBar(views:false)}
            return true
        }
        if sketching,flags == .shift,code==1{
            if !e.isARepeat{pointerBar(views:false,radial:true)}
            return true
        }
        if sketching,flags == .option,let slot=SketchGestures.keys.firstIndex(of:code){
            let ids=SketchGestures.current.items
            guard ids.indices.contains(slot) else{return false}
            if !e.isARepeat{sketchGesture(ids[slot])}
            return true
        }
        if modeling,flags == .shift,code==109{
            if !e.isARepeat{popup("context")}
            return true
        }
        if modeling && flags.isEmpty && rollKey(code){return true}
        let view:MouseViewport?=native?.mouseView ?? orbit
        if flags.isEmpty && code==53,view?.cancelMouse()==true{return true}
        if let view,drawingFile==nil,native?.original != true{
            if flags == .option && (code==123 || code==124){
                view.roll+=(code==123 ? 1.0:-1.0) * MouseOptions.arrowDegrees * .pi/180
                view.locate();return true
            }
            if !flags.contains(.option),(123...126).contains(code){
                view.nudge(code,pan:ctrl,quarter:shift);return true
            }
            if key=="z" && (flags.isEmpty || flags == .shift){
                view.zoom(shift ? 0.2:-0.2);return true
            }
        }
        if let native,!native.original,let view=native.mouseView{
            if flags.isEmpty && code==53{native.resetPicking();return true}
            if flags.isEmpty && key=="f"{view.fitMouseView();return true}
            if flags == .control,let i=Self.numberCodes.firstIndex(of:code){view.standardView(Self.directions[i]);return true}
            if flags == .control && key=="a",let display=native.display{
                view.select(Set(display.nodes.indices.filter{!display.nodes[$0].isHidden}));return true
            }
        }
        if let native{return nativeKeys(native,event:e,window:window)}
        if !modeling {
            if flags == .control && key=="o" {open();return true}
            if flags == .control && key=="n" {chooseDocument();return true}
            if ctrl && !flags.contains(.option) && key=="s",drawingFile != nil {saveDrawing(asCopy:shift);return true}
            if flags.isEmpty && code==53,drawingFile != nil {drawingFile=nil;return true}
            return false
        }
        if code==49 && (flags.isEmpty || flags == .control || flags == .option) {
            if !e.isARepeat{toggleViewSelector(palette:flags.isEmpty)}
            return true
        }
        if flags == .control,let i=Self.numberCodes.firstIndex(of:code){
            if !e.isARepeat{goView(Self.directions[i])};return true
        }
        guard !flags.contains(.option) else{return false}
        guard !e.isARepeat else{return false}
        if ctrl {
            if code==116 || code==121 {
                tab=CommandLayout.current.adjacent(to:tab,back:code==116,sketch:sketching);return true
            }
            switch key{
            case "a" where !shift && sketching && selectingInSketch:
                sketchWindow(CGRect(x:-1e15,y:-1e15,width:2e15,height:2e15),crossing:false,adding:false)
            case "a" where !shift && !hasCommand:
                select(showing.first.map{Pick(id:$0.id)});boxIDs=Set(showing.map(\.id))
                show("已选 \(boxIDs.count) 个实体")
            case "n" where !shift:chooseDocument()
            case "o" where !shift:open()
            case "s":save(asCopy:shift)
            case "y","z":
                historyStep(key=="y" || shift)
            case "b","q":
                rebuildCurrent()
            case "r" where !shift:window.contentView?.needsDisplay=true;orbit?.needsDisplay=true
            default:return false
            }
            return true
        }
        if key=="d" {
            if shift || UserDefaults.standard.bool(forKey:"AxisDirectD"){trigger("dim")}else{popup("context")}
            return true
        }
        guard !shift else{return false}
        switch code {
        case 53:escapeCommand()
        case 49:pointerBar(views:true)
        case 36,76:
            if draft != nil{confirmOperation()}else if let last=repeatCommand{trigger(last)}else{return false}
        case 96:showFilters.toggle()
        case 97:selectionFilter = .none;show("已清除选择过滤器")
        case 101:treeVisible.toggle()
        case 109:ribbonVisible.toggle()
        case 103:window.toggleFullScreen(nil)
        case 117,51:
            if sketching,draft?.net != nil || curves.selection != nil,!trimming,!pickingLinks{modifySelectedCurve(delete:true);return true}
            if !hasCommand,let i=doc.features.firstIndex(where:{$0.id==selectedFeature}){change(i,delete:true)}
            else if draft==nil && focus != nil{trigger("delete")}else{return false}
        default:
            switch key {
            case "r":presentHome(1)
            case "f":goView(5)
            case "q":
                guard draft==nil || sketching else{return false}
                peekPlanes.toggle()
                show(peekPlanes ? "临时显示基准面 · Q 或 Esc 收起":"已恢复基准面显示")
            case "l":drawProfile(3)
            case "c":drawProfile(1)
            case "a":if !toggleTangent(){drawProfile(5)}
            case "b":drawProfile(4)
            case "e","x","v":
                if !sketching && !hasCommand && selectedSketch==nil && selectedPlane==nil && activeFeature?.kind != "reference" && !parts.isEmpty{
                    toggleFilter(key=="e" ? .edge:key=="x" ? .face:.vertex)
                }else{trigger(key=="e" ? "pad":key=="x" ? "cut":"revolve")}
            case "g","h","m","j","p","o":
                guard let t=toolset.flatMap({$0}).first(where:{$0.key.lowercased()==key}) else{return false}
                trigger(t.id)
            default:return false
            }
        }
        return true
    }
}

import SwiftUI

private struct ShortcutPanel:View {
    @ObservedObject var s:Studio
    let close:()->Void
    var body:some View{
        Group{
                VStack(spacing:3){
                    Text("视图定向").fontWeight(.medium).padding(.vertical,3)
                    Divider()
                    LazyVGrid(columns:[GridItem(.fixed(98)),GridItem(.fixed(98))],spacing:1){
                        ForEach(Studio.directions.indices,id:\.self){i in
                            Button{close();s.goView(Studio.directions[i])}label:{
                                HStack(spacing:4){
                                    Image(systemName:i==6 ? "cube":"square").foregroundStyle(blueInk)
                                    Text(Studio.viewNames[i]);Spacer(minLength:1)
                                }.padding(5).frame(width:98)
                            }.help("⌘"+String(i+1))
                        }
                    }.frame(width:206)
                    Button("整屏显示全图   F"){close();s.goView(5)}.padding(.vertical,4)
                }.frame(width:206)
        }.font(.system(size:12)).padding(5).buttonStyle(ToolButtonStyle()).fixedSize().background(barColor).preferredColorScheme(.light).onDisappear{s.shortcutPopover=nil}
    }
}
extension Studio {
    func pointerBar(views:Bool,radial:Bool=false) {
        guard let window=ownerWindow ?? NSApp.mainWindow,let view=window.contentView else{return}
        if let commandStrip{commandStrip.close();return}
        if !views{
            shortcutPopover?.close()
            let cursor=view.convert(window.mouseLocationOutsideOfEventStream,from:nil)
            let anchor=view.bounds.contains(cursor) ? cursor:CGPoint(x:view.bounds.midX,y:view.bounds.midY)
            commandStrip=CADShortcutBar(self,at:view.convert(anchor,to:nil),radial:radial && sketching)
            return
        }
        if shortcutPopover?.isShown==true {shortcutPopover?.close();return}
        let popup=NSPopover()
        popup.behavior = .transient
        popup.animates=false
        let panel=ShortcutPanel(s:self){[weak popup] in popup?.close()}
        popup.contentViewController=NSHostingController(rootView:panel)
        let cursor=view.convert(window.mouseLocationOutsideOfEventStream,from:nil)
        let pos=view.bounds.contains(cursor) ? cursor:CGPoint(x:view.bounds.midX,y:view.bounds.midY)
        shortcutPopover=popup
        popup.show(relativeTo:CGRect(origin:pos,size:CGSize(width:1,height:1)),of:view,preferredEdge:.maxY)
    }
}
