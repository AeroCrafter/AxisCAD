import Cocoa

enum MacSolidWorks {
    static var samples:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("studio.aerocrafter.AxisCAD/Native2025/SP5",isDirectory:true)
    }
    // The writer validates the layout against the sample fingerprint on every save.
    static let templates2024 = [
        ("box", "testpart100-2024.sldprt", "矩形"),
        ("cylinder", "part1-2024.sldprt", "圆柱"),
        ("tube", "shaft washer-2024.sldprt", "圆管")
    ]
    static var profiles2024: [String] {
        templates2024.compactMap { kind, file, _ in
            FileManager.default.isReadableFile(atPath:samples.appendingPathComponent(file).path) ? kind : nil
        }
    }
    static func profileLabel(_ profiles:[String]) -> String {
        templates2024.filter { profiles.contains($0.0) }.map { $0.2 }.joined(separator:"、")
    }
    static func available(forAssembly assembly: Bool) -> Bool {
        available || (!assembly && !profiles2024.isEmpty)
    }
    static var available:Bool {
        let root=samples
        return ["testpart100.sldprt","valve_guide.sldprt","part1.sldprt","shaft washer.sldprt","top_assy.sldasm","assem20.sldasm"]
            .allSatisfy { FileManager.default.isReadableFile(atPath:root.appendingPathComponent($0).path) }
    }
    // Automatic selection applies to new documents only. Keep a bound
    // destination in its original format, even if the geometry changes.
    static func outputVersion(_ request:Dict, assembly:Bool, selected:Int?, previous:NativeSaveTarget?) -> Int {
        if let previous { return previous.version }
        if let selected { return selected }
        guard !assembly, let parts = request["parts"] as? [Dict], parts.count == 1,
              let kind = parts[0]["kind"] as? String else { return 2025 }
        return profiles2024.contains(kind) ? 2024 : 2025
    }

    static func versionMenu(previous:Int?) -> NSPopUpButton {
        let version = NSPopUpButton()
        version.setAccessibilityLabel("SOLIDWORKS 版本")
        let sp5 = available
        if sp5 {
            version.addItem(withTitle:"自动（优先 2024，其余用 2025）")
            version.lastItem?.tag = 0
        }
        version.addItem(withTitle:"2024 · " + profileLabel(profiles2024))
        version.lastItem?.tag = 2024
        if sp5 {
            version.addItem(withTitle:"2025")
            version.lastItem?.tag = 2025
        }
        if let previous { version.selectItem(withTag:previous) }
        return version
    }

    static func run(_ args:[String],request:Dict=[:]) throws {
        let fm=FileManager.default
        guard let script=Bundle.main.url(forResource:"Native2025",withExtension:"py"),
              let python=["/usr/local/bin/python3","/opt/homebrew/bin/python3","/Applications/FreeCAD.app/Contents/Resources/bin/python"]
                .first(where:{fm.isExecutableFile(atPath:$0)}) else{
            throw StatusError("Mac 直写需要应用内的 Native2025.py 和本机 Python 3.11 或更新版本。")
        }
        let process=Process(),input=Pipe(),errors=Pipe()
        process.executableURL=URL(fileURLWithPath:python)
        process.arguments=["-I","-B",script.path,samples.path]+args
        process.standardInput=input
        process.standardError=errors
        process.standardOutput=FileHandle.nullDevice
        let body=try JSONSerialization.data(withJSONObject:request)
        try process.run()
        try input.fileHandleForWriting.write(contentsOf:body)
        try input.fileHandleForWriting.close()
        let error=errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let reason=String(decoding:error.suffix(480),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            throw StatusError(reason.isEmpty ? "本机写入器未完成校验。":reason)
        }
    }

    static func restore(_ file:URL)throws->Project {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("AxisModel-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{try? FileManager.default.removeItem(at:folder)}
        let project=folder.appendingPathComponent("design.json")
        try run(["restore",file.path,project.path])
        let model=try Project.readProject(project)
        guard model.nativeExtension==file.pathExtension.uppercased() else{throw StatusError("内嵌文档类型不符。")}
        return model
    }

    static func save(_ request:Dict,to dest:URL,assembly:Bool)throws->URL {
        let fm=FileManager.default
        guard !fm.fileExists(atPath:dest.path) else{throw StatusError("目标已存在，请使用新名称。")}
        guard assembly || dest.pathExtension.lowercased()=="sldprt" else{throw StatusError("零件文件名需要 .SLDPRT 扩展名。")}
        let name=assembly && dest.pathExtension.lowercased() != "sldasm" ? dest.lastPathComponent+".SLDASM":dest.lastPathComponent
        let stage=dest.deletingLastPathComponent().appendingPathComponent(".Axis-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{try? fm.removeItem(at:stage)}
        try run(["write",stage.path,name],request:request)
        let main=stage.appendingPathComponent(name)
        guard let parts=request["parts"] as? [Dict], !parts.isEmpty else{throw StatusError("缺少源实体。")}
        var files=[name]
        if assembly {files += (1...parts.count).map{String(format:"P%05d.SLDPRT",$0)}}
        guard Set(try fm.contentsOfDirectory(atPath:stage.path))==Set(files) else{throw StatusError("输出引用不完整。")}
        for file in files {
            let attributes=try stage.appendingPathComponent(file).resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard attributes.isRegularFile==true,attributes.isSymbolicLink != true,(attributes.fileSize ?? 0)>1024 else{
                throw StatusError("输出文件异常。")
            }
        }
        // Stage on the destination volume. Publish the set in one move and never replace a document.
        try fm.moveItem(at:assembly ? stage:main,to:dest)
        return assembly ? dest.appendingPathComponent(name):dest
    }
}

extension Project {
    // This is the ordered input to the native writer even when private history
    // is disabled. Never pass the asset dictionary or paths into this graph.
    func nativeDesign(keys:[String],complete:Bool,kernel:AxisKernel)throws->Dict {
        let sections=kernel.request(["action":"operationSections"])
        if let message=sections["error"] as? String {throw StatusError(message)}
        var nodes=[Dict]()
        for f in activeFeatures {
            var node:Dict=["id":f.id,"kind":f.kind,"name":f.name,"target":f.target,
                           "other":f.other,"parameters":f.p,"suppressed":f.skip]
            node["section"]=sections[f.id]
            if let sections=f.guides?.sections {node["profiles"]=sections}
            node["sketch"]=f.sketchID
            node["support"]=f.supportID
            node["plane"]=f.planeID
            node["relations"]=(f.relations ?? []).map(\.item)
            node["networkRules"]=f.net?.relationCount ?? 0
            if f.p["positions"]==1 {node["positionCount"]=f.points.count}
            if let data=f.componentDesign,f.kind=="import" {
                node["component"]=try JSONSerialization.jsonObject(with:data)
            }
            nodes.append(node)
        }
        return ["version":1,"bodies":keys,"nodes":nodes,"complete":complete,"assembly":assembly==true,
                "equations":equations?.contains(where:{!$0.disabled}) ?? false,
                "rolledBack":rollbackBefore != nil]
    }
}

extension Studio {
    func chooseLocal2025(asCopy:Bool=false) {
        let assembly=doc.assembly==true
        let allVisible=showing.count==parts.count
        let history=NSButton(checkboxWithTitle:"内嵌 AxisCAD 设计历史、配合和配置",target:nil,action:nil)
        history.state=allVisible ? .on:.off
        history.isEnabled=allVisible
        history.toolTip=allVisible ? "可在 AxisCAD 中继续编辑，包含源特征和引用资产。":"只导出部分组件时，不内嵌完整模型。"
        let facets=NSButton(checkboxWithTitle:"取消上项后，可将其他曲面分面（不适用于加工）",target:nil,action:nil)
        facets.state = .off
        let strict=NSButton(checkboxWithTitle:assembly ? "检查特征树与配合，缺失时停止":"检查特征树，缺失时停止",target:nil,action:nil)
        strict.state = .on
        strict.toolTip="2025 按设计顺序核对特征、草图及配合。不能对应的操作将显示名称。取消此选项可仅保留几何。原版重建尚未验证。"
        let options=NSStackView(views:[history,strict,facets])
        let version = !assembly && !MacSolidWorks.profiles2024.isEmpty ? MacSolidWorks.versionMenu(previous:nativeTarget?.version) : nil
        if let version {
            let row = NSStackView(views:[NSTextField(labelWithString:"保存版本"),version])
            options.insertArrangedSubview(row, at:0)
        }
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing=6
        let suggested=basename+(asCopy && (url != nil || openedFrom != nil || nativeTarget != nil) ? " 副本":"")
        let dialog=ModelSaveDialog(assembly:assembly,name:suggested,options:options)
        dialog.panel.directoryURL=(nativeTarget?.destination ?? url ?? openedFrom)?.deletingLastPathComponent()
        dialog.present(in:self){[self] dest in
            let choice = version?.selectedItem?.tag ?? 2025
            writeLocal2025(to:dest,faceted:facets.state == .on,includeHistory:history.state == .on,
                           strict:strict.state == .on,targetVersion:choice == 0 ? nil : choice)
        }
    }

    func writeLocal2025(to dest:URL,faceted:Bool=false,includeHistory:Bool=true,strict:Bool=false,targetVersion:Int?=nil,previous:NativeSaveTarget?=nil,snapshot:Project?=nil,completion:((Result<URL,Error>)->Void)?=nil) {
        let source=snapshot ?? doc
        let assembly=source.assembly==true,ext=source.nativeExtension
        let visibleKeys=(previous==nil ? showing:parts).map(\.id)
        // Kernel iteration order can change across rebuilds. Keep the authoring
        // order and pass the same keys to the geometry and mate extractors.
        let visible=Set(visibleKeys)
        let ordered=source.activeFeatures.map(\.id).filter{visible.contains($0)}
        let registered=Set(ordered)
        let keys=ordered+visibleKeys.filter{!registered.contains($0)}
        guard modeling,!busy,(!hasCommand || snapshot != nil),waiting==nil,!keys.isEmpty else{
            let message="请先完成操作并显示需要保存的实体。"
            if let completion{completion(.failure(StatusError(message)))}else{notice(message)}
            return
        }
        let complete=keys.count==parts.count
        let model=includeHistory && complete ? source:nil
        let activeMates=source.activeFeatures.filter{
            $0.kind=="mate" && !$0.skip && (keys.count==parts.count || visible.contains($0.target) || visible.contains($0.other))
        }
        let mateCount=assembly ? activeMates.count:0
        // Resolve both selected faces in the exported model. The writer checks
        // cap identities and world positions before committing any mate records.
        var candidates=[Dict]()
        if assembly {
            for mate in activeMates {
                guard [0.0,1.0,2.0].contains(mate.p["mode"] ?? 0),
                      visible.contains(mate.target),visible.contains(mate.other),
                      (mate.p["face"] ?? -1)>=0,(mate.p["ref"] ?? -1)>=0 else {continue}
                candidates.append(["target":mate.target,"other":mate.other,"p":mate.p])
            }
        }
        let mateLinks=candidates
        let exportKernel:AxisKernel
        if var project=snapshot,sketching{
            exportKernel=AxisKernel()
            do{
                let rebuilt=exportKernel.request(try project.buildRequest(in:temp))
                if let message=rebuilt["error"] as? String{throw StatusError(message)}
            }catch{saveProblem(error.localizedDescription);return}
        }else{exportKernel=kernel}
        busy=true
        show("正在本机写入 ."+ext+" 并检查实体…")
        queue.async{[self] in
            do{
                var request=exportKernel.request(["action":"export","format":"native","local2025":true,"faceted":faceted,"links":mateLinks,"keys":keys,"assembly":assembly])
                if let message=request["error"] as? String{throw StatusError(message)}
                // No macro is generated. Never infer a mate from proximity alone.
                request["nativeContacts"]=request.removeValue(forKey:"links")
                request["mateCount"]=mateCount
                request["strict"]=strict
                // A merged sequence may finish as a plain box. Auto selection
                // must not collapse it into the 2024 single-extrusion layout.
                let multiStep = source.activeFeatures.contains {
                    !$0.skip && (["cut","loft","linear","radial","revolve","fillet"].contains($0.kind) || ($0.kind=="pad" && $0.p["merge"]==1))
                }
                let selected = targetVersion ?? (multiStep && MacSolidWorks.available ? 2025:nil)
                let version = MacSolidWorks.outputVersion(request,assembly:assembly,selected:selected,previous:previous)
                request["targetVersion"] = version
                if version==2025 {
                    request["design"]=try source.nativeDesign(keys:keys,complete:complete,kernel:exportKernel)
                }
                if let model {
                    let bytes=try model.archiveData()
                    guard bytes.count<=24*1024*1024 else{throw StatusError("设计历史超过内嵌容量。请单独存储工程，另存时取消内嵌历史。")}
                    request["history"]=bytes.base64EncodedString()
                }
                let approximate=(request["parts"] as? [Dict])?.contains(where:{$0["faceted"] as? Bool == true})==true
                let saved=try NativeSaveTarget.publish(request,to:dest,assembly:assembly,faceted:faceted,strict:strict,previous:previous)
                let url=saved.main
                DispatchQueue.main.async {
                    self.busy=false
                    if completion == nil {
                        if let model {
                            self.nativeTarget=saved;self.url=nil;self.archiveHash=nil
                            self.noteSaved(model,file:url)
                        } else {self.remember(url)}
                    }
                    self.show("已保存 "+url.lastPathComponent+" · SOLIDWORKS "+String(version)
                              + (approximate ? " · 包含近似曲面，请复核" : " · 实验版，请复核"))
                    completion?(.success(url))
                }
            }catch{
                let message="."+ext+" 未保存 · "+error.localizedDescription
                DispatchQueue.main.async {
                    self.busy=false
                    if let completion{completion(.failure(StatusError(message)))}else{self.saveProblem(message)}
                }
            }
        }
    }
}
