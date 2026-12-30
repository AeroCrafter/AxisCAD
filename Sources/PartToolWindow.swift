import SwiftUI
import AppKit

struct PartToolWindow:View{
    @ObservedObject var s:Studio
    @State private var size=MemberSizes()
    @State private var text=""
    @State private var x=0.0
    @State private var y=0.0
    @State private var height=10.0
    @State private var message=""
    @State private var facets:FacetReport?
    private var action:String{s.workshop}
    private var info:Bool{["meshReport","cutList","localExtensions"].contains(action)}
    private func finish(_ perform:@escaping()->Void){s.afterSheet=perform;s.panel=""}
    private func confirm(){
        if info{s.panel="";return}
        do{
            if action=="member"{
                let op=try size.build()
                finish{
                    var model=s.doc;model.insertFeature(op);s.rebuild(model,fit:true)
                }
            }else if action=="sketchText"{
                let outline=try SketchOutlines.text(text,at:UV(x,y),height:height)
                finish{s.appendText(outline)}
            }else if action=="sketchPoint"{
                let p=UV(x,y);finish{s.placePin(p)}
            }else{
                let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !value.isEmpty && value.count<=96 else{throw StatusError("注解需要 1 至 96 个字符。")}
                let id=action
                finish{s.addMarks([id],caption:value)}
            }
        }catch{message=error.localizedDescription}
    }
    @ViewBuilder private var member:some View{
        Picker("型材",selection:$size.type){
            ForEach(size.types.indices,id:\.self){i in Text(size.types[i]).tag(i)}
        }
        Picker("方向",selection:$size.axis){
            Text("X").tag(2);Text("−Y").tag(1);Text("Z").tag(0)
        }.pickerStyle(.segmented)
        Scalar(title:size.type==1 ? "外径":"宽度",value:$size.width)
        if size.type != 1{Scalar(title:"高度",value:$size.height)}
        if size.type != 5{Scalar(title:"壁厚",value:$size.wall)}
        Scalar(title:"长度",value:$size.length)
        Text("尺寸单位 mm。以原点为截面中心，创建独立的直线构件。").foregroundStyle(infoGray).font(.caption)
    }
    private var cutList:some View{
        let rows=s.cutRows
        return VStack(alignment:.leading,spacing:8){
            ScrollView{
                Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:8){
                    GridRow{Text("项目");Text("包围框 mm");Text("数量");Text("材质")}.bold()
                    ForEach(rows.indices,id:\.self){i in
                        GridRow{ForEach(0..<4,id:\.self){c in Text(rows[i][c]).lineLimit(2)}}
                        Divider()
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:218)
            Button("复制表格"){
                let content=([["项目","包围框 mm","数量","材质"]]+rows).map{$0.joined(separator:"\t")}.joined(separator:"\n")
                NSPasteboard.general.clearContents();NSPasteboard.general.setString(content,forType:.string)
            }
        }
    }
    @ViewBuilder private var mesh:some View{
        if let report=facets{
            Grid(alignment:.leading,horizontalSpacing:24,verticalSpacing:8){
                GridRow{Text("三角形");Text(String(report.count))}
                GridRow{Text("退化面片");Text(String(report.degenerate))}
                GridRow{Text("三角形总面积");Text(fmt(report.totalArea)+" mm²")}
                GridRow{Text("最短边");Text(fmt(report.minimum,5)+" mm")}
                GridRow{Text("最长边");Text(fmt(report.maximum,5)+" mm")}
            }
        }else{ProgressView("计算面片…")}
        Text("按当前选中或可见实体的显示网格统计。曲面存在三角化误差。").font(.caption).foregroundStyle(infoGray)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{CommandIcon(id:action);Text(tool(action).title).font(.headline);Spacer()}
            Divider()
            if action=="member"{member}
            else if action=="cutList"{cutList}
            else if action=="meshReport"{mesh}
            else if action=="localExtensions"{
                Text("本机扩展").fontWeight(.medium)
                ForEach(["flow","flow3","agentTools","nativeSetup"],id:\.self){id in
                    Button(tool(id).title){finish{s.trigger(id)}}
                }
                Text("可用模块随本机环境而定。暂不加载 Windows COM 插件。").font(.caption).foregroundStyle(infoGray)
            }else{
                if action != "sketchPoint"{
                    TextField(action=="sketchText" ? "文字":"注解内容",text:$text).textFieldStyle(.roundedBorder)
                }
                if ["sketchText","sketchPoint"].contains(action){
                    Scalar(title:"X",value:$x);Scalar(title:"Y",value:$y)
                    if action=="sketchText"{Scalar(title:"文字高度",value:$height)}
                }
            }
            if !message.isEmpty{Text(message).foregroundStyle(.red)}
            Divider()
            HStack{
                Spacer()
                if !info{Button("取消"){s.panel=""}.keyboardShortcut(.cancelAction)}
                Button(info ? "关闭":"确定"){confirm()}.keyboardShortcut(.defaultAction)
            }
        }.padding(17).frame(width:action=="cutList" ? 610:388)
        .onAppear{
            text=["balloon":"1","datumTag":"A","finishTag":"Ra 3.2","weldSymbol":"△ 6","sketchText":"CAD"][action] ?? ""
            if action=="meshReport"{
                let bodies=s.inspectionBodies
                s.queue.async{
                    let report=FacetReport(bodies)
                    DispatchQueue.main.async{facets=report}
                }
            }
        }
    }
}
