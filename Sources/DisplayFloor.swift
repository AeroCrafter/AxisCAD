import AppKit
import SceneKit
import CoreImage

extension OrbitView{
    private static let shadowBlur=CIContext(options:[.cacheIntermediates:false])
    // Render the part's actual projected triangles into a transparent texture
    // once per rebuild. The plane stays in model space as the camera orbits.
    func updateGround(){
        let source=Array(renderMemo.values)
        guard !source.isEmpty else{ground.geometry=nil;return}
        var lo=Array(repeating:Double.infinity,count:3),hi=lo.map{-$0}
        var triangles=0
        for part in source{
            for i in 0..<3{lo[i]=min(lo[i],part.lo[i]);hi[i]=max(hi[i],part.hi[i])}
            triangles+=(part.surf["verts"] as? Data)?.count ?? 0
        }
        let dim=max(hi[0]-lo[0],hi[1]-lo[1],hi[2]-lo[2])
        guard dim>1e-6,triangles>0,triangles<36*150000 else{ground.geometry=nil;return}
        let side=dim*1.75
        let x0=(lo[0]+hi[0])*0.5,y0=(lo[1]+hi[1])*0.5
        let px=768
        guard let ctx=CGContext(data:nil,width:px,height:px,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return}
        ctx.setShouldAntialias(false)
        ctx.setFillColor(red:0.05,green:0.05,blue:0.06,alpha:1)
        let factor=Double(px)/side
        let half=Double(px)*0.5
        for part in source{
            guard let data=part.surf["verts"] as? Data else{continue}
            data.withUnsafeBytes{raw in
                let a=raw.bindMemory(to:Float.self)
                func project(_ i:Int)->CGPoint{
                    let height=Double(a[i+2])-lo[2]
                    let x=Double(a[i])-x0-height*0.045
                    let y=Double(a[i+1])-y0-height*0.035
                    return CGPoint(x:x*factor+half,y:y*factor+half)
                }
                for i in stride(from:0,to:a.count-8,by:9){
                    let p=project(i),q=project(i+3),r=project(i+6)
                    if (q.x-p.x)*(r.y-p.y)-(q.y-p.y)*(r.x-p.x)<=0 {continue}
                    ctx.move(to:p);ctx.addLine(to:q);ctx.addLine(to:r)
                    ctx.closePath();ctx.fillPath()
                }
            }
        }
        guard let image=ctx.makeImage() else{return}
        let mask=CIImage(cgImage:image)
        let blur=mask.applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:6.0])
        guard let soft=Self.shadowBlur.createCGImage(blur,from:mask.extent) else{return}
        let panel=SCNPlane(width:side,height:side),m=SCNMaterial()
        m.lightingModel = .constant;m.diffuse.contents=soft;m.transparency=0.22
        m.writesToDepthBuffer=false;m.blendMode = .alpha
        panel.materials=[m];ground.geometry=panel
        ground.position=SCNVector3(x0,y0,lo[2]-dim*0.0004)
        ground.renderingOrder=1
        keyLight.position=SCNVector3(x0+dim*1.5,y0-dim*1.4,lo[2]+dim*5)
        keyLight.look(at:SCNVector3(x0,y0,lo[2]))
    }
}
