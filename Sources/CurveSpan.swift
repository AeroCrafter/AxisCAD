import Foundation

/// The 2D source is never replaced by a polyline. Samples are display-only,
/// regenerated on demand and deliberately omitted from the document.
struct CurveSpan:Equatable,Codable {
    let kind:Int
    let data:[Double]
    var start=0.0
    var end=1.0
    var record:[Double]{[Double(kind),start,end]+data}
    private final class Preview:NSObject{
        let points:[UV]
        let length:Double
        init(_ points:[UV]){
            self.points=points
            self.length=zip(points,points.dropFirst()).reduce(0){$0+($1.0-$1.1).mag}
        }
    }
    private static let cache:NSCache<NSData,Preview>={
        let c=NSCache<NSData,Preview>();c.countLimit=128;return c
    }()
    private func query(_ args:Dict)->Dict{
        var q=args;q["action"]="trimCurve";q["source"]=record
        return AxisKernel().request(q)
    }
    private var preview:Preview{
        let key=record.withUnsafeBytes{NSData(bytes:$0.baseAddress,length:$0.count)}
        if let old=Self.cache.object(forKey:key){return old}
        let result=query([:])["samples"] as? [[Double]] ?? []
        let rendered=Preview(result.map{UV($0[0],$0[1])})
        Self.cache.setObject(rendered,forKey:key)
        return rendered
    }
    var samples:[UV]{preview.points}
    var length:Double{preview.length}
    func point(_ t:Double)->UV{
        let u=start+(end-start)*t
        if let p=query(["t":u])["point"] as? [Double]{return UV(p[0],p[1])}
        return UV(repeating:.nan)
    }
    func fraction(_ p:UV)->Double {
        guard let u=query(["pick":[p.x,p.y]])["t"] as? Double else{return 0}
        let delta=(start<end ? u-start:start-u).truncatingRemainder(dividingBy:1)
        return (delta<0 ? delta+1:delta)/abs(end-start)
    }
    func hits(_ c:PlanarCurve)->[UV]{
        let points=query(["other":c.record])["hits"] as? [[Double]] ?? []
        return points.map{UV($0[0],$0[1])}
    }
    func range(_ a:Double,_ b:Double)->Self{
        Self(kind:kind,data:data,start:start+(end-start)*a,end:start+(end-start)*b)
    }
    func verify()throws{
        guard [2,4,9].contains(kind),data.count<=8192,data.allSatisfy({$0.isFinite && abs($0)<1e6}),
              start.isFinite,end.isFinite,abs(start-end)>1e-10,abs(start-end)<=1+1e-8,
              abs(start)<1e6,abs(end)<1e6,let a=samples.first,let b=samples.last,
              a.x.isFinite,b.x.isFinite,length>1e-6 else{throw StatusError("剪裁后的曲线区间无效。")}
    }
}
