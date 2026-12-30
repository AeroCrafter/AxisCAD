import SwiftUI

// One record per loop, carried with the loop when it becomes the active contour.
// Construction curves and original (virtual) vertices remain editable.
struct SketchDetail:Codable,Equatable {
    var id=UUID()
    var boundary:BoundaryLocation?
    var construction=false
    var radii=[Int:Double]()
    var virtualCorners=false
    var individual=false
    var source:UUID?
    var pair:UUID?
    var distance=0.0
    var showDistance=false
    var dimensionLabels:[String:UV]?
}

struct SketchCorner {
    let vertex:CGPoint, entry:CGPoint, mid:CGPoint, exit:CGPoint, radius:Double
    var record:[Double]{[entry.x,entry.y,mid.x,mid.y,exit.x,exit.y,radius]}

    func arcDistance(_ p:CGPoint)->Double{
        guard radius>0 else{return .infinity}
        // Project onto the circle only inside the angular span of the arc.
        let dx=mid.x-(entry.x+exit.x)/2,dy=mid.y-(entry.y+exit.y)/2
        let length=hypot(dx,dy)
        guard length>1e-12 else{return .infinity}
        let u=dx/length,v=dy/length
        let cx=mid.x-u*radius,cy=mid.y-v*radius
        let x=p.x-cx,y=p.y-cy,d=hypot(x,y)
        if (x*u+y*v)*radius>=d*((entry.x-cx)*u+(entry.y-cy)*v){return abs(d-radius)}
        return min(hypot(p.x-entry.x,p.y-entry.y),hypot(p.x-exit.x,p.y-exit.y))
    }
    func distance(_ p:CGPoint,to next:SketchCorner)->Double{
        let x=p.x-exit.x,y=p.y-exit.y,dx=next.entry.x-exit.x,dy=next.entry.y-exit.y
        let t=max(0,min(1,(x*dx+y*dy)/max(1e-12,dx*dx+dy*dy)))
        return min(arcDistance(p),hypot(x-t*dx,y-t*dy))
    }
}

extension Feature {
    var construction:Bool{detail?.construction==true}
    var linkedOffset:Bool{detail?.source != nil}
    var hasRounds:Bool{detail?.radii.isEmpty==false}
    var corners:[CGPoint]{
        switch profileIndex {
        case 0:
            let w=(p["w"] ?? 45)/2,h=(p["h"] ?? 28)/2
            return [.init(x:-w,y:-h),.init(x:w,y:-h),.init(x:w,y:h),.init(x:-w,y:h)]
        case 3:return points.compactMap{$0.count<2 ? nil:CGPoint(x:$0[0],y:$0[1])}
        case 7:
            let t=CGAffineTransform(rotationAngle:rotation)
            return regularVertices().map{$0.applying(t)}
        default:return []
        }
    }
    // Preserve the original line intersection as the constraint point. Compute
    // both tangent points and an interior point for the exact OCCT circular arc.
    func cornerGeometry()throws->[SketchCorner]{
        let points=corners,n=points.count,radii=detail?.radii ?? [:]
        guard n>=3,n<=512,radii.keys.allSatisfy(points.indices.contains) else{
            throw StatusError("圆角需要闭合的直边轮廓，请检查原顶点。")
        }
        var result=[SketchCorner](),cuts=[Double]()
        for i in points.indices{
            let v=points[i],a=points[(i+n-1)%n],b=points[(i+1)%n]
            guard let r=radii[i] else{
                result.append(.init(vertex:v,entry:v,mid:v,exit:v,radius:0));cuts.append(0);continue
            }
            let u=SIMD2<Double>(a.x-v.x,a.y-v.y),w=SIMD2<Double>(b.x-v.x,b.y-v.y)
            let lu=hypot(u.x,u.y),lw=hypot(w.x,w.y)
            guard (0.001..<1e6).contains(r),lu>1e-6,lw>1e-6 else{throw StatusError("请检查半径和相邻边长度。")}
            let left=u/lu,right=w/lw,bisector=left+right
            let halfCos=hypot(bisector.x,bisector.y)/2
            let halfSin=hypot(left.x-right.x,left.y-right.y)/2
            guard halfSin>1e-7,halfCos>1e-7 else{throw StatusError("共线边无法添加圆角。")}
            let cut=r*halfCos/halfSin
            func point(_ d:SIMD2<Double>)->CGPoint{.init(x:v.x+d.x,y:v.y+d.y)}
            let arcMid=point(bisector*(r*halfCos/(2*halfSin*(1+halfSin))))
            result.append(.init(vertex:v,entry:point(left*cut),mid:arcMid,exit:point(right*cut),radius:r))
            cuts.append(cut)
        }
        for i in points.indices{
            let j=(i+1)%n
            guard cuts[i]+cuts[j]<hypot(points[i].x-points[j].x,points[i].y-points[j].y)-1e-6 else{
                throw StatusError("半径过大，第 \(i+1) 条边没有足够长度。")
            }
        }
        return result
    }

    func contourRecord()throws->Dict{
        var record:Dict=["p":p,"points":points,"basis":basis,"construction":construction]
        if hasRounds{record["rounds"]=try cornerGeometry().map(\.record)}
        return record
    }
    // The reference never points to an array index. A contour can move between
    // the sketch's active slot and its siblings without changing the relationship.
    mutating func resolveOffsets()throws{
        guard detail != nil || contours?.contains(where:{$0.detail != nil})==true else{return}
        var loops=[SketchContour(self)]+(contours ?? [])
        var ids=[UUID:Int]()
        for (i,loop) in loops.enumerated(){
            if let key=loop.detail?.id{
                guard ids[key]==nil else{throw StatusError("草图中存在重复的轮廓标识。")}
                ids[key]=i
            }
        }
        for i in loops.indices{
            guard let data=loops[i].detail,let source=data.source else{continue}
            guard let j=ids[source],loops[j].detail?.source==nil else{
                throw StatusError("等距轮廓的原始轮廓缺失。请先解除等距关系。")
            }
            var revised=try loops[j].feature(basis).offsetGeometry(by:data.distance)
            var updated=data
            updated.radii=revised.detail?.radii ?? [:]
            updated.individual=revised.detail?.individual ?? false
            revised.detail=updated
            loops[i]=SketchContour(revised)
        }
        for loop in loops where loop.detail?.radii.isEmpty==false{_=try loop.feature(basis).cornerGeometry()}
        let first=loops.removeFirst()
        if linkedOffset{
            for k in profileKeys{p[k]=first.p[k]}
            detail=first.detail;points=first.points;relations=first.relations
        }
        contours=loops.isEmpty ? nil:loops
    }

    mutating func changeOffset(_ distance:Double?)throws{
        guard var data=detail,let source=data.source else{throw StatusError("请选择等距轮廓。")}
        if let pair=data.pair,var others=contours{
            for i in others.indices where others[i].detail?.pair==pair && others[i].detail?.source==source{
                if let distance{others[i].detail?.distance = -distance}
                else{others[i].detail?.pair=nil}
            }
            contours=others
        }
        if let distance{data.distance=distance}
        else{data.source=nil;data.pair=nil;data.showDistance=false}
        detail=data
        try resolveOffsets()
    }
    func offsetGeometry(by distance:Double)throws->Feature{
        guard distance.isFinite,abs(distance)>=0.001,abs(distance)<1e6 else{throw StatusError("等距距离必须大于零。")}
        var copy=self
        copy.contours=nil
        switch profileIndex{
        case 0:
            copy.p["w"]=(p["w"] ?? 45)+2*distance
            copy.p["h"]=(p["h"] ?? 28)+2*distance
        case 1,6,7:
            let ratio=profileIndex==7 ? cos(Double.pi/Double(polygonSides)):1
            copy.p["d"]=(p["d"] ?? 10)+2*distance/ratio
        default:throw StatusError("请选择矩形、圆、直槽口或正多边形。")
        }
        let keys=profileIndex==0 ? ["w","h"]:["d"]
        guard keys.allSatisfy({(0.001..<1e6).contains(copy.p[$0] ?? 0)}) else{throw StatusError("等距后轮廓消失或过大。")}
        if let radii=detail?.radii,!radii.isEmpty{
            let changed=radii.mapValues{$0+distance}
            guard changed.values.allSatisfy({$0>=0.001}) else{throw StatusError("向内等距距离须小于最小圆角半径。")}
            copy.detail?.radii=changed
            _=try copy.cornerGeometry()
        }
        return copy
    }
}

struct SketchAdjustment {
    var command=""
    var distance=2.0,reverse=false,both=false,baseConstruction=false,offsetConstruction=false,addDimension=true
    var radius=4.0,selected=Set<Int>(),individual=false,virtualCorners=false
    var individualRadii=[Int:Double]()
    var active:Bool{!command.isEmpty}
    var rounding:Bool{command=="sketchFillet"}
    mutating func toggle(_ i:Int){
        if !selected.insert(i).inserted{selected.remove(i)}
    }
    func applying(to f:Feature)throws->Feature{
        guard active else{return f}
        guard !f.linkedOffset else{throw StatusError("请在原始轮廓上编辑，或先解除等距关系。")}
        var result=f,data=f.detail ?? SketchDetail()
        if rounding{
            guard !selected.isEmpty || f.hasRounds else{throw StatusError("单击要添加圆角的顶点。")}
            data.radii=Dictionary(uniqueKeysWithValues:selected.map{($0,individual ? individualRadii[$0] ?? radius:radius)})
            data.virtualCorners=virtualCorners;data.individual=individual
            result.detail=data
        }else{
            var others=f.contours ?? []
            guard others.count+(both ? 2:1)<=100 else{throw StatusError("轮廓数量已达上限。")}
            guard distance>0 else{throw StatusError("请输入正距离，方向可用反向按钮调整。")}
            data.construction=baseConstruction
            result.detail=data
            others.append(SketchContour(result))
            let pair=both ? UUID():nil
            func offset(_ d:Double)throws->Feature{
                var copy=try f.offsetGeometry(by:d)
                var info=SketchDetail()
                info.source=data.id;info.pair=pair;info.distance=d;info.construction=offsetConstruction
                info.showDistance=addDimension
                copy.detail=info
                return copy
            }
            if both{others.append(SketchContour(try offset(-distance)))}
            result=try offset(!both && reverse ? -distance:distance)
            result.contours=others
        }
        try result.resolveOffsets()
        return result
    }
}

extension Project {
    static func roundedFrame()->Project{
        // The original loop is a centerline, not an extra wall.
        var guide=Feature("sketch","草图1",["profile":0,"w":88,"h":50],"","outline")
        let root=SketchDetail(construction:true,radii:[0:10,1:10,2:10,3:10])
        guide.detail=root
        let pair=UUID()
        let siblings=[3.0,-3.0].map{d in
            var copy=guide
            copy.p["w"]=88+2*d;copy.p["h"]=50+2*d
            copy.detail=SketchDetail(radii:root.radii.mapValues{$0+d},source:root.id,pair:pair,distance:d,showDistance:true)
            return SketchContour(copy)
        }
        guide.contours=siblings
        var pad=Feature("pad","凸台-拉伸1",["depth":8],"","frame")
        pad.useSketch(guide);pad.color="8998A5"
        let drill=Feature("hole","安装孔组",["z":8,"through":1,"four":1,"d":3.2,"px":60,"py":50],"frame","drill")
        return Project(features:[guide,pad,drill],revision:3)
    }
}
