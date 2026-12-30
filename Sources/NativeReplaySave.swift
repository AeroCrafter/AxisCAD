import AppKit

/// The verified source supplies both the edit bindings and the unmodified
/// binary records. Never replace an imported part with a generic B-rep.
struct NativeReplaySource {
    let url:URL
    let sha:String
    let plan:NativeReplay
    let baseline:Project

    func changes(_ project:Project)throws->[String:Double] {
        let unsupported=SWFailure("这些更改超出了原始尺寸的写回范围。原件已保留，可另存为 AxisCAD 工程。")
        guard project.features.count==baseline.features.count else{throw unsupported}
        var unchanged=project
        unchanged.features=baseline.features
        guard unchanged==baseline else{throw unsupported}
        var result=[String:Double]()
        let steps=Dictionary(uniqueKeysWithValues:plan.steps.map{($0.number,$0)})
        for field in plan.fields {
            guard let step=steps[field.feature],
                  let current=project.features.first(where:{$0.id==step.id}) else{continue}
            var value:Double?
            if let graph=current.net,current.kind=="sketch",let source=baseline.features.first(where:{$0.id==step.id})?.net,
               let rule=step.links?.first(where:{$0.name==field.name}),let link=rule.link(in:source),
               let measured=try? graph.link(link.kind,link.picks) {
                value=abs(measured.value)*(rule.kind=="diameter" ? 2:1)
            }else if field.name=="D1" {
                switch current.kind{
                case "fillet","chamfer":value=current.p["r"]
                case "pad","cut":value=current.p["depth"].map{abs($0)}
                default:break
                }
            }
            if let value,abs(value-field.mm)>1e-7{result[field.key]=value}
        }
        guard !result.isEmpty || project==baseline else{throw unsupported}
        return result
    }

    // Compare the actual pre- and post-write histories, not just the final
    // result. A change to a construction line or relation must not disappear.
    func equivalent(_ project:Project,to read:Project)->Bool{
        guard project.features.count==read.features.count else{return false}
        func near(_ a:Double,_ b:Double)->Bool{abs(a-b)<1e-6}
        for (i,pair) in zip(project.features,read.features).enumerated(){
            let (f,g)=pair
            let original=baseline.features[i]
            guard f.id==g.id,f.kind==g.kind,f.name==g.name,f.target==g.target,
                  f.sketchID==g.sketchID,f.basis.count==g.basis.count,zip(f.basis,g.basis).allSatisfy(near),
                  f.p.keys==g.p.keys,f.p.allSatisfy({k,v in g.p[k].map{near(v,$0)}==true}) else{return false}
            if let a=f.net,let b=g.net {
                guard a.edges==b.edges,a.nodes.count==b.nodes.count,
                      zip(a.nodes,b.nodes).allSatisfy({($0-$1).mag<1e-6}),
                      a.links.count==b.links.count,zip(a.links,b.links).allSatisfy({a,b in
                    a.kind==b.kind && a.picks==b.picks && near(a.value,b.value) && a.lock==b.lock
                }),a.pointRules==b.pointRules else{return false}
            }else if f.net != nil || g.net != nil{return false}
            var normalized=f
            normalized.p=original.p
            normalized.net=original.net
            normalized.shapeLinks=original.shapeLinks
            guard normalized==original else{return false}
        }
        return true
    }

    func write(_ project:Project,to target:URL,in folder:URL)throws->Self{
        let fm=FileManager.default
        let replace=target.standardizedFileURL==url.standardizedFileURL
        guard target.pathExtension.lowercased()=="sldprt",
              (replace ? NativeSaveTarget.canUpdate(url) : !fm.fileExists(atPath:target.path)),
              try NativeRequest.hash(url)==sha else{
            throw SWFailure("源文件已改变、只读或目标已存在，请重新打开或另存到新位置。")
        }
        let edits=try changes(project)
        let staging=target.deletingLastPathComponent().appendingPathComponent(".Axis-"+UUID().uuidString)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{try? fm.removeItem(at:staging)}
        let staged=staging.appendingPathComponent(target.lastPathComponent)
        if edits.isEmpty{
            try fm.copyItem(at:url,to:staged)
        }else{
            let job:Dict=["part":url.path,"sourceSHA":sha,"partSHA":sha,"fields":edits]
            try NativeSWEngine.run(["features",url.path,staged.path],request:try JSONSerialization.data(withJSONObject:job))
        }
        guard let saved=try NativeOpening.read(staged,in:folder),
              let next=saved.input.replay,plan.configuration==next.configuration,plan.identities==next.identities,
              edits.allSatisfy({key,value in next.fields.contains{$0.key==key && abs($0.mm-value)<1e-6}}),
              equivalent(project,to:saved.project),try NativeRequest.hash(staged)==saved.input.sha else{
            throw SWFailure("回读的原始草图、特征或尺寸不一致。原文件未更改。")
        }
        guard try NativeRequest.hash(url)==sha else{throw SWFailure("源文件已在其他窗口更改。")}
        if replace{
            guard NativeSaveTarget.canUpdate(url) else{throw SWFailure("原件已只读。")}
            _=try fm.replaceItemAt(target,withItemAt:staged)
        }else{
            try fm.moveItem(at:staged,to:target)
        }
        return Self(url:target,sha:saved.input.sha,plan:next,baseline:project)
    }
}

extension Studio {
    func saveReplay(_ source:NativeReplaySource,project:Project,copy:Bool){
        if copy{
            let label=NSTextField(labelWithString:"保留原始草图、特征编号和源文件版本")
            let dialog=ModelSaveDialog(assembly:false,name:name+"-副本.SLDPRT",options:NSStackView(views:[label]))
            dialog.panel.directoryURL=source.url.deletingLastPathComponent()
            dialog.present(in:self){[weak self] file in
                guard file.standardizedFileURL != source.url.standardizedFileURL else{
                    self?.saveProblem("副本需要新的文件名。");return
                }
                self?.writeReplay(source,project:project,to:file)
            }
        }else{writeReplay(source,project:project,to:source.url)}
    }

    func writeReplay(_ source:NativeReplaySource,project:Project,to file:URL){
        let folder=temp
        busy=true
        show("正在核对原件中的尺寸、草图和重建实体…")
        queue.async{[weak self] in
            let result=Result{try source.write(project,to:file,in:folder)}
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.busy=false
                do{
                    let saved=try result.get()
                    self.noteSaved(project,file:file)
                    self.openedFrom=file
                    self.nativeReplay=saved
                    self.show("已保存并核对原始特征 · "+file.lastPathComponent)
                }catch{self.saveProblem(error.localizedDescription,offerProject:true)}
            }
        }
    }
}
