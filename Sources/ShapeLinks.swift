import Foundation

// The indices in p, draftFaces and revolveRefs remain usable by old readers.
// This additional geometric evidence is re-evaluated against the pre-feature
// body, and is replaced only after the complete rebuild has succeeded.
struct ShapeLink: Codable, Equatable {
    var owner:String
    var index:Int
    var signature:[Double]
    var reversed:Bool
    var record:Dict{["owner":owner,"index":index,"signature":signature,"reversed":reversed]}
    init?(_ row:Dict) {
        guard let owner=row["owner"] as? String,let n=row["index"] as? Int,
              let values=row["signature"] as? [Double],values.count==20,
              let reversed=row["reversed"] as? Bool else{return nil}
        self.owner=owner;index=n;signature=values;self.reversed=reversed
    }
}
extension Feature {
    func shapeLinkRecords() throws->[String:Dict]?{
        guard let marks=shapeLinks,!marks.isEmpty else{return nil}
        guard marks.count<=4096,marks.values.allSatisfy({
            !$0.owner.isEmpty && $0.index>=0 && $0.index<10_000_000 && $0.signature.count==20 &&
            $0.signature.allSatisfy{$0.isFinite && abs($0)<1e12}
        }) else {throw StatusError(name+" · 几何参考损坏。")}
        return marks.mapValues(\.record)
    }
    mutating func attachLinks(_ rows:[String:Dict])->Int{
        let old=shapeLinks
        var changes=0
        let marks=rows.compactMapValues(ShapeLink.init)
        for (slot,mark) in marks {
            let path=slot.split(separator:".").map(String.init)
            if let previous=old?[slot],previous.owner==mark.owner && previous.index != mark.index{changes+=1}
            if path.count==1{p[slot]=Double(mark.index);continue}
            guard path.count==2 else{continue}
            let side=path[0],field=path[1]
            if side=="surface",let i=surfaceSpec?.items.firstIndex(where:{$0.id.uuidString==field}){
                surfaceSpec?.items[i].index=mark.index
            }else if side=="arrayAxis",arraySpec?.first.id.uuidString==field{
                if arraySpec?.first.edge != nil{arraySpec?.first.edge=mark.index}else{arraySpec?.first.face=mark.index}
            }else if side=="arrayAxis",arraySpec?.second?.id.uuidString==field{
                if arraySpec?.second?.edge != nil{arraySpec?.second?.edge=mark.index}else{arraySpec?.second?.face=mark.index}
            }else if side=="arrayFace",let i=arraySpec?.faces.firstIndex(where:{$0.id.uuidString==field}){
                arraySpec?.faces[i].face=mark.index
            }else if side=="mirrorPlane",let i=mirrorSpec?.planes.firstIndex(where:{$0.id.uuidString==field}){
                mirrorSpec?.planes[i].face=mark.index
            }else if side=="mirrorFace",let i=mirrorSpec?.faces.firstIndex(where:{$0.id.uuidString==field}){
                mirrorSpec?.faces[i].face=mark.index
            }else if side=="wall",let i=shellFaces?.firstIndex(where:{$0.id.uuidString==field}){
                shellFaces?[i].face=mark.index
            }else if side=="extra",let i=extraEdges?.firstIndex(where:{$0.id.uuidString==field}){
                extraEdges?[i].edge=mark.index
            }else if side=="draft",let i=Int(field),draftFaces?.indices.contains(i)==true{
                draftFaces?[i]=mark.index
            }else if var ref=revolveRefs?[side]{
                if field=="vertex"{ref.vertex=mark.index}
                if field=="edge"{ref.edge=mark.index}
                if field=="face"{ref.face=mark.index}
                revolveRefs?[side]=ref
            }
        }
        shapeLinks=marks.isEmpty ? nil:marks
        return changes
    }
}

extension Project {
    mutating func acceptLinks(_ result:Dict)->Int{
        if let frames=result["resolvedBases"] as? [String:[Double]],!frames.isEmpty {
            for i in features.indices where !features[i].skip {
                if let frame=frames[features[i].id],frame.count==9 {features[i].basis=frame}
            }
        }
        guard let links=result["shapeLinks"] as? [String:[String:Dict]],!links.isEmpty else{return 0}
        var changed=0
        for index in features.indices {
            guard !features[index].skip,let rows=links[features[index].id] else{continue}
            changed+=features[index].attachLinks(rows)
        }
        return changed
    }
}

extension Project {
    static func locatingPlate()->Project{
        var stock=Feature("pad","夹板",["w":80,"h":40,"depth":12],"","plate")
        stock.color="83AACE"
        var bore=Feature("hole","定位孔",["d":8,"through":1],"plate","bore")
        bore.skip=true
        var right=Feature("pad","齐面挡块",["w":16,"h":16,"x":48,"depth":1,"limitPlane":1,
                                               "endFace":5,"endSense":1],"","right")
        right.color="D1AE72";right.other="plate"
        var left=Feature("pad","齐顶点挡块",["w":16,"h":16,"x":-48,"depth":1,"limitPlane":3,
                                                "endFace":5,"endVertex":6],"","left")
        left.color="D1AE72";left.other="plate"
        let blend=Feature("fillet","后缘圆角",["edges":0,"edge":10,"r":3],"plate","rear")
        return Project(features:[stock,bore,right,left,blend],revision:13)
    }
}
