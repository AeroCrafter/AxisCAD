import Cocoa
import UniformTypeIdentifiers

enum MacSolidWorks {
    static var samples:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("studio.aerocrafter.AxisCAD/Native2025/SP5",isDirectory:true)
    }
    static var available:Bool {
        let root=samples
        return ["testpart100.sldprt","part1.sldprt","shaft washer.sldprt","top_assy.sldasm","assem20.sldasm"]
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
    func chooseLocal2025() {
        let assembly=doc.assembly==true
        let save=NSSavePanel()
        save.prompt="保存"
        save.nameFieldStringValue=basename+(assembly ? "":".SLDPRT")
        save.canCreateDirectories=true
        if !assembly,let type=UTType(filenameExtension:"sldprt"){save.allowedContentTypes=[type]}
        save.message=assembly
            ? "Mac 本机直写 · 实验版。新建同名文件夹，内含 .SLDASM 和引用零件。保留位置，不写入配合。请在 SOLIDWORKS 中复核。"
            : "Mac 本机直写 · 实验版。支持长方体、圆柱和圆管。仅保存可见实体，请在 SOLIDWORKS 中复核。"
        guard save.runModal() == .OK,let dest=save.url else{return}
        writeLocal2025(to:dest)
    }

    func writeLocal2025(to dest:URL,completion:((Result<URL,Error>)->Void)?=nil) {
        let assembly=doc.assembly==true,keys=showing.map(\.id),ext=doc.nativeExtension
        guard modeling,!busy,!hasCommand,waiting==nil,!keys.isEmpty else{
            let message="请先完成操作并显示需要保存的实体。"
            if let completion{completion(.failure(StatusError(message)))}else{notice(message)}
            return
        }
        busy=true
        show("正在本机写入 ."+ext+" 并检查实体…")
        queue.async{[self] in
            do{
                let request=kernel.request(["action":"export","format":"native","local2025":true,"keys":keys,"assembly":assembly])
                if let message=request["error"] as? String{throw StatusError(message)}
                let url=try MacSolidWorks.save(request,to:dest,assembly:assembly)
                DispatchQueue.main.async {
                    self.busy=false
                    self.show("Mac 已保存 "+url.lastPathComponent+" · 实验版，请复核")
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
