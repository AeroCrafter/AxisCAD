import AppKit
import simd

enum ArraySelection:Equatable {
    case direction(Int,Bool),body,feature,face,skip,vary,off
}

extension Studio {
    var pickingArrayEdge:Bool {
        if draft?.arraySpec != nil,case .direction(_,true)=arrayPick{return true}
        return false
    }
    func prepareArray(_ f:inout Feature){
        f.name=nextName(f.arrayLinear ? "线性阵列":"圆周阵列")
        f.beginArray()
        guard var spec=f.arraySpec else{return}
        let chosen=selectedBodies
        if chosen.count>1{spec.bodies=showing.map(\.id).filter(chosen.contains)}
        if let feature=activeFeature,feature.mirrorSeed{
            f.target=feature.target;spec.group = .features;spec.features=[feature.id]
            spec.geometry = !feature.mirrorCanReplay
        }else if let plane=selectedPlane{
            spec.first=ArrayDirection(axis:plane==(.top) ? 2:plane==(.front) ? 1:0,reversed:plane == .front)
        }else if let source=activeFeature,source.kind=="reference"{
            spec.first=ArrayDirection(axis:0,plane:source.id)
        }else if let hit=focus,hit.edge>0{
            spec.first=ArrayDirection(axis:0,owner:hit.id,edge:hit.edge)
        }else if let hit=focus,hit.face>=0,info["diameter"] != nil,!f.arrayLinear{
            spec.first=ArrayDirection(axis:2,owner:hit.id,face:hit.face)
        }
        f.updateArray(spec,in:doc)
    }
    func previewArray(_ enabled:Bool){
        guard draft?.arraySpec != nil,!busy else{return}
        showArrayPreview=enabled
        previewMesh=nil;refreshPreview()
    }
    func chooseArrayPick(_ kind:ArraySelection){
        guard draft?.arraySpec != nil,!busy else{return}
        arrayPick=kind;arrayStation=nil
        switch kind {
        case .direction(_,let edge):
            previewArray(false)
            show(edge ? "选择直线边或圆形边。":"选择平面、圆柱面或圆锥面。")
        case .body:previewArray(false);show("单击一个或多个要阵列的实体。")
        case .feature:previewArray(true);show("勾选需要重复的原始特征。")
        case .face:previewArray(false);show("选择能单独修补的特征面。")
        case .skip:previewArray(true);show("点选要跳过的位置，再次点选可恢复。")
        case .vary:previewArray(true);show("在图形区选择一个实例，修改其局部距离或角度。")
        case .off:previewArray(true);show("阵列预览")
        }
        orbit?.guides.needsDisplay=true
    }
    func assignArrayDirection(_ ref:ArrayDirection,index:Int){
        guard var f=draft,var spec=f.arraySpec else{return}
        let previous=index==0 ? spec.first:spec.second
        if let key=previous?.link{f.shapeLinks?[key]=nil}
        if index==0{spec.first=ref}else{spec.second=ref}
        f.arraySpec=spec
        arrayPick = .off;showArrayPreview=true;draft=f
        show(f.arrayLinear ? "已选择阵列方向":"已选择阵列轴")
    }
    func arrayDatum(_ plane:ReferencePlane){
        let axis=plane == .right ? 0:plane == .front ? 1:2
        let ref=ArrayDirection(axis:axis,reversed:plane == .front)
        if case .direction(let i,_)=arrayPick{assignArrayDirection(ref,index:i)}
        else{assignArrayDirection(ref,index:0)}
    }
    func arrayGroup(_ group:MirrorGroup){
        guard var f=draft,var spec=f.arraySpec else{return}
        if group == .features,let source=doc.features.first(where:{$0.id==spec.features.first}){f.target=source.target}
        if group == .faces,group != spec.group{spec.faces=[]}
        spec.group=group
        f.updateArray(spec,in:doc);draft=f
        chooseArrayPick(group == .features ? .feature:group == .faces ? .face:.body)
    }
    func toggleArraySeed(_ item:Feature){
        guard var f=draft,var spec=f.arraySpec else{return}
        if item.kind=="reference",case .direction(let i,_)=arrayPick{
            assignArrayDirection(ArrayDirection(axis:0,plane:item.id),index:i);return
        }
        guard f.mirrorMembers(doc).contains(where:{$0.id==item.id}) else{
            if let body=parts.first(where:{$0.id==item.id}){toggleArrayBody(body.id)}
            return
        }
        if let i=spec.features.firstIndex(of:item.id){spec.features.remove(at:i)}
        else{
            if spec.features.isEmpty{f.target=item.target}
            spec.features.append(item.id)
            if !item.mirrorCanReplay || item.target != f.target{spec.geometry=true}
        }
        spec.group = .features;f.updateArray(spec,in:doc)
        arrayPick = .feature;showArrayPreview=true;draft=f
        show("已选择 "+String(spec.features.count)+" 个源特征")
    }
    func toggleArrayBody(_ id:String){
        guard var f=draft,var spec=f.arraySpec,showing.contains(where:{$0.id==id}),
              !id.hasPrefix(f.id+"_"),id != f.id else{return}
        if let key=spec.bodies.firstIndex(of:id){spec.bodies.remove(at:key)}else{spec.bodies.append(id)}
        spec.group = .bodies;f.updateArray(spec,in:doc)
        arrayPick = .body;draft=f;show("已选择 "+String(spec.bodies.count)+" 个实体")
    }
    func pickArrayReference(_ hit:Pick?){
        guard var f=draft,var spec=f.arraySpec,let hit else{return}
        do {
            switch arrayPick{
            case .direction(let index,let edge):
                if edge {
                    guard hit.edge>0 else{throw StatusError("请靠近直线或圆形边线点击。")}
                    let chosen=try priorReference(hit,for:f,featureEdge:true).0
                    assignArrayDirection(ArrayDirection(axis:0,owner:chosen.id,edge:chosen.edge),index:index)
                }else{
                    guard hit.face>=0 else{throw StatusError("请选择阵列参考面。")}
                    let chosen=try priorReference(hit,for:f,featureFace:true).0
                    assignArrayDirection(ArrayDirection(axis:0,owner:chosen.id,face:chosen.face),index:index)
                }
            case .body:toggleArrayBody(hit.id)
            case .face:
                guard hit.face>=0 else{throw StatusError("请选择要阵列的面。")}
                let picked=try priorReference(hit,for:f,featureFace:true).0
                if spec.faces.isEmpty{f.target=picked.id}
                guard f.target==picked.id else{throw StatusError("请选同一个实体上的一组面。")}
                if let i=spec.faces.firstIndex(where:{$0.face==picked.face}){
                    f.shapeLinks?["arrayFace."+spec.faces[i].id.uuidString]=nil
                    spec.faces.remove(at:i)
                }else{spec.faces.append(MirrorFace(face:picked.face))}
                f.updateArray(spec,in:doc);draft=f;show("已选择 "+String(spec.faces.count)+" 个面")
            default:break
            }
        }catch{notice(error.localizedDescription)}
    }
    func selectStation(_ cell:ArrayCell){
        guard var f=draft,var spec=f.arraySpec,f.arrayPositions.contains(cell) else{return}
        if arrayPick == .skip{
            spec.toggle(cell);f.arraySpec=spec;draft=f
            show("包含源在内共 "+String(f.arrayTotal)+" 个位置")
        }else if arrayPick == .vary{arrayStation=cell}
        orbit?.guides.needsDisplay=true
    }
}

struct InstanceMarker{
    let cell:ArrayCell
    let point:CGPoint
    let skipped,active:Bool
    func draw(){
        let r:CGFloat=active ? 7:5
        let disk=NSBezierPath(ovalIn:CGRect(x:point.x-r,y:point.y-r,width:r*2,height:r*2))
        let ink=active ? rgb("D94E06"):skipped ? rgb("656565"):rgb("96309D")
        (skipped ? NSColor.white:ink).setFill();disk.fill()
        (skipped ? ink:NSColor.white).setStroke();disk.lineWidth=1.5;disk.stroke()
        if skipped{
            let slash=NSBezierPath();slash.move(to:CGPoint(x:point.x-r,y:point.y+r))
            slash.line(to:CGPoint(x:point.x+r,y:point.y-r));slash.lineWidth=1.5;slash.stroke()
        }
    }
}
extension OrbitView{
    var arrayMarkers:[InstanceMarker]{
        guard let s=studio,s.draft?.arraySpec != nil,s.showArrayPreview,
              s.arrayPick == .skip || s.arrayPick == .vary,
              let records=s.previewMesh?["instanceMarkers"] as? [Dict] else{return []}
        let projection=self.projection
        return records.compactMap{row in
            guard let i=row["i"] as? Int,let j=row["j"] as? Int,let xy=row["point"] as? [Double],xy.count==3 else{return nil}
            var anchor=SIMD3(xy[0],xy[1],xy[2])
            if let a=row["base"] as? [Double],a.count==3,let b=row["tip"] as? [Double],b.count==3{
                let base=SIMD3(a[0],a[1],a[2]),tip=SIMD3(b[0],b[1],b[2])
                anchor=simd_dot(tip-base,projection.normal)>=0 ? tip:base
            }
            let point=projection.project(anchor)
            let cell=ArrayCell(i:i,j:j)
            guard bounds.contains(point) else{return nil}
            return InstanceMarker(cell:cell,point:point,skipped:row["skip"] as? Bool==true,active:s.arrayStation==cell)
        }
    }
    func toggleArrayMark(_ point:CGPoint)->Bool{
        func distance(_ mark:InstanceMarker)->CGFloat{hypot(mark.point.x-point.x,mark.point.y-point.y)}
        guard let mark=arrayMarkers.min(by:{distance($0)<distance($1)}),distance(mark)<10 else{return false}
        studio?.selectStation(mark.cell);return true
    }
}
