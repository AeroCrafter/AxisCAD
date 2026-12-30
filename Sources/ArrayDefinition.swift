import Foundation
import simd

struct ArrayDirection:Codable,Equatable,Identifiable {
    var id=UUID()
    var axis:Int
    var reversed=false
    var owner:String?
    var face:Int?
    var edge:Int?
    var plane:String?
    var vector:[Double]?
    var link:String{"arrayAxis."+id.uuidString}
    func record(_ prior:[Feature],_ features:[String:ShapeLink]?)throws->Dict{
        var result:Dict=["id":id.uuidString,"reverse":reversed]
        if let owner{
            guard !owner.isEmpty,(edge==nil) != (face==nil) else{throw StatusError("请重新选择阵列参考。")}
            result["body"]=owner
            if let edge{
                guard (1..<10_000_000).contains(edge) else{throw StatusError("阵列参考边无效。")}
                result["edge"]=edge
                if let mark=features?[link],mark.owner==owner && mark.index==edge{
                    result["linkReverse"]=mark.reversed
                }
            }
            if let face{
                guard (0..<10_000_000).contains(face) else{throw StatusError("阵列参考面无效。")}
                result["face"]=face
            }
        }else if let plane{
            guard let datum=prior.first(where:{$0.id==plane && !$0.skip && $0.kind=="reference"}) else{
                throw StatusError("阵列参考基准面丢失或被压缩。")
            }
            result["basis"]=datum.offsetBasis
        }else if let vector{
            guard vector.count==3 && vector.allSatisfy({$0.isFinite && abs($0)<1e6}) else{throw StatusError("阵列方向向量无效。")}
            result["vector"]=vector
        }else{
            guard (0...2).contains(axis) else{throw StatusError("请指定阵列方向。")}
            result["axis"]=axis
        }
        return result
    }
}

struct ArrayCell:Codable,Equatable,Hashable,Identifiable{
    var i:Int
    var j:Int
    var id:String{String(i)+","+String(j)}
    func title(linear:Bool)->String{
        if linear{return "("+String(i+1)+", "+String(j+1)+")"}
        return (j>0 ? "方向 2 · ":"方向 1 · ")+String(max(i,j)+1)
    }
}
struct ArrayEdit:Codable,Equatable,Identifiable{
    var cell:ArrayCell
    var skip=false
    var first=0.0
    var second=0.0
    var id:String{cell.id}
    var record:Dict{["i":cell.i,"j":cell.j,"skip":skip,"first":first,"second":second]}
}

struct InstancePattern:Codable,Equatable {
    var group:MirrorGroup = .bodies
    var bodies=[String]()
    var features=[String]()
    var faces=[MirrorFace]()
    var geometry=true
    var copyAppearance=true
    var first=ArrayDirection(axis:0)
    var second:ArrayDirection?
    var seedOnly=false
    var equal=true
    var symmetric=false
    var changes=[ArrayEdit]()
    var legacyColumns:Int?

    func sourceBody(of output:String,owner:String)->String?{
        guard group == .bodies,copyAppearance,output.hasPrefix(owner+"_") else{return nil}
        let suffix=output.dropFirst(owner.count+1)
        let bits=suffix.split(separator:"b",omittingEmptySubsequences:false)
        guard bits.count==1 || bits.count==2,let first=bits.first,!first.isEmpty else{return nil}
        let source=bits.count==1 ? 0:Int(bits[1]) ?? -1
        return bodies.indices.contains(source) ? bodies[source]:nil
    }
    mutating func removeSecond(){
        second=nil;symmetric=false;seedOnly=false
        changes.removeAll{$0.cell.j>0 || (!$0.skip && $0.first==0)}
        for i in changes.indices{changes[i].second=0}
    }
    mutating func toggle(_ cell:ArrayCell){
        if let i=changes.firstIndex(where:{$0.cell==cell}){
            changes[i].skip.toggle()
            if !changes[i].skip && changes[i].first==0 && changes[i].second==0{changes.remove(at:i)}
        }else{changes.append(ArrayEdit(cell:cell,skip:true))}
    }
    mutating func adjust(_ cell:ArrayCell,first:Double?=nil,second:Double?=nil){
        if !changes.contains(where:{$0.cell==cell}){changes.append(ArrayEdit(cell:cell))}
        guard let i=changes.firstIndex(where:{$0.cell==cell}) else{return}
        if let first{changes[i].first=first}
        if let second{changes[i].second=second}
        if !changes[i].skip && changes[i].first==0 && changes[i].second==0{changes.remove(at:i)}
    }
}

extension Feature {
    var arrayReplaces:Bool{arraySpec.map{$0.group != .bodies} ?? false}
    var arrayLinear:Bool{kind=="linear"}
    var arrayPositions:[ArrayCell]{
        guard let spec=arraySpec,let count=Int(exactly:p["count"] ?? 0),(2...400).contains(count) else{return []}
        let height=spec.second==nil ? 1:(!arrayLinear && spec.symmetric ? count:Int(exactly:p["rows"] ?? 1) ?? 0)
        guard (1...400).contains(height) else{return []}
        let full=arrayLinear && !spec.seedOnly
        guard (full ? count*height:count+height-1)<=400 else{return []}
        var out=(1..<count).map{ArrayCell(i:$0,j:0)}
        for j in 1..<height{
            for i in 0..<(full ? count:1){out.append(ArrayCell(i:i,j:j))}
        }
        return out
    }
    var arrayTotal:Int{
        let excluded=Set((arraySpec?.changes ?? []).filter(\.skip).map(\.cell))
        return 1+arrayPositions.filter{!excluded.contains($0)}.count
    }
    mutating func beginArray(){
        guard pattern,arraySpec==nil else{return}
        var spec=InstancePattern(bodies:[target])
        if arrayLinear{
            let v=SIMD3(p["dx"] ?? 35,p["dy"] ?? 0,p["dz"] ?? 0)
            p["spacing"]=simd_length(v)
            if let index=(0...2).first(where:{abs(v[$0])>0 && abs(v[$0])==simd_length(v)}){
                spec.first=ArrayDirection(axis:index,reversed:v[index]<0)
            }else{
                spec.first.vector=[v.x,v.y,v.z]
            }
            if (p["rows"] ?? 1)>1{
                let axis=Int(exactly:p["axis"] ?? 0) ?? 0
                spec.second=ArrayDirection(axis:axis==0 ? 1:2,reversed:(p["pitch"] ?? 25)<0)
                p["pitch"]=abs(p["pitch"] ?? 25)
                spec.legacyColumns=Int(exactly:p["count"] ?? 0)
            }
        }else{
            let axis=Int(exactly:p["axis"] ?? 0) ?? 0
            spec.first=ArrayDirection(axis:axis==0 ? 2:axis==1 ? 1:0,
                                      reversed:((p["angle"] ?? 360)<0) != (axis==1))
            p["angle"]=abs(p["angle"] ?? 360)
        }
        if usesCutter && !other.isEmpty{
            spec.features=[other];spec.group = .features;spec.geometry=false
        }
        arraySpec=spec
    }
    mutating func updateArray(_ spec:InstancePattern,in doc:Project){
        arraySpec=spec
        let seed=doc.features.first{$0.id==spec.features.first}
        let single=spec.group == .features && spec.features.count==1 && seed?.cutter==true
        p["patternFeature"]=single ? 1:0
        other=single ? seed!.id:""
        if spec.group == .bodies,let first=spec.bodies.first{target=first}
    }
    func arrayRecord(_ project:Project)throws->Dict?{
        guard let spec=arraySpec,!skip else{return nil}
        guard pattern,mirrorSpec==nil,!target.isEmpty,spec.changes.count<400 else{throw StatusError("阵列设置无效。")}
        let prior=Array(project.activeFeatures.prefix{$0.id != id})
        var r=try repeatInputs(prior,group:spec.group,bodies:spec.bodies,features:spec.features,
                               faces:spec.faces,geometry:spec.geometry,copyAppearance:spec.copyAppearance)
        var guides=[try spec.first.record(prior,shapeLinks)]
        if arrayLinear,let second=spec.second{
            guard second.id != spec.first.id else{throw StatusError("阵列方向重复。")}
            guides.append(try second.record(prior,shapeLinks))
        }
        guard spec.changes.allSatisfy({$0.first.isFinite && $0.second.isFinite &&
              abs($0.first)<1e6 && abs($0.second)<1e6 && (0...399).contains($0.cell.i) && (0...399).contains($0.cell.j)})
        else{throw StatusError("实例修改无效。")}
        r["directions"]=guides;r["second"]=spec.second != nil
        r["equal"]=spec.equal;r["symmetric"]=spec.symmetric;r["seedOnly"]=spec.seedOnly
        r["changes"]=spec.changes.map(\.record)
        if let columns=spec.legacyColumns,(2...400).contains(columns){r["legacyColumns"]=columns}
        return r
    }
}

extension Project{
    static func patternPlate()->Project{
        let base=Feature("pad","底板",["w":100,"h":70,"depth":8],"","plate")
        let hole=Feature("hole","定位孔",["x":-30,"y":-16,"through":1,"d":6],"plate","drill")
        var copies=Feature("linear","线性阵列1",["count":4,"spacing":20,"rows":3,"pitch":16,"patternFeature":1],"plate","array")
        copies.other=hole.id
        var links=InstancePattern(group:.features,features:[hole.id],geometry:false,second:ArrayDirection(axis:1))
        links.toggle(ArrayCell(i:2,j:1));links.adjust(ArrayCell(i:1,j:2),first:3,second:2)
        copies.arraySpec=links
        return Project(features:[base,hole,copies],revision:25,assembly:false)
    }
}
