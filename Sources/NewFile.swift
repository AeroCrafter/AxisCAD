import SwiftUI
import AppKit

// A real child panel keeps the main window's frame and its active document intact.
// Hold off on creating a model until OK or double-click.
final class DocumentDialog: NSPanel {
    override var canBecomeKey: Bool { true }
    private weak var studio: Studio?
    let choices: DocumentChoices

    init(_ s: Studio, advanced: Bool) {
        studio=s
        choices=DocumentChoices(advanced:advanced)
        super.init(contentRect:NSRect(x:0,y:0,width:632,height:408),
                   styleMask:[.borderless],backing:.buffered,defer:false)
        identifier=NSUserInterfaceItemIdentifier("AxisCAD.NewDocument")
        title="新建 AxisCAD 文件"
        isReleasedWhenClosed=false
        isMovableByWindowBackground=true
        hidesOnDeactivate=false
        hasShadow=true
        appearance=NSAppearance(named:.aqua)
        contentView=NSHostingView(rootView:NewFilePanel(model:choices))
        choices.dialog=self
    }
    func present(over parent:NSWindow){
        let f=parent.frame
        let rect=NSRect(x:f.midX-frame.width/2,y:f.midY-frame.height/2,width:frame.width,height:frame.height)
        setFrame(constrainFrameRect(rect,to:parent.screen),display:true)
        parent.addChildWindow(self,ordered:.above)
        makeKeyAndOrderFront(nil)
    }
    func finish(_ choice:DocumentKind?=nil) {
        guard let s=studio,s.chooser===self else{return}
        let owner=parent
        owner?.removeChildWindow(self)
        orderOut(nil)
        s.chooser=nil
        owner?.makeKeyAndOrderFront(nil)
        if let choice { s.createDocument(choice) }
        else if s.atStart && s.welcomePage==nil && !UserDefaults.standard.bool(forKey:"AxisSkipWelcome") {s.presentHome()}
    }
    override func cancelOperation(_ sender:Any?){finish()}
    override func performClose(_ sender:Any?){finish()}
    override func sendEvent(_ event:NSEvent) {
        if event.type == .keyDown && event.modifierFlags.intersection([.command,.control,.option]).isEmpty {
            switch event.keyCode {
            case 53:finish();return
            case 36,76:if !event.isARepeat{finish(choices.selected)};return
            case 123,126:choices.step(-1);return
            case 124,125:choices.step(1);return
            case 122:studio?.openGuide();return
            default:break
            }
        }
        super.sendEvent(event)
    }
}

final class DocumentChoices:ObservableObject{
    @Published var selected=DocumentKind.part
    @Published var advanced:Bool
    @Published var listMode=0
    weak var dialog:DocumentDialog?
    init(advanced:Bool){self.advanced=advanced}
    func step(_ delta:Int){
        let all=DocumentKind.allCases
        let i=all.firstIndex(of:selected) ?? 0
        selected=all[(i+all.count+delta)%all.count]
    }
}

extension DocumentKind {
    var localIcon:String {
        switch self{case .part:return "partTemplate";case .assembly:return "asmTemplate";case .drawing:return "drawingTemplate"}
    }
    var caption:String {
        switch self{
        case .part:return "单一设计零部件的 3D 展现"
        case .assembly:return "零件和/或其它装配体的 3D 排列"
        case .drawing:return "2D 工程制图，通常属于零件或装配体"
        }
    }
}

private struct PanelDrag:NSViewRepresentable {
    final class Handle:NSView {
        override var mouseDownCanMoveWindow:Bool{true}
        override func mouseDown(with event:NSEvent){window?.performDrag(with:event)}
    }
    func makeNSView(context:Context)->Handle{Handle()}
    func updateNSView(_ nsView:Handle,context:Context){}
}
struct FileDialogButton:ButtonStyle {
    let primary:Bool
    @State private var hover=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label.frame(width:81,height:25)
            .background(configuration.isPressed ? selectionBlue : hover ? Color(nsColor:rgb("E6F1FB")):Color(nsColor:rgb("E5E5E5")))
            .overlay(Rectangle().strokeBorder(primary || hover ? blueInk:Color(nsColor:rgb("ACACAC")),lineWidth:primary ? 2:1))
            .onHover{hover=$0}
    }
}

struct NewFilePanel: View {
    @ObservedObject var model: DocumentChoices
    @State private var hover: DocumentKind?
    @State private var overClose=false
    private var edge:Color{Color(nsColor:rgb("A0A0A0"))}
    private func image(_ k:DocumentKind,_ size:CGFloat) -> some View {
        let art=CommandImages.lookup(k.localIcon,size) ?? NSImage(named:k.preview) ?? NSApp.applicationIconImage!
        return Image(nsImage:art).resizable().interpolation(.high).scaledToFit().frame(width:size,height:size).accessibilityHidden(true)
    }
    private func entry(_ k:DocumentKind,compact:Bool=false) -> some View {
        let active=model.selected==k
        return Button{model.selected=k}label:{
            Group {
                if compact {
                    HStack(spacing:9){
                        image(k,22);Text(k.rawValue).frame(width:68,alignment:.leading)
                        if model.listMode==2{Text(k == .drawing ? "A4 · 1:1" : "MMGS").foregroundStyle(infoGray)}
                        Spacer()
                    }.padding(.horizontal,6).frame(height:29)
                } else {
                    VStack(spacing:2){
                        image(k,53)
                        Text(k.rawValue).font(.system(size:12))
                    }.frame(width:85,height:80)
                }
            }
            .background(active ? Color(nsColor:rgb("CDE8FF")):hover==k ? Color(nsColor:rgb("E5F3FF")):.clear)
            .overlay(Rectangle().strokeBorder(active ? Color(nsColor:rgb("0078D7")):hover==k ? blueInk:edge.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count:2).onEnded{model.dialog?.finish(k)})
        .onHover{hover=$0 ? k:nil}
        .flowTarget("template."+k.rawValue)
        .accessibilityLabel(k.rawValue).accessibilityHint(k.caption)
        .accessibilityAddTraits(active ? .isSelected:[])
    }
    private var novice:some View {
        VStack(alignment:.leading,spacing:14){
            ForEach(DocumentKind.allCases,id:\.self){ k in
                HStack(spacing:22){
                    entry(k)
                    Text(k.caption).frame(maxWidth:.infinity,alignment:.leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count:2){model.dialog?.finish(k)}
                        .onTapGesture{model.selected=k}
                }
            }
        }.padding(.horizontal,23).padding(.top,14)
    }
    private var advanced:some View {
        HStack(alignment:.top,spacing:14){
            VStack(alignment:.leading,spacing:0){
                Text("模板").padding(.horizontal,12).frame(height:24).background(.white).border(edge)
                VStack(alignment:.leading,spacing:6) {
                    if model.listMode==0{
                        HStack(spacing:8){ForEach(DocumentKind.allCases,id:\.self){entry($0)}}
                    } else {
                        ForEach(DocumentKind.allCases,id:\.self){entry($0,compact:true)}
                    }
                    Spacer()
                }.padding(9).frame(maxWidth:.infinity,alignment:.leading).background(.white).border(edge)
            }
            VStack(alignment:.leading,spacing:18){
                HStack(spacing:0){
                    ForEach(0..<3,id:\.self){index in
                        Button{model.listMode=index}label:{
                            Image(systemName:["square.grid.2x2","list.bullet","list.bullet.rectangle"][index]).frame(width:28,height:24)
                        }.buttonStyle(ToolButtonStyle(active:model.listMode==index)).help(["大图标","列表","详细信息"][index])
                    }
                }
                VStack(alignment:.leading,spacing:6){
                    Text("预览")
                    Image(nsImage:NSImage(named:model.selected.preview) ?? NSApp.applicationIconImage)
                        .resizable().scaledToFit().frame(width:188,height:139).background(.white).border(edge)
                    Text(model.selected.rawValue).fontWeight(.medium)
                    Text(model.selected.caption).foregroundStyle(infoGray).fixedSize(horizontal:false,vertical:true)
                }
            }.frame(width:195)
        }.padding(.horizontal,15).padding(.top,10)
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                Text("新建 AxisCAD 文件").padding(.leading,10).allowsHitTesting(false)
                Spacer()
                Button{model.dialog?.finish()}label:{
                    Image(systemName:"xmark").font(.system(size:12)).frame(width:44,height:31)
                        .foregroundStyle(overClose ? .white:Color.black).background(overClose ? Color(nsColor:rgb("C42B1C")):.clear)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).onHover{overClose=$0}.accessibilityLabel("关闭")
            }.background(PanelDrag()).background(.white)
            if model.advanced{advanced}else{novice}
            Spacer(minLength:10)
            HStack(spacing:14){
                Button(model.advanced ? "新手":"高级"){model.advanced.toggle()}.buttonStyle(FileDialogButton(primary:false))
                Spacer()
                Button("确定"){model.dialog?.finish(model.selected)}.buttonStyle(FileDialogButton(primary:true)).flowTarget("new.ok")
                Button("取消"){model.dialog?.finish()}.buttonStyle(FileDialogButton(primary:false))
                Button("帮助"){
                    if let url=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(url)}
                }.buttonStyle(FileDialogButton(primary:false))
            }.padding(.leading,23).padding(.trailing,14).padding(.bottom,17)
        }.font(.system(size:13)).foregroundStyle(Color.black)
            .frame(width:632,height:408).background(Color(nsColor:rgb("F0F0F0"))).border(edge)
    }
}

struct OwnerWindow:NSViewRepresentable {
    let studio:Studio
    final class View:NSView {
        weak var studio:Studio?
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if let window{studio?.ownerWindow=window}
        }
    }
    func makeNSView(context:Context)->View{let view=View();view.studio=studio;return view}
    func updateNSView(_ view:View,context:Context){if let w=view.window{studio.ownerWindow=w}}
}
