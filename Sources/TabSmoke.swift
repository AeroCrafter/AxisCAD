#if AXIS_TEST
import AppKit
import SceneKit

private func tabCapture(_ studio:Studio,_ folder:URL,_ name:String){
    guard let root=studio.ownerWindow?.contentView else{preconditionFailure("Missing workspace window")}
    func find(_ v:NSView)->SCNView?{
        if let view=v as? SCNView{return view}
        for child in v.subviews{if let match=find(child){return match}}
        return nil
    }
    root.layoutSubtreeIfNeeded()
    let replacement=NSImageView()
    if let view=find(root){
        replacement.frame=view.bounds
        replacement.imageScaling = .scaleAxesIndependently
        replacement.image=view.snapshot()
        view.addSubview(replacement,positioned:.below,relativeTo:(view as? OrbitView)?.guides)
    }
    defer{replacement.removeFromSuperview()}
    let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
    root.cacheDisplay(in:root.bounds,to:rep)
    try! rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
}

func tabsSmoke(_ book:DocumentBook,folder:String){
    let dir=URL(fileURLWithPath:folder,isDirectory:true)
    let initial=book.current
    let env=ProcessInfo.processInfo.environment
    let inputs=["AXIS_NATIVE_PART","AXIS_NATIVE_ASSEMBLY","AXIS_NATIVE_LARGE"].compactMap{env[$0]}.map{URL(fileURLWithPath:$0)}
    var work=[()->Void]()
    var assembly:Studio?
    var draft:Feature?
    work.append{
        initial.ownerWindow?.setContentSize(NSSize(width:1360,height:862))
        initial.createDocument(.part)
    }
    work.append{
        precondition(initial.modeling && initial.saveExtension=="SLDPRT")
        initial.rebuild(Project.demo(),fit:true)
    }
    work.append{
        precondition(initial.dirty && initial.history.count==1)
        initial.trigger("sphere")
        draft=initial.draft
        initial.agent.enable(true,in:initial)
        precondition(initial.agent.listener != nil)
        initial.createDocument(.assembly)
        assembly=book.current
    }
    work.append{
        precondition(book.tabs.count==2 && book.current !== initial && book.current.startingAssembly)
        precondition(initial.agent.listener==nil && initial.doc.features.count==5 && initial.draft != nil)
        precondition(book.current.saveExtension=="SLDASM" && book.current.history.isEmpty)
        book.advance(-1)
    }
    work.append{
        precondition(book.current===initial && initial.draft==draft && initial.dirty)
        initial.cancel()
        initial.newDocument(false)
    }
    work.append{
        precondition(book.current.basename=="零件2" && book.tabs.count==3)
        book.close(book.current)
        precondition(book.current===assembly && book.tabs.count==2)
        book.activate(initial)
    }
    work.append{
        precondition(book.current===initial && initial.history.count==1 && initial.parts.count==1)
        tabCapture(initial,dir,"tabs")
        print("PASS tabs, draft, history, activation, close and Agent isolation")
    }
    for (index,url) in inputs.enumerated(){
        work.append{
            book.current.open(url)
        }
        work.append{
            let s=book.current
            guard let native=s.native,let display=native.display else{preconditionFailure(s.native?.problem ?? s.problem)}
            let data=display.file
            precondition(native.source==url && s.saveExtension==url.pathExtension.uppercased())
            precondition(data.visible>0 && data.faces>0 && display.nodes.count==data.items.count)
            let count=book.tabs.count
            book.open([url])
            precondition(book.tabs.count==count && book.current===s)
            let destination=dir.appendingPathComponent(UUID().uuidString+"."+s.saveExtension)
            try! NativeDocument.writeCopy(url,to:destination,sha:data.sourceSHA256,edits:[:])
            let savedHash=try! NativeRequest.hash(destination)
            precondition(savedHash==data.sourceSHA256)
            do{try NativeDocument.writeCopy(url,to:destination,sha:data.sourceSHA256,edits:[:]);preconditionFailure("Overwrote a copy")}catch{}
            try! FileManager.default.removeItem(at:destination)
            print("PASS native",url.lastPathComponent,"placed",data.items.count,"visible",data.visible,"triangles",data.faces,"unplaced",data.unplaced,"suppressed",data.suppressed,"verified copy")
            tabCapture(s,dir,"native-\(index)")
        }
        if index<2{
            work.append{
                guard let editor=book.current.native,editor.exchange != nil else{preconditionFailure("Missing paired exchange file")}
                editor.importSolid()
            }
            work.append{
                let s=book.current
                precondition(s.modeling && !s.parts.isEmpty,s.problem)
                precondition(s.saveExtension==url.pathExtension.uppercased())
                precondition(s.openedFrom?.pathExtension.lowercased()=="step")
                print("PASS editable",url.lastPathComponent,s.parts.count,"bodies",s.saveExtension)
                tabCapture(s,dir,"import-\(index)")
                s.save(asCopy:true)
                precondition(s.panel=="send")
            }
            work.append{
                tabCapture(book.current,dir,"save-\(index)")
                book.current.panel=""
            }
        }
    }
    work.append{
        book.activate(initial)
        precondition(initial.dirty && initial.history.count==1 && initial.parts.count==1)
        initial.ownerWindow?.setContentSize(NSSize(width:940,height:650))
    }
    work.append{
        tabCapture(initial,dir,"compact-tabs")
        initial.historyStep(false)
    }
    work.append{
        precondition(initial.parts.isEmpty && initial.future.count==1)
        book.tabs.forEach{$0.dispose()}
        print("TABS PASS");fflush(stdout);exit(0)
    }
    var index=0
    func tick(){
        if !book.current.working{
            work[index]()
            index+=1
            fflush(stdout)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.55){tick()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5){tick()}
}
#endif
