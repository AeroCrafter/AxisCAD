import AppKit

/// A transient command bar in the document window. The system search field
/// handles IME composition and text editing; only navigation keys are routed
/// here. The popup never takes the document's key-window status away.
final class CADShortcutBar:NSView,NSSearchFieldDelegate {
    private weak var studio:Studio?
    private let search=NSSearchField()
    private let context:String
    private let wheel:SketchGestures?
    private var tracking:NSTrackingArea?
    private var anchor:CGPoint
    private var observer:Any?
    private var resign:NSObjectProtocol?
    private var selected=0
    private let columns=6
    private let width:CGFloat=210
    private var buttons=[NSButton]()
    private(set) var visibleIDs=[String]()
    private var pinKey:String {
        let scope=context=="Display" ? (studio?.native?.kind == .assembly ? "Assembly":"Part"):context
        return "AxisSBar."+scope
    }
    private var choices:[String]{
        switch context{
        case "Sketch":return ["smart","line","rect","circle","arc","spline","centerRect","slot","polygon","trim","sketchOffset","sketchFillet","construction","addRelation","convert","pad","cut","sketch"]
        case "Assembly":return ["insert","mate","move","explode","collision","measure","isolate","bom","fix","duplicate","mass","fit"]
        case "Drawing":return ["fit","savePDF","topDXF","returnModel"]
        case "Display":return studio?.native?.barIDs ?? ["fit","iso","normal","open","save","saveAs"]
        default:return ["sketch","line","rect","circle","pad","cut","hole","fillet","chamfer","linear","dim","measure"]
        }
    }
    private var catalog:[String]{
        if context=="Drawing"{return choices}
        if context=="Display",let model=studio?.native{
            let extra=CommandLayout.catalog.map(\.id).filter{model.supports($0) && !choices.contains($0)}
            return choices+extra+["saveAs","open"]
        }
        return CommandLayout.catalog.map(\.id)+["fit","normal","iso","save","saveAs","open"]
    }
    private var pinned:[String]{
        let stored=CommandLayout.preferences.stringArray(forKey:pinKey) ?? []
        let available=stored.filter{catalog.contains($0)}
        return available.isEmpty ? choices:available
    }
    private func title(_ key:String)->String{
        if let native=NativeDocument.additional[key]{return native.title}
        if key=="sketch" && studio?.sketching==true{return "退出草图"}
        return ["fit":"整屏显示全图","iso":"等轴测","normal":"正视于","save":"保存","saveAs":"另存为","open":"打开","savePDF":"保存 PDF","topDXF":"俯视 DXF","returnModel":"返回模型"][key] ?? tool(key).title
    }
    private var query:String{search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()}
    private func variants(_ key:String)->[String]{
        for group in [rectangleTools,["slot","centerSlot"],lineCommands,circleCommands,["trim","extend"],["convert","convertAll"],["fillet","chamfer"]] where group.contains(key){return group}
        return []
    }
    override var isFlipped:Bool{wheel==nil}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    init(_ s:Studio,at point:CGPoint,radial:Bool=false){
        studio=s;anchor=point
        wheel=radial ? .current:nil
        context=s.drawingFile != nil ? "Drawing":s.native != nil ? "Display":s.sketching || s.choosingPlane ? "Sketch":s.doc.assembly==true ? "Assembly":"Part"
        super.init(frame:.zero)
        wantsLayer=true
        if let wheel{
            visibleIDs=wheel.items;selected = -1
            setAccessibilityLabel("草图手势轮盘")
            return
        }
        layer?.backgroundColor=rgb("F6F6F6").cgColor
        layer?.borderWidth=1;layer?.borderColor=rgb("9DA3A8").cgColor
        let shadow=NSShadow()
        shadow.shadowBlurRadius=6;shadow.shadowOffset=NSSize(width:1,height:-2)
        shadow.shadowColor=NSColor.black.withAlphaComponent(0.23)
        self.shadow=shadow
        search.placeholderString="搜索所有命令"
        search.setAccessibilityLabel("搜索所有命令")
        search.font=NSFont.systemFont(ofSize:12)
        search.delegate=self
        addSubview(search)
        menu=NSMenu()
        menu?.add("恢复默认快捷栏"){[weak self] in self?.reset()}
    }
    required init?(coder:NSCoder){fatalError()}
    func present(in root:NSView){
        anchor=root.convert(anchor,from:nil)
        root.addSubview(self,positioned:.above,relativeTo:nil)
        if let wheel{
            let r=wheel.extent
            let x=min(max(2,anchor.x-r),root.bounds.width-2*r-2)
            let y=min(max(2,anchor.y-r),root.bounds.height-2*r-2)
            frame=CGRect(x:x,y:y,width:r*2,height:r*2)
            needsDisplay=true
        }else{
            refresh()
            window?.makeFirstResponder(search)
        }
        observer=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]){[weak self] e in
            if let self,e.window !== self.window || !self.bounds.contains(self.convert(e.locationInWindow,from:nil)){self.close()}
            return e
        }
        resign=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main){[weak self] _ in self?.close()}
    }
    func close(){
        if let observer{NSEvent.removeMonitor(observer);self.observer=nil}
        if let resign{NotificationCenter.default.removeObserver(resign);self.resign=nil}
        if search.currentEditor() != nil{window?.makeFirstResponder(nil)}
        removeFromSuperview()
        if studio?.commandStrip===self{studio?.commandStrip=nil}
    }
    func controlTextDidChange(_ obj:Notification){refresh()}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        guard wheel != nil else{return}
        if let tracking{removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area
    }
    override func draw(_ dirtyRect:NSRect){
        guard let wheel else{super.draw(dirtyRect);return}
        wheel.draw(at:CGPoint(x:bounds.midX,y:bounds.midY),active:selected<0 ? nil:selected,keys:true)
    }
    private func point(at event:NSEvent){
        guard let wheel else{return}
        let p=convert(event.locationInWindow,from:nil)
        let x=p.x-bounds.midX,y=p.y-bounds.midY,r=hypot(x,y)
        let index=r<18 || r>wheel.radius+22 ? -1:wheel.index(x,y)
        if index != selected{selected=index;needsDisplay=true}
    }
    override func mouseMoved(with event:NSEvent){point(at:event)}
    override func mouseExited(with event:NSEvent){if wheel != nil{selected = -1;needsDisplay=true}}
    override func mouseDown(with event:NSEvent){point(at:event)}
    override func mouseDragged(with event:NSEvent){point(at:event)}
    override func mouseUp(with event:NSEvent){
        guard wheel != nil else{return}
        point(at:event)
        if visibleIDs.indices.contains(selected){perform(visibleIDs[selected])}else{close()}
    }
    override func rightMouseDown(with event:NSEvent){
        if wheel != nil{close()}else{super.rightMouseDown(with:event)}
    }
    private func refresh(){
        guard let root=superview else{return}
        subviews.filter{$0 !== search}.forEach{$0.removeFromSuperview()}
        selected=0;buttons=[]
        let text=query
        if text.isEmpty{visibleIDs=pinned}
        else{
            let aliases=["line":"line 直线","circle":"circle 圆","centerRect":"center rectangle","rect":"corner rectangle","smart":"smart dimension","pad":"extrude boss","cut":"extruded cut","sketch":"sketch"]
            visibleIDs=Array(catalog.filter{key in
                [title(key),key,aliases[key] ?? "",tool(key).key].joined(separator:" ").lowercased().contains(text)
            }.prefix(8))
        }
        let height=CGFloat(text.isEmpty ? (visibleIDs.count+columns-1)/columns:max(1,visibleIDs.count))*30+34
        let x=min(max(3,anchor.x+5),root.bounds.width-width-4)
        let y=min(max(3,anchor.y+(root.isFlipped ? 5:-height-5)),root.bounds.height-height-4)
        frame=CGRect(x:x,y:y,width:width,height:height)
        for (i,id) in visibleIDs.enumerated(){
            let name=title(id)
            let button=NSButton(title:text.isEmpty ? "":name,target:self,action:#selector(choose(_:)))
            button.isBordered=false;button.tag=i;button.font=NSFont.systemFont(ofSize:12)
            button.setAccessibilityLabel(name);button.toolTip=name
            let key=(id=="sketch" && studio?.sketching==true) ? "exitSketch":id
            let original=CommandImages.lookup(key,20) ?? NSImage(systemSymbolName:(NativeDocument.additional[id] ?? tool(id)).symbol,accessibilityDescription:name)
            let icon=original?.copy() as? NSImage
            icon?.size=NSSize(width:20,height:20)
            button.image=icon;button.imagePosition=text.isEmpty ? .imageOnly:.imageLeading
            if text.isEmpty{
                button.frame=CGRect(x:4+34*(i%columns),y:3+30*(i/columns),width:31,height:29)
            }else{
                button.alignment = .left
                button.frame=CGRect(x:6,y:3+30*i,width:165,height:29)
                let pin=NSButton(title:pinned.contains(id) ? "−":"+",target:self,action:#selector(toggle(_:)))
                pin.frame=CGRect(x:177,y:3+30*i,width:26,height:27)
                pin.isBordered=false;pin.tag=i;pin.toolTip=pinned.contains(id) ? "从快捷栏移除":"添加到快捷栏"
                pin.setAccessibilityLabel(pin.toolTip!);addSubview(pin)
            }
            button.wantsLayer=true
            let actions=NSMenu()
            for variant in variants(id){actions.add(title(variant)){[weak self] in self?.perform(variant)}}
            if actions.numberOfItems>0{actions.addItem(.separator())}
            actions.add(pinned.contains(id) ? "从快捷栏移除":"添加到快捷栏"){[weak self] in self?.togglePin(id)}
            actions.add("恢复默认快捷栏"){[weak self] in self?.reset()}
            button.menu=actions
            addSubview(button);buttons.append(button)
        }
        if visibleIDs.isEmpty{
            let label=NSTextField(labelWithString:"没有匹配的命令")
            label.frame=CGRect(x:10,y:8,width:182,height:21)
            label.textColor = .secondaryLabelColor;addSubview(label)
        }
        let inSketch=studio?.sketching==true
        search.frame=CGRect(x:5,y:height-28,width:width-(inSketch ? 37:10),height:23)
        if inSketch{
            let swap=NSButton(image:NSImage(systemSymbolName:"circle.grid.2x2",accessibilityDescription:"草图轮盘")!,target:self,action:#selector(showWheel))
            swap.frame=CGRect(x:width-30,y:height-29,width:26,height:24)
            swap.isBordered=false;swap.toolTip="草图手势轮盘  ⇧S"
            addSubview(swap)
        }
        highlight()
    }
    @objc private func showWheel(){close();studio?.pointerBar(views:false,radial:true)}
    private func highlight(){
        for (i,button) in buttons.enumerated(){
            button.layer?.backgroundColor=(i==selected ? rgb("D8EBFC"):NSColor.clear).cgColor
            button.layer?.borderColor=rgb("7FAFDC").cgColor
            button.layer?.borderWidth=i==selected ? 1:0
        }
    }
    private func reset(){
        CommandLayout.preferences.removeObject(forKey:pinKey);search.stringValue="";refresh()
    }
    @objc private func toggle(_ sender:NSButton){togglePin(visibleIDs[sender.tag])}
    private func togglePin(_ id:String){
        var list=pinned
        let other=CommandLayout.preferences.stringArray(forKey:pinKey)?.filter{!catalog.contains($0)} ?? []
        if !list.contains(id){list.append(id)}else if list.count>1{list.removeAll{$0==id}}
        CommandLayout.preferences.set(list+other,forKey:pinKey)
        refresh()
    }
    @objc private func choose(_ sender:NSButton){perform(visibleIDs[sender.tag])}
    private func perform(_ id:String){
        guard let s=studio else{close();return}
        close()
        if wheel != nil || (s.sketching && SketchGestures.commands.contains(id)){
            s.sketchGesture(id);return
        }
        switch id{
        case "fit","normal","iso":
            let view=id=="fit" ? 5:id=="iso" ? 0:8
            if s.drawingFile != nil{s.drawingReset+=1}
            else{s.goView(view)}
        case "save","savePDF":s.save()
        case "saveAs":s.save(asCopy:true)
        case "open":s.open()
        case "topDXF":s.saveDrawing(top:true)
        case "returnModel":s.drawingFile=nil
        default:
            if s.sketching && s.editingEntity && (sketchTools[id] != nil || id=="smart"){s.endEntity()}
            s.trigger(id)
        }
    }
    func handle(_ event:NSEvent)->Bool{
        if let editor=search.currentEditor() as? NSTextView,editor.hasMarkedText(){return false}
        let flags=event.modifierFlags.intersection([.control,.command,.option,.shift])
        if wheel != nil{
            if event.isARepeat{return true}
            if flags == .option,let i=SketchGestures.keys.firstIndex(of:event.keyCode),visibleIDs.indices.contains(i){
                perform(visibleIDs[i]);return true
            }
            if flags.isEmpty{
                switch event.keyCode{
                case 123...126:
                    let sign=event.keyCode==123 || event.keyCode==126 ? 1:-1
                    selected=selected<0 ? 0:(selected+sign+visibleIDs.count)%visibleIDs.count
                    needsDisplay=true;return true
                case 36,76:
                    if visibleIDs.indices.contains(selected){perform(visibleIDs[selected])}
                    return true
                case 53:close();return true
                default:break
                }
            }
            close()
            if flags == .shift && event.keyCode==1{return true}
            if let window=event.window{return studio?.handleKey(event,window:window) ?? false}
            return false
        }
        if flags == .shift && event.keyCode==1 && studio?.sketching==true && query.isEmpty{
            showWheel();return true
        }
        if flags == .option && event.keyCode==125 && buttons.indices.contains(selected){
            let button=buttons[selected]
            button.menu?.popUp(positioning:nil,at:CGPoint(x:0,y:button.bounds.maxY),in:button)
            return true
        }
        if flags.cadModifier && event.charactersIgnoringModifiers?.lowercased()=="s"{close();studio?.save(asCopy:flags.contains(.shift));return true}
        guard flags.isEmpty else{return false}
        switch event.keyCode{
        case 53:close()
        case 36,76:if visibleIDs.indices.contains(selected){perform(visibleIDs[selected])}
        case 123...126:
            if !query.isEmpty && event.keyCode<125{return false}
            let stride=query.isEmpty ? columns:1
            let delta=event.keyCode==123 ? -1:event.keyCode==124 ? 1:event.keyCode==125 ? stride:-stride
            if !buttons.isEmpty{selected=(selected+delta+buttons.count*stride)%buttons.count;highlight()}
        default:return false
        }
        return true
    }
}

import SwiftUI

/// Put the native controls in SwiftUI's last compositing layer. A subview
/// added directly to NSHostingView can fall behind a redrawn Metal canvas.
struct ShortcutLayer:NSViewRepresentable {
    let strip:CADShortcutBar
    final class Overlay:NSView {
        override var isFlipped:Bool{true}
        override func hitTest(_ point:NSPoint)->NSView?{
            guard let strip,strip.superview===self else{return nil}
            return strip.hitTest(convert(point,from:superview))
        }
        weak var strip:CADShortcutBar?
        override func layout(){
            super.layout()
            if let strip,window != nil,bounds.width>210,strip.superview==nil{strip.present(in:self)}
        }
    }
    func makeNSView(context:Context)->Overlay{Overlay(frame:.zero)}
    func updateNSView(_ view:Overlay,context:Context){
        view.strip=strip;view.needsLayout=true
    }
}
