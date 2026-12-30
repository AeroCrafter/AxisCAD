#if AXIS_TEST
import AppKit
import SceneKit

/// Only sends input to this validation process. Never sends global events.
struct AuditControls {
    let s:Studio
    let dir:URL
    init(_ s:Studio,_ dir:URL){self.s=s;self.dir=dir}
    private func window()throws->NSWindow{
        guard let w=s.ownerWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width>800}),
              w.ignoresMouseEvents,w.alphaValue==0 else{throw StatusError("缺少隐藏的测试窗口")}
        w.contentView?.layoutSubtreeIfNeeded()
        return w
    }
    func enter(_ text:String)throws{
        let w=try window()
        guard let editor=w.firstResponder as? NSTextView else{throw StatusError("没有当前输入框")}
        editor.selectAll(nil)
        editor.insertText(text,replacementRange:editor.selectedRange())
        let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                 windowNumber:w.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",
                                 isARepeat:false,keyCode:36)!
        w.sendEvent(key)
    }
    func focusNumber(_ number:Double)throws{
        let w=try window()
        func field(_ root:NSView)->NSTextField?{
            if let f=root as? NSTextField,f.isEditable,Double(f.stringValue)==number{return f}
            for v in root.subviews{if let result=field(v){return result}}
            return nil
        }
        guard let root=w.contentView,let f=field(root) else{throw StatusError("找不到数值为 \(number) 的输入框")}
        f.selectText(nil)
    }
    func dragDepth(_ amount:CGFloat,cancel:Bool)throws{
        let w=try window()
        guard let v=s.orbit,let h=v.depthHandle else{throw StatusError("没有深度箭头")}
        func send(_ kind:NSEvent.EventType,_ p:CGPoint) {
            let e=NSEvent.mouseEvent(with:kind,location:v.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                     windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            w.sendEvent(e)
        }
        let grab=CGPoint(x:h.tip.x-3,y:h.tip.y+4)
        let to=CGPoint(x:grab.x+h.vector.dx*amount,y:grab.y+h.vector.dy*amount)
        send(.leftMouseDown,grab)
        send(.leftMouseDragged,to)
        let depth=s.draft?.p["depth"]
        if cancel{_ = v.cancelMouse()}
        send(.leftMouseUp,to)
        guard depth==h.initial+amount else{throw StatusError("实际拖动深度错误")}
    }
    func dragPlate()throws{
        let w=try window()
        guard let v=s.orbit else{throw StatusError("缺少装配视图")}
        let a=v.projection.project(SIMD3(0,0,20))
        let b=CGPoint(x:a.x+42,y:a.y+16)
        guard v.hit(a)?.id=="plate" else{throw StatusError("未点中装配体中的底板")}
        func send(_ type:NSEvent.EventType,_ p:CGPoint){
            let event=NSEvent.mouseEvent(with:type,location:v.convert(p,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:1)!
            w.sendEvent(event)
        }
        send(.leftMouseDown,a)
        let picked=v.componentDrag?.piece.id
        send(.leftMouseDragged,b)
        send(.leftMouseUp,b)
        guard picked=="plate" else{throw StatusError("未启动组件拖动")}
    }
    func save(_ name:String)throws{
        guard MacSolidWorks.available else{throw StatusError("未配置 2025 SP5 本地样件")}
        s.nativeTarget=nil;s.url=nil;s.openedFrom=nil
        s.name=(name as NSString).deletingPathExtension
        s.auditDestination=dir.appendingPathComponent(name)
        s.dirty=true
        s.trigger("group")
    }
    func confirmSave()throws{
        guard let panel=s.savePanel,let dest=s.auditDestination,panel.url?.standardizedFileURL==dest.standardizedFileURL,
              !FileManager.default.fileExists(atPath:dest.path) else{throw StatusError("未取得独立的存储目标")}
        // The system save sheet is out of process. Exercise the same selection
        // handler with the private test URL, without clicking a system dialog.
        guard let submit=s.auditSave,dest.deletingLastPathComponent().standardizedFileURL.path==dir.standardizedFileURL.path else{
            throw StatusError("缺少测试目录内的保存回调")
        }
        panel.cancel(nil)
        submit(dest)
    }
    func reopen(_ path:String,model:Project)throws{
        let file=dir.appendingPathComponent(path)
        guard s.savePanel==nil,!s.dirty,FileManager.default.fileExists(atPath:file.path) else{throw StatusError("存储未完成")}
        let restored=try MacSolidWorks.restore(file)
        let view=try SWDisplay(file)
        let display=view.file
        let count=model.features.count
        guard restored.features==model.features,display.visible==count,display.faces>0,display.missing.isEmpty else{
            throw StatusError("原生几何、外部引用或历史不完整")
        }
        func sizes(_ view:SWDisplay)throws->[[Int]]{
            try view.nodes.map{node -> [Int] in
                guard let box=node.geometry?.boundingBox else{throw StatusError("原生零件没有实体网格")}
                let dx=box.max.x-box.min.x,dy=box.max.y-box.min.y,dz=box.max.z-box.min.z
                guard dx.isFinite,dy.isFinite,dz.isFinite else{throw StatusError("外形尺寸无效")}
                return [dx,dy,dz].map{Int(($0*100).rounded())}
            }.sorted{$0.lexicographicallyPrecedes($1)}
        }
        let expected=model.features.map{f in
            ["w","h","depth"].map{Int(((f.p[$0] ?? 0)*100).rounded())}
        }.sorted{$0.lexicographicallyPrecedes($1)}
        let measured=try sizes(view)
        guard measured==expected else{throw StatusError("装配或零件外形与原试件不符 \(measured)")}
        if model.assembly==true {
            var children=[[Int]]()
            for i in 1...count {
                let part=file.deletingLastPathComponent().appendingPathComponent(String(format:"P%05d.SLDPRT",i))
                let child=try SWDisplay(part)
                guard child.file.visible==1,child.file.faces>0 else{throw StatusError("装配引用零件无法单独打开")}
                children+=try sizes(child)
            }
            guard children.sorted(by:{$0.lexicographicallyPrecedes($1)})==expected else{throw StatusError("引用零件尺寸与装配不符")}
        }
        print("READBACK",file.lastPathComponent,display.visible,display.faces)
    }
}
#endif
