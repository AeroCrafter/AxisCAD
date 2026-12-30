import Cocoa

enum MacSolidWorks {
    static var samples:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("studio.aerocrafter.AxisCAD/Native2025/SP5",isDirectory:true)
    }
    static var available:Bool {
        let root=samples
        return ["testpart100.sldprt","valve_guide.sldprt","part1.sldprt","shaft washer.sldprt","top_assy.sldasm","assem20.sldasm"]
            .allSatisfy { FileManager.default.isReadableFile(atPath:root.appendingPathComponent($0).path) }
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
        let strict=NSButton(checkboxWithTitle:assembly ? "拒绝导入实体或缺少原生配合的导出":"拒绝将零件写成导入实体",target:nil,action:nil)
        strict.state = .on
        strict.toolTip="支持基本拉伸、矩形板单通孔及一类顶面重合。只检查写入记录，不能保证原版重建或完整保留建模步骤。"
        let options=NSStackView(views:[history,strict,facets])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing=6
        let suggested=basename+(asCopy && (url != nil || openedFrom != nil || nativeTarget != nil) ? " 副本":"")
        let dialog=ModelSaveDialog(assembly:assembly,name:suggested,options:options)
        dialog.panel.directoryURL=(nativeTarget?.destination ?? url ?? openedFrom)?.deletingLastPathComponent()
        dialog.present(in:self){[self] dest in
            writeLocal2025(to:dest,faceted:facets.state == .on,includeHistory:history.state == .on,strict:strict.state == .on)
        }
    }

    func writeLocal2025(to dest:URL,faceted:Bool=false,includeHistory:Bool=true,strict:Bool=false,previous:NativeSaveTarget?=nil,snapshot:Project?=nil,completion:((Result<URL,Error>)->Void)?=nil) {
        let assembly=doc.assembly==true,keys=(previous==nil ? showing:parts).map(\.id),ext=doc.nativeExtension
        guard modeling,!busy,(!hasCommand || snapshot != nil),waiting==nil,!keys.isEmpty else{
            let message="请先完成操作并显示需要保存的实体。"
            if let completion{completion(.failure(StatusError(message)))}else{notice(message)}
            return
        }
        let model=includeHistory && keys.count==parts.count ? (snapshot ?? doc):nil
        let visible=Set(keys)
        let activeMates=doc.activeFeatures.filter{
            $0.kind=="mate" && !$0.skip && (keys.count==parts.count || visible.contains($0.target) || visible.contains($0.other))
        }
        let mateCount=assembly ? activeMates.count:0
        // Only request face data when the active design fits the single-plane layout.
        // The writer checks component geometry, picked planes and their actual positions.
        var candidates=[Dict]()
        if mateCount==1,keys.count==2,keys.count==parts.count,let mate=activeMates.first,
           (mate.p["mode"] ?? 0)==0,abs(mate.p["gap"] ?? 0)<1e-8,(mate.p["flip"] ?? 0) != 0,
           keys.contains(mate.target),keys.contains(mate.other),
           (mate.p["face"] ?? -1)>=0,(mate.p["ref"] ?? -1)>=0 {
            candidates.append(["target":mate.target,"other":mate.other,"p":mate.p])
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
                    self.show("Mac 已保存 "+url.lastPathComponent+(approximate ? " · 包含近似曲面，请复核":" · 实验版，请复核"))
                    if let completion{completion(.success(url));return}
                    if let model{
                        self.nativeTarget=saved;self.url=nil;self.archiveHash=nil
                        self.noteSaved(model,file:url)
                    }else{self.remember(url)}
                    if approximate{self.show("已保存 "+url.lastPathComponent+" · 包含近似曲面，请复核")}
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
