import AppKit
import Foundation

/// A verified native writer stages an assembly, including unchanged references.
/// Publish only changed members that belonged to the document when it opened.
/// Never replace the containing directory or follow stored Windows paths.
enum NativeCommit {
    static let lock=NSLock()

    static func regular(_ file:URL)->Bool {
        guard let meta=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else{return false}
        return meta.isRegularFile==true && meta.isSymbolicLink != true &&
            file.standardizedFileURL.path==file.resolvingSymlinksInPath().path
    }

    static func members(_ source:URL,_ file:NativeSWFile)->[String:String] {
        let root=source.deletingLastPathComponent().standardizedFileURL.path+"/"
        var hashes=[source.standardizedFileURL.path:file.sourceSHA256]
        guard source.pathExtension.lowercased()=="sldasm" else{return hashes}
        let paths=Set(file.items.compactMap(\.part)+(file.structure ?? []).compactMap(\.path))
        for path in paths {
            let item=URL(fileURLWithPath:path).standardizedFileURL
            guard item.path.hasPrefix(root),NativeSWEngine.formats.contains(item.pathExtension.lowercased()),
                  regular(item) else{continue}
            hashes[item.path]=try? NativeRequest.hash(item)
        }
        return hashes
    }

    private struct Change:Codable {
        let live,staged:URL
        let before,after:String
    }

    private static func exchange(_ item:Change)throws {
        guard renamex_np(item.staged.path,item.live.path,UInt32(RENAME_SWAP))==0 else{
            throw SWFailure("无法原位更新 "+item.live.lastPathComponent+"。请检查文件权限。")
        }
    }

    /// Write components first, root assembly last. Every previous file stays
    /// available for a reverse exchange until the entire operation verifies.
    static func publish(source:URL,staged:URL,baseline:[String:String],protected:Set<String>,
                        workspace:URL,afterExchange:((Int)throws->Void)?=nil)throws->Int {
        let fm=FileManager.default
        let root=source.deletingLastPathComponent().standardizedFileURL.path+"/"
        guard baseline[source.standardizedFileURL.path] != nil,regular(staged),
              staged.lastPathComponent==source.lastPathComponent else{throw SWFailure("缺少已验证的装配主文件。")}
        var changes=[Change]()
        let folder=staged.deletingLastPathComponent()
        guard let walk=fm.enumerator(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else{throw SWFailure("无法核对装配引用。")}
        for case let file as URL in walk where NativeSWEngine.formats.contains(file.pathExtension.lowercased()) {
            guard regular(file),file.path.hasPrefix(folder.path+"/") else{throw SWFailure("无法验证引用路径。")}
            let relative=String(file.path.dropFirst(folder.path.count+1))
            let live=URL(fileURLWithPath:root+relative).standardizedFileURL
            guard live.path.hasPrefix(root),regular(live) else{throw SWFailure("装配引用已移动或不可写。")}
            let next=try NativeRequest.hash(file)
            let actual=try NativeRequest.hash(live)
            if let expected=baseline[live.path],actual != expected{throw SWFailure("引用已在外部修改，已停止保存。请重新打开 "+live.lastPathComponent)}
            if actual==next{continue}
            guard baseline[live.path]==actual,NativeSaveTarget.canUpdate(live),
                  !protected.contains(live.path) else{throw SWFailure("引用只读、未验证或正在另一标签中编辑，未覆盖 "+live.lastPathComponent)}
            changes.append(Change(live:live,staged:file,before:actual,after:next))
        }
        guard let main=changes.firstIndex(where:{$0.live.path==source.standardizedFileURL.path}),
              Set(changes.map{$0.live.path}).count==changes.count else{throw SWFailure("未检测到可验证的主装配变化。")}
        changes.append(changes.remove(at:main))
        let journal=workspace.appendingPathComponent("transaction.json")
        try JSONEncoder().encode(changes).write(to:journal,options:.atomic)
        var applied=[Change]()
        do{
            for item in changes {
                guard regular(item.live),NativeSaveTarget.canUpdate(item.live),
                      try NativeRequest.hash(item.live)==item.before else{throw SWFailure("保存期间原文件已改变。")}
                let attrs=try fm.attributesOfItem(atPath:item.live.path)
                if let mode=attrs[.posixPermissions]{try fm.setAttributes([.posixPermissions:mode],ofItemAtPath:item.staged.path)}
                try exchange(item)
                applied.append(item)
                guard try NativeRequest.hash(item.staged)==item.before,
                      try NativeRequest.hash(item.live)==item.after else{throw SWFailure("交换期间文件已改变。")}
                try afterExchange?(applied.count)
            }
            try fm.removeItem(at:journal)
            return applied.count
        }catch{
            var incomplete=false
            for item in applied.reversed(){
                do {
                    guard try NativeRequest.hash(item.live)==item.after else{incomplete=true;continue}
                    try exchange(item)
                }catch{incomplete=true}
            }
            if incomplete{throw SWFailure("未能安全回退全部文件。已保留恢复记录和原件于 "+workspace.path)}
            try? fm.removeItem(at:journal)
            throw error
        }
    }

    static func saveAssembly(_ input:URL,display:SWDisplay,command:[String],request:Data,protected:Set<String>)throws->String {
        lock.lock();defer{lock.unlock()}
        let fm=FileManager.default
        let workspace=input.deletingLastPathComponent().appendingPathComponent(".AxisCommit-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:workspace,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{
            if !fm.fileExists(atPath:workspace.appendingPathComponent("transaction.json").path){try? fm.removeItem(at:workspace)}
        }
        let output=workspace.appendingPathComponent("model",isDirectory:true)
        var report=Data()
        try NativeSWEngine.run(command+[input.path,output.path],request:request,report:{report=$0})
        let subfolder=command.first=="parameters" ? output.appendingPathComponent(input.deletingLastPathComponent().lastPathComponent):output
        let staged=subfolder.appendingPathComponent(input.lastPathComponent)
        let check=try SWDisplay(staged)
        guard check.file.faces>0,check.file.items.count==display.file.items.count,
              zip(check.file.items,display.file.items).allSatisfy({$0.label==$1.label}),
              check.file.unplaced<=display.file.unplaced,check.file.suppressed==display.file.suppressed else{
            throw SWFailure("回读时装配实例或引用不一致，保存已停止。")
        }
        let count=try publish(source:input,staged:staged,baseline:display.openedMembers,protected:protected,workspace:workspace)
        let detail=command.first=="features" ? SWRebuildResult.message(report,assembly:true):""
        return "已保存 "+input.lastPathComponent+" · \(count) 个文件"+(detail.isEmpty ? "":" · "+detail)
    }
}

extension NativeDocument {
    private func assemblyRequest(_ display:SWDisplay)throws->([String],Data) {
        guard changes.isEmpty else{throw SWFailure("请先完成属性修改。")}
        let expected=display.file.sourceSHA256
        if driveEdited {
            guard treeInputs.isEmpty,parameterInputs.isEmpty,var job=driveRequest else{throw SWFailure("请先确认齿轮传动。")}
            job["sourceSHA"]=expected
            return (["drive"],try JSONSerialization.data(withJSONObject:job))
        }
        if !parameterInputs.isEmpty {
            guard treeInputs.isEmpty,let parameters,parameters.sha==expected else{throw SWFailure("请重新核对配合与尺寸。")}
            if kind == .assembly {
                for profile in parameters.profiles where profile.fields.contains(where:{parameterInputs[profile.key($0)] != nil}){
                    guard let path=profile.path,display.openedMembers[path]==profile.sha else{
                        throw SWFailure("引用零件不在当前装配目录内或已变更，无法原位保存。")
                    }
                }
            }
            return (["parameters","write"],try parameters.request(parameterInputs))
        }
        guard let depth=selectedDepth,!treeInputs.isEmpty else{throw SWFailure("没有待保存的零件尺寸。")}
        var job:Dict=["sourceSHA":expected,"partSHA":depth.sha,"mm":depth.mm]
        if let key=depth.embedded {job["component"]=key}
        else if let part=treePart {job["part"]=part.path}
        else{throw SWFailure("无法定位被修改的零件。")}
        let values=try validatedTreeValues()
        if depth.basic==true{
            guard values.count==1,let height=values["height"] else{throw SWFailure("请核对拉伸深度。")}
            job["mm"]=height
        }else{job["fields"]=values}
        if let drive,!driveOffset.isEmpty {
            guard let degrees=NativeParameters.number(driveOffset),abs(degrees)<=3600 else{throw SWFailure("请检查齿轮转角。")}
            if abs(degrees)>1e-6{job["drive"]=["driver":drive.driver,"owner":drive.owner,"ownerSHA":drive.ownerSHA,"degrees":degrees] as Dict}
        }
        return ([depth.basic==true ? "depth":"features"],try JSONSerialization.data(withJSONObject:job))
    }

    func validatedTreeValues()throws->[String:Double] {
        let keys=Set(selectedDepth?.fields?.map(\.key) ?? [])
        guard Set(treeInputs.keys).isSubset(of:keys) else{throw SWFailure("尺寸与所选特征不符，未保存。")}
        return try treeInputs.mapValues{raw in
            guard let v=NativeParameters.number(raw),v>0 else{throw SWFailure("请输入有效的毫米数值。")}
            return v
        }
    }

    func saveAssemblyChanges(){
        guard let display,!busy else{return}
        let command:[String],request:Data
        do{(command,request)=try assemblyRequest(display)}
        catch{problem=error.localizedDescription;return}
        let input=source
        let protected=Set((owner?.book?.tabs ?? []).compactMap{tab -> String? in
            guard tab !== self.owner else{return nil}
            return (tab.native?.source ?? tab.nativeFileURL)?.standardizedFileURL.path
        })
        drivePreview.pause()
        problem="";busy=true;status="正在求解配合并核对引用…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result{try NativeCommit.saveAssembly(input,display:display,command:command,request:request,protected:protected)}
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                self.busy=false;self.status=""
                switch result {
                case .failure(let error):self.problem=error.localizedDescription
                case .success(let message):
                    self.drivePreview.clear(self);self.driveOffset=""
                    self.resetParameters();self.treeInputs.removeAll()
                    self.openingReport=message;self.load()
                }
            }
        }
    }
}

extension NativeDocument {
    // Rebuild using the real native writer into our private working folder.
    // Keep the original identity, feature numbers and undo state until Save.
    func rebuildChanges(){
        guard !busy,finishEdit(),let display else{return}
        guard !parameterInputs.isEmpty || !treeInputs.isEmpty || driveEdited else{
            mouseView?.needsDisplay=true;status="模型已是最新状态";return
        }
        let command:[String],request:Data
        do{(command,request)=try assemblyRequest(display)}
        catch{problem=error.localizedDescription;return}
        let input=source,assembly=kind == .assembly
        drivePreview.pause()
        problem="";status="正在重建…";rebuilding=true;busy=true
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result { () -> SWDisplay in
                let fm=FileManager.default
                let scratch=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                defer{try? fm.removeItem(at:scratch)}
                let target=scratch.appendingPathComponent(assembly ? "model":input.lastPathComponent)
                try NativeSWEngine.run(command+[input.path,target.path],request:request)
                var main=target
                if assembly{
                    if command.first=="parameters" {main=target.appendingPathComponent(input.deletingLastPathComponent().lastPathComponent)}
                    main=main.appendingPathComponent(input.lastPathComponent)
                }
                let next=try SWDisplay(main)
                guard next.file.faces>0,next.file.items.count==display.file.items.count,
                      zip(next.file.items,display.file.items).allSatisfy({$0.label==$1.label}) else{
                    throw SWFailure("重建后模型或装配实例不一致。")
                }
                return next
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                let save=self.saveAfterRebuild
                self.saveAfterRebuild=false;self.rebuilding=false;self.busy=false
                switch result {
                case .failure(let error):self.problem=error.localizedDescription;self.status=""
                case .success(let next):
                    self.previewDisplay=next;self.original=false;self.status="重建完成 · ⌘S 保存"
                    if save{self.saveCurrent()}
                }
            }
        }
    }
}
