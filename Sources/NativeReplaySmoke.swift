#if AXIS_TEST
import AppKit

func nativeReplayBatch(_ dir:URL, _ fixtures:URL){
    if let base=ProcessInfo.processInfo.environment["AXIS_REPLAY_SOURCE"] {
        nativeReplayOriginals(dir,URL(fileURLWithPath:base))
        return
    }
    var verified=0
    let files=try! FileManager.default.contentsOfDirectory(at:fixtures,includingPropertiesForKeys:nil)
        .filter{$0.pathExtension=="json"}.sorted{$0.path<$1.path}
    for file in files{
        autoreleasepool{
            do{
                let plan=try JSONDecoder().decode(NativeReplay.self,from:Data(contentsOf:file))
                let proof=file.deletingPathExtension().appendingPathExtension("brep")
                var doc=try plan.verifiedProject(proof:proof,in:dir)
                let k=AxisKernel()
                let result=k.request(try doc.buildRequest(in:dir))
                if let problem=result["error"] as? String{throw SWFailure(problem)}
                _=doc.acceptLinks(result)
                let metrics=try NativeReplay.verify(&doc,proof:proof,in:dir)
                verified+=1
                print("PASS",file.deletingPathExtension().lastPathComponent,doc.features.count,metrics["volume"]!,doc.features.reduce(0){$0+($1.kind=="sketch" ? $1.net?.links.count ?? 0:0)})
            }catch{print("FAILED",file.deletingPathExtension().lastPathComponent,error.localizedDescription)}
            fflush(stdout)
        }
    }
    print("VERIFIED",verified,"/",files.count)
    exit(verified>0 ? 0:1)
}
private func nativeReplayOriginals(_ dir:URL,_ base:URL){
    let scenarios:[(String,[(String,Double)])]=[
        ("15mm攻丝角码",[("C81D2",3.6),("C96D1",3.4)]),
        ("前装甲板垫块22mm",[("fillet",1.8)]),
        ("F695法兰轴承 5-13-4",[("C89D1",5.2)]),
        ("小铝条M3-22",[("C80D3",3.4)]),
        ("pitch短杆下",[("C71D8",5.05)])
    ]
    var passed=0
    for (name,bindings) in scenarios{
        do{
            let source=base.appendingPathComponent(name+".SLDPRT")
            let target=dir.appendingPathComponent(name+"-AxisCAD.SLDPRT")
            let hash=try NativeRequest.hash(source)
            guard let read=try NativeOpening.read(source,in:dir),let plan=read.input.replay else{
                throw SWFailure("没有得到原始操作")
            }
            var doc=read.project
            let kernel=AxisKernel()
            let built=kernel.request(try doc.buildRequest(in:dir))
            if let issue=built["error"] as? String{throw SWFailure(issue)}
            _=doc.acceptLinks(built)
            let replay=NativeReplaySource(url:source,sha:hash,plan:plan,baseline:doc)
            for (key,value) in bindings{
                guard let f=plan.fields.first(where:{$0.key==key}),
                      let step=plan.steps.first(where:{$0.number==f.feature}),
                      let i=doc.features.firstIndex(where:{$0.id==step.id}) else{throw SWFailure("尺寸引用错误")}
                if var g=doc.features[i].net,step.kind=="sketch" {
                    guard let r=step.links?.first(where:{$0.name==f.name}),let l=r.link(in:g) else{
                        throw SWFailure("缺少尺寸关系")
                    }
                    _=try g.constrain(l.kind,l.picks,goal:value/(r.kind=="diameter" ? 2:1))
                    doc.features[i].net=g
                }else{
                    doc.features[i].p["r"]=value
                }
            }
            let result=kernel.request(try doc.buildRequest(in:dir))
            if let issue=result["error"] as? String{throw SWFailure(issue)}
            _=doc.acceptLinks(result)
            let delta=try replay.changes(doc)
            print("EDIT",name,delta)
            guard bindings.allSatisfy({key,value in abs((delta[key] ?? -1)-value)<1e-6}) else{
                throw SWFailure("提交的尺寸值与输入不同")
            }
            let written=try replay.write(doc,to:target,in:dir)
            guard try NativeRequest.hash(source)==hash,written.sha != hash,
                  let verified=try NativeOpening.read(target,in:dir),verified.input.replay?.identities==plan.identities
            else{throw SWFailure("原始特征发生改变")}
            print("SAVED",name,verified.project.features.count)
            passed+=1
        }catch{print("FAILED",name,error.localizedDescription)}
        fflush(stdout)
    }
    print("FINISHED",passed)
    exit(passed==scenarios.count ? 0:1)
}
#endif
