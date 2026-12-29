import AppKit
import simd

// Each component is the sign of a world axis. The 26 combinations represent
// six principal planes, twelve edges and eight corners of a chamfered cube.
struct ViewDirection: Hashable {
    let x:Int, y:Int, z:Int
    init(_ x:Int,_ y:Int,_ z:Int){self.x=x;self.y=y;self.z=z}
    init?(_ code:String){
        let v=code.compactMap(\.wholeNumberValue)
        guard v.count==3,v.allSatisfy({(0...2).contains($0)}),code != "111",code.count==3 else{return nil}
        self.init(v[0]-1,v[1]-1,v[2]-1)
    }
    var code:String { "\(x+1)\(y+1)\(z+1)" }
    var rank:Int { abs(x)+abs(y)+abs(z) }
    var sign:SIMD3<Double> { SIMD3(Double(x),Double(y),Double(z)) }
    var name:String{
        if let i=Self.standard.firstIndex(of:self){return Studio.viewNames[i]}
        return (x==0 ? "":x<0 ? "左":"右")+(y==0 ? "":y<0 ? "前":"后")+(z==0 ? "":z<0 ? "下":"上")+"视"
    }
    func normal(style:Int)->SIMD3<Double>{
        if rank==3 {
            if style==1{return simd_normalize(sign*SIMD3(0.5,1,0.5))}
            if style==2{return simd_normalize(sign*SIMD3(0.42,1,0.7))}
        }
        return simd_normalize(sign)
    }
    var up:SIMD3<Double>{x==0 && y==0 ? SIMD3(0,Double(z),0):SIMD3(0,0,1)}
    static let standard=[ViewDirection(0,-1,0),ViewDirection(0,1,0),ViewDirection(-1,0,0),
                         ViewDirection(1,0,0),ViewDirection(0,0,1),ViewDirection(0,0,-1),ViewDirection(1,-1,1)]
    static let all:[ViewDirection] = {
        var result=[ViewDirection]()
        for i in -1...1 { for j in -1...1 { for k in -1...1 where i != 0 || j != 0 || k != 0 {
            result.append(ViewDirection(i,j,k))
        }}}
        return result
    }()
}

struct SelectorFace {
    let direction: ViewDirection
    let outline: NSBezierPath
    let center: CGPoint
    let offset: Bool

    static func build(_ box:CGRect,rear:Bool)->[SelectorFace] {
        let u=simd_normalize(SIMD3(1.0,1.0,0.0))
        let n=simd_normalize(SIMD3(1.0,-1.0,1.0))
        let v=simd_cross(n,u)
        let scale=Double(min(box.width,box.height))*0.245
        var data=[SIMD3<Double>]()
        for vertex in ViewDirection.all where vertex.rank==3 {
            for axis in 0...2 {
                var point=vertex.sign*0.70;point[axis]=vertex.sign[axis];data.append(point)
            }
        }
        var faces=[SelectorFace]()
        for dir in ViewDirection.all {
            let dot=simd_dot(dir.sign,n)
            let separate=dir.rank==1 && dot<0 && !rear
            if !(separate || (rear ? dot < -1e-6 : dot > 1e-6)) {
                // Silhouette edges are seen exactly edge-on. Give them a narrow
                // pickable bevel just outside the projected edge.
                if dir.rank != 2 || abs(dot)>1e-6{continue}
            }
            let vector=dir.sign
            let limit=1.0+0.70*Double(dir.rank-1)
            let points=data.filter{abs(simd_dot($0,vector)-limit)<1e-7}
            let c=points.reduce(SIMD3<Double>(repeating:0),+)/Double(points.count)
            func project(_ p:SIMD3<Double>)->CGPoint{
                var a=simd_dot(p,u),b=simd_dot(p,v)
                if separate {
                    a=simd_dot(c,u)*2.12+simd_dot(p-c,u)*0.53
                    b=simd_dot(c,v)*2.12+simd_dot(p-c,v)*0.53
                }else if abs(dot)<1e-6 {
                    let delta=0.075*simd_dot(n,p-c)
                    a+=delta*simd_dot(vector,u);b+=delta*simd_dot(vector,v)
                }
                return CGPoint(x:box.midX+a*scale,y:box.midY+b*scale)
            }
            let center=project(c)
            let ordered=points.map(project).sorted{
                atan2($0.y-center.y,$0.x-center.x) < atan2($1.y-center.y,$1.x-center.x)
            }
            let path=NSBezierPath()
            if let first=ordered.first {path.move(to:first);for p in ordered.dropFirst(){path.line(to:p)};path.close()}
            faces.append(SelectorFace(direction:dir,outline:path,center:center,offset:separate))
        }
        return faces.sorted{ $0.direction.rank<$1.direction.rank }
    }

    static func draw(_ faces:[SelectorFace],selected:ViewDirection?){
        for face in faces {
            let hover=face.direction==selected
            if hover {
                let gradient = ["117BC7","85D5FF","1689D9"].map{rgb($0).withAlphaComponent(0.57)}
                NSGradient(colors:gradient)?.draw(in:face.outline,angle:48)
            }else{
                (face.offset ? NSColor(white:0.34,alpha:0.5):NSColor(white:0.96,alpha:0.14)).setFill()
                face.outline.fill()
            }
            (hover ? rgb("064EAA"):NSColor(white:0.19,alpha:0.73)).setStroke()
            face.outline.lineWidth=hover ? 1.6:0.85
            face.outline.stroke()
        }
    }
}

// Optional local image theme. Neither maps nor third-party bitmaps are
// required by the built-in geometrical selector.
final class DirectionTheme {
    let folder:URL
    let mask:NSBitmapImageRep
    let idle:NSImage
    let tag:String
    let keys:[Int:ViewDirection]
    private var hover=[ViewDirection:NSImage]()
    static let normal=DirectionTheme("front"),rear=DirectionTheme("rear")
    init?(_ prefix:String) {
        guard ProcessInfo.processInfo.environment["AXIS_BUILTIN_ICONS"] != "1" else{return nil}
        let path=CommandImages.directory.appendingPathComponent("Orientation",isDirectory:true)
        func url(_ suffix:String)->URL {path.appendingPathComponent(prefix+suffix)}
        guard let contents=try? Data(contentsOf:url(".json")),contents.count<8192,
              let table=try? JSONDecoder().decode([String:String].self,from:contents),
              let bytes=try? Data(contentsOf:url("-mask.png")),
              let map=NSBitmapImageRep(data:bytes),map.pixelsWide>0,map.pixelsHigh>0,
              map.bitsPerSample==8,(3...4).contains(map.samplesPerPixel),
              let image=NSImage(contentsOf:url(".png")) else{return nil}
        var lookup=[Int:ViewDirection]()
        for (word,code) in table {
            if let key=Int(word,radix:16),let direction=ViewDirection(code){lookup[key]=direction}
        }
        guard lookup.count>=6 else{return nil}
        folder=path;mask=map;idle=image;keys=lookup;tag=prefix
    }
    func direction(at point:CGPoint,in frame:CGRect)->ViewDirection?{
        guard frame.contains(point),frame.width>0,frame.height>0 else{return nil}
        let x=min(mask.pixelsWide-1,Int(CGFloat(mask.pixelsWide)*(point.x-frame.minX)/frame.width))
        let y=min(mask.pixelsHigh-1,Int(CGFloat(mask.pixelsHigh)*(frame.maxY-point.y)/frame.height))
        var samples=[Int](repeating:0,count:4)
        mask.getPixel(&samples,atX:x,y:y)
        return keys[(samples[0]<<16)|(samples[1]<<8)|samples[2]]
    }
    func sprite(_ dir:ViewDirection?)->NSImage{
        guard let dir else{return idle}
        if let img=hover[dir]{return img}
        let img=NSImage(contentsOf:folder.appendingPathComponent(tag+"-"+dir.code+".png")) ?? idle
        hover[dir]=img
        return img
    }
}
