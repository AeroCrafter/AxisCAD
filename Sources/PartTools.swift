import AppKit
import SwiftUI
import SceneKit
import simd

// Tab numbers 0–6 are persisted by the original CommandManager.
let partPages=[0,6,1,2,7,8,9,4,10,11,12]
let sketchActions=SketchTransform.allCases.map{Tool($0.rawValue,$0.title,$0.icon)}+[
    Tool("rapidSketch","快速草图","bolt.square"),
    Tool("instant2D","Instant2D","ruler"),
    Tool("shadedSketch","上色草图轮廓","square.fill"),
    Tool("surfaceSketchOffset","曲面上偏移","square.on.square.dashed"),
    Tool("sketchText","文字","textformat"),
    Tool("sketchPoint","点","smallcircle.filled.circle")]
let extraPartTools:[[Tool]]=[
    [Tool("member","结构构件","rectangle.split.3x1"),Tool("endCap","顶端盖","square.3.layers.3d.top.filled"),
     Tool("rib","筋","triangle"),Tool("weldSymbol","焊接符号","angle"),Tool("trimMember","剪裁/延伸","scissors"),
     Tool("cutList","切割清单","list.bullet.rectangle"),Tool("material","材质","cube.transparent"),Tool("split","分割","square.split.2x1")],
    [Tool("meshLines","显示网格","square.grid.3x3"),Tool("meshReport","网格信息","ruler"),
     Tool("meshSlice","剖面视图","square.split.2x1"),Tool("scale","缩放比例","arrow.up.left.and.arrow.down.right"),
     Tool("split","分割","square.split.2x1"),Tool("stl","STL","triangle"),Tool("mass","质量属性","scalemass")],
    [Tool("note3D","注释","text.bubble"),Tool("balloon","零件序号","circle"),Tool("datumTag","基准特征符号","flag"),
     Tool("finishTag","表面粗糙度","checkmark"),Tool("weldSymbol","焊接符号","angle"),Tool("boxDims","包围框尺寸","ruler"),
     Tool("noteList","注解管理器","list.bullet.rectangle"),Tool("toggleNotes","显示注解","eye"),Tool("drawing","工程图","doc.text")],
    [Tool("boxDims","包围框尺寸","ruler"),Tool("dimX","宽度尺寸","arrow.left.and.right"),
     Tool("dimY","深度尺寸","arrow.up.and.down"),Tool("dimZ","高度尺寸","arrow.up.and.down"),
     Tool("diameter3D","直径尺寸","diametersign"),Tool("edgeDim","边线长度","ruler"),Tool("measure","测量","ruler"),
     Tool("noteList","注解管理器","list.bullet.rectangle")],
    [Tool("localExtensions","插件","puzzlepiece.extension"),Tool("flow","二维流场","wind"),
     Tool("flow3","三维流场","cube.transparent"),Tool("agentTools","Agent","terminal"),
     Tool("nativeSetup","写入设置","slider.horizontal.3")],
    [Tool("capture3D","捕获 3D 视图","camera"),Tool("savedViews","3D 视图","square.stack.3d.up"),
     Tool("toggleNotes","显示注解","eye"),Tool("noteList","注解管理器","list.bullet.rectangle"),
     Tool("viewPDF","发布到 PDF","doc.richtext"),Tool("step","STEP","cube"),Tool("drawing","工程图","doc.text")]
]

struct PartAnnotation:Codable,Equatable,Identifiable {
    var id=UUID()
    var body:String
    var kind:String
    var text:String
    var relative:[Double]
    var hidden=false
    var axis:Int?{["dimX","dimY","dimZ"].firstIndex(of:kind)}
    func label(in p:Piece)->String{
        guard let a=axis else{return text}
        return fmt(p.hi[a]-p.lo[a])
    }
    func anchor(in p:Piece)->SIMD3<Double>{
        var point=SIMD3<Double>.zero
        for i in 0..<3{point[i]=p.lo[i]+(p.hi[i]-p.lo[i])*(relative.indices.contains(i) ? relative[i]:0.5)}
        return point
    }
}
struct CapturedView:Codable,Equatable,Identifiable{
    var id=UUID()
    var name:String
    var eye,lift,roll,distance,zoom:Double
    var focus:[Double]
    var notes:Bool
    var edges:Bool
    var wire:Bool
    var hidden:Set<String>
    var configuration:String
    var valid:Bool{
        focus.count==3 && (focus+[eye,lift,roll,distance,zoom]).allSatisfy{$0.isFinite && abs($0)<1e10}
          && distance>0 && zoom>0
    }
}
struct MemberSizes {
    var type=0
    var width=40.0
    var height=25.0
    var wall=2.0
    var length=180.0
    var axis=2
    var types:[String]{["矩形管","圆管","角钢","槽钢","工字钢","矩形实心材"]}
    var label:String{
        let size=type==1 ? "Ø"+fmt(width):fmt(width)+" × "+fmt(height)
        return types[type]+" "+size+(type==5 ? "":" × "+fmt(wall))
    }
    func build(_ id:String=UUID().uuidString)throws->Feature{
        guard types.indices.contains(type),(0...2).contains(axis),
              [width,height,wall,length].allSatisfy({$0.isFinite && $0>=0.01 && $0<1e5}),
              type==5 || (wall*2<width && (type==1 || wall*2<height)) else{
            throw StatusError("请检查型材宽度、高度、壁厚和长度。")
        }
        let axisValue=Double(axis)
        var member=Feature("pad",label,["axis":axisValue,"depth":length,"w":width,"h":height,"member":Double(type+1)],"",id)
        member.color="9FAFBC"
        if type==0 || type==1{
            let isRound=type==1
            if isRound{member.p["profile"]=1;member.p["d"]=width}
            let hole=Feature("sketch","内壁",["axis":axisValue,"profile":isRound ? 1:0,"w":width-2*wall,"h":height-2*wall,"d":width-2*wall])
            member.contours=[SketchContour(hole)]
        }else if type != 5{
            let a=width/2,b=height/2,w=wall
            member.p["profile"]=3
            if type==2{
                member.points=[[-a,-b],[a,-b],[a,-b+w],[-a+w,-b+w],[-a+w,b],[-a,b]]
            }else if type==3{
                member.points=[[-a,-b],[a,-b],[a,-b+w],[-a+w,-b+w],[-a+w,b-w],[a,b-w],[a,b],[-a,b]]
            }else{
                member.points=[[-a,-b],[a,-b],[a,-b+w],[w/2,-b+w],[w/2,b-w],[a,b-w],
                               [a,b],[-a,b],[-a,b-w],[-w/2,b-w],[-w/2,-b+w],[-a,-b+w]]
            }
        }
        return member
    }
}
struct FacetReport{
    var count=0,degenerate=0
    var totalArea=0.0
    var minimum=Double.infinity,maximum=0.0
    init(_ items:[Piece]){
        for item in items{
            guard let vertices=item.surf["verts"] as? Data else{continue}
            vertices.withUnsafeBytes{raw in
                func coord(_ index:Int)->Double{Double(raw.loadUnaligned(fromByteOffset:index,as:Float.self))}
                func point(_ at:Int)->SIMD3<Double>{SIMD3(coord(at),coord(at+4),coord(at+8))}
                guard raw.count>=36 else{return}
                for index in stride(from:0,through:raw.count-36,by:36){
                    let a=point(index),b=point(index+12),c=point(index+24)
                    let area=simd_length(simd_cross(b-a,c-a))*0.5
                    if area<1e-10{degenerate+=1}
                    count+=1;totalArea+=area
                    let ab=simd_length(a-b),bc=simd_length(b-c),ac=simd_length(a-c)
                    minimum=min(minimum,ab,bc,ac);maximum=max(maximum,ab,bc,ac)
                }
            }
        }
    }
}
extension Studio {
    var inspectionBodies:[Piece]{
        let selected=selectedBodies
        return parts.filter{!doc.hidden.contains($0.id) && (solo.isEmpty || solo==$0.id) && (selected.isEmpty || selected.contains($0.id))}
    }
    var inspectionBody:Piece?{
        let list=inspectionBodies
        if let hit=focus,let p=list.first(where:{$0.id==hit.id}){return p}
        return list.count==1 ? list[0]:nil
    }
    var cutRows:[[String]]{
        var map=[String:(String,String,Int)]()
        for part in inspectionBodies{
            let title=doc.features.first{$0.id==part.id}?.name ?? part.name
            let mat=doc.material(for:part.id)?.name ?? "未指定"
            let key=title+" · "+part.dims+" · "+mat
            map[key]=(title,part.dims,(map[key]?.2 ?? 0)+1)
        }
        return map.keys.sorted().compactMap{key in
            guard let row=map[key] else{return nil}
            return [row.0,row.1,String(row.2),String(key.split(separator:"·").last ?? "").trimmingCharacters(in:.whitespaces)]
        }
    }
    func showPartTool(_ command:String){
        workshop=command;panel="partTool"
    }
    func addMarks(_ commands:[String],caption:String=""){
        guard !hasCommand,!busy,let p=inspectionBody else{notice("请先选择一个可见实体。");return}
        let q=focus?.point ?? []
        var location=[Double]()
        for a in 0..<3{
            let length=p.hi[a]-p.lo[a]
            let pos=q.count==3 && abs(length)>1e-8 ? (q[a]-p.lo[a])/length:0.5
            location.append(min(1,max(0,pos)))
        }
        var next=doc,notes=doc.marks ?? []
        for cmd in commands{
            if let i=notes.firstIndex(where:{$0.body==p.id && $0.kind==cmd && $0.axis != nil}){
                notes[i].hidden=false;continue
            }
            notes.append(PartAnnotation(body:p.id,kind:cmd,text:caption,relative:location))
        }
        next.marks=notes;showMarks=true
        rebuild(next){self.manager=4;self.treeVisible=true}
    }
    func editMark(_ id:UUID,delete:Bool=false){
        var next=doc
        guard let index=next.marks?.firstIndex(where:{$0.id==id}) else{return}
        if delete{next.marks?.remove(at:index)}
        else{next.marks?[index].hidden.toggle()}
        if next.marks?.isEmpty==true{next.marks=nil}
        rebuild(next){self.manager=4}
    }
    func capturePartView(){
        guard let view=orbit,let camera=view.cameraNode.camera,!parts.isEmpty else{notice("先创建或打开零件。");return}
        var next=doc
        var saved=next.views3D ?? []
        let item=CapturedView(name:"3D 视图"+String(saved.count+1),eye:view.eye,lift:view.lift,roll:view.roll,
          distance:view.radius,zoom:camera.orthographicScale,focus:view.focusPoint.array,notes:showMarks,
          edges:drawEdges,wire:wireframe,hidden:doc.hidden,configuration:doc.configurationName)
        guard item.valid else{notice("当前视角无效。");return}
        saved.append(item);next.views3D=saved
        rebuild(next){self.manager=4;self.treeVisible=true;self.presentPartView(item)}
    }
    func presentPartView(_ item:CapturedView){
        guard !busy,item.valid,let view=orbit else{return}
        if item.configuration != doc.configurationName{
            do{
                var next=doc;try next.switchConfig(item.configuration)
                rebuild(next){self.presentPartView(item)}
            }catch{notice("找不到已保存视图的配置。")}
            return
        }
        if doc.hidden != item.hidden{doc.hidden=item.hidden;dirty=true;viewID+=1}
        showMarks=item.notes;displayOptions.style=item.wire ? .wire:item.edges ? .shadedEdges:.shaded
        view.eye=item.eye;view.lift=item.lift;view.roll=item.roll;view.radius=item.distance
        view.cameraNode.camera?.orthographicScale=item.zoom
        view.focusPoint=SCNVector3(item.focus);view.locate();view.guides.needsDisplay=true
        show(item.name)
    }
    func dispatchPartTool(_ id:String)->Bool{
        if let kind=SketchTransform(rawValue:id){beginTransform(kind);return true}
        switch id{
        case "rapidSketch":
            rapidSketch.toggle();show(rapidSketch ? "快速草图 · 选择模型平面开始绘制":"已关闭快速草图")
        case "instant2D":instant2D.toggle();show(instant2D ? "Instant2D · 单击尺寸即可编辑":"已关闭 Instant2D")
        case "shadedSketch":shadeProfiles.toggle()
        case "surfaceSketchOffset":
            if !sketching{convertFace(includeInner:false)}
            if sketching && !sketchBlank{startAdjustment("sketchOffset")}
        case "sketchPoint","sketchText":
            guard sketching && sketchAnchor==nil && !slotSizing && transformEdit==nil else{notice("请先进入草图并完成当前图元。");return true}
            showPartTool(id)
        default:return dispatchPartPage(id)
        }
        return true
    }
    private func dispatchPartPage(_ id:String)->Bool{
        guard extraPartTools.joined().contains(where:{$0.id==id}) else{return false}
        switch id{
        case "rib","material","split","scale","stl","mass","measure","drawing","flow","flow3","step":return false
        default:break
        }
        guard !hasCommand else{notice("请先完成或取消当前操作。");return true}
        switch id{
        case "member","localExtensions":showPartTool(id)
        case "endCap":
            guard focus?.face ?? -1 >= 0,info["basis"] != nil else{notice("请选择型材的平面端部。");return true}
            convertFace(includeInner:false)
            if sketching && !sketchBlank{
                finishSketch("pad")
                if draft?.kind=="pad"{draft?.p["depth"]=3;draft?.name=nextName("顶端盖")}
            }
        case "trimMember":
            guard let p=inspectionBody,let f=doc.activeFeatures.first(where:{$0.id==p.id && $0.p["member"] != nil}) else{
                notice("请先选择要调整长度的结构构件。");return true
            }
            edit(f);quick=true;show("剪裁/延伸 · 修改拉伸长度")
        case "cutList","meshReport":
            guard !inspectionBodies.isEmpty else{notice("当前没有可见实体。");return true}
            showPartTool(id)
        case "meshLines":meshLines.toggle();show(meshLines ? "显示三角形网格":"隐藏三角形网格")
        case "meshSlice":toggleSection()
        case "boxDims":addMarks(["dimX","dimY","dimZ"])
        case "dimX","dimY","dimZ":addMarks([id])
        case "diameter3D":
            guard let diameter=info["diameter"] as? Double else{notice("请选择圆柱面。");return true}
            addMarks([id],caption:"Ø"+fmt(diameter))
        case "edgeDim":
            guard let length=info["length"] as? Double else{notice("请选择边线或单击靠近边线的面。");return true}
            addMarks([id],caption:fmt(length)+" mm")
        case "toggleNotes":showMarks.toggle()
        case "savedViews","noteList":manager=4;treeVisible=true
        case "capture3D":capturePartView()
        case "agentTools":taskPane=taskPane=="Agent" ? "":"Agent"
        case "nativeSetup":panel="send"
        case "viewPDF":exportLabeledView()
        case "note3D","balloon","weldSymbol","datumTag","finishTag":
            guard inspectionBody != nil else{notice("请选择要标注的实体。");return true}
            showPartTool(id)
        default:return false
        }
        return true
    }
}
