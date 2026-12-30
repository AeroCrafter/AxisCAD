import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PDFKit

struct FlowPanel:View{
    @ObservedObject var s:Studio
    @State private var re=30.0
    @State private var steps=1100.0
    @State private var station=0.5
    @State private var plane=0
    var img:CGImage? {
        guard let p=s.panelData["pixels"] as? Data,let w=s.panelData["width"] as? Int,let h=s.panelData["height"] as? Int,let provider=CGDataProvider(data:p as CFData) else{return nil}
        return CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{Text("二维流场").font(.title2.bold());Text("D2Q9  /  BGK").font(.callout.monospaced()).foregroundStyle(teal);Spacer();Button("关闭"){s.panel=""}.disabled(s.busy)}
            HStack{
                Picker("截面",selection:$plane){Text("XY").tag(0);Text("XZ").tag(1);Text("YZ").tag(2)}.frame(width:110)
                Text("位置 \(Int(station*100))%");Slider(value:$station,in:0.05...0.95,step:0.05).frame(width:92)
                Text("Re \(Int(re))");Slider(value:$re,in:2...100,step:1).frame(width:92)
                Picker("步数",selection:$steps){ForEach([500.0,1100.0,2400.0,5000.0],id:\.self){Text("\(Int($0))").tag($0)}}.frame(width:116)
                Spacer()
                Button(s.busy ? "求解中":"计算"){s.panelData=[:];s.simulate(re,steps,plane,station)}.buttonStyle(.borderedProminent).tint(teal)
            }.disabled(s.busy)
            ZStack{
                Color(red:0.09,green:0.15,blue:0.25)
                if let q=img{
                    Image(decorative:q,scale:1).resizable().interpolation(.none).aspectRatio(contentMode:.fit)
                }else if s.busy{ProgressView().colorScheme(.dark)}
                else{Text("选取封闭截面 · 来流向右 →").foregroundStyle(.white)}
            }.frame(width:760,height:364).clipShape(RoundedRectangle(cornerRadius:9))
            if let q=img{
                HStack{
                    Text("流速比  0")
                    LinearGradient(colors:["19264C","1D4C9E","0B9CAF","5FC59D","F7D36F","ED6740"].map{Color(nsColor:rgb($0))},startPoint:.leading,endPoint:.trailing).frame(width:130,height:10)
                    Text("1.89+");Spacer()
                    Text("峰值 \(fmt(s.panelData["peak"] as? Double ?? 0))　相对变化 \(fmt(s.panelData["delta"] as? Double ?? 0,5))")
                    Button("保存 PNG"){
                        if let u=saveURL(s.basename+"-Flow","png"){
                            do{try NSBitmapImageRep(cgImage:q).representation(using:.png,properties:[:])?.write(to:u)}catch{s.notice(error.localizedDescription)}
                        }
                    }
                }
            }
            if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.orange)}
            Text("白色为实体。仅供低速流型学习，不用于阻力、压缩流或整机飞行判断。").font(.caption).foregroundStyle(infoGray)
                .help("276 × 132 格点。Re 以截面包围框最长边为基准。左右进出，上下周期。变化量比较最近两次采样。")
        }.frame(width:760).padding(22)
        .onChange(of:station){_,_ in s.panelData=[:]}
        .onChange(of:re){_,_ in s.panelData=[:]}
        .onChange(of:plane){_,_ in s.panelData=[:]}
        .onChange(of:steps){_,_ in s.panelData=[:]}
    }
}
struct PreviewPDF:View{
    let url:URL
    @State private var page:NSImage?
    @State private var position=DrawingPosition()
    var body:some View{
        GeometryReader{geo in
            ZStack{
                Color(nsColor:rgb("D2D4D7"))
                if let page{
                    let fit=min((geo.size.width-52)/page.size.width,(geo.size.height-46)/page.size.height)
                    Image(nsImage:page).resizable().interpolation(.high)
                        .frame(width:page.size.width*fit*position.zoom,height:page.size.height*fit*position.zoom)
                        .background(.white).shadow(color:.black.opacity(0.18),radius:5,y:2)
                        .offset(position.offset).frame(width:geo.size.width,height:geo.size.height).clipped()
                    DrawingMouse(position:$position).frame(width:geo.size.width,height:geo.size.height)
                    VStack{
                        Spacer()
                        HStack(spacing:6){
                            Button{position.scale(to:position.zoom/1.25)}label:{Image(systemName:"minus.magnifyingglass")}.disabled(position.zoom<=0.12).help("缩小")
                            Button("适合窗口"){position=DrawingPosition()}.keyboardShortcut("f",modifiers:[])
                            Button{position.scale(to:position.zoom*1.25)}label:{Image(systemName:"plus.magnifyingglass")}.disabled(position.zoom>=24).help("放大")
                        }.controlSize(.small).padding(5).background(.regularMaterial,in:RoundedRectangle(cornerRadius:6))
                    }.padding(.bottom,6)
                }else{
                    Text("正在加载工程图…")
                }
            }
        }.onAppear{page=NSImage(contentsOf:url)}
    }
}
