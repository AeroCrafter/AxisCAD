import SwiftUI

struct ShellFace:Identifiable,Equatable,Codable {
    var id=UUID()
    var face:Int
    // An opening has no material. A retained face may override the default wall.
    var thickness:Double?
    var dimension:String{"wallThickness."+id.uuidString}
    var link:String{"wall."+id.uuidString}
    var title:String{"面<"+String(face+1)+">"}
    var record:Dict {
        var value:Dict=["id":id.uuidString,"face":face]
        value["thickness"]=thickness
        return value
    }
}
enum ShellGroup {case openings,overrides}
struct ShellEdit {
    var group:ShellGroup = .openings
    var preview=false
    var newThickness=2.0
}

extension Feature {
    var shellOpenings:[ShellFace]{(shellFaces ?? []).filter{$0.thickness==nil}}
    var shellOverrides:[ShellFace]{(shellFaces ?? []).filter{$0.thickness != nil}}
    var shellTints:[String:Int]{
        var colors=[String:Int]()
        for side in shellFaces ?? [] {
            let prefix=side.thickness==nil ? "open.":"wall."
            colors[prefix+side.id.uuidString]=side.face
        }
        return colors
    }
    func checkedShellFaces()throws->[Dict]? {
        guard let items=shellFaces else{return nil}
        guard kind=="shell",items.count<=512,Set(items.map(\.id)).count==items.count,
              Set(items.map(\.face)).count==items.count,items.allSatisfy({(0..<10_000_000).contains($0.face)}) else{
            throw StatusError("抽壳参考面重复或无效。")
        }
        guard let t=p["t"],t>=0.0005,t<1e6,
              items.allSatisfy({$0.thickness.map{$0>=0.0005 && $0<1e6} ?? true}) else{
            throw StatusError("抽壳厚度必须为正数，请检查默认厚度及多厚度设置。")
        }
        return items.map(\.record)
    }
    mutating func startWallEdit(){
        guard kind=="shell",shellFaces==nil else{return}
        shellFaces=[]
        if let face=Int(exactly:p["face"] ?? -1),face>=0 {
            let item=ShellFace(face:face)
            shellFaces=[item]
            if let mark=shapeLinks?["face"]{shapeLinks?[item.link]=mark}
        }
        p["face"]=nil;shapeLinks?["face"]=nil
    }
    mutating func removeShellFace(_ item:ShellFace){
        shellFaces?.removeAll{$0.id==item.id}
        shapeLinks?[item.link]=nil
    }
    mutating func toggleWall(_ index:Int,thickness:Double?)throws{
        guard index>=0,kind=="shell" else{throw StatusError("请选择实体面。")}
        startWallEdit()
        if let old=shellFaces?.first(where:{$0.face==index}){
            guard (old.thickness==nil)==(thickness==nil) else{
                throw StatusError("同一个面不能同时移除和加厚。请先在原列表中移除。")
            }
            removeShellFace(old)
        }else{
            guard (shellFaces?.count ?? 0)<512 else{throw StatusError("单个抽壳最多可引用 512 个面。")}
            if let t=thickness,!(t>=0.0005 && t<1e6){throw StatusError("请输入有效的壁厚。")}
            shellFaces?.append(ShellFace(face:index,thickness:thickness))
        }
    }
}

extension Studio{
    var sourceWallMode:Bool{draft?.kind=="shell" && !shellEdit.preview}
    func prepareShell(_ op:inout Feature)throws{
        let picks=([focus,second].compactMap{$0}+morePicks).filter{$0.face>=0}
        guard picks.allSatisfy({$0.id==op.target}) else{throw StatusError("一次抽壳只能选择同一实体上的面。")}
        op.name=nextName("抽壳");op.p["t"]=1;op.p["face"]=nil
        op.shellFaces=[];shellEdit=ShellEdit()
        for hit in picks where op.shellFaces?.contains(where:{$0.face==hit.face}) != true{
            try op.toggleWall(hit.face,thickness:nil)
        }
        shellEdit.preview = !picks.isEmpty
    }
    func chooseWallGroup(_ group:ShellGroup){
        guard !busy,draft?.kind=="shell" else{return}
        shellEdit.group=group
        previewWall(false)
        show(group == .openings ? "选择要移除的面，再次点选可撤销。":"选择保留的面，为每个面单独设置壁厚。")
    }
    func previewWall(_ enabled:Bool){
        guard !busy,draft?.kind=="shell" else{return}
        shellEdit.preview=enabled
        previewMesh=nil;refreshPreview()
        if enabled{show("抽壳预览 · 单击面列表返回选面。")}
    }
    func changeShellTarget(_ id:String) {
        guard editing==nil,var op=draft,op.kind=="shell",id != op.target,
              showing.contains(where:{$0.id==id}) else{return}
        op.target=id;op.shellFaces=[];op.shapeLinks=nil
        shellEdit=ShellEdit();previewMesh=nil;draft=op
        show("已切换抽壳实体，请重新选面。")
    }
    func pickShell(_ hit:Pick?){
        guard var op=draft,op.kind=="shell" else{return}
        guard sourceWallMode else{chooseWallGroup(shellEdit.group);return}
        guard let hit,hit.face>=0,hit.id==op.target else{
            show("请在抽壳目标实体上选择面。");return
        }
        do {
            let t=shellEdit.group == .overrides ? shellEdit.newThickness:nil
            try op.toggleWall(hit.face,thickness:t)
            draft=op
            show("抽壳 · "+String(op.shellOpenings.count)+" 个移除面，"+String(op.shellOverrides.count)+" 个多厚度面")
        }catch{notice(error.localizedDescription)}
    }
}

// Keep selection and preview separate: the preview already has holes and new
// internal faces, so its triangle indices cannot identify the original faces.
struct ShellPanel:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    func field(_ key:String,default value:Double)->Binding<Double>{
        Binding(get:{f.p[key] ?? value},set:{f.p[key]=$0})
    }
    func thickness(_ side:ShellFace)->Binding<Double>{
        Binding(get:{f.shellFaces?.first{$0.id==side.id}?.thickness ?? side.thickness ?? 1},set:{v in
            if let index=f.shellFaces?.firstIndex(where:{$0.id==side.id}){f.shellFaces?[index].thickness=v}
        })
    }
    func selected(_ group:ShellGroup,_ faces:[ShellFace])->some View{
        let active=s.sourceWallMode && s.shellEdit.group==group
        let opened=group == .openings
        let accent=Color(nsColor:blendTint(opened ? "open.":"wall."))
        return VStack(alignment:.leading,spacing:3){
            HStack{
                Button(opened ? "要移除的面":"多厚度面"){s.chooseWallGroup(group)}
                    .buttonStyle(.plain).foregroundStyle(active ? accent:Color.primary)
                Spacer()
                if !faces.isEmpty{
                    Button("清空"){
                        var next=f
                        for side in faces{next.removeShellFace(side)}
                        f=next
                    }.controlSize(.small)
                }
            }
            VStack(alignment:.leading,spacing:2){
                Button{s.chooseWallGroup(group)} label:{
                    HStack{
                        Image(systemName:"cube.transparent")
                        Text(faces.isEmpty ? "选择面" : "选择面  ("+String(faces.count)+")")
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                ForEach(faces){side in
                    HStack(spacing:4){
                        Text(side.title).lineLimit(1)
                        Spacer()
                        if side.thickness != nil{
                            Scalar(title:"",value:thickness(side),small:true)
                                .equationStatus(s.doc,f.id,side.dimension).frame(width:91)
                        }
                        Button{f.removeShellFace(side)}label:{Image(systemName:"xmark").font(.system(size:10))}
                            .buttonStyle(.plain).help("从列表移除").frame(width:16)
                    }.frame(minHeight:23)
                }
            }.padding(6).frame(maxWidth:.infinity,minHeight:39,alignment:.topLeading)
                .background(active ? accent.opacity(0.17):Color.white)
                .overlay(Rectangle().stroke(active ? accent:lineColor,lineWidth:active ? 1.5:1))
        }
    }
    var body:some View{
        if s.showing.count>1 && s.editing==nil{
            Caption("实体")
            Picker("抽壳对象",selection:Binding(get:{f.target},set:{s.changeShellTarget($0)})){
                ForEach(s.showing){body in Text(body.name).tag(body.id)}
            }.labelsHidden()
        }
        Caption("参数")
        Scalar(title:"厚度",value:field("t",default:1)).equationStatus(s.doc,f.id,"t")
        selected(.openings,f.shellOpenings)
        if f.shellOpenings.isEmpty{Text("未移除面，生成封闭内腔。").font(.caption).foregroundStyle(infoGray)}
        Toggle("向外抽壳",isOn:Binding(get:{f.p["outward"]==1},set:{f.p["outward"]=$0 ? 1:0}))
        Toggle("显示预览",isOn:Binding(get:{s.shellEdit.preview},set:{s.previewWall($0)}))
        Caption("多厚度设置")
        Scalar(title:"厚度",value:$s.shellEdit.newThickness)
        selected(.overrides,f.shellOverrides)
        if let error=s.edgeError{Text(error).font(.caption).foregroundStyle(.red)}
        else{Text("选择面后可在列表中逐项修改厚度。").font(.caption).foregroundStyle(infoGray)}
    }
}

extension Project{
    static func shellCase()->Project{
        let body=Feature("pad","外壳毛坯",["w":80,"h":40,"depth":12],"","plate")
        var shell=Feature("shell","抽壳1",["t":2],"plate","shell")
        shell.shellFaces=[ShellFace(face:5),ShellFace(face:1,thickness:4),ShellFace(face:4,thickness:3)]
        return Project(features:[body,shell],revision:23,assembly:false)
    }
}
