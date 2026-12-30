import AppKit
import UniformTypeIdentifiers

/// Bind a tab only to a verified design or a successful Save/Save As.
/// An export, including an export of a subset, never binds it.
struct NativeSaveTarget {
    let destination:URL
    let main:URL
    let faceted,strict:Bool
    let version:Int
    let fingerprints:[String:String]

    static func canUpdate(_ file:URL)->Bool {
        guard let flags=try? file.resourceValues(forKeys:[.isWritableKey,.isSymbolicLinkKey]) else{return false}
        return flags.isWritable==true && flags.isSymbolicLink != true
    }
    static func fingerprint(_ url:URL,assembly:Bool)throws->[String:String]{
        let fm=FileManager.default
        let attrs=try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard attrs.isSymbolicLink != true,attrs.isDirectory==assembly else{throw StatusError("保存目标已改变。请另存为。")}
        let files=assembly ? try fm.contentsOfDirectory(at:url,includingPropertiesForKeys:nil):[url]
        var found=[String:String]()
        for file in files{
            let flags=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard flags.isRegularFile==true,flags.isSymbolicLink != true,
                  NativeSWEngine.formats.contains(file.pathExtension.lowercased()) else{
                throw StatusError("目标文件夹中还有其他内容。为保留这些文件，请另存为。")
            }
            found[file.lastPathComponent]=try NativeRequest.hash(file)
        }
        return found
    }

    static func publish(_ request:Dict,to target:URL,assembly:Bool,faceted:Bool,strict:Bool,
                        previous:NativeSaveTarget?)throws->NativeSaveTarget{
        let fm=FileManager.default
        let folder=target.deletingLastPathComponent().appendingPathComponent(".AxisSave-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{try? fm.removeItem(at:folder)}
        let staged=folder.appendingPathComponent(target.lastPathComponent,isDirectory:assembly)
        let main=try MacSolidWorks.save(request,to:staged,assembly:assembly)
        let hashes=try fingerprint(staged,assembly:assembly)
        if let previous{
            guard previous.destination==target,canUpdate(target),
                  previous.fingerprints.keys.allSatisfy({canUpdate(assembly ? target.appendingPathComponent($0):target)}),
                  try fingerprint(target,assembly:assembly)==previous.fingerprints else{
                throw StatusError("文件只读或已被其他程序修改。已保留磁盘版本，请另存为。")
            }
            // Only swap complete previously generated sets. Unexpected files
            // or a replaced reference fail the identity check above.
            if assembly{
                guard renamex_np(staged.path,target.path,UInt32(RENAME_SWAP))==0 else{
                    throw StatusError("无法原子更新装配文件夹。原件已保留，请另存为。")
                }
            }else{
                _=try fm.replaceItemAt(target,withItemAt:staged)
            }
        }else{try fm.moveItem(at:staged,to:target)}
        return NativeSaveTarget(destination:target,main:assembly ? target.appendingPathComponent(main.lastPathComponent):target,
                                faceted:faceted,strict:strict,version:request["targetVersion"] as? Int ?? 2025,fingerprints:hashes)
    }
}

struct SketchSave {
    let sketch:Feature
    let blank:Bool
    let project:Project
}

extension Studio {
    var draftChanged:Bool{
        guard let draft else{return false}
        return savedSketch?.sketch != draft || savedSketch?.blank != sketchBlank || sketchAnchor != nil || slotSizing
    }
    func projectForSave()throws->Project{
        guard let draft else{return doc}
        guard sketching else{throw StatusError("请先用绿色勾确认当前特征，再保存。")}
        guard sketchAnchor==nil,!slotSizing,!adjustment.active,!trimming,curves.placing.count<2 else{
            throw StatusError("还有未完成的绘图操作，请完成或取消当前操作后再保存。")
        }
        var sketch=draft
        if sketchBlank{
            guard var siblings=sketch.contours,let last=siblings.popLast() else{
                if editing != nil{throw StatusError("编辑中的草图为空，请先确认修改。")}
                return doc
            }
            sketch.useSketch(last.feature(sketch.basis))
            sketch.sketchID=draft.sketchID;sketch.planeID=draft.planeID
            sketch.contours=siblings.isEmpty ? nil:siblings
        }
        var project=doc
        if let editing,let index=project.features.firstIndex(where:{$0.id==editing}){
            project.features[index]=sketch
        }else{project.insertFeature(sketch)}
        // Do not mutate the active draft, projection, undo stack or kernel.
        let check=AxisKernel().request(try project.buildRequest(in:temp))
        if let reason=check["error"] as? String{throw StatusError(reason)}
        return project
    }
    func noteSaved(_ project:Project,file:URL){
        name=file.deletingPathExtension().lastPathComponent
        savedSketch=sketching ? draft.map{SketchSave(sketch:$0,blank:sketchBlank,project:project)}:nil
        dirty=false;openedFrom=nil;nativeRing=nil;nativeReplay=nil
        remember(file);show("已保存 "+file.lastPathComponent)
    }
    func saveProject(_ file:URL,project:Project)throws{
        guard file.pathExtension.lowercased()=="axis" else{throw StatusError("工程文件应使用 .axis 扩展名。")}
        if file==url,let archiveHash{
            guard NativeSaveTarget.canUpdate(file),try NativeRequest.hash(file)==archiveHash else{
                throw StatusError("工程只读或已被其他程序修改。已保留磁盘版本，请另存为。")
            }
        }
        let bytes=try project.archiveData()
        _=try JSONDecoder().decode(Project.self,from:bytes)
        try bytes.write(to:file,options:.atomic)
        url=file;nativeTarget=nil
        archiveHash=try NativeRequest.hash(file)
        noteSaved(project,file:file)
    }
    func chooseProject(_ project:Project,asCopy:Bool){
        let panel=NSSavePanel()
        panel.prompt="保存";panel.canCreateDirectories=true;panel.isExtensionHidden=false
        panel.allowedContentTypes=[UTType(filenameExtension:"axis") ?? .data]
        panel.directoryURL=(url ?? openedFrom)?.deletingLastPathComponent()
        panel.nameFieldStringValue=basename+(asCopy && url != nil ? " 副本":"")+".axis"
        panel.message=parts.isEmpty ? "保存可编辑工程与草图。生成实体后可另存为 SOLIDWORKS 文件。":"保存完整的可编辑工程、草图和配置。"
        savePanel=panel
        let finish:(NSApplication.ModalResponse)->Void={ [weak self] result in
            guard let self else{return}
            self.savePanel=nil
            guard result == .OK,let file=panel.url else{return}
            do{try self.saveProject(file,project:project)}catch{self.saveProblem(error.localizedDescription)}
        }
        if let owner=ownerWindow ?? NSApp.mainWindow{panel.beginSheetModal(for:owner,completionHandler:finish)}
        else{panel.begin(completionHandler:finish)}
    }

    // A save can be synchronous, a sheet, or an asynchronous native rewrite.
    // Never close or advance the queue after Cancel, an export or a failed save.
    func afterSaving(_ completion:@escaping (Bool)->Void){
        if !working && savePanel==nil {
            completion(!unsaved && native?.problem.isEmpty != false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1){ [weak self] in
            guard let self else{completion(false);return}
            self.afterSaving(completion)
        }
    }
    func save(asCopy:Bool=false,modelOnly:Bool=false){
        if let savePanel{savePanel.makeKeyAndOrderFront(nil);return}
        guard !atStart,chooser==nil,panel.isEmpty else{return}
        if let native{
            if asCopy{native.save()}else{native.saveCurrent()}
            return
        }
        guard !busy,waiting==nil else{show("模型仍在处理，请稍后保存。");return}
        if !modelOnly,drawingFile != nil{saveDrawing(asCopy:asCopy);return}
        do{
            if !asCopy, nativeFileURL != nil, !unsaved {
                show("文件已是最新版本")
                return
            }
            if let source=nativeReplay {
                saveReplay(source,project:try projectForSave(),copy:asCopy)
                return
            }
            if !asCopy, let source=nativeRing {
                let project=try projectForSave()
                if let dimensions=source.dimensions(in:project),NativeSaveTarget.canUpdate(source.url){
                    saveRing(source,project:project,dimensions:dimensions)
                    return
                }
                if hasCommand || parts.count != 1 || parts.count != showing.count || !MacSolidWorks.available(forAssembly:false) {
                    chooseProject(project,asCopy:true)
                }else{
                    chooseLocal2025(asCopy:true)
                }
                return
            }
            if !asCopy,let file=url{
                try saveProject(file,project:projectForSave())
                return
            }
            if !asCopy,let target=nativeTarget {
                guard (target.main.pathExtension.lowercased()=="sldasm") == (doc.assembly==true),!parts.isEmpty else{
                    throw StatusError("模型类型已改变。请另存为，原文件已保留。")
                }
                let project=try projectForSave()
                writeLocal2025(to:target.destination,faceted:target.faceted,includeHistory:true,strict:target.strict,
                               previous:target,snapshot:project)
                return
            }
            if hasCommand || parts.isEmpty || parts.count != showing.count || !MacSolidWorks.available(forAssembly:doc.assembly == true) || (doc.assembly != true && parts.count>1){
                chooseProject(try projectForSave(),asCopy:asCopy)
            }else{
                chooseLocal2025(asCopy:asCopy || nativeFileURL != nil)
            }
        }catch{saveProblem(error.localizedDescription)}
    }
}

extension NativeDocument {
    /// Save to the same file only when the editor can validate the result
    /// without overwriting any referenced parts in another document.
    func saveCurrent(){
        if rebuilding {saveAfterRebuild=true;return}
        guard let display,!busy,finishEdit() else{return}
        let edits=changes
        if edits.isEmpty && !hasNativeEdits && treeInputs.isEmpty{
            status="文件已是最新版本";return
        }
        guard NativeSaveTarget.canUpdate(source) else{problem="当前文件只读，未保存。";return}
        if kind == .assembly && (hasNativeEdits || !treeInputs.isEmpty){
            saveAssemblyChanges();return
        }
        let input=source,expected=display.file.sourceSHA256
        let command:String,request:Data
        do{
            if !edits.isEmpty{
                guard treeInputs.isEmpty,!hasNativeEdits else{throw SWFailure("请先分别完成属性与特征修改。")}
                command="save";request=Data()
            }else if hasNativeEdits{
                guard treeInputs.isEmpty,let parameters,parameters.sha==expected else{throw SWFailure("请先重新核对零件参数。")}
                command="parameters";request=try parameters.request(parameterInputs)
            }else{
                guard let depth=display.file.editable?[input.path],depth.sha==expected else{throw SWFailure("未找到可验证的原生特征。")}
                let values=try validatedTreeValues()
                var job:Dict=["sourceSHA":expected,"part":input.path,"partSHA":expected,"mm":depth.mm]
                if depth.basic == true{
                    guard values.count==1,let height=values["height"] else{throw SWFailure("请核对拉伸深度。")}
                    command="depth";job["mm"]=height
                }else{command="features";job["fields"]=values}
                request=try JSONSerialization.data(withJSONObject:job)
            }
        }catch{problem=error.localizedDescription;return}
        busy=true;problem="";status="正在校验并保存…"
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let result=Result{
                let fm=FileManager.default
                let tmp=input.deletingLastPathComponent().appendingPathComponent(".Axis-"+UUID().uuidString+"."+input.pathExtension)
                defer{try? fm.removeItem(at:tmp)}
                if command=="save"{try Self.writeCopy(input,to:tmp,sha:expected,edits:edits)}
                else{
                    let prefix=command=="parameters" ? ["parameters","write"]:[command]
                    try NativeSWEngine.run(prefix+[input.path,tmp.path],request:request)
                }
                let check=try SWDisplay(tmp)
                guard check.file.faces>0,edits.allSatisfy({check.file.properties[$0.key]==$0.value}),
                      NativeSaveTarget.canUpdate(input),
                      try NativeRequest.hash(input)==expected else{throw SWFailure("原件已改变或新文件校验失败。未覆盖原件。")}
                _=try fm.replaceItemAt(input,withItemAt:tmp)
                return check.file.properties
            }
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.busy=false;self.status=""
                switch result{
                case .success(let fields):
                    self.resetParameters();self.treeInputs=[:];self.fields=fields
                    self.openingReport="已保存 "+input.lastPathComponent;self.load()
                case .failure(let error):self.problem=error.localizedDescription
                }
            }
        }
    }
}

extension DocumentBook {
    var canSaveAll:Bool { !savingAll && tabs.contains(where:{$0.unsaved}) && !tabs.contains(where:{$0.working}) }
    func saveAll(){
        guard canSaveAll,canSwitch else{return}
        let pending=tabs.filter(\.unsaved)
        let choices=pending.map { tab -> NSButton in
            let button=NSButton(checkboxWithTitle:tab.tabTitle,target:nil,action:nil)
            button.state = .on
            button.toolTip=(tab.url ?? tab.native?.source ?? tab.nativeTarget?.main)?.path
            return button
        }
        let stack=NSStackView(views:choices)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.setFrameSize(stack.fittingSize)
        let list=NSScrollView(frame:NSRect(x:0,y:0,width:340,height:min(230,stack.frame.height+4)))
        list.hasVerticalScroller=true
        list.hasHorizontalScroller=stack.frame.width>330
        list.documentView=stack
        let alert=NSAlert()
        alert.messageText="保存修改的文档"
        alert.informativeText="请选择要保存的文档。新文档将依次询问保存位置。"
        alert.accessoryView=list
        alert.addButton(withTitle:"保存所选")
        alert.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else{return}
        saveSelected(zip(pending,choices).compactMap{tab,button in button.state == .on ? tab:nil})
    }

    func saveSelected(_ documents:[Studio]){
        guard canSaveAll,canSwitch,!documents.isEmpty else{return}
        savingAll=true
        let original=current
        func next(_ remaining:ArraySlice<Studio>){
            guard let tab=remaining.first else{
                savingAll=false
                activate(original)
                return
            }
            guard tabs.contains(where:{$0===tab}),tab.unsaved else{next(remaining.dropFirst());return}
            activate(tab)
            guard current===tab,!tab.working else{savingAll=false;return}
            tab.save(modelOnly:true)
            tab.afterSaving{[weak self] saved in
                guard let self else{return}
                guard saved,self.current===tab else{self.savingAll=false;return}
                next(remaining.dropFirst())
            }
        }
        next(documents[...])
    }
}
