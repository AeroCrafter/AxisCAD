import AppKit
import SwiftUI

private let stops:[(Int,Int,Int)] = [(20,32,73),(33,81,167),(16,148,181),(51,189,164),(223,217,93),(255,143,57),(188,41,61)]
struct GasField {
    let dims:[Int],origin:[Double],dx:Double,history:[Double],raw:Data,reference:Double
    static let names=["马赫数","静压比","密度比","静温比","压力系数","X 向速度比"]
    init?(_ v:Dict){
        guard let d=v["dims"] as? [Int],d.count==3,let p=v["origin"] as? [Double],p.count==3,
              let r=v["field"] as? Data,r.count==d.reduce(1,*)*24,
              let h=v["residual"] as? [Double],!h.isEmpty,let m=v["mach"] as? Double,
              let spacing=v["dx"] as? Double else{return nil}
        dims=d;origin=p;dx=spacing;history=h;raw=r;reference=m
    }
    func sample(_ plane:Int,_ k:Int,_ frame:Double)->(CGImage,Double,Double,Double)?{
        let u=plane==2 ? 1:0,v=plane==0 ? 1:2,w=3-u-v
        let count=dims[w],cut=min(count-1,max(0,Int((Double(count-1)*frame).rounded())))
        let width=dims[u],height=dims[v],stride=[1,dims[0],dims[0]*dims[1]]
        var field=Array(repeating:Double.nan,count:width*height)
        var low=Double.infinity,high = -Double.infinity
        raw.withUnsafeBytes{buf in
            let values=buf.bindMemory(to:Float.self)
            for y in 0..<height{for x in 0..<width{
                let i=(cut*stride[w]+x*stride[u]+y*stride[v])*6
                if values[i]<0{continue}
                let pressure=Double(values[i+4]),density=Double(values[i])
                var q=0.0
                switch k {
                case 0:q=Double(values[i+5])
                case 1:q=pressure
                case 2:q=density
                case 3:q=pressure/density
                case 4:q=2*(pressure-1)/(1.4*reference*reference)
                default:q=Double(values[i+1])/reference
                }
                field[x+(height-1-y)*width]=q;low=min(low,q);high=max(high,q)
            }}
        }
        guard low.isFinite && high.isFinite else{return nil}
        var rgba=[UInt8](repeating:255,count:4*width*height)
        for (i,val) in field.enumerated() where val.isFinite {
            let u=max(0,min(5.999999,(val-low)/max(1e-9,high-low)*6)),j=Int(u),t=u-Double(j)
            let a=stops[j],b=stops[j+1]
            func mix(_ one:Int,_ two:Int)->UInt8{UInt8(Double(one)*(1-t)+Double(two)*t)}
            rgba[4*i]=mix(a.0,b.0);rgba[4*i+1]=mix(a.1,b.1);rgba[4*i+2]=mix(a.2,b.2)
        }
        guard let provider=CGDataProvider(data:Data(rgba) as CFData),
              let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:4*width,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{return nil}
        return (image,low,high,origin[w]+Double(cut)*dx)
    }
    func vtk()->Data{
        var data=Data()
        func text(_ line:String){data.append(contentsOf:(line+"\n").utf8)}
        let count=dims.reduce(1,*)
        text("# vtk DataFile Version 3.0\nAxisCAD Euler 3D, mm, speed scaled by inlet sound speed\nBINARY\nDATASET STRUCTURED_POINTS")
        text("DIMENSIONS \(dims[0]) \(dims[1]) \(dims[2])")
        text("ORIGIN \(origin[0]) \(origin[1]) \(origin[2])\nSPACING \(dx) \(dx) \(dx)\nPOINT_DATA \(count)")
        raw.withUnsafeBytes{buf in
            let v=buf.bindMemory(to:Float.self)
            for (name,offsets) in [("Solid",[6]),("Mach",[5]),("p_over_p0",[4]),("rho_over_rho0",[0]),("U_over_a0",[1,2,3])]{
                text(offsets.count==3 ? "VECTORS \(name) float":"SCALARS \(name) float 1\nLOOKUP_TABLE default")
                var out=[UInt32]();out.reserveCapacity(count*offsets.count)
                for i in 0..<count{
                    let solid=v[6*i]<0
                    for k in offsets{
                        let x:Float=k==6 ? (solid ? 1:0):(solid ? 0:v[6*i+k])
                        out.append(x.bitPattern.bigEndian)
                    }
                }
                out.withUnsafeBytes{data.append(contentsOf:$0)};data.append(10)
            }
        }
        return data
    }
    func csv()->String{
        "step,normalized_update\n"+history.enumerated().map{"\($0.offset+1),\($0.element)"}.joined(separator:"\n")+"\n"
    }
}
extension Studio{
    func simulate3(_ mach:Double,_ steps:Int,_ cells:Int,_ cfl:Double){
        guard let id=focus?.id ?? parts.first?.id else{return}
        panelData=[:]
        run(["action":"flow3","id":id,"mach":mach,"steps":steps,"cells":cells,"cfl":cfl],"三维网格与可压缩流场计算…"){[self] r in
            panelData=r;show("已完成 \(steps) 步 · 检查残差和几何误差")
        }
    }
}
struct VolumePanel:View{
    @ObservedObject var s:Studio
    @State private var mach=1.8
    @State private var steps=220
    @State private var cells=14
    @State private var cfl=0.62
    @State private var plane=0
    @State private var field=0
    @State private var station=0.5
    var result:GasField?{GasField(s.panelData)}
    func write(_ data:Data,_ ext:String){
        if let u=saveURL(s.basename+"-Euler3D",ext){do{try data.write(to:u,options:.atomic)}catch{s.notice(error.localizedDescription)}}
    }
    var settings:some View{
        HStack{
            Text("Ma \(fmt(mach,2))").frame(width:66)
            Slider(value:$mach,in:0.15...3.0,step:0.05).frame(width:110)
            Picker("最长边",selection:$cells){ForEach([10,14,18,22],id:\.self){i in Text("\(i) 格").tag(i)}}.frame(width:124)
            Picker("步数",selection:$steps){ForEach([100,220,450,700],id:\.self){i in Text("\(i)").tag(i)}}.frame(width:106)
            Picker("CFL",selection:$cfl){ForEach([0.35,0.5,0.62,0.75],id:\.self){x in Text(fmt(x,2)).tag(x)}}.frame(width:100)
            Spacer();Button("计算"){s.simulate3(mach,steps,cells,cfl)}.buttonStyle(.borderedProminent).tint(teal)
        }.disabled(s.busy)
    }
    func trace(_ history:[Double])->some View{
        Canvas{ctx,size in
            var path=Path()
            let logs=history.map{log10(max(1e-12,$0))};let top=logs.max() ?? 0,low=logs.min() ?? -1
            for i in logs.indices{
                let x=size.width*Double(i)/Double(max(1,logs.count-1))
                let y=3+(size.height-6)*(top-logs[i])/max(1e-8,top-low)
                if i==0{path.move(to:CGPoint(x:x,y:y))}else{path.addLine(to:CGPoint(x:x,y:y))}
            }
            ctx.stroke(path,with:.color(teal),lineWidth:1.6)
        }.frame(height:42).background(paper,in:RoundedRectangle(cornerRadius:5))
    }
    @ViewBuilder func plot(_ r:GasField)->some View{
        let err=s.panelData["volumeError"] as? Double ?? 0
        HStack{
            Picker("",selection:$plane){Text("XY").tag(0);Text("XZ").tag(1);Text("YZ").tag(2)}.pickerStyle(.segmented).frame(width:154)
            Slider(value:$station,in:0...1).frame(width:142)
            Button("过体心"){station=plane==2 ? 0.3:0.5}
            Picker("",selection:$field){ForEach(GasField.names.indices,id:\.self){i in Text(GasField.names[i]).tag(i)}}.frame(width:134)
            Spacer();Button("VTK"){write(r.vtk(),"vtk")};Button("残差 CSV"){write(Data(r.csv().utf8),"csv")}
        }
        if let (image,low,high,pt)=r.sample(plane,field,station){
            Image(decorative:image,scale:1).resizable().interpolation(.none).scaledToFit().frame(maxWidth:.infinity).frame(height:285).background(Color(nsColor:rgb("142049"))).clipShape(RoundedRectangle(cornerRadius:6))
            HStack{
                Text("\(["Z","Y","X"][plane]) = \(fmt(pt)) mm")
                Spacer();Text(fmt(low,4))
                LinearGradient(colors:stops.map{Color(red:Double($0.0)/255,green:Double($0.1)/255,blue:Double($0.2)/255)},startPoint:.leading,endPoint:.trailing).frame(width:228,height:10)
                Text(fmt(high,4));Spacer()
                Button("切片 PNG"){if let d=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]){write(d,"png")}}
            }.font(.callout.monospacedDigit())
        }
        HStack{
            Text("Ma \(fmt(r.reference))  ·  \(r.dims.map{String($0)}.joined(separator:" × "))  ·  \(fmt(r.dx)) mm/格")
            Spacer()
            Text("体积偏差 \(fmt(100*err,2))%").foregroundStyle(err>0.08 ? Color.orange:teal)
            Text("末步相对变化 "+String(format:"%.3e",r.history.last ?? 0))
        }.font(.system(size:12,design:.monospaced))
        trace(r.history)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:11){
            HStack{Text("三维可压缩流场").font(.title2.bold());Text("Euler  /  HLLC").foregroundStyle(teal);Spacer()
                if s.busy{Button("停止计算"){s.kernel.cancelFlow()}}else{Button("关闭"){s.panel=""}.keyboardShortcut(.cancelAction)}}
            settings
            if let r=result {plot(r)}else{
                VStack(spacing:11){
                    if s.busy{ProgressView();Text(s.status)}else{
                        Image(systemName:"wind").font(.system(size:34))
                        Text("选择一个封闭实体，来流沿 +X").bold()
                        Text("当前网格   \(5*cells) × \(3*cells) × \(3*cells)").monospacedDigit()
                    }
                }.foregroundStyle(teal).frame(maxWidth:.infinity).frame(height:294).background(paper,in:RoundedRectangle(cornerRadius:10))
            }
            if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.orange)}
            Text("白色为固体，各切片独立标色。完成步数不代表收敛。无黏模型不用于阻力、温升或安全判定。").font(.caption).foregroundStyle(infoGray).fixedSize(horizontal:false,vertical:true)
                .help("理想气体，阶梯滑移壁。未模拟黏性、湍流或热传导。曲线为全场守恒变量相对变化的对数。")
        }.padding(20).frame(width:794).interactiveDismissDisabled(s.busy)
        .onChange(of:mach){_,_ in s.panelData=[:]}
        .onChange(of:steps){_,_ in s.panelData=[:]}
        .onChange(of:cells){_,_ in s.panelData=[:]}
        .onChange(of:cfl){_,_ in s.panelData=[:]}
    }
}
