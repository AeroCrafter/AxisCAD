import AppKit
import SwiftUI

struct OriginalValues:Equatable {
    let fields,parameters:[String:String]
    let angle:Double
    let component:Int?
}

struct OriginalEdit:Identifiable {
    struct Value:Identifiable {
        let id,name,label:String
        let initial:Double
    }
    enum Mode {case dimension,profile,slide,drive}
    let id=UUID()
    let title:String
    let mode:Mode
    let values:[Value]
    let before:OriginalValues
    let hint:String
}

extension NativeDocument {
    var editingValues:OriginalValues {
        OriginalValues(fields:treeInputs,parameters:parameterInputs,angle:drivePreview.degrees,component:treeInstance)
    }
    var activeRows:[SWFeatureRecord] {
        guard let file=display?.file else{return []}
        if kind == .part{return file.history ?? []}
        guard let i=treeInstance,file.items.indices.contains(i),let key=file.items[i].component else{return []}
        return file.catalog?[key] ?? []
    }
    func selectRecord(_ row:SWFeatureRecord) {
        selectedRow=row
        selectedMate=""
        problem=""
        status=row.name
    }

    func showEditor(_ title:String,_ mode:OriginalEdit.Mode,_ values:[OriginalEdit.Value],hint:String="") {
        guard !busy,let first=values.first,changes.isEmpty else{return}
        if measuring{measuring=false;firstPoint=nil;mouseView?.mark=nil}
        if mode == .dimension && hasNativeEdits || mode != .dimension && !treeInputs.isEmpty ||
           mode == .drive && !parameterInputs.isEmpty || mode != .drive && driveEdited {
            problem="请先保存或还原当前修改。";return
        }
        owner?.treeVisible=true
        original=false
        problem=""
        status=title+" · "+first.label
        editor=OriginalEdit(title:title,mode:mode,values:values,before:editingValues,hint:hint)
    }

    func editRecord(_ row:SWFeatureRecord) {
        guard !busy,editor==nil else{return}
        selectRecord(row)
        guard row.state=="active" else{problem="该特征已压缩或未激活。";return}
        let matching=(selectedDepth?.fields ?? []).filter{ field in
            guard field.configuration==nil || field.configuration==row.config else{return false}
            return field.feature==row.number || field.linked?.contains(where:{$0.feature==row.number})==true
        }
        if !matching.isEmpty{
            showDimensions(row.name,matching)
        }else if row.type=="moProfileFeature_c" {
            resolveParameter(name:row.name,number:row.number)
        }else{
            problem=row.name+" 的原始尺寸暂不能安全重建。"
        }
    }
    func showDimensions(_ title:String,_ fields:[NativeDepth.Field]){
        let values=fields.map{OriginalEdit.Value(id:$0.key,name:$0.name,label:$0.title,initial:$0.mm)}
        showEditor(title,.dimension,values,hint:kind == .assembly ? "更新所有引用此零件的实例并重新求解配合。":"")
    }
    func editMate(_ name:String,type:String,ownerName:String?=nil) {
        guard !busy,editor==nil else{return}
        selectedRow=nil;selectedMate=name
        if type=="gear", let drive,drive.gears[name] != nil || drive.owner==ownerName {
            drivePreview.pause()
            showEditor(name,.drive,[.init(id:"angle",name:"",label:"主动轮转角",initial:drivePreview.degrees)],hint:drive.driver)
            return
        }
        guard ownerName==nil || ownerName==source.lastPathComponent else{
            problem="此配合属于子装配，请打开所属装配编辑。";return
        }
        guard ["coincident","concentric"].contains(type) else{
            problem="当前无法校验「"+name+"」的配合修改。";return
        }
        resolveParameter(name:name,number:nil)
    }
    func resolveParameter(name:String,number:String?) {
        guard !busy,changes.isEmpty,treeInputs.isEmpty,!driveEdited else{problem="请先保存或还原当前修改。";return}
        parameterSelection=name
        if parameters != nil{openParameter(name:name,number:number);return}
        scanParameters{[weak self] in self?.openParameter(name:name,number:number)}
    }
    private func openParameter(name:String,number:String?){
        guard let parameters else{return}
        if let number {
            let matches=parameters.profiles.filter{profile in
                profile.number==number && profile.sketch==name && (kind == .part || profile.path==treePart?.path)
            }
            if matches.count==1,let profile=matches.first {
                let values=profile.fields.map{OriginalEdit.Value(id:profile.key($0),name:$0.name,label:$0.role,initial:$0.mm)}
                showEditor(name,.profile,values,hint:profile.title)
                return
            }
        }else{
            let matches=parameters.slides.filter{$0.name==name || $0.guide==name}
            if matches.count==1,let slide=matches.first {
                let value=OriginalEdit.Value(id:slide.key,name:"",label:"轴向间隙",initial:slide.gap)
                showEditor(name,.slide,[value],hint:slide.moving+"\n保持同心。正值释放重合并移动，输入 0 恢复重合。")
                return
            }
        }
        problem="未找到可唯一写回的「"+name+"」尺寸。"
    }

    func editPickedDimension(sketchOnly:Bool=false){
        guard !busy,editor==nil else{return}
        if kind == .assembly,selectedMate.isEmpty,treeInstance==nil,let index=mouseSelection.first ?? isolated {
            inspectTree(index)
            guard treeInstance==index else{return}
        }
        if !selectedMate.isEmpty && !sketchOnly {
            let name=selectedMate
            if let item=display?.file.mateRows?.first(where:{$0.count>=4 && $0[1]==name && $0[0]==source.lastPathComponent}) {
                editMate(name,type:item[2],ownerName:item[0]);return
            }
            if let item=display?.file.records?.first(where:{$0.count>1 && $0[0]==name}) {
                editMate(name,type:item[1]);return
            }
        }
        if let row=selectedRow,!sketchOnly || row.type=="moProfileFeature_c" {editRecord(row);return}
        if !sketchOnly,let fields=selectedDepth?.fields,!fields.isEmpty{
            showDimensions(treePart?.deletingPathExtension().lastPathComponent ?? "尺寸",fields);return
        }
        let sketches=activeRows.filter{$0.type=="moProfileFeature_c" && $0.state=="active"}
        if sketches.count==1,let sketch=sketches.first {editRecord(sketch);return}
        owner?.treeVisible=true
        pane=kind == .assembly ? 0:1
        status=kind == .assembly && treeInstance==nil ? "请双击零部件，再选择草图或特征。":"请双击设计树中的草图或特征。"
    }

    func input(_ field:OriginalEdit.Value,edit:OriginalEdit)->String {
        let fallback=String(format:"%.10g",field.initial)
        switch edit.mode {
        case .dimension:return treeInputs[field.id] ?? fallback
        case .profile,.slide:return parameterInputs[field.id] ?? fallback
        case .drive:return angleInput ?? fallback
        }
    }
    func setInput(_ field:OriginalEdit.Value,_ text:String,edit:OriginalEdit) {
        guard !busy,editor?.id==edit.id else{return}
        problem="";previewDisplay=nil
        switch edit.mode {
        case .dimension:treeInputs[field.id]=NativeParameters.number(text)==field.initial ? nil:text
        case .profile,.slide:setParameter(field.id,text,original:field.initial)
        case .drive:
            angleInput=text
            if let angle=NativeParameters.number(text),abs(angle)<=3600{drivePreview.set(angle,model:self)}
        }
    }

    @discardableResult func finishEdit(cancel:Bool=false)->Bool {
        guard let edit=editor else{return true}
        if cancel {
            restoreInputs(edit.before)
            problem="";status="已取消修改"
        }else{
            for field in edit.values {
                guard let number=NativeParameters.number(input(field,edit:edit)) else{problem="请输入有效数值。";return false}
                let valid:Bool
                switch edit.mode{
                case .drive:valid=abs(number)<=3600
                case .slide:valid=(0...1000).contains(number)
                case .profile:valid=(0.01...500).contains(number)
                case .dimension:valid=number>0
                }
                guard valid else{problem=field.label+" 超出有效范围。";return false}
            }
            if edit.before != editingValues {
                pendingUndo.append(edit.before)
                if pendingUndo.count>40{pendingUndo.removeFirst()}
                pendingRedo=[]
            }
            problem=""
            status=owner?.unsaved==true ? "尺寸已确认 · ⌘B 重建，⌘S 保存":"就绪"
        }
        editor=nil;angleInput=nil
        owner?.ownerWindow?.makeFirstResponder(mouseView)
        return true
    }
    func restoreInputs(_ value:OriginalValues) {
        previewDisplay=nil
        if value.component != treeInstance{selectedRow=nil;selectedMate="";isolated=value.component}
        resetParameters()
        drivePreview.clear(self)
        treeInputs=value.fields
        treeInstance=value.component
        if let component=treeInstance{pane=0;isolated=component}
        for (key,text) in value.parameters {
            if let slide=parameters?.slides.first(where:{$0.key==key}) {
                setParameter(key,text,original:slide.gap)
            }else{parameterInputs[key]=text}
        }
        if value.angle != 0 {drivePreview.set(value.angle,model:self)}
    }
    func historyStep(_ forward:Bool) {
        guard !busy else{return}
        if editor != nil {finishEdit(cancel:true);return}
        let current=editingValues
        if forward,let value=pendingRedo.popLast(){pendingUndo.append(current);restoreInputs(value)}
        else if !forward,let value=pendingUndo.popLast(){pendingRedo.append(current);restoreInputs(value)}
        else{return}
        status=forward ? "已重做":"已撤销"
    }
    func clearEditingState(){
        editor=nil;selectedRow=nil;selectedMate="";angleInput=nil
        firstPoint=nil;measuring=false;mouseView?.mark=nil
        previewDisplay=nil;pendingUndo=[];pendingRedo=[]
    }
}

struct NativePropertyManager:View {
    @ObservedObject var model:NativeDocument
    let edit:OriginalEdit
    @FocusState private var focus:String?
    private var unit:String{edit.mode == .drive ? "°":"mm"}
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:6){
                DeskGlyph(edit.mode == .slide || edit.mode == .drive ? "mate":edit.mode == .profile ? "sketch":"smart","ruler",17)
                Text(edit.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
            }.padding(.horizontal,10).frame(height:29).background(barColor)
            HStack(spacing:9){
                Button{model.rebuildChanges()}label:{DeskGlyph("accept","checkmark",18)}
                    .help("确定并重建  Enter").accessibilityLabel("确定并重建")
                Button{model.finishEdit(cancel:true)}label:{DeskGlyph("cancel","xmark",18)}
                    .help("取消  Esc").accessibilityLabel("取消修改")
                Spacer()
                Button("保存"){model.saveCurrent()}.help("保存  ⌘S")
            }.buttonStyle(.plain).padding(.horizontal,10).frame(height:32)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:11){
                    if !edit.hint.isEmpty{
                        Text(edit.hint).foregroundStyle(infoGray).fixedSize(horizontal:false,vertical:true)
                    }
                    ForEach(edit.values){field in
                        HStack(spacing:5){
                            Text(field.name.isEmpty ? field.label:field.name+"   "+field.label)
                                .lineLimit(2).help(field.label)
                            Spacer(minLength:3)
                            TextField("",text:Binding(get:{model.input(field,edit:edit)},set:{model.setInput(field,$0,edit:edit)}))
                                .focused($focus,equals:field.id).multilineTextAlignment(.trailing)
                                .monospacedDigit().textFieldStyle(.roundedBorder).frame(width:88)
                                .accessibilityLabel(edit.title+" "+field.name+" "+field.label)
                                .onSubmit{model.rebuildChanges()}.onExitCommand{model.finishEdit(cancel:true)}
                            Text(unit).foregroundStyle(infoGray)
                        }
                    }
                    if !model.problem.isEmpty{Text(model.problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
                }.padding(12)
            }
        }.font(.system(size:12.5)).disabled(model.busy)
            .onAppear{focus=edit.values.first?.id}
    }
}

extension SWFeatureRecord {
    var glyph:String {
        switch type {
        case "moProfileFeature_c":return "sketch"
        case "moExtrusion_c":return "pad"
        default:
            if type.contains("Plane"){return "plane"}
            if type.contains("Origin"){return "origin"}
            if type.contains("Cut"){return "cut"}
            if type.contains("Fillet"){return "fillet"}
            if type.contains("Revol"){return "revolve"}
            if type.contains("Chamfer"){return "chamfer"}
            if type.contains("Hole"){return "hole"}
            return "body"
        }
    }
}
extension NativeDocument {
    func currentLabel(_ row:SWFeatureRecord,_ dim:SWFeatureRecord.Dimension)->String {
        guard let profile=parameters?.profiles.first(where:{
            $0.number==row.number && $0.sketch==row.name && $0.path==treePart?.path
        }),let field=profile.fields.first(where:{$0.name==dim.name}),
           let value=parameterInputs[profile.key(field)] else{return dim.label}
        return dim.name+"   "+value+" mm *"
    }
}

/// The first click selects immediately. Use AppKit's own double-click
/// interval, even when a first click updates the SwiftUI row highlight.
struct NativeRowClick:NSViewRepresentable {
    let key:String
    let select,edit:()->Void
    final class Target:NSView {
        var action:((Int)->Void)?
        override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
        override func hitTest(_ point:NSPoint)->NSView?{
            if let e=NSApp.currentEvent,e.type == .rightMouseDown || e.type == .leftMouseDown && e.modifierFlags.contains(.control){return nil}
            return super.hitTest(point)
        }
        override func mouseDown(with event:NSEvent){
            window?.makeFirstResponder(nil)
            action?(event.clickCount)
        }
        override func mouseUp(with event:NSEvent){}
    }
    func makeNSView(context:Context)->Target{Target()}
    func updateNSView(_ view:Target,context:Context){
        view.identifier=NSUserInterfaceItemIdentifier("row."+key)
        view.action={count in if count==2{edit()}else{select()}}
    }
}
