import Cocoa
import UniformTypeIdentifiers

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
        if let links=request["links"] as? [Dict],!links.isEmpty{files.append("RestoreMates.swb")}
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
    func chooseLocal2025() {
        let assembly=doc.assembly==true
        let save=NSSavePanel()
        save.prompt="保存"
        save.nameFieldStringValue=basename+(assembly ? "":".SLDPRT")
        save.canCreateDirectories=true
        if !assembly,let type=UTType(filenameExtension:"sldprt"){save.allowedContentTypes=[type]}
        let allVisible=showing.count==parts.count
        let history=NSButton(checkboxWithTitle:"内嵌 AxisCAD 设计历史、配合和配置",target:nil,action:nil)
        history.state=allVisible ? .on:.off
        history.isEnabled=allVisible
        history.toolTip=allVisible ? "可在 AxisCAD 中继续编辑，包含源特征和引用资产。":"只导出部分组件时，不内嵌完整模型。"
        let facets=NSButton(checkboxWithTitle:"允许将其他曲面近似为平面（不适用于加工）",target:nil,action:nil)
        facets.state = .off
        let mateMacro=NSButton(checkboxWithTitle:"附带 SOLIDWORKS 配合重建宏（手动运行，未实测）",target:nil,action:nil)
        mateMacro.state = .off
        let canReplay=assembly && allVisible && doc.features.contains(where:{$0.kind=="mate" && !$0.skip})
        let options=NSStackView(views:canReplay ? [history,facets,mateMacro]:[history,facets])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing=6
        options.frame=NSRect(x:0,y:0,width:405,height:canReplay ? 86:57)
        save.accessoryView=options
        save.isExtensionHidden=false
        save.message=assembly
            ? "Mac 本机直写 · 实验版。将装配体和引用零件放在同一目录。原厂软件中的位置、特征和配合仍需复核。"
            : "Mac 本机直写 · 实验版。复杂零件以导入实体写入。完整建模历史仅可在 AxisCAD 恢复。"
        guard save.runModal() == .OK,let dest=save.url else{return}
        writeLocal2025(to:dest,faceted:facets.state == .on,includeHistory:history.state == .on,replay:mateMacro.state == .on)
    }

    func writeLocal2025(to dest:URL,faceted:Bool=false,includeHistory:Bool=true,replay:Bool=false,completion:((Result<URL,Error>)->Void)?=nil) {
        let assembly=doc.assembly==true,keys=showing.map(\.id),ext=doc.nativeExtension
        guard modeling,!busy,!hasCommand,waiting==nil,!keys.isEmpty else{
            let message="请先完成操作并显示需要保存的实体。"
            if let completion{completion(.failure(StatusError(message)))}else{notice(message)}
            return
        }
        let model=includeHistory && keys.count==parts.count ? doc:nil
        var links=[Dict]()
        if replay && assembly {
            links=doc.features.filter{$0.kind=="mate" && !$0.skip}.map{
                ["target":$0.target,"other":$0.other,"p":$0.p]
            }
        }
        let mateLinks=links
        busy=true
        show("正在本机写入 ."+ext+" 并检查实体…")
        queue.async{[self] in
            do{
                var request=kernel.request(["action":"export","format":"native","local2025":true,"faceted":faceted,"links":mateLinks,"keys":keys,"assembly":assembly])
                if let message=request["error"] as? String{throw StatusError(message)}
                if let model {
                    let bytes=try model.archiveData()
                    guard bytes.count<=24*1024*1024 else{throw StatusError("设计历史超过内嵌容量。请单独存储工程，另存时取消内嵌历史。")}
                    request["history"]=bytes.base64EncodedString()
                }
                let approximate=(request["parts"] as? [Dict])?.contains(where:{$0["faceted"] as? Bool == true})==true
                let url=try MacSolidWorks.save(request,to:dest,assembly:assembly)
                DispatchQueue.main.async {
                    self.busy=false
                    self.show("Mac 已保存 "+url.lastPathComponent+(approximate ? " · 包含近似曲面，请复核":" · 实验版，请复核"))
                    if let completion{completion(.success(url))}else{NSWorkspace.shared.activateFileViewerSelecting([url])}
                }
            }catch{
                let message="."+ext+" 未保存 · "+error.localizedDescription
                DispatchQueue.main.async {
                    self.busy=false
                    if let completion{completion(.failure(StatusError(message)))}else{self.notice(message)}
                }
            }
        }
    }
}
