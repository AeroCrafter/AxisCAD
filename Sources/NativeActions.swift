import Cocoa
import SwiftUI

extension NativeDocument {
    static let additional:[String:Tool]=[
        "editExisting":Tool("editExisting","编辑特征","pencil"),
        "nativeProperties":Tool("nativeProperties","属性","list.bullet.rectangle"),
        "nativeTree":Tool("nativeTree","设计树","list.bullet.indent"),
        "nativeDimensions":Tool("nativeDimensions","驱动尺寸","ruler"),
        "nativeRebuild":Tool("nativeRebuild","重建","arrow.triangle.2.circlepath"),
        "nativeShowAll":Tool("nativeShowAll","显示全部","eye")
    ]
    static let featureCommands:Set<String>=["pad","cut","revolve","hole","fillet","chamfer"]
    func supports(_ id:String)->Bool {
        switch id{
        case "move","mate","isolate","nativeShowAll":return kind == .assembly
        case "nativeTree","nativeDimensions","nativeRebuild","editExisting","nativeProperties","smart","sketch","dim","measure","group","save","saveAs","open","fit","iso","normal":return true
        default:return Self.featureCommands.contains(id)
        }
    }
    func ribbonGroups(_ groups:[[[String]]],tab:Int)->[[[String]]] {
        // Reuse CommandManager's sizes, overflow, saved tab order and user
        // commands. Commands for a new B-rep cannot operate on preview triangles.
        var available=groups.map{$0.map{$0.filter(supports)}.filter{!$0.isEmpty}}.filter{!$0.isEmpty}
        let first:[String]
        if tab==3 {first=["nativeTree","editExisting","dim"]}
        else if tab==6 {first=["nativeTree","editExisting"]}
        else if tab==4 {first=["nativeTree","nativeDimensions"]}
        else {first=["nativeTree","editExisting","sketch","dim"]}
        let used=Set(available.flatMap{$0.flatMap{$0}})
        let extra=first.filter{!used.contains($0)}.map{[$0]}
        if !extra.isEmpty{available.insert(extra,at:0)}
        if kind == .assembly && tab != 3{available.append([["mate"],["isolate"]])}
        available.append([["nativeRebuild"],["nativeProperties"]])
        return available
    }
    var barIDs:[String] {
        kind == .assembly ? ["mate","editExisting","dim","move","isolate","measure","nativeTree","nativeRebuild","fit","normal","iso","save"]:
            ["sketch","editExisting","dim","pad","measure","nativeRebuild","nativeTree","nativeProperties","fit","normal","iso","save"]
    }

    func resetPicking(){
        if editor != nil{finishEdit(cancel:true);return}
        owner?.peekPlanes=false
        mouseView?.guides.needsDisplay=true
        if measuring{measuring=false;firstPoint=nil;mouseView?.mark=nil;status="就绪";return}
        mouseView?.select([]);selectedRow=nil;selectedMate=""
        if !hasNativeEdits && treeInputs.isEmpty{isolated=nil;treeInstance=nil}
        status="就绪";problem=""
    }
    func action(_ id:String){
        guard let s=owner,!busy else{return}
        if id=="nativeRebuild"{rebuildChanges();return}
        guard editor==nil else{status="请先确认或取消当前修改。";return}
        problem="";s.treeVisible=true
        switch id {
        case "sketch":editPickedDimension(sketchOnly:true)
        case "smart","dim","editExisting":editPickedDimension()
        case "nativeTree":
            guard treeInputs.isEmpty,!hasNativeEdits else{problem="请先保存或还原修改。";return}
            pane=kind == .assembly ? 0:1;treeInstance=nil;isolated=nil;original=false
        case "nativeProperties":
            guard treeInputs.isEmpty,!hasNativeEdits else{problem="请先保存或还原修改。";return}
            pane=2
        case "nativeDimensions":
            guard treeInputs.isEmpty,!driveEdited,changes.isEmpty else{problem="请先保存或还原修改。";return}
            if let fields=selectedDepth?.fields,!fields.isEmpty {showDimensions("驱动尺寸",fields)}
            else{selectParameter()}
        case "mate","move":
            guard kind == .assembly,treeInputs.isEmpty,changes.isEmpty else{problem="请先保存零件尺寸或属性。";return}
            original=false;isolated=nil;treeInstance=nil;selectedRow=nil
            pane=1;s.tab=3
            if id=="move"{
                if drive != nil{driveOpen=true;showDriveGroup(0)}
                else{selectParameter(selectedMate)}
            }else if !selectedMate.isEmpty{editPickedDimension()}
        case "measure":
            measuring.toggle();firstPoint=nil;mouseView?.mark=nil;original=false
            status=measuring ? "测量 · 请在模型上选择两个点，Esc 退出":"就绪"
        case "isolate":
            guard treeInputs.isEmpty,!hasNativeEdits else{return}
            if isolated != nil{isolated=nil;treeInstance=nil}
            else if mouseSelection.count==1{isolated=mouseSelection.first}
            else{status="请先选择一个零部件。"}
        case "nativeShowAll":resetPicking();showHidden=true
        case "saveAs":save()
        case "open":s.open()
        case "group":save()
        case "save":saveCurrent()
        case "fit":s.goView(5)
        case "iso":s.goView(0)
        case "normal":s.goView(8)
        default:
            if Self.featureCommands.contains(id){
                if kind == .assembly,treeInstance==nil,let i=mouseSelection.first ?? isolated{inspectTree(i)}
                let choices=activeRows.filter{$0.state=="active" && $0.glyph==id}
                if let selectedRow,choices.contains(where:{$0.number==selectedRow.number}){
                    editRecord(selectedRow)
                }else if choices.count==1{editRecord(choices[0])}
                else{status=choices.isEmpty ? "没有对应的原始特征。":"请双击设计树中的目标特征。"}
            }else{status="当前文件不支持直接写入「"+tool(id).title+"」。"}
        }
    }
}

extension Studio {
    var canUndoAction:Bool{
        if let native{return !native.pendingUndo.isEmpty || native.editor != nil}
        return modeling && (sketching ? !sketchUndo.isEmpty:!history.isEmpty)
    }
    var canRedoAction:Bool{
        if let native{return !native.pendingRedo.isEmpty}
        return modeling && (sketching ? !sketchRedo.isEmpty:!future.isEmpty)
    }
    func nativeKeys(_ model:NativeDocument,event:NSEvent,window:NSWindow)->Bool {
        let flags=event.modifierFlags.cadKeys,code=event.keyCode
        let key=event.charactersIgnoringModifiers?.lowercased() ?? ""
        guard !event.isARepeat else{return false}
        if code==49 && (flags.isEmpty || flags == .control || flags == .option) {
            toggleViewSelector(palette:flags.isEmpty);return true
        }
        if flags == .control || flags == [.control,.shift] {
            switch key{
            case "b","q":model.rebuildChanges()
            case "z","y":model.historyStep(key=="y" || flags.contains(.shift))
            case "r":model.mouseView?.needsDisplay=true;window.contentView?.needsDisplay=true
            case "n":chooseDocument()
            case "o":open()
            default:
                if code==116 || code==121{tab=CommandLayout.current.adjacent(to:tab,back:code==116,sketch:false)}
                else{return false}
            }
            return true
        }
        if key=="d" && (flags.isEmpty || flags == .shift) {
            if flags == .shift || UserDefaults.standard.bool(forKey:"AxisDirectD"){model.action("dim")}
            else{pointerBar(views:false)}
            return true
        }
        guard flags.isEmpty else{return false}
        switch code {
        case 53:model.resetPicking()
        case 36,76:if model.editor != nil{model.rebuildChanges()}else{model.action("editExisting")}
        case 96:showFilters.toggle()
        case 97:toggleFilter(.none)
        case 101:treeVisible.toggle()
        case 109:ribbonVisible.toggle()
        case 103:window.toggleFullScreen(nil)
        default:
            switch key {
            case "j" where model.kind == .assembly:model.action("mate")
            case "g" where model.kind == .assembly:model.action("move")
            case "m":model.action("measure")
            case "h":model.action("hole")
            case "q":peekPlanes.toggle();model.mouseView?.guides.needsDisplay=true
            case "r":presentHome(1)
            case "x","v","e":toggleFilter(key=="e" ? .edge:key=="x" ? .face:.vertex)
            default:return false
            }
        }
        return true
    }
}
