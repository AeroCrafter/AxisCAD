import Cocoa
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

// Sender-controlled handoff. Explicit private folder selection, atomic publication, no network client.
struct NativeRequest {
    struct Host:Equatable {
        let marker:String,revision:String,session:String
        var folder:String {marker=="AXIS25" ? "Native2025":"Native2024"}
        var header:String {"\(marker) \(revision) \(session)"}
    }
    let host:Host, job:URL, assembly:Bool
    static func endpoint(_ root:URL) throws ->Host{
        let live=root.appendingPathComponent("AxisHost.txt")
        guard let meta=try? live.resourceValues(forKeys:[.contentModificationDateKey,.isSymbolicLinkKey]),
              meta.isSymbolicLink != true, let date=meta.contentModificationDate,abs(date.timeIntervalSinceNow)<25,
              let line=try? String(contentsOf:live,encoding:.utf8),
              line.range(of:#"^(AXIS24 32|AXIS25 33)(\.[0-9]+){1,3} [a-f0-9]{32}\z"#,options:.regularExpression) != nil
        else{throw StatusError("未检测到在线的 2024 或 2025 写入端。可选本机 STEP。")}
        let fields=line.split(separator:" ").map(String.init)
        return Host(marker:fields[0],revision:fields[1],session:fields[2])
    }
    init(_ root:URL,assembly:Bool)throws{
        self.host=try Self.endpoint(root);self.assembly=assembly
        self.job=root.appendingPathComponent("AX-"+UUID().uuidString.replacingOccurrences(of:"-",with:""))
        try FileManager.default.createDirectory(at:job,withIntermediateDirectories:false)
    }
    static func hash(_ f:URL)throws->String{
        let data=try Data(contentsOf:f,options:.mappedIfSafe)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    static func manifest(in folder: URL, assembly: Bool, counts: [Int], prefix: String) throws -> String {
        guard (1...5000).contains(counts.count),counts.allSatisfy({ (1...15000).contains($0) }),
              assembly || counts.count == 1 else { throw StatusError("原生导出实体计数无效。") }
        var list = prefix + (assembly ? " ASSEMBLY\n" : " PART\n")
        for (i,n) in counts.enumerated() {
            let key = String(format:"P%05d",i+1)
            let file = folder.appendingPathComponent(key+".STEP")
            let attrs = try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, let size=attrs.fileSize,
                  (1..<(512*1024*1024)).contains(size) else { throw StatusError("无法提交空文件或超过 512 MB 的零件。") }
            list += "\(key)\t\(n)\t\(try hash(file))\n"
        }
        return list
    }
    func publish(_ counts:[Int])throws{
        let list = try Self.manifest(in:job,assembly:assembly,counts:counts,prefix:host.marker+" "+host.session)
        guard try Self.endpoint(job.deletingLastPathComponent()) == host else { throw StatusError("写入端已更换，请重新连接。") }
        try list.write(to:job.appendingPathComponent("ready.txt"),atomically:true,encoding:.ascii)
    }
    static func makeOffline(in job: URL, destination: URL, assembly: Bool, counts: [Int]) throws {
        let manifest = try manifest(in:job,assembly:assembly,counts:counts,prefix:"AXIS-OFFLINE 1")
        try manifest.write(to:job.appendingPathComponent("AxisConvert.txt"),atomically:true,encoding:.ascii)
        let how = """
        This folder contains STEP input for a pending SOLIDWORKS conversion.
        On Windows, close all documents in licensed SOLIDWORKS 2024/2025.
        Drag this entire trusted folder onto AxisSW24Host.exe (0.7 or later) and confirm.
        Collect the Native2024 or Native2025 folder after successful verification.
        Keep all assembly components together.
        https://github.com/AeroCrafter/AxisCAD/tree/main/Bridge
        """
        try how.write(to:job.appendingPathComponent("README.txt"),atomically:true,encoding:.utf8)
        try FileManager.default.moveItem(at:job,to:destination)
    }
    // Only publish the precise files named in a matching, complete receipt.
    // Stage copies beside the destination, so a failure cannot leave a half assembly.
    func read(_ count:Int, deliverTo destination:URL? = nil)throws->URL?{
        let fm = FileManager.default
        let failed=job.appendingPathComponent("failed.txt")
        if let why=try? String(contentsOf:failed,encoding:.utf8){throw StatusError("写入端报告错误 · "+why)}
        guard let text=try? String(contentsOf:job.appendingPathComponent("complete.txt"),encoding:.utf8) else{return nil}
        let lines=text.split(separator:"\n").map(String.init)
        guard count>0, assembly || count==1,lines.count==1+count+(assembly ? 1:0),lines[0]==host.header else{throw StatusError("原生回执数量或版本错误。")}
        let f=job.appendingPathComponent(host.folder)
        for directory in [job,f] {
            let attrs = try directory.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
            guard attrs.isSymbolicLink != true,attrs.isDirectory == true else { throw StatusError("原生输出目录无效。") }
        }
        let stage = destination?.deletingLastPathComponent().appendingPathComponent(".Axis-"+UUID().uuidString,isDirectory:true)
        if let stage { try fm.createDirectory(at:stage,withIntermediateDirectories:false) }
        defer { if let stage { try? fm.removeItem(at:stage) } }
        for i in 1..<lines.count{
            let name=i>count ? "Axis_Set.SLDASM":String(format:"P%05d.SLDPRT",i)
            let item=f.appendingPathComponent(name)
            let attrs=try item.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard attrs.isSymbolicLink != true,attrs.isRegularFile == true,(attrs.fileSize ?? 0)>1024 else {
                throw StatusError("原生文件缺失或过小。")
            }
            var checked=item
            if let stage {
                checked=stage.appendingPathComponent(name)
                try fm.copyItem(at:item,to:checked)
            }
            guard try name+"\t"+Self.hash(checked)==lines[i] else { throw StatusError("Windows 回读文件与本地副本不符。") }
        }
        guard let destination,let stage else { return f }
        if assembly {
            let main = destination.pathExtension.lowercased()=="sldasm" ? destination.lastPathComponent : destination.lastPathComponent + ".SLDASM"
            if main != "Axis_Set.SLDASM" {
                try fm.moveItem(at:stage.appendingPathComponent("Axis_Set.SLDASM"),to:stage.appendingPathComponent(main))
            }
            try fm.moveItem(at:stage,to:destination)
            return destination.appendingPathComponent(main)
        }
        guard destination.pathExtension.lowercased()=="sldprt" else { throw StatusError("零件必须使用 .SLDPRT 扩展名。") }
        try fm.moveItem(at:stage.appendingPathComponent("P00001.SLDPRT"),to:destination)
        return destination
    }
}

extension Project {
    var nativeExtension: String { assembly == true ? "SLDASM" : "SLDPRT" }
}

extension Studio {
    var writerConnected:Bool {
        guard let writer else{return false}
        return (try? NativeRequest.endpoint(writer.root)) == writer.host
    }
    func saveSolidWorks(asCopy:Bool) {
        guard waiting==nil else {saveProblem("正在等待上一次 SOLIDWORKS 写入，请稍后再试。");return}
        if !writerConnected { writer=nil }
        if MacSolidWorks.available(forAssembly:doc.assembly == true) && (doc.assembly==true || showing.count==1) && parts.count==showing.count {
            chooseLocal2025(asCopy:asCopy)
        } else {
            panel="send"
        }
    }

    func exportSolidWorks(offline: Bool) {
        let assembly=doc.assembly==true
        let items=showing
        guard !busy,!items.isEmpty,!hasCommand,waiting==nil else{return}
        guard offline || writerConnected else{writer=nil;notice("写入端已断开，请重新连接。");return}
        let picker=NSSavePanel()
        picker.canCreateDirectories=true
        picker.prompt=offline ? "准备转换包":"保存"
        picker.nameFieldStringValue=basename+(offline ? " - SOLIDWORKS":assembly ? "" : ".SLDPRT")
        if !offline && !assembly,let type=UTType(filenameExtension:"SLDPRT"){picker.allowedContentTypes=[type]}
        picker.message=offline ? "新建待转换文件夹。在 Windows 将整个文件夹拖到 AxisSW24Host.exe。"
            : assembly ? "新建装配文件夹，内含同名 .SLDASM 和全部引用的 .SLDPRT。":"保存 SOLIDWORKS 零件 (.SLDPRT)"
        guard picker.runModal() == .OK,let dest=picker.url else{return}
        writeNative(to:dest,offline:offline)
    }
    func writeNative(to dest:URL,offline:Bool,completion:((Result<URL,Error>)->Void)?=nil){
        let fm=FileManager.default,assembly=doc.assembly==true,items=showing
        do{
            guard !fm.fileExists(atPath:dest.path) else{throw StatusError("请使用新名称。现有文件和文件夹均已保留。")}
            if !offline && !assembly && dest.pathExtension.lowercased() != "sldprt"{throw StatusError("请选择 .SLDPRT 文件名。")}
            var req:NativeRequest?
            let work:URL
            if offline {
                work=dest.deletingLastPathComponent().appendingPathComponent(".Axis-"+UUID().uuidString)
                try fm.createDirectory(at:work,withIntermediateDirectories:false)
            } else {
                guard let writer,writerConnected else{throw StatusError("写入端已断开，请重新连接。")}
                let request=try NativeRequest(writer.root,assembly:assembly)
                guard request.host==writer.host else{throw StatusError("写入端会话已改变，请重新连接。")}
                req=request;work=request.job
            }
            let job=req
            let request:Dict=["action":"export","format":"native","keys":items.map(\.id),"file":work.path,"assembly":assembly]
            busy=true;show("正在核对 \(items.count) 个可见对象的实体与尺寸…")
            queue.async { [self] in
                do {
                    let result=kernel.request(request)
                    if let err=result["error"] as? String {throw StatusError(err)}
                    guard let counts=result["counts"] as? [Int], counts.count==(assembly ? items.count:1) else {
                        throw StatusError("导出清单不完整。")
                    }
                    if let job {
                        try job.publish(counts)
                        DispatchQueue.main.async {
                            let id=UUID();self.waiting=id;self.busy=false
                            self.show("等待 SOLIDWORKS 保存并回读 · 可继续建模")
                            self.watch(job,id,counts.count,0,dest,completion)
                        }
                    } else {
                        try NativeRequest.makeOffline(in:work,destination:dest,assembly:assembly,counts:counts)
                        DispatchQueue.main.async {
                            self.busy=false;self.show("转换包已准备好 · 在 Windows 拖到 AxisSW24Host.exe 完成写入")
                            if let completion{completion(.success(dest))}else{NSWorkspace.shared.activateFileViewerSelecting([dest])}
                        }
                    }
                } catch {
                    if offline {try? fm.removeItem(at:work)}
                    DispatchQueue.main.async{self.busy=false;self.notice(error.localizedDescription);completion?(.failure(error))}
                }
            }
        }catch{notice(error.localizedDescription);completion?(.failure(error))}
    }
    func watch(_ req:NativeRequest,_ id:UUID,_ count:Int,_ attempts:Int,_ dest:URL,_ completion:((Result<URL,Error>)->Void)?=nil){
        guard waiting==id else{return}
        if attempts>900{waiting=nil;notice("未收到回读结果。请检查共享目录中的 "+req.job.lastPathComponent);completion?(.failure(StatusError(problem)));return}
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+2){
            do {
                let file=try req.read(count,deliverTo:dest)
                DispatchQueue.main.async{
                    guard self.waiting==id else{return}
                    if let file {
                        self.waiting=nil;self.show("已写入并校验 "+file.lastPathComponent)
                        if let completion{completion(.success(file))}else{NSWorkspace.shared.activateFileViewerSelecting([file])}
                    } else {self.watch(req,id,count,attempts+1,dest,completion)}
                }
            } catch {
                DispatchQueue.main.async{
                    self.waiting=nil;self.notice(error.localizedDescription+" · 检查 "+req.job.lastPathComponent);completion?(.failure(error))
                }
            }
        }
    }
}

struct SendPanel:View {
    @ObservedObject var s:Studio
    @State private var error=""
    @State private var localReady=MacSolidWorks.available
    @State private var profiles2024=MacSolidWorks.profiles2024
    private func importSamples2024() {
        let picker=NSOpenPanel()
        picker.canChooseDirectories=true
        picker.canChooseFiles=true
        picker.message="选择 2024 的 samples/tutorial 文件夹，或单独选择 testpart100.sldprt、part1.sldprt、shaft washer.sldprt。"
        picker.prompt="使用本机样件"
        picker.allowedContentTypes=[UTType(filenameExtension:"sldprt") ?? .data]
        guard picker.runModal() == .OK,let file=picker.url else{return}
        do {
            try MacSolidWorks.run(["install-2024",file.path])
            profiles2024=MacSolidWorks.profiles2024
            error=""
        } catch { self.error=error.localizedDescription }
    }
    private func importSamples() {
        let picker=NSOpenPanel()
        picker.canChooseDirectories=true;picker.canChooseFiles=false
        picker.message="选择 SOLIDWORKS 2025 SP5 的 samples/tutorial 文件夹。导入通过校验的基础样件和可选的通孔、重合配合样件。"
        picker.prompt="使用本机样件"
        guard picker.runModal() == .OK,let folder=picker.url else{return}
        do {
            try MacSolidWorks.run(["install",folder.path])
            localReady=MacSolidWorks.available;error=""
        } catch { self.error=error.localizedDescription }
    }
    private func closeAndRun(_ action:@escaping ()->Void){
        s.afterSheet=action
        s.panel=""
    }
    private func connect() {
        let picker=NSOpenPanel()
        picker.canChooseDirectories=true;picker.canChooseFiles=false
        picker.prompt="连接"
        picker.message="选择你自己的 AxisSW24Host 正在使用的专用共享目录。"
        guard picker.runModal() == .OK,let root=picker.url else{return}
        do{
            s.writer=(root,try NativeRequest.endpoint(root));error=""
        }catch{self.error=error.localizedDescription}
    }
    var body:some View{
        let assembly=s.doc.assembly==true
        VStack(alignment:.leading,spacing:15){
            HStack(spacing:12){
                Image(systemName:assembly ? "square.stack.3d.up":"cube").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:4){
                    Text("SOLIDWORKS "+s.documentKind.rawValue+"  ·  ."+s.doc.nativeExtension).font(.title2.bold())
                    Text(assembly ? "装配体和 \(s.showing.count) 个引用零件，保存在同一文件夹。" : "将 \(s.showing.count) 个可见对象写入一个零件。").foregroundStyle(.secondary)
                }
            }
            if s.parts.count != s.showing.count {
                Label("隐藏和隔离之外的 \(s.parts.count-s.showing.count) 个对象不会导出。",systemImage:"eye.slash").foregroundStyle(.orange)
            }
            Divider()
            Label("在这台 Mac 上保存",systemImage:"desktopcomputer").font(.headline)
            Text(assembly ? "按可见组件生成装配和引用零件。完整导出可内嵌设计历史和配合，由 AxisCAD 恢复。":"支持单壳实体。基本拉伸保留简单特征，其余形状写为导入实体。无法精确写入的曲面可在保存时选择分面。")
                .fixedSize(horizontal:false,vertical:true)
            if !assembly {
                if !profiles2024.isEmpty {
                    Label("2024 · " + MacSolidWorks.profileLabel(profiles2024) + "拉伸",systemImage:"checkmark.circle")
                }
                if profiles2024.count < MacSolidWorks.templates2024.count {
                    Button("选择本机 2024 教程样件…"){importSamples2024()}
                }
            }
            if !localReady {
                Button("选择本机 2025 SP5 教程样件…"){importSamples()}
            }
            if !assembly && s.showing.count > 1 {
                Text("当前显示的对象数量超出本机支持范围。可隔离要导出的对象。").foregroundStyle(.orange)
            }
            Text("内嵌的 AxisCAD 设计记录仅供本应用恢复。请在对应版本的 SOLIDWORKS 中复核。")
                .font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("其他导出方式") {
                VStack(alignment:.leading,spacing:10) {
                    Text("复杂模型可用 STEP，或连接已授权的 Windows SOLIDWORKS 2024 / 2025。")
                        .fixedSize(horizontal:false,vertical:true)
                    HStack{
                        Button("导出 STEP…"){closeAndRun{s.export(assembly ? "assembly":"step")}}
                        Button("准备转换包…"){closeAndRun{s.exportSolidWorks(offline:true)}}
                        if s.writer != nil {
                            Button("远程保存…"){closeAndRun{s.exportSolidWorks(offline:false)}}
                            Button("断开"){s.writer=nil}
                        }else{
                            Button("连接写入端…"){connect()}
                            Link("设置说明",destination:URL(string:"https://github.com/AeroCrafter/AxisCAD/tree/main/Bridge")!)
                        }
                    }
                }.padding(.top,8)
            }
            if !error.isEmpty{Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            Divider()
            HStack {
                Spacer()
                Button("取消"){s.panel=""}.keyboardShortcut(.cancelAction)
                Button("本机保存 ."+s.doc.nativeExtension+"…"){closeAndRun{s.chooseLocal2025()}}
                    .keyboardShortcut(.defaultAction)
                    .disabled((!localReady && (assembly || profiles2024.isEmpty)) || (!assembly && s.showing.count > 1))
            }
        }.frame(width:536).padding(22).background(Color(nsColor:.windowBackgroundColor))
    }
}
