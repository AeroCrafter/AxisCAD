import AppKit
import Combine

extension Project {
    // GUI Save Copy and Agent export must preserve exactly the same history.
    func archiveData()throws -> Data {
        var out=self
        out.revision=fileRevision
        var active=Set(features.map(\.asset))
        for config in (configurations ?? [:]).values{active.formUnion(config.features.map(\.asset))}
        out.assets=assets.filter{active.contains($0.key)}
        return try JSONEncoder().encode(out)
    }
}

struct AgentStep:Identifiable {
    let id:Int, source:String
    let time=Date()
    var title:String, detail=""
    var featureID:String?
    var finished=false
    var error:String?
}

// State belongs to a Studio, never to a file on disk. Only the main thread
// touches the document, the timeline and the listener's lifetime.
final class AgentSession:ObservableObject {
    @Published private(set) var listener:AgentListener?
    @Published private(set) var steps=[AgentStep]()
    @Published private(set) var issue=""
    private(set) var revision=UUID().uuidString
    private var rebuilding=false
    private var undoCount=0,redoCount=0

    func enable(_ on:Bool,in studio:Studio) {
        issue=""
        if !on{listener=nil;return}
        guard studio.modeling,listener==nil else{return}
        do{listener=try AgentListener(studio)}
        catch{issue=error.localizedDescription}
    }

    func reset(){
        listener=nil;steps=[];issue=""
        undoCount=0;redoCount=0
    }

    func documentChanged(){
        revision=UUID().uuidString
        // A user's edit or manual undo ends the Agent's undo range.
        if !rebuilding{undoCount=0;redoCount=0}
    }

    // Exercise the very same validation, history and rebuild path as a client.
    // Never schedule across a pause, a document switch or an intervening edit.
    func example(in s:Studio) {
        guard s.modeling,s.doc.assembly != true,s.doc.features.isEmpty,let session=listener?.id else{return}
        let steps:[(String,Dict)]=[
            ("sketch",["profile":"rectangle","width":80,"height":50]),
            ("extrude",["depth":8]),("fillet",["radius":5]),
            ("hole",["diameter":5,"x":-30,"y":-15]),
            ("hole",["diameter":5,"x":30,"y":-15]),
            ("hole",["diameter":5,"x":30,"y":15]),
            ("hole",["diameter":5,"x":-30,"y":15]),
            ("sketch",["profile":"circle","diameter":24,"z":8]),
            ("extrude",["depth":6,"operation":"join"]),
            ("hole",["diameter":12])
        ]
        func apply(_ index:Int,_ expected:String){
            guard index<steps.count,listener?.id==session,revision==expected else{return}
            var args=steps[index].1
            args["revision"]=expected
            execute(["tool":steps[index].0,"arguments":args],in:s,example:true){result in
                guard let revision=result["revision"] as? String,index+1<steps.count else{return}
                DispatchQueue.main.asyncAfter(deadline:.now()+0.65){apply(index+1,revision)}
            }
        }
        apply(0,revision)
    }

    func execute(_ request:Dict,in s:Studio,example:Bool=false,reply:@escaping(Dict)->Void) {
        guard listener != nil,let name=request["tool"] as? String,
              let tool=AgentTool.all.first(where:{$0.name==name}),
              let args=request["arguments"] as? Dict else{reply(["error":"无效的建模指令"]);return}
        let id=(steps.first?.id ?? 0)+1
        let source=example ? "示例":request["source"] as? String=="MCP" ? "MCP":"CLI"
        steps.insert(AgentStep(id:id,source:source,title:tool.title),at:0)
        if steps.count>200{steps.removeLast()}
        func finish(_ result:Dict){
            if let index=self.steps.firstIndex(where:{$0.id==id}){
                self.steps[index].error=result["error"] as? String
                self.steps[index].finished=true
            }
            reply(result)
        }
        func fail(_ message:String){finish(["error":message])}
        func success(_ extra:Dict=[:]){
            var result=extra
            result["revision"]=self.revision
            result["step"]=id
            finish(result)
        }

        do{
            guard s.modeling,!s.busy,!rebuilding,s.waiting==nil,!s.hasCommand,
                  !s.pickingMate,!s.pickingPair,s.welcomePage==nil,s.panel.isEmpty,
                  s.ownerWindow?.attachedSheet==nil,NSApp.modalWindow==nil else{
                throw StatusError("当前文档正在编辑、计算或显示对话框，请完成后重试。")
            }
            try tool.validate(args)
            if let expected=args["revision"] as? String,expected != revision{
                throw StatusError("模型已改变，请重新 inspect 并核对特征后再操作。")
            }
            switch name {
            case "inspect":
                steps[0].detail="\(s.doc.features.count) 个特征 · \(s.parts.count) 个实体"
                success(s.agentSnapshot(full:true))
            case "measure":
                var keys=s.showing.map(\.id)
                if let target=args["target"] as? String{keys=[try s.agentBody(target)]}
                guard !keys.isEmpty else{throw StatusError("没有可见的实体。")}
                s.run(["action":"mass","keys":keys],"计算实体体积…",failure:fail){result in
                    if let volume=result["volume"] as? Double,let i=self.steps.firstIndex(where:{$0.id==id}){
                        self.steps[i].detail=fmt(volume)+" mm³"
                    }
                    s.show("Agent · 测量完成")
                    success(result)
                }
            case "export":
                try exportCopy(args,in:s,success:success,failure:fail)
            default:
                let next:Project, mode:Int
                var feature:Feature?
                if name=="undo" || name=="redo"{
                    let forward=name=="redo"
                    guard (forward ? redoCount:undoCount)>0,let prior=forward ? s.future.last:s.history.last else{
                        throw StatusError("没有可\(forward ? "重做":"撤销")的连续 Agent 操作。")
                    }
                    next=prior;mode=forward ? 2:1
                    steps[0].detail="\(next.features.count) 个特征"
                }else{
                    let change=try s.agentChange(name,args)
                    feature=change.feature;next=change.project;mode=0
                    steps[0].featureID=change.feature.id
                    steps[0].title=name=="edit" ? "修改 · "+change.feature.name:change.feature.name
                    steps[0].detail=change.detail
                }
                let title=steps[0].title
                rebuilding=true
                s.rebuild(next,mode:mode,fit:false,failure:{message in
                    self.rebuilding=false
                    fail(message)
                },success:{
                    self.rebuilding=false
                    if mode==0{self.undoCount=min(self.undoCount+1,s.history.count);self.redoCount=0}
                    if mode==1{self.undoCount-=1;self.redoCount+=1}
                    if mode==2{self.undoCount+=1;self.redoCount-=1}
                    s.selectedFeature=feature?.id
                    s.orient(5)
                    s.show("Agent · "+title)
                    var result=s.agentSnapshot()
                    result["feature"]=feature?.id
                    success(result)
                })
            }
        }catch{fail(error.localizedDescription)}
    }

    static var exportDirectory:URL {
        #if AXIS_TEST
        if let folder=ProcessInfo.processInfo.environment["AXIS_AGENT_TEST"] {
            return URL(fileURLWithPath:folder).appendingPathComponent("exports")
        }
        #endif
        return FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0].appendingPathComponent("AxisCAD")
    }

    private func exportCopy(_ args:Dict,in s:Studio,success:@escaping(Dict)->Void,failure:@escaping(String)->Void)throws{
        let format=(args["format"] as? String) ?? s.doc.nativeExtension.lowercased()
        guard let name=args["name"] as? String,
              !name.hasPrefix("."),name.utf8.count<=180,name==name.trimmingCharacters(in:.whitespaces),
              name.rangeOfCharacter(from:CharacterSet(charactersIn:"/:\\"))==nil else{
            throw StatusError("只允许文件名，不可传入目录。")
        }
        let fm=FileManager.default
        let folder=Self.exportDirectory
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        guard try folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{
            throw StatusError("导出目录不允许使用符号链接。")
        }
        let file=folder.appendingPathComponent(name+(format=="package" ? " - SOLIDWORKS":"."+format))
        steps[0].detail=file.lastPathComponent
        guard !fm.fileExists(atPath:file.path) else{throw StatusError("已存在同名文件，请更换名称。")}
        func deliver(_ data:Data)throws{
            try data.write(to:file,options:.withoutOverwriting)
            s.show("Agent · 已导出 "+file.lastPathComponent)
            success(["path":file.path,"bytes":data.count])
        }
        if format=="axis"{try deliver(s.doc.archiveData());return}
        let keys=s.showing.map(\.id)
        guard !keys.isEmpty else{throw StatusError("没有可导出的可见实体。")}
        if ["sldprt","sldasm","package"].contains(format){
            let ext=s.doc.nativeExtension
            let offline=format=="package"
            guard offline || format==ext.lowercased() else{throw StatusError("当前文档的默认格式是 ."+ext)}
            let destination=offline ? file:folder.appendingPathComponent(ext=="SLDASM" ? name:name+"."+ext)
            guard !fm.fileExists(atPath:destination.path) else{throw StatusError("已存在同名文件，请更换名称。")}
            steps[0].detail=offline ? file.lastPathComponent:name+"."+ext
            let finished: (Result<URL,Error>)->Void = { result in
                switch result {
                case .success(let url):success(["path":url.path,"format":format,"conversionPending":offline])
                case .failure(let error):failure(error.localizedDescription)
                }
            }
            if offline { s.writeNative(to:destination,offline:true,completion:finished) }
            else { s.writeLocal2025(to:destination,faceted:args["curves"] as? String == "facet",includeHistory:args["history"] as? String != "omit",completion:finished) }
            return
        }
        let temp=s.temp.appendingPathComponent(UUID().uuidString+"."+format)
        let request:Dict=["action":"export","keys":keys,"format":format,"name":s.basename,"file":temp.path]
        s.run(request,"正在导出副本…",failure:{message in
            try? fm.removeItem(at:temp);failure(message)
        }){_ in
            defer{try? fm.removeItem(at:temp)}
            do{try deliver(Data(contentsOf:temp))}catch{failure(error.localizedDescription)}
        }
    }
}
