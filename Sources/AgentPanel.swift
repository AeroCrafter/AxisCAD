import SwiftUI
import AppKit

struct AgentCommands: View {
    @ObservedObject var s:Studio
    @ObservedObject var agent:AgentSession
    var body:some View {
        Button("显示建模记录"){s.taskPane="Agent"}.disabled(!s.modeling)
        Toggle("允许本机控制",isOn:Binding(get:{agent.listener != nil},set:{on in
            s.taskPane="Agent"
            agent.enable(on,in:s)
        })).disabled(!s.modeling && agent.listener==nil)
    }
}

struct AgentStatus:View {
    @ObservedObject var s:Studio
    @ObservedObject var agent:AgentSession
    var body:some View{
        Button{s.taskPane=s.taskPane=="Agent" ? "":"Agent"}label:{
            HStack(spacing:4){
                if agent.listener != nil {
                    Circle().fill(Color(nsColor:.systemGreen)).frame(width:7,height:7)
                }else{Image(systemName:"terminal")}
                Text("Agent")
                if agent.listener != nil,let step=agent.steps.first{
                    Text("#\(step.id) "+step.title).lineLimit(1).frame(maxWidth:114,alignment:.leading)
                        .foregroundStyle(step.error==nil ? teal:Color.red)
                }
            }
        }.buttonStyle(.plain).help(agent.listener==nil ? "Agent 建模与连接设置":"已允许本机控制，查看建模记录")
    }
}

struct AgentPanel:View {
    @ObservedObject var s:Studio
    @ObservedObject var agent:AgentSession
    @State private var copied=""
    private var enabled:Bool{agent.listener != nil}
    private func copy(_ text:String,_ label:String){
        let board=NSPasteboard.general
        board.clearContents()
        if board.setString(text,forType:.string){
            copied=label
            DispatchQueue.main.asyncAfter(deadline:.now()+2){if copied==label{copied=""}}
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:0){
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Text("允许本机控制").fontWeight(.semibold)
                    Spacer()
                    Toggle("允许本机控制",isOn:Binding(get:{enabled},set:{agent.enable($0,in:s)}))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                Text(enabled ? "本机同一账户可读写此模型。切换文档时自动关闭。":"开启后，Agent 可通过 MCP 或 CLI 操作当前模型。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:6){
                    Menu("复制 MCP 配置"){
                        Button("Codex  ·  TOML"){copy(AgentConsole.codexConfiguration,"MCP 配置")}
                        Button("通用  ·  JSON"){copy(AgentConsole.json(AgentConsole.configuration),"MCP 配置")}
                    }.fixedSize()
                    Button("复制 CLI"){copy(AgentConsole.commandLine+" inspect","CLI 命令")}
                }.controlSize(.small)
                if !copied.isEmpty{Label(copied+"已复制",systemImage:"checkmark").foregroundStyle(teal)}
                if !agent.issue.isEmpty{Text(agent.issue).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            }.padding(12)
            Divider()
            HStack{
                Text("建模记录").fontWeight(.semibold)
                Spacer()
                if !agent.steps.isEmpty{
                    Text("最近 \(agent.steps.count) 步").foregroundStyle(.secondary).monospacedDigit()
                }
            }.padding(.horizontal,12).frame(height:31)
            if enabled && s.doc.features.isEmpty && s.doc.assembly != true {
                Button("逐步生成安装板",systemImage:"play.circle"){agent.example(in:s)}
                    .disabled(s.hasCommand).frame(maxWidth:.infinity).padding(.bottom,10)
                    .help("在空白零件中依次绘制草图、拉伸、倒圆角和钻孔，每一步都能撤销。")
            }
            if agent.steps.isEmpty{
                VStack(spacing:8){
                    Image(systemName:"cube.transparent").font(.system(size:26,weight:.light))
                    Text(enabled ? "等待第一条指令":"尚无操作").fontWeight(.medium)
                    Text("每一步会同步显示在模型和设计树中。")
                        .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }.foregroundStyle(.secondary).padding(18).frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                ScrollViewReader{reader in
                    ScrollView{
                        LazyVStack(alignment:.leading,spacing:0){
                            ForEach(agent.steps){step in
                                row(step).id(step.id)
                                Divider().padding(.leading,35)
                            }
                        }
                    }.onChange(of:agent.steps.first?.id){_,id in
                        if let id{reader.scrollTo(id,anchor:.top)}
                    }
                }
            }
            Divider()
            HStack{
                Button("撤销",systemImage:"arrow.uturn.backward"){s.historyStep(false)}
                    .disabled(s.history.isEmpty || s.hasCommand).help("撤销当前文档的上一步  ⌘Z")
                Spacer()
                Button("导出目录",systemImage:"folder"){
                    let folder=AgentSession.exportDirectory
                    try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    NSWorkspace.shared.open(folder)
                }
            }.controlSize(.small).padding(10)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }

    private func row(_ step:AgentStep)->some View{
        HStack(alignment:.top,spacing:7){
            Group{
                if !step.finished{ProgressView().controlSize(.mini)}
                else if step.error != nil{Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.red)}
                else{Image(systemName:"checkmark.circle.fill").foregroundStyle(teal)}
            }.frame(width:16,height:16)
            VStack(alignment:.leading,spacing:4){
                HStack{
                    Text(step.title).fontWeight(.medium).lineLimit(2)
                    Spacer(minLength:4)
                    Text("#\(step.id)").foregroundStyle(.secondary)
                }
                if !step.detail.isEmpty{Text(step.detail).lineLimit(3).foregroundStyle(.secondary)}
                if let error=step.error{Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
                HStack(spacing:5){
                    Text(step.source)
                    Text(step.time,format:.dateTime.hour().minute().second())
                    if !step.finished{Text("执行中")}
                }.font(.system(size:10.5)).foregroundStyle(.secondary)
            }.monospacedDigit()
        }.padding(.horizontal,12).padding(.vertical,8).contentShape(Rectangle())
        .onTapGesture{
            if step.error==nil,let id=step.featureID,let feature=s.doc.features.first(where:{$0.id==id}){
                s.selectFeature(feature)
            }
        }.accessibilityElement(children:.combine)
    }
}
