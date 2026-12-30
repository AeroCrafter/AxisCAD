#if AXIS_TEST
import AppKit

// Verify the actual open, draft, rebuild and save commands on fresh copies.
func nativeReplayWindow(_ book:DocumentBook,_ dir:URL,_ input:URL,capture:@escaping (Studio,URL,String)->Void){
    var jobs=[()->Void]()
    for (i,row) in [("15mm攻丝角码","C81D2",3.6),("前装甲板垫块22mm","fillet",1.8)].enumerated(){
        let (name,key,goal)=row
        let source=input.appendingPathComponent(name+".SLDPRT")
        let hash=try! NativeRequest.hash(source)
        let local=dir.appendingPathComponent(source.lastPathComponent)
        try! FileManager.default.copyItem(at:source,to:local)
        jobs.append{book.open([local])}
        jobs.append{
            let s=book.current
            precondition(s.native==nil && s.nativeFileURL==local && s.parts.count==1 && !s.unsaved)
            guard let origin=s.nativeReplay,let field=origin.plan.fields.first(where:{$0.key==key}),
                  let f=s.doc.features.first(where:{$0.id=="sw."+field.feature}) else{fatalError("missing native source")}
            capture(s,dir,"\(i)-opened")
            if f.kind=="sketch"{
                let feature=s.doc.features.first{$0.sketchID==f.id}!
                s.editSketch(feature)
            }else{s.edit(f)}
        }
        jobs.append{
            let s=book.current
            guard let field=s.nativeReplay?.plan.fields.first(where:{$0.key==key}) else{fatalError("lost source")}
            if s.sketching{s.changeNativeDimension(field,to:goal)}
            else{precondition(s.draft?.kind=="fillet");s.draft?.p["r"]=goal}
        }
        jobs.append{capture(book.current,dir,"\(i)-edited");book.current.apply()}
        jobs.append{
            let s=book.current
            precondition(!s.hasCommand && s.unsaved && s.nativeReplay != nil,s.problem)
            s.save()
        }
        jobs.append{
            let s=book.current
            precondition(!s.unsaved && s.problem.isEmpty && (try! NativeRequest.hash(local)) != hash,s.problem)
            precondition((try! NativeRequest.hash(source))==hash)
            book.close(s)
        }
        jobs.append{book.open([local])}
        jobs.append{
            let s=book.current
            guard let field=s.nativeReplay?.plan.fields.first(where:{$0.key==key}) else{fatalError("lost native dimension")}
            precondition(abs(field.mm-goal)<1e-6 && s.parts.count==1 && s.problem.isEmpty)
            print("PASS same-window native edit",name,key,field.mm)
        }
    }
    func step(){
        if !book.tabs.contains(where:{$0.working}){
            let s=book.current
            print("REPLAY",jobs.count,s.tabTitle,s.status,s.problem,s.native?.problem ?? "")
            fflush(stdout)
            if jobs.isEmpty{exit(0)}
            jobs.removeFirst()()
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.38){step()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+110){fatalError("Native part timeout")}
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6){step()}
}
#endif
