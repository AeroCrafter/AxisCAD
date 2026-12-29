#if AXIS_TEST
import AppKit

func saveDialogSmoke(_ book:DocumentBook,folder:String) {
    let dir=URL(fileURLWithPath:folder,isDirectory:true)
    let name="测试板 V1.2"
    let file=dir.appendingPathComponent(name+".SLDPRT")
    let model=Project(features:[Feature("pad","拉伸",["w":80,"h":40,"depth":8],"","base")])
    let original=book.current
    var step=0
    func tick(){
        let s=book.current
        if !s.working && !(step==6 && s.savePanel != nil) {
            print("SAVE",step,s.status,s.problem);fflush(stdout)
            switch step {
            case 0:
                book.newModel(false)
            case 1:
                s.name=name
                s.rebuild(model,fit:true)
            case 2:
                precondition(s===original && s.parts.count==1 && s.dirty)
                s.save(asCopy:true)
            case 3:
                guard let p=s.savePanel else{fatalError("missing save sheet")}
                print("PANEL",p.nameFieldStringValue,p.allowedContentTypes,p.isVisible,p.sheetParent != nil)
                fflush(stdout)
                precondition(p.isVisible && p.nameFieldStringValue==file.lastPathComponent)
                let stack=p.accessoryView as! NSStackView
                let row=stack.arrangedSubviews[0] as! NSStackView
                let popup=row.arrangedSubviews[1] as! NSPopUpButton
                precondition(popup.title.contains("SLDPRT"))
                for (i,ext) in [(1,"axis"),(2,"step"),(0,"SLDPRT")] {
                    popup.selectItem(at:i)
                    popup.sendAction(popup.action,to:popup.target)
                    precondition(p.nameFieldStringValue==name+"."+ext,p.nameFieldStringValue)
                }
                p.cancel(nil)
            case 4:
                precondition(s.savePanel==nil && s.dirty && !FileManager.default.fileExists(atPath:file.path))
                s.auditDestination=file
                s.trigger("group")
            case 5:
                guard let p=s.savePanel else{fatalError("missing ribbon sheet")}
                print("SAVE TO",p.url?.path ?? "nil",p.directoryURL?.path ?? "nil");fflush(stdout)
                precondition(p.url?.standardizedFileURL==file.standardizedFileURL)
                print("请在系统保存窗中点“保存”，以检查实际写入和重新导入。");fflush(stdout)
            case 6:
                s.auditDestination=nil
                precondition(!s.dirty && FileManager.default.fileExists(atPath:file.path),s.problem)
                s.open(file)
            case 7:
                guard let native=s.native,let display=native.display else{fatalError(s.native?.problem ?? s.problem)}
                precondition(native.source==file && display.file.visible==1 && display.file.faces>0)
                print("OPENED",display.file.faces,"faces")
                book.restoreDesign(native)
            case 8:
                precondition(s !== original && s.doc.features==original.doc.features && s.parts.count==1)
                book.newModel(true)
            case 9:
                s.save()
                precondition(s.problem.contains("没有实体") && s.savePanel==nil)
                guard let alert=s.ownerWindow?.attachedSheet else{fatalError("missing empty-model alert")}
                s.ownerWindow?.endSheet(alert,returnCode:.alertSecondButtonReturn)
            case 10:
                s.open(file,append:true)
            case 11:
                precondition(s.parts.count==1 && s.doc.assembly==true,s.problem)
                let mass=s.kernel.request(["action":"mass","keys":s.parts.map(\.id)])
                precondition(abs((mass["volume"] as? Double ?? 0)-25600)<0.001)
                s.save()
            case 12:
                guard let p=s.savePanel else{fatalError("missing assembly panel")}
                precondition(p.nameFieldLabel=="新文件夹")
                p.cancel(nil)
            default:
                print("SAVE DIALOG PASS");fflush(stdout);exit(0)
            }
            step+=1
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65){tick()}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+120){fatalError("Save test timeout")}
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6){tick()}
}
#endif
