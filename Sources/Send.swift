import Cocoa
import SwiftUI
import CryptoKit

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
    func publish(_ counts:[Int])throws{
        guard !counts.isEmpty,counts.allSatisfy({$0>0}),assembly || counts.count==1,
              try Self.endpoint(job.deletingLastPathComponent())==host else{throw StatusError("写入端已离线或实体计数不符")}
        var list="\(host.marker) \(host.session) "+(assembly ? "ASSEMBLY":"PART")+"\n"
        for (i,n) in counts.enumerated(){
            let key=String(format:"P%05d",i+1)
            let hash=try Self.hash(job.appendingPathComponent(key+".STEP"))
            list+="\(key)\t\(n)\t\(hash)\n"
        }
        try list.write(to:job.appendingPathComponent("ready.txt"),atomically:true,encoding:.ascii)
    }
    func read(_ count:Int)throws->URL?{
        let failed=job.appendingPathComponent("failed.txt")
        if let why=try? String(contentsOf:failed,encoding:.utf8){throw StatusError("写入端报告错误 · "+why)}
        guard let text=try? String(contentsOf:job.appendingPathComponent("complete.txt"),encoding:.utf8) else{return nil}
        let lines=text.split(separator:"\n").map(String.init)
        guard lines.count==1+count+(assembly ? 1:0),lines[0]==host.header else{throw StatusError("原生回执数量或版本错误。")}
        let f=job.appendingPathComponent(host.folder)
        guard (try f.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else{throw StatusError("原生输出目录无效。")}
        for i in 1..<lines.count{
            let name=i>count ? "Axis_Set.SLDASM":String(format:"P%05d.SLDPRT",i)
            let item=f.appendingPathComponent(name)
            guard (try item.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true,
                  try name+"\t"+Self.hash(item)==lines[i] else{throw StatusError("Windows 回读文件与本地副本不符。")}
        }
        return f
    }
}

extension Studio {
    func native(_ assembly:Bool){
        guard !busy,!showing.isEmpty else{return}
        let picker=NSOpenPanel()
        picker.canChooseDirectories=true;picker.canChooseFiles=false
        picker.prompt="选择我的写入端"
        picker.message="选择你自己的 SOLIDWORKS 2024 或 2025 写入端已打开的专用共享目录。将写入可见实体。"
        guard picker.runModal() == .OK,let root=picker.url else{return}
        do{
            let req=try NativeRequest(root,assembly:assembly)
            run(["action":"export","format":"native","keys":showing.map{$0.id},"file":req.job.path,"assembly":assembly],"校验几何并准备写入…"){[self] r in
                guard let counts=r["counts"] as? [Int] else{notice("生成实体清单失败");return}
                let id=UUID();waiting=id;show("正在等待 Windows 写入端回读 · 可继续建模")
                queue.async{
                    do{try req.publish(counts)
                        DispatchQueue.main.async{self.watch(req,id,counts.count,0)}
                    }catch{DispatchQueue.main.async{self.waiting=nil;self.notice(error.localizedDescription)}}
                }
            }
        }catch{notice(error.localizedDescription)}
    }
    func watch(_ req:NativeRequest,_ id:UUID,_ count:Int,_ attempts:Int){
        guard waiting==id else{return}
        if attempts>900{waiting=nil;notice("未收到回读结果，不能确认原生件。检查私有目录内的回执。");return}
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+2){
            do{
                let f=try req.read(count)
                DispatchQueue.main.async{
                    guard self.waiting==id else{return}
                    if let f{
                        self.waiting=nil;self.show("Windows 写入端已回读 · 文件摘要一致")
                        NSWorkspace.shared.open(f)
                    }else{self.watch(req,id,count,attempts+1)}
                }
            }catch{DispatchQueue.main.async{self.waiting=nil;self.notice(error.localizedDescription)}}
        }
    }
}
struct SendPanel:View{
    @ObservedObject var s:Studio
    func card(_ symbol:String,_ title:String,_ subtitle:String,_ action:@escaping()->Void)->some View{
        Button(action:action){
            HStack(spacing:14){
                Image(systemName:symbol).font(.title2).foregroundStyle(teal).frame(width:30)
                VStack(alignment:.leading,spacing:4){Text(title).font(.headline);Text(subtitle).font(.callout).foregroundStyle(infoGray)}
                Spacer();Image(systemName:"chevron.right").foregroundStyle(infoGray)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(13).background(.white,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain)
    }
    func deliver(_ k:String){
        s.panel=""
        DispatchQueue.main.asyncAfter(deadline:.now()+0.28){s.export(k)}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{Text("导出到 SOLIDWORKS 2025 / 2024").font(.title2.bold());Spacer();Button("关闭"){s.panel=""}.keyboardShortcut(.cancelAction)}
            Text("可见几何体 \(s.showing.count) 个 · 保留 .axis 以编辑参数").foregroundStyle(infoGray)
            Caption("本机导出")
            card("cube","单个零件 · STEP","将可见实体合为一个产品"){deliver("step")}
            card("square.stack.3d.up","单文件装配 · STEP","保留名称、颜色和位置"){deliver("assembly")}
            Divider().padding(.vertical,2)
            Caption("原生文件 · 需 Windows 写入端")
            Text("需授权的 SOLIDWORKS 2025 或 2024 和专用共享目录。导出为导入实体或固定装配，发送装配时请附上引用件。").font(.callout).foregroundStyle(infoGray).fixedSize(horizontal:false,vertical:true)
            HStack{
                Button("连接并写入 SLDPRT"){deliver("nativePart")}
                Button("连接并写入 SLDASM"){deliver("nativeAssembly")}
            }.disabled(s.waiting != nil)
            if s.waiting != nil{Text("等待写入结果…").foregroundStyle(teal)}
        }.frame(width:525).padding(22).background(paper)
    }
}
