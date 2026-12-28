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
struct PreviewPDF:NSViewRepresentable{
    let url:URL
    func makeNSView(context:Context)->PDFView{
        let v=PDFView();v.document=PDFDocument(url:url);v.autoScales=true;v.displaysPageBreaks=false;return v
    }
    func updateNSView(_ nsView:PDFView,context:Context){}
}
struct DrawingPanel:View{
    @ObservedObject var s:Studio
    @State var file:URL?
    var body:some View{
        VStack{
            HStack{
                Text("三视图").bold();Spacer();Text("A4 · 毫米 · 外形尺寸").foregroundStyle(infoGray)
                Button("俯视 DXF"){
                    if let u=saveURL(s.basename+"-Top","dxf"),let v=(s.panelData["views"] as? Drawing)?.first{
                        do{try dxf(v).write(to:u,atomically:true,encoding:.utf8)}catch{s.notice(error.localizedDescription)}
                    }
                }
                Button("保存 PDF"){if let f=file,let u=saveURL(s.basename+"-Drawing","pdf"){do{try Data(contentsOf:f).write(to:u,options:.atomic)}catch{s.notice(error.localizedDescription)}}}.disabled(file==nil)
                Button("完成"){s.panel=""}.keyboardShortcut(.defaultAction)
            }
            if let file{PreviewPDF(url:file)}else{Text(s.problem)}
            Text("DXF 只取俯视可见线，圆弧可能离散为折线。加工前核查闭合、重复线和公差。").foregroundStyle(infoGray).font(.caption)
        }.padding(16).frame(width:835,height:640).onAppear{
            guard let views=s.panelData["views"] as? Drawing,let size=s.panelData["dims"] as? [Double] else{s.notice("三视图缺少投影");return}
            let u=s.temp.appendingPathComponent("Draw-"+UUID().uuidString+".pdf")
            do{try printViews(views,s.basename,size,u);file=u}catch{s.notice(error.localizedDescription)}
        }
    }
}
