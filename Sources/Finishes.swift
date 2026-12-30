import AppKit
import SceneKit
import SwiftUI

// Visual appearance is independent of density and the OCCT model.
struct Finish:Codable,Equatable {
    enum Grain:String,Codable{case smooth,brushed,matte,wood,weave}
    var title:String, color:String, metal:Double, roughness:Double, grain:Grain
    var angle=0.0, scale=1.0
    init(_ title:String,_ color:String,_ metal:Double,_ roughness:Double,_ grain:Grain = .smooth){
        self.title=title;self.color=color;self.metal=metal;self.roughness=roughness;self.grain=grain
    }
    static let library:[Finish]=[
        Finish("拉丝铝","C6CBD0",0.91,0.32,.brushed),Finish("抛光钢","CFD6DF",0.98,0.16),
        Finish("黄铜","DBA654",0.94,0.27,.brushed),Finish("紫铜","D18562",0.93,0.30),
        Finish("钛合金","8D9299",0.86,0.41,.brushed),Finish("阳极氧化","286592",0.78,0.37,.brushed),
        Finish("哑光 ABS","E6E3DC",0.0,0.64,.matte),Finish("橡胶","303237",0,0.81,.matte),
        Finish("烤漆","B73B33",0.18,0.20),Finish("陶瓷","F2F0E8",0.04,0.23),
        Finish("胡桃木","97613C",0,0.47,.wood),Finish("碳纤维","4E5359",0.38,0.30,.weave)
    ]
    static func plain(_ color:String)->Finish{ Finish("纯色",color,0,0.75) }
    var valid:Bool{
        (0...1).contains(metal) && (0.06...1).contains(roughness) &&
        (0.1...10).contains(scale) && (-360...360).contains(angle)
    }
}

// A diffuse display color is not a material or an appearance feature.
// Older projects used A5AFBE as their default RGB. Only an explicit paint
// operation may supply grain, metalness or reflection.
enum ModelShading {
    static let standard="B3B3B3"
    static func isDefault(_ color:String)->Bool{color==standard || color=="A5AFBE"}
    static func material(_ color:String)->SCNMaterial {
        let m=SCNMaterial()
        m.lightingModel = .lambert
        m.isDoubleSided=true
        m.diffuse.contents=rgb(color)
        m.specular.contents=NSColor.black
        return m
    }
}

struct Look:Equatable {
    let baseColor:String
    var body:Finish?
    var faces:[Int:Finish]=[:]
    mutating func apply(_ op:Feature){
        guard !op.skip else{return}
        var next=op.finish ?? Finish.plain(op.color)
        next.color=op.color
        if op.p["faceOnly"]==1,let face=op.p["face"],face>=0,face<1e6{
            faces[Int(face)]=next
        }else{
            body=next;faces.removeAll()
        }
    }
}

extension Project {
    func shading(_ color:String)->String {
        ModelShading.isDefault(color) ? documentProperties.shading:color
    }
    func look(_ piece:Piece,editing:String?=nil,draft:Feature?=nil)->Look {
        // The kernel has already composited whole-body color changes. Start
        // from the generating feature so cancel and suppression restore it.
        var owner=piece.id,chain=[Feature]()
        for op in activeFeatures.reversed() where !op.skip{
            if op.kind=="paint" && op.target==owner{chain.append(op)}
            if let original=op.mirrorSpec?.sourceBody(of:owner,owner:op.id){owner=original}
            if let original=op.arraySpec?.sourceBody(of:owner,owner:op.id){owner=original}
        }
        let base=features.first{$0.id==owner}?.color ?? piece.color
        var result=Look(baseColor:shading(base))
        for op in chain.reversed(){result.apply(op.id==editing ? draft ?? op : op)}
        if editing==nil,let op=draft,op.kind=="paint",op.target==piece.id,op.finish != nil{result.apply(op)}
        return result
    }
}

extension Studio {
    func look(_ piece:Piece, preview:Bool=true)->Look{
        doc.look(piece,editing:editing,draft:preview ? draft:nil)
    }
    func hasAppearance(_ part:Piece)->Bool{
        let visible=look(part,preview:false)
        return visible.body != nil || !visible.faces.isEmpty || visible.baseColor != doc.documentProperties.shading
    }
    func removeAppearances(_ id:String){
        guard modeling,!busy,!hasCommand else{return}
        var next=doc
        let paint=Set(doc.activeFeatures.filter{$0.kind=="paint" && $0.target==id && !$0.skip}.map(\.id))
        next.features.removeAll{paint.contains($0.id)}
        if let i=next.features.firstIndex(where:{$0.id==id}),!ModelShading.isDefault(next.features[i].color){
            next.features[i].color=ModelShading.standard
        }
        if next != doc {rebuild(next)}
    }
}

struct FinishEditor:View {
    @Binding var f:Feature
    private var current:Finish {f.finish ?? .plain(f.color)}
    private func field(_ key:WritableKeyPath<Finish,Double>)->Binding<Double>{
        Binding(get:{current[keyPath:key]},set:{v in var updated=current;updated[keyPath:key]=v;f.finish=updated})
    }
    private func slider(_ title:String,_ key:WritableKeyPath<Finish,Double>,_ range:ClosedRange<Double>,_ label:String)->some View{
        HStack(spacing:6){
            Text(title).frame(width:42,alignment:.leading)
            Slider(value:field(key),in:range).controlSize(.small).accessibilityLabel(title)
            Text(label).monospacedDigit().frame(width:39,alignment:.trailing)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Caption("应用到")
            Picker("应用到",selection:Binding(get:{f.p["faceOnly"]==1},set:{only in f.p["faceOnly"]=only ? 1:0})){
                Text("整个实体").tag(false)
                Text("所选面").tag(true).disabled((f.p["face"] ?? -1)<0)
            }.pickerStyle(.segmented).labelsHidden()
            HStack{Caption("外观");Spacer();Text(f.finish?.title ?? "无外观").foregroundStyle(infoGray)}
            LazyVGrid(columns:[GridItem(.flexible(),spacing:3),GridItem(.flexible())],spacing:3){
                ForEach(Finish.library,id:\.title){v in
                    Button{
                        f.finish=v;f.name="外观 · "+v.title;f.color=v.color
                    }label:{
                        HStack(spacing:5){
                            Circle().fill(RadialGradient(colors:[.white.opacity(1-v.roughness*0.92),Color(nsColor:rgb(v.color)),.black.opacity(0.82)],center:UnitPoint(x:0.32,y:0.27),startRadius:0,endRadius:20))
                                .background(Circle().fill(Color(nsColor:rgb(v.color))))
                                .overlay(Circle().stroke(.black.opacity(0.15))).frame(width:22,height:22)
                            Text(v.title).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength:0)
                        }.frame(height:30).padding(.leading,4)
                    }.buttonStyle(ToolButtonStyle(active:current.title==v.title))
                }
            }
            Divider()
            ColorPicker("颜色",selection:Binding(get:{Color(nsColor:rgb(f.color))},set:{value in
                guard let c=NSColor(value).usingColorSpace(.sRGB) else{return}
                let code=String(format:"%02X%02X%02X",Int(round(c.redComponent*255)),Int(round(c.greenComponent*255)),Int(round(c.blueComponent*255)))
                var updated=current;updated.color=code
                f.finish=updated;f.color=code;f.name="外观 · "+updated.title
            }),supportsOpacity:false)
            slider("粗糙度",\.roughness,0.06...1,fmt(current.roughness*100,0)+"%")
            slider("金属度",\.metal,0...1,fmt(current.metal*100,0)+"%")
            if current.grain != .smooth {
                slider("比例",\.scale,0.25...4,fmt(current.scale,2)+"×")
                slider("方向",\.angle,-180...180,fmt(current.angle,0)+"°")
            }
            Text("仅改变显示效果。质量计算使用「编辑材质」中的密度。").font(.caption).foregroundStyle(infoGray).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:12))
    }
}

// Procedural, repeatable textures in millimetres. No external environment maps.
enum StudioLighting {
    private static func map(_ w:Int,_ h:Int,_ sample:(Int,Int)->(Double,Double,Double))->CGImage {
        var data=[UInt8](repeating:255,count:4*w*h)
        for y in 0..<h {for x in 0..<w {
            let (r,g,b)=sample(x,y)
            let i=4*(w*y+x)
            data[i]=UInt8(max(0,min(255,r*255)))
            data[i+1]=UInt8(max(0,min(255,g*255)))
            data[i+2]=UInt8(max(0,min(255,b*255)))
        }}
        let provider=CGDataProvider(data:Data(data) as CFData)!
        return CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                       space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
    }
    // Equirectangular studio with broad overhead windows, strip lights and dark flags.
    static let environment:CGImage=map(512,256){x,y in
        let u=Double(x)/512, v=Double(y)/256
        func band(_ t:Double,_ center:Double,_ half:Double,_ edge:Double)->Double{
            max(0,min(1,0.5+(half-abs(t-center))/edge))
        }
        let horizon=band(v,0.52,0.12,0.17)
        let large=band(u,0.27,0.13,0.045)*band(v,0.34,0.17,0.07)
        let small=band(u,0.79,0.065,0.02)*band(v,0.42,0.24,0.045)
        let edge=band(u,0.53,0.022,0.008)*band(v,0.4,0.24,0.06)
        let ceiling=band(v,0.15,0.08,0.09)
        let level=0.58-0.37*horizon+0.29*ceiling+0.15*(1-v)+0.68*large+0.72*small+0.75*edge
        return (level*0.97,level*0.99,level+0.027)
    }
    private static var surfaces=[Finish.Grain:CGImage]()
    private static func texture(_ grain:Finish.Grain)->CGImage {
        if let existing=surfaces[grain]{return existing}
        var seed:UInt32=4711
        func random()->Double {
            seed=seed &* 1664525 &+ 1013904223
            return Double(seed)/Double(UInt32.max)
        }
        let lines=(0..<512).map{_ in random()}
        let pixels=map(512,512){x,y in
            let u=Double(x)*Double.pi/256,v=Double(y)*Double.pi/256
            let noise=random()
            let l:Double
            switch grain {
            case .smooth:l=1
            case .brushed:l=0.74+0.17*lines[y]+0.05*noise+0.04*sin(3*u+171*v)
            case .matte:l=0.86+0.14*noise
            case .wood:
                let curl=sin(u+v*2)+0.36*cos(3*u-v)+0.19*sin(5*u+3*v)
                let wave=10*v+2.4*curl+0.7*sin(4*v+2*curl)
                let pores=pow(abs(sin(wave+0.1*noise)),14)
                let fibres=sin(157*v+7*curl+0.85*sin(6*u+23*v))
                l=0.85+0.035*cos(wave)-0.062*pores+0.035*fibres+0.042*lines[y]+0.02*noise
                return (l,l*0.97,l*0.94)
            case .weave:
                let warp=((x/32+y/32)%2==0)
                let t=warp ? u:v
                l=0.39+0.34*abs(sin(t*8))+0.09*cos(t*96)+(warp ? 0.15:0)+0.03*noise
            }
            return (l,l,l)
        }
        surfaces[grain]=pixels
        return pixels
    }
    static func material(_ finish:Finish)->SCNMaterial {
        if finish == .plain(finish.color){return ModelShading.material(finish.color)}
        let m=SCNMaterial()
        m.lightingModel = .physicallyBased
        m.isDoubleSided=true
        m.diffuse.contents=rgb(finish.color)
        m.metalness.contents=NSNumber(value:finish.metal)
        m.roughness.contents=NSNumber(value:finish.roughness)
        if finish.grain != .smooth {
            let layer=m.multiply
            layer.contents=texture(finish.grain)
            layer.wrapS = .repeat;layer.wrapT = .repeat
            layer.mipFilter = .linear;layer.minificationFilter = .linear;layer.magnificationFilter = .linear
            layer.maxAnisotropy=8
            let factor=CGFloat(1/finish.scale)
            layer.contentsTransform=SCNMatrix4Rotate(SCNMatrix4MakeScale(factor,factor,1),CGFloat(finish.angle*Double.pi/180),0,0,1)
        }
        return m
    }
}

extension StudioLighting {
    // Use a planar projection per triangle. Both sides of an edge use the same
    // millimetre scale, even if an adjacent face uses a different material.
    static func coordinates(_ vertices:Data,_ normals:Data)->SCNGeometrySource {
        let count=vertices.count/12
        var uv=[SIMD2<Float>](repeating:.zero,count:count)
        vertices.withUnsafeBytes{a in normals.withUnsafeBytes{b in
            let v=a.bindMemory(to:Float.self),n=b.bindMemory(to:Float.self)
            for i in stride(from:0,to:count-2,by:3){
                let j=i*3
                let x=abs(n[j]+n[j+3]+n[j+6]),y=abs(n[j+1]+n[j+4]+n[j+7]),z=abs(n[j+2]+n[j+5]+n[j+8])
                let axes=(z>=x && z>=y) ? (0,1) : x>y ? (1,2) : (0,2)
                for k in i..<(i+3){uv[k]=SIMD2(v[k*3+axes.0],v[k*3+axes.1])/42}
            }
        }}
        return SCNGeometrySource(data:uv.withUnsafeBytes{Data($0)},semantic:.texcoord,vectorCount:count,usesFloatComponents:true,componentsPerVector:2,bytesPerComponent:4,dataOffset:0,dataStride:8)
    }
}

extension OrbitView {
    // Keep contiguous runs in original triangle order, so selections map back
    // to OCCT faces after a single face receives a different material.
    func shade(_ id:String,_ node:SCNNode,_ piece:Piece,_ look:Look){
        guard let geometry=node.geometry,let ends=piece.surf["ends"] as? [Int],let total=ends.last,total>0 else{return}
        var ranges=[(Int,Int,Finish?)]()
        var cursor=0
        for index in look.faces.keys.sorted() where ends.indices.contains(index){
            let first=index==0 ? 0:ends[index-1],after=ends[index]
            if first>cursor{ranges.append((cursor,first,look.body))}
            if after>first,let finish=look.faces[index]{ranges.append((first,after,finish))}
            cursor=after
        }
        if cursor<total{ranges.append((cursor,total,look.body))}
        let offsets=ranges.map{$0.0}
        let needsUV=ranges.contains{($0.2?.grain ?? .smooth) != .smooth}
        let mapped = !geometry.sources(for:.texcoord).isEmpty
        if offsets != (faceOffsets[id] ?? [0]) || needsUV != mapped {
            let elements=ranges.map{a,b,_ in
                SCNGeometryElement(indices:Array(UInt32(a*3)..<UInt32(b*3)),primitiveType:.triangles)
            }
            var sources=geometry.sources.filter{$0.semantic != .texcoord}
            if needsUV,let vertices=piece.surf["verts"] as? Data,let normals=piece.surf["normals"] as? Data {
                sources.append(StudioLighting.coordinates(vertices,normals))
            }
            node.geometry=SCNGeometry(sources:sources,elements:elements)
            faceOffsets[id]=offsets
        }
        node.geometry?.materials=ranges.map{range in
            range.2.map(StudioLighting.material) ?? ModelShading.material(look.baseColor)
        }
        looks[id]=look
    }
}
