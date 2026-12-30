import SceneKit
import AppKit
import simd

extension NativeMouseView {
    var hasGuide:Bool {model?.owner?.peekPlanes==true || model?.firstPoint != nil || mark != nil}
    func drawNativeGuides(){
        guard let model else{return}
        let view=projection
        if model.owner?.peekPlanes==true {
            let basis=displayAxes.map{$0*radius*0.68}
            for (u,v,name) in [(0,1,"前视基准面"),(0,2,"上视基准面"),(2,1,"右视基准面")]{
                let a=basis[u],b=basis[v]
                let path=NSBezierPath()
                path.move(to:view.project(a+b))
                for p in [b-a,-a-b,a-b]{path.line(to:view.project(p))}
                path.close()
                rgb("4684BE").withAlphaComponent(0.06).setFill();path.fill()
                rgb("4386C0").setStroke();path.stroke()
                (name as NSString).draw(at:view.project(b-a),withAttributes:[.foregroundColor:rgb("1A548C"),.font:NSFont.systemFont(ofSize:11)])
            }
        }
        if let a=model.firstPoint ?? mark {
            let p=view.project(a)
            if let b=mark,model.firstPoint != nil {
                let q=view.project(b)
                let path=NSBezierPath();path.move(to:p);path.line(to:q)
                path.lineWidth=1.5;rgb("0567BF").setStroke();path.stroke()
                let length=String(format:"%.4f mm",simd_distance(a,b))
                (length as NSString).draw(at:CGPoint(x:(p.x+q.x)*0.5,y:(p.y+q.y)*0.5+4),
                    withAttributes:[.foregroundColor:rgb("105391"),.backgroundColor:NSColor.white,.font:NSFont.systemFont(ofSize:12)])
            }
            for point in [model.firstPoint,mark].compactMap({$0}){
                let p=view.project(point)
                let circle=NSBezierPath(ovalIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8))
                rgb("FF9B18").setFill();circle.fill();NSColor.white.setStroke();circle.stroke()
            }
        }
    }

    // Only snap to saved boundary indices. A diagonal in the display
    // triangulation is not a model edge. Distances here are mesh distances.
    private func snap(_ hit:SCNHitTestResult,_ filter:SelectionFilter)->SIMD3<Double>?{
        let h=hit.worldCoordinates,point=SIMD3<Double>(h.x,h.y,h.z)
        guard filter == .vertex || filter == .edge else{return point}
        guard let g=hit.node.geometry,let source=g.sources(for:.vertex).first,source.usesFloatComponents,
              source.bytesPerComponent==4,source.componentsPerVector>=3,source.dataStride>=12 else{return nil}
        let transform=hit.node.simdWorldTransform
        var best=10/max(0.000001,projection.scale),result:SIMD3<Double>?
        let bytes=source.data,offset=source.dataOffset,stride=source.dataStride,count=source.vectorCount
        bytes.withUnsafeBytes{(vertices:UnsafeRawBufferPointer) in
            func vertex(_ i:Int)->SIMD3<Double>?{
                let start=offset+stride*i
                guard i<count,start>=0,start+12<=vertices.count else{return nil}
                let p=vertices.loadUnaligned(fromByteOffset:start,as:SIMD2<Float>.self)
                let z=vertices.loadUnaligned(fromByteOffset:start+8,as:Float.self)
                let v=transform*SIMD4<Float>(p.x,p.y,z,1)
                return SIMD3(Double(v.x),Double(v.y),Double(v.z))
            }
            for e in g.elements where e.primitiveType == .line && e.bytesPerIndex==4{
                e.data.withUnsafeBytes{(indices:UnsafeRawBufferPointer) in
                    for k in 0..<min(e.primitiveCount,indices.count/8){
                        let pair=indices.loadUnaligned(fromByteOffset:k*8,as:SIMD2<UInt32>.self)
                        guard let a=vertex(Int(pair.x)),let b=vertex(Int(pair.y)) else{continue}
                        let v=b-a
                        var t=simd_dot(point-a,v)/max(1e-18,simd_length_squared(v))
                        t=filter == .vertex ? (t<0.5 ? 0:1):min(1,max(0,t))
                        let q=a+t*v,d=simd_distance(point,q)
                        if d<best{result=q;best=d}
                    }
                }
            }
        }
        return result
    }
    func pickPoint(_ hit:SCNHitTestResult)->Bool{
        guard let model else{return false}
        let filter=model.owner?.selectionFilter ?? .none
        guard let point=snap(hit,filter) else{
            model.status="未拾取到已保存的边线或顶点。按 F6 清除过滤器。"
            return false
        }
        if model.measuring{
            if let a=model.firstPoint,mark==nil{
                mark=point
                let d=point-a
                model.status=String(format:"显示网格距离 %.4f mm    ΔX %.4f    ΔY %.4f    ΔZ %.4f    ·    Esc 退出",simd_length(d),d.x,d.y,d.z)
            }else{
                model.firstPoint=point;mark=nil;model.status="测量 · 选择第二个点"
            }
            guides.needsDisplay=true;return false
        }
        mark=filter == .vertex || filter == .edge ? point:nil
        guides.needsDisplay=true
        return true
    }
}
