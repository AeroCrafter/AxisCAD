import SwiftUI
import simd

enum MirrorGroup:String,CaseIterable,Codable {
    case features,faces,bodies
    var title:String{
        switch self{
        case .features:return "要镜向的特征"
        case .faces:return "要镜向的面"
        case .bodies:return "要镜向的实体"
        }
    }
}
struct MirrorPlane:Codable,Equatable,Identifiable{
    var id=UUID()
    var axis=0
    var datum:String?
    var body:String?
    var face:Int?
    var basis:[Double]?
    var link:String{"mirrorPlane."+id.uuidString}
    var label:String{
        if let face{return "面<"+String(face+1)+">"}
        return ReferencePlane(rawValue:axis)?.title ?? "基准面"
    }
    func record(in prior:[Feature],offset:Double)throws->Dict{
        guard offset.isFinite && abs(offset)<1e6,ReferencePlane(rawValue:axis) != nil else{
            throw StatusError("镜向基准面或等距尺寸无效。")
        }
        var r:Dict=["id":id.uuidString,"axis":axis,"offset":offset]
        if let body{
            guard !body.isEmpty,let face,(0..<10_000_000).contains(face),datum==nil else{throw StatusError("请重新选择镜向平面。")}
            r["body"]=body;r["face"]=face
        }else if let datum{
            guard let op=prior.first(where:{$0.id==datum && $0.kind=="reference" && !$0.skip}) else{
                throw StatusError("镜向基准面丢失或被压缩。")
            }
            r["basis"]=op.offsetBasis
        }else if let basis{
            guard basis.count==9 && basis.allSatisfy({$0.isFinite && abs($0)<1e6}) else{throw StatusError("原镜向位置无效。")}
            r["basis"]=basis
        }
        return r
    }
}
struct MirrorFace:Codable,Equatable,Identifiable {
    var id=UUID()
    var face:Int
    var link:String{"mirrorFace."+id.uuidString}
}
struct MirrorDefinition:Codable,Equatable{
    var group:MirrorGroup = .bodies
    var planes=[MirrorPlane()]
    var seedOnly=false
    var merge=false
    var copyAppearance=true
    var geometry=true
    var bodies=[String]()
    var features=[String]()
    var faces=[MirrorFace]()
    var instances:Int{planes.count==1 ? 1:seedOnly ? 2:3}
    var selectedCount:Int{
        switch group {
        case .bodies:return bodies.count
        case .features:return features.count
        case .faces:return faces.count
        }
    }
    var replaces:Bool{group != .bodies || merge}
    func sourceBody(of output:String,owner:String)->String?{
        guard !replaces && copyAppearance else{return nil}
        let index:Int
        if output==owner{index=0}
        else if output.hasPrefix(owner+"_"),let value=Int(output.dropFirst(owner.count+1)),value>0{index=value}
        else{return nil}
        let i=index/instances
        return bodies.indices.contains(i) ? bodies[i]:nil
    }
}

extension Feature{
    var mirrorCanReplay:Bool {
        guard (p["limitPlane"] ?? 0)==0 else{return false}
        return cutter || (["pad","sweep","revolve","loft"].contains(kind) && (p["merge"]==1 || p["subtract"]==1))
    }
    var mirrorSeed:Bool{
        if skip || target.isEmpty{return false}
        if cutter || usesCutter || arrayReplaces || mirrorReplaces{return true}
        if ["pad","revolve","sweep","loft"].contains(kind){return p["merge"]==1 || p["subtract"]==1}
        return ["fillet","chamfer","shell","draft","dome","heal","rib","resize","push"].contains(kind)
    }
    var mirrorReplaces:Bool{mirrorSpec?.replaces==true}
    func mirrorMembers(_ doc:Project)->[Feature]{
        earlier(in:doc).filter{$0.mirrorSeed}
    }
    func mirrorRecord(_ project:Project)throws->Dict?{
        guard let spec=mirrorSpec,!skip else{return nil}
        guard kind=="mirror",(1...2).contains(spec.planes.count),!target.isEmpty,
              Set(spec.planes.map(\.id)).count==spec.planes.count else{throw StatusError("镜向定义无效。")}
        let prior=Array(project.activeFeatures.prefix{$0.id != id})
        let planes=try spec.planes.enumerated().map{i,ref in
            try ref.record(in:prior,offset:p[i==0 ? "mirrorOffset":"mirrorOffset2"] ?? 0)
        }
        var r=try repeatInputs(prior,group:spec.group,bodies:spec.bodies,features:spec.features,
                               faces:spec.faces,geometry:spec.geometry,copyAppearance:spec.copyAppearance)
        r["planes"]=planes;r["seedOnly"]=spec.seedOnly;r["merge"]=spec.merge
        return r
    }
    func repeatInputs(_ prior:[Feature],group:MirrorGroup,bodies:[String],features:[String],faces:[MirrorFace],
                      geometry:Bool,copyAppearance:Bool)throws->Dict {
        var r:Dict=["type":group.rawValue]
        switch group{
        case .bodies:
            let keys=bodies
            guard !keys.isEmpty,keys.count<=256,Set(keys).count==keys.count,!keys.contains(id) else{
                throw StatusError("请选择一个或多个不同的源实体。")
            }
            r["copyAppearance"]=copyAppearance;r["bodies"]=keys
        case .features:
            let keys=Set(features)
            let selected=prior.enumerated().filter{keys.contains($0.element.id)}
            guard !keys.isEmpty,keys.count<=128,keys.count==selected.count,keys.count==features.count,
                  selected.allSatisfy({$0.element.mirrorSeed}) else{throw StatusError("源特征丢失、被压缩或不能复制。")}
            if !geometry && !selected.allSatisfy({$0.element.target==target && $0.element.mirrorCanReplay}){
                throw StatusError("请勾选几何体阵列来复制这些特征。")
            }
            r["geometry"]=geometry
            r["members"]=selected.map{["index":$0.offset,"id":$0.element.id] as Dict}
        case .faces:
            guard !faces.isEmpty,faces.count<=256,
                  Set(faces.map(\.id)).count==faces.count,
                  Set(faces.map(\.face)).count==faces.count,
                  faces.allSatisfy({(0..<10_000_000).contains($0.face)}) else{throw StatusError("请选择一组不同的特征面。")}
            r["faces"]=faces.map{["id":$0.id.uuidString,"face":$0.face] as Dict}
        }
        return r
    }
    mutating func migrateMirror(){
        guard kind=="mirror",mirrorSpec==nil else{return}
        var ref=MirrorPlane(axis:Int(exactly:p["axis"] ?? 0) ?? 0)
        if basis.count==9 {
            var b=basis
            for (i,k) in ["x","y","z"].enumerated(){b[i]+=p[k] ?? 0}
            ref.basis=b
        }else{
            let pos=SIMD3(p["x"] ?? 0,p["y"] ?? 0,p["z"] ?? 0)
            p["mirrorOffset"]=simd_dot(pos,supportNormal)
        }
        mirrorSpec=MirrorDefinition(planes:[ref],bodies:[target])
    }
}

enum MirrorSelection:Equatable{
    case plane(Int),bodies,features,faces
}

extension Studio{
    func setMirrorPreview(_ enabled:Bool){
        guard draft?.mirrorSpec != nil,!busy else{return}
        showMirrorPreview=enabled;previewMesh=nil;refreshPreview()
        show(enabled ? "镜向预览":"选择镜向项目或基准面。")
    }
    func beginMirrorPick(_ role:MirrorSelection){
        mirrorSelection=role;setMirrorPreview(false)
        show(role == .faces ? "单击要镜向的面。":"选择平面或基准面。")
    }
    func prepareMirror(_ op:inout Feature){
        op.name=nextName("镜向")
        let defaults=selectedBodies.isEmpty ? [op.target]:showing.map(\.id).filter(selectedBodies.contains)
        var def=MirrorDefinition(bodies:defaults)
        if let plane=selectedPlane{def.planes=[MirrorPlane(axis:plane.rawValue)]}
        else if let datum=activeFeature,datum.kind=="reference" && !datum.skip{
            def.planes=[MirrorPlane(datum:datum.id)]
        }else if let face=focus,face.face>=0,info["basis"] != nil{
            def.planes=[MirrorPlane(body:face.id,face:face.face)]
        }
        if let seed=activeFeature,seed.mirrorSeed {
            def.group = .features;def.features=[seed.id];def.geometry = !seed.mirrorCanReplay
            op.target=seed.target
        }
        op.mirrorSpec=def
        mirrorSelection = .plane(0)
    }
    func selectMirrorPlane(_ ref:MirrorPlane,at index:Int){
        guard var op=draft,var spec=op.mirrorSpec,spec.planes.indices.contains(index) else{return}
        op.shapeLinks?[spec.planes[index].link]=nil
        spec.planes[index]=ref
        showMirrorPreview=true;op.mirrorSpec=spec;mirrorSelection = .plane(index);draft=op
        show(index==0 ? "已设置镜向面":"已设置第二镜向面")
    }
    func mirrorPickedFeature(_ seed:Feature)->Bool{
        guard let op=draft,op.mirrorSpec != nil else{return false}
        if seed.kind=="reference",case .plane(let i)=mirrorSelection{
            guard op.earlier(in:doc).contains(where:{$0.id==seed.id}) else{notice("请选择上游基准面。");return true}
            selectMirrorPlane(MirrorPlane(datum:seed.id),at:i)
        }else if seed.mirrorSeed{toggleMirrorFeature(seed)}
        else if let body=parts.first(where:{$0.id==seed.id}){toggleMirrorBody(body.id)}
        else{notice("请选择可以镜向的实体、特征或基准面。")}
        return true
    }
    func changeMirrorGroup(_ group:MirrorGroup){
        guard var op=draft,var spec=op.mirrorSpec else{return}
        if group == .features,let first=spec.features.first,let seed=doc.features.first(where:{$0.id==first}){
            op.target=seed.target
        }else if group == .bodies,let first=spec.bodies.first{op.target=first}
        else if group == .faces && spec.group != .faces{spec.faces=[]}
        spec.group=group
        showMirrorPreview=group != .faces
        mirrorSelection=group == .bodies ? .bodies:group == .features ? .features:.faces
        op.mirrorSpec=spec;draft=op
        show(group == .faces ? "选择要镜向的特征面，再次单击可移除。":group.title)
    }
    func toggleMirrorFeature(_ item:Feature){
        guard var op=draft,var spec=op.mirrorSpec else{return}
        guard op.mirrorMembers(doc).contains(where:{$0.id==item.id}) else{notice("请选择镜向之前未压缩的特征。");return}
        spec.group = .features
        if let i=spec.features.firstIndex(of:item.id){spec.features.remove(at:i)}
        else{
            if spec.features.isEmpty{op.target=item.target}
            spec.features.append(item.id)
            if !item.mirrorCanReplay || item.target != op.target{spec.geometry=true}
        }
        mirrorSelection = .features;op.mirrorSpec=spec;draft=op;show("已选择 "+String(spec.features.count)+" 个特征")
    }
    func toggleMirrorBody(_ id:String){
        guard var op=draft,var spec=op.mirrorSpec,showing.contains(where:{$0.id==id}) else{return}
        if let i=spec.bodies.firstIndex(of:id){spec.bodies.remove(at:i)}else{spec.bodies.append(id)}
        spec.group = .bodies;mirrorSelection = .bodies
        if let first=spec.bodies.first{op.target=first}
        op.mirrorSpec=spec;draft=op;show("已选择 "+String(spec.bodies.count)+" 个实体")
    }
    func pickMirror(_ hit:Pick?){
        guard var op=draft,var spec=op.mirrorSpec,let hit else{return}
        do{
            switch mirrorSelection{
            case .plane(let i):
                guard hit.face>=0 else{throw StatusError("请选择平面或基准面。")}
                var face=hit;face.edge=0;face.vertex=0
                let (pick,frame)=try priorReference(face,for:op)
                guard frame.count==9 else{throw StatusError("请选择平面。")}
                selectMirrorPlane(MirrorPlane(body:pick.id,face:pick.face),at:i)
            case .bodies:toggleMirrorBody(hit.id)
            case .features:
                show("在左侧列表中选择原始特征。")
            case .faces:
                guard hit.face>=0 else{throw StatusError("请在模型上选择特征面。")}
                var face=hit;face.edge=0;face.vertex=0
                let pick=try priorReference(face,for:op,featureFace:true).0
                if spec.faces.isEmpty{op.target=pick.id}
                guard pick.id==op.target else{throw StatusError("请选择同一实体上的特征面。")}
                if let index=spec.faces.firstIndex(where:{$0.face==pick.face}){
                    op.shapeLinks?[spec.faces[index].link]=nil
                    spec.faces.remove(at:index)
                }else{spec.faces.append(MirrorFace(face:pick.face))}
                op.mirrorSpec=spec;draft=op;show("已选择 "+String(spec.faces.count)+" 个面")
            }
        }catch{notice(error.localizedDescription)}
    }
}

extension Project{
    static func mirrorPlate()->Project{
        let block=Feature("pad","底板",["w":80,"h":50,"depth":8],"","plate")
        let bore=Feature("hole","安装孔",["x":-24,"y":12,"d":8,"through":1],"plate","bore")
        let single=Feature("hole","定位孔",["y":-15,"d":6,"through":1],"plate","single")
        var copies=Feature("mirror","镜向1",[:],"plate","copy")
        copies.mirrorSpec=MirrorDefinition(group:.features,planes:[MirrorPlane(axis:2),MirrorPlane(axis:1)],features:["bore"])
        return Project(features:[block,bore,single,copies],revision:24,assembly:false)
    }
}
