import Foundation
import simd

// Metric dimensions in millimetres. Store the selected specification and the
// actual machining dimensions so saved parts do not depend on a local library.
struct MetricDrill:Equatable {
    let size,pitch,drill:Double
    let clearance:[Double]
    let counterbore:Double?
    let fine:[[Double]]
    init(_ size:Double,_ pitch:Double,_ drill:Double,_ close:Double,_ normal:Double,_ loose:Double,
         _ counterbore:Double?=nil,_ fine:[[Double]]=[]){
        self.size=size;self.pitch=pitch;self.drill=drill;self.clearance=[close,normal,loose]
        self.counterbore=counterbore;self.fine=fine
    }
    var threads:[[Double]]{[[pitch,drill]]+fine}
    static let list:[MetricDrill]=[
        .init(1.6,0.35,1.25,1.7,1.8,2),
        .init(2,0.4,1.6,2.2,2.4,2.6),
        .init(2.5,0.45,2.05,2.7,2.9,3.1),
        .init(3,0.5,2.5,3.2,3.4,3.6,6.5),
        .init(4,0.7,3.3,4.3,4.5,4.8,8,[[0.5,3.5]]),
        .init(5,0.8,4.2,5.3,5.5,5.8,10,[[0.5,4.5]]),
        .init(6,1,5,6.4,6.6,7,11,[[0.75,5.25]]),
        .init(8,1.25,6.8,8.4,9,10,15,[[1,7],[0.75,7.25]]),
        .init(10,1.5,8.5,10.5,11,12,18,[[1.25,8.8],[1,9]]),
        .init(12,1.75,10.2,13,13.5,14.5,20,[[1.5,10.5],[1.25,10.8],[1,11]]),
        .init(14,2,12,15,15.5,16.5),
        .init(16,2,14,17,17.5,18.5,26,[[1.5,14.5]]),
        .init(18,2.5,15.5,19,20,21),
        .init(20,2.5,17.5,21,22,24,33,[[2,18],[1.5,18.5]]),
        .init(22,2.5,19.5,23,24,26),.init(24,3,21,25,26,28),
        .init(27,3,24,28,30,32),.init(30,3.5,26.5,31,33,35),.init(36,4,32,37,39,42)
    ]
}

enum WizardType:String,CaseIterable,Codable {
    case custom,clearance,socket,tap,dowel
    var title:String{
        switch self{
        case .custom:return "自定义孔"
        case .clearance:return "螺钉间隙孔"
        case .socket:return "内六角圆柱头螺钉"
        case .tap:return "直螺纹孔"
        case .dowel:return "定位销孔"
        }
    }
    var drills:[MetricDrill]{self == .socket ? MetricDrill.list.filter{$0.counterbore != nil}:MetricDrill.list}
}

struct WizardSize:Codable,Equatable {
    var type:WizardType
    var size=6.0
    var fit=1
    var pitch=1.0
    var overrideSize=false
    var drill:MetricDrill?{type.drills.first{$0.size==size}}
    var label:String{
        if type == .dowel{return "Ø"+fmt(size)+" 定位销孔"}
        if type == .tap{return "M"+fmt(size)+" × "+fmt(pitch)+" 螺纹孔"}
        return "M"+fmt(size)+(type == .socket ? " 柱形沉头孔":" 间隙孔")
    }
    func nominal()throws->Double{
        guard let drill,(0...2).contains(fit),type != .custom else{throw StatusError("请选择有效的公制孔规格。")}
        switch type{
        case .tap:
            guard let pair=drill.threads.first(where:{$0[0]==pitch}) else{throw StatusError("当前直径不适用此螺距。")}
            return pair[1]
        case .dowel:return size
        default:return drill.clearance[fit]
        }
    }
}

struct HoleStation:Identifiable,Equatable{
    var id:String
    var xy:UV
    var skipped:Bool
}
struct HoleLocations:Codable,Equatable{
    var source:String
    var geometry=true
    var construction=false
    var centers=false
    var skipped=[String]()
    var stationKeys:[String]?
    var priorCenters:[UV]?
    // Source order keeps skipped points attached when dimensions, positions or
    // row spacing change. A circle's mathematical seam is never a vertex.
    func stations(in sketch:Feature)throws->[HoleStation]{
        guard sketch.kind=="sketch",sketch.id==source,!sketch.skip else{throw StatusError("定位草图缺失、已压缩或位于孔之后。")}
        let hidden=Set(skipped)
        guard hidden.count==skipped.count,skipped.count<=256 else{throw StatusError("请检查跳过的孔位置。")}
        var result=[HoleStation]()
        func insert(_ id:String,_ uv:UV)throws{
            guard abs(uv.x)<1e6,abs(uv.y)<1e6 else{throw StatusError("孔中心坐标超出范围。")}
            if result.contains(where:{($0.xy-uv).mag<1e-6}){return}
            guard result.count<256 else{throw StatusError("定位草图最多支持 256 个不同位置。")}
            result.append(HoleStation(id:id,xy:uv,skipped:hidden.contains(id)))
        }
        for (i,p) in (sketch.sketchPins ?? []).enumerated(){try insert("p"+String(i),p)}
        if (geometry || centers) && sketch.profileIndex != 9 {
            let network=try sketch.unifiedNetwork()
            for (i,edge) in network.edges.enumerated() where !edge.guide || construction{
                let curve=network.curve(edge)
                if geometry && !curve.isCircle && !curve.infinite{
                    try insert("e"+String(i)+"a",curve.a)
                    try insert("e"+String(i)+"b",curve.b)
                }
                if centers,let c=curve.center{try insert("c"+String(i),c)}
            }
        }
        let keys=result.map(\.id)
        guard hidden.isSubset(of:Set(keys)) else{throw StatusError("已跳过的孔位置不再存在，请先恢复该位置。")}
        if !skipped.isEmpty,let stationKeys{
            guard keys==stationKeys else{throw StatusError("定位点数量或类型已变，请先恢复跳过的孔位，再修改草图。")}
            if let priorCenters,priorCenters.count==result.count{
                for i in result.indices where result[i].skipped{
                    if let j=result.firstIndex(where:{($0.xy-priorCenters[i]).mag<1e-6}),i != j{
                        throw StatusError("原来跳过的孔位已被其他定位点占用，请先恢复孔位。")
                    }
                }
            }
        }
        return result
    }
}
extension Feature {
    var usesHoleSpec:Bool{wizardSize != nil || holeLocations != nil || (kind=="hole" && ["nearBore","farBore","headGap","bottomBore"].contains{p[$0] != nil})}
    var holeCount:Int{holeLayout==2 ? points.count:holeLayout==1 ? 4:1}
    var openingDiameter:Double{holeHeader==0 ? p["d"] ?? 4:p["head"] ?? 8}
    var actualRecess:Double{(p["recess"] ?? 2)+(p["headGap"] ?? 0)}
    var holeLabel:String{
        let title=wizardSize?.label ?? (holeHeader==2 ? "锥形沉头孔":holeHeader==1 ? "柱形沉头孔":"直孔")
        return (holeCount>1 ? String(holeCount)+" × ":"")+title+" · Ø"+fmt(p["d"] ?? 4)
    }

    mutating func applySize(_ choice:WizardSize)throws{
        if choice.type == .custom{
            if let old=wizardSize,old.label==name{name=tool("hole").title}
            wizardSize=nil;p["threadDepth"]=nil;return
        }
        var next=choice
        guard let drill=next.drill else{throw StatusError("找不到这个孔规格。")}
        let d=try next.nominal()
        if wizardSize?.label==name || name==tool("hole").title || name.isEmpty{name=next.label}
        if !next.overrideSize{
            p["slotHole"]=0
            p["d"]=d
            if next.type == .socket {
                p["head"]=drill.counterbore;p["cone"]=0;p["recess"]=next.size
            }else{p["head"]=0;p["cone"]=0;p["headGap"]=nil;p["bottomBore"]=nil}
        }
        if next.type == .tap || next.type == .dowel{
            p["slotHole"]=0;p["head"]=0;p["cone"]=0;p["headGap"]=nil;p["bottomBore"]=nil
        }
        if next.type == .tap{
            let expected=next.size*1.5
            if wizardSize?.type != .tap || wizardSize?.size != next.size || p["threadDepth"]==nil{
                p["threadDepth"]=expected
                p["depth"]=max(p["depth"] ?? 0,expected+2*next.pitch)
            }
        }else{p["threadDepth"]=nil;next.pitch=drill.pitch}
        if let bore=p["nearBore"],bore<=openingDiameter{p["nearBore"]=openingDiameter+1}
        for key in ["bottomBore","farBore"]{
            if let bore=p[key],bore<=d{p[key]=d+1}
        }
        wizardSize=next
    }
    func checkWizard()throws{
        guard usesHoleSpec else{return}
        guard kind=="hole",let d=p["d"],d>0 else{throw StatusError("无效的异型孔直径。")}
        if let spec=wizardSize{
            let nominal=try spec.nominal()
            if !spec.overrideSize{
                guard abs(nominal-d)<1e-7 else{throw StatusError("孔径由规格决定，请先打开「自定义大小」。")}
                if spec.type == .socket{
                    guard holeHeader==1,p["head"]==spec.drill?.counterbore,p["recess"]==spec.size else{
                        throw StatusError("沉头尺寸由规格决定，请先打开「自定义大小」。")
                    }
                }else if holeHeader>0{throw StatusError("请先打开「自定义大小」，再添加沉头。")}
            }
            if spec.type == .tap {
                guard d<spec.size,p["slotHole"] != 1,holeHeader==0 else{throw StatusError("螺纹底孔应小于公称直径，且不能为槽口或沉头孔。")}
                let length=p["threadDepth"] ?? 0
                if p["through"]==0{
                    let angle=(p["pointAngle"] ?? 118)*Double.pi/360
                    let extra=p["tipIncluded"]==1 && p["drillPoint"]==1 ? d/(2*tan(angle)):0
                    guard length>0,length<=(p["depth"] ?? 0)-extra+1e-7 else{throw StatusError("螺纹深度须大于零且不能超过底孔的直段深度。")}
                }
            }
        }
        if holeLocations != nil && (holeLayout != 2 || points.isEmpty){
            throw StatusError("定位草图没有可用孔中心，请恢复至少一个位置。")
        }
    }
    func holeRows(_ doc:Project)throws->[HoleStation]{
        guard let layout=holeLocations,let sketch=earlier(in:doc).first(where:{$0.id==layout.source}) else{
            throw StatusError("请选择此特征之前的定位草图。")
        }
        return try layout.stations(in:sketch)
    }
    mutating func positionHoles(_ layout:HoleLocations,sketch:Feature)throws{
        guard kind=="hole",sketchID==nil else{throw StatusError("请选择异型孔。")}
        let stations=try layout.stations(in:sketch)
        guard !stations.isEmpty else{throw StatusError("草图中没有可定位的点或端点。")}
        clearMount();planeID=nil
        basis=sketch.basis
        let axis=Int(exactly:sketch.p["axis"] ?? 0) ?? 0
        guard (0...2).contains(axis) else{throw StatusError("定位草图基准无效。")}
        p["axis"]=Double(axis)
        for key in ["du","dv","x","y","z"]{p[key]=0}
        if basis.isEmpty{
            let n=["z","y","x"][axis];p[n]=sketch.p[n] ?? 0
        }else{
            for key in ["x","y","z"]{p[key]=sketch.p[key] ?? 0}
        }
        setHoleLayout(2)
        points=stations.filter{!$0.skipped}.map{[$0.xy.x,$0.xy.y]}
        var attached=layout
        attached.stationKeys=layout.skipped.isEmpty ? nil:stations.map(\.id)
        attached.priorCenters=layout.skipped.isEmpty ? nil:stations.map(\.xy)
        holeLocations=attached
    }
    mutating func detachHoles(from sketch:Feature?){
        holeLocations=nil
        if let sketch,let owner=sketch.supportID,let side=sketch.p["supportFace"],owner==target,
           let n=Int(exactly:side),n>=0,basis==sketch.basis{
            mount(on:Pick(id:owner,face:n))
            if let link=sketch.shapeLinks?["supportFace"]{shapeLinks=["supportFace":link]}
        }
    }
}
