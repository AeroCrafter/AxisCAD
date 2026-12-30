import SwiftUI
import AppKit
import PDFKit

enum DocumentKind: String, CaseIterable {
    case part = "零件", assembly = "装配体", drawing = "工程图"
    var preview: String {
        switch self {
        case .part: return "Part"
        case .assembly: return "Assembly"
        case .drawing: return "Drawing"
        }
    }
}

extension Studio {
    var documentKind: DocumentKind {
        if let native{return native.kind}
        if drawingFile != nil { return .drawing }
        return doc.assembly == true ? .assembly : .part
    }
    var modeling: Bool { !atStart && drawingFile == nil && native==nil && chooser==nil }
    func chooseDocument(advanced:Bool=false) {
        guard !busy,panel.isEmpty else{return}
        if let chooser{chooser.makeKeyAndOrderFront(nil);return}
        guard let parent=ownerWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where:{$0.isVisible && !($0 is NSPanel)}) else{return}
        let dialog=DocumentDialog(self,advanced:advanced)
        chooser=dialog
        dialog.present(over:parent)
    }
    func createDocument(_ kind: DocumentKind) {
        guard !busy else { return }
        welcomePage=nil
        switch kind {
        case .part, .assembly: newDocument(kind == .assembly)
        case .drawing:
            if showing.isEmpty {
                open(forDrawing:true)
                if atStart && !busy && problem.isEmpty && (book==nil || book?.current===self){chooseDocument()}
            }
            else if !hasCommand { projectViews(wholeModel: true) }
            else { notice("请先完成或取消正在编辑的特征。") }
        }
    }
    func projectViews(wholeModel: Bool) {
        let selected = wholeModel ? nil : showing.first { $0.id == focus?.id }
        let keys = selected.map { [$0.id] } ?? showing.map(\.id)
        guard !keys.isEmpty else { notice("工程图需要至少一个可见实体。"); return }
        let size = selected.map { zip($0.hi,$0.lo).map { $0 - $1 } } ?? visibleSize
        let title = selected?.name ?? basename
        run(["action":"export", "keys":keys, "format":"drawing"],"计算三视图与隐藏线…") { [self] result in
            do {
                guard let views = result["views"] as? Drawing, views.count >= 3 else {
                    throw StatusError("三视图不完整，请检查模型。")
                }
                let url = temp.appendingPathComponent(UUID().uuidString + ".pdf")
                try printViews(views,title,size,url,doc.documentProperties)
                guard let page=PDFDocument(url:url),page.pageCount==1,NSImage(contentsOf:url) != nil else{
                    throw StatusError("工程图预览未能读取，请重试。")
                }
                panelData = result
                panelData["drawingSize"]=size;panelData["drawingTitle"]=title
                drawingFile = url
                show("工程图 · " + title)
            } catch { notice(error.localizedDescription) }
        }
    }
    func refreshDrawing(_ options:DocumentProperties)throws {
        guard let views=panelData["views"] as? Drawing,let size=panelData["drawingSize"] as? [Double],
              let title=panelData["drawingTitle"] as? String else{throw StatusError("请重新生成三视图。")}
        let url=temp.appendingPathComponent(UUID().uuidString+".pdf")
        try printViews(views,title,size,url,options)
        drawingFile=url
    }
    func saveDrawing(top: Bool = false,asCopy:Bool=false) {
        guard let drawingFile,
              let dst = (top || asCopy ? nil:drawingDestination) ?? saveURL(basename + (top ? "-Top" : "-Drawing"),top ? "dxf" : "pdf") else { return }
        do {
            if top {
                guard let v = (panelData["views"] as? Drawing)?.first else { throw StatusError("缺少俯视图") }
                try dxf(v).write(to: dst,atomically: true,encoding: .utf8)
            } else {
                try Data(contentsOf: drawingFile).write(to: dst,options: .atomic)
                drawingDestination=dst
            }
            show("已保存 " + dst.lastPathComponent)
        } catch { notice(error.localizedDescription) }
    }
}

struct DrawingWorkspace: View {
    @ObservedObject var s: Studio
    let file: URL
    var body: some View {
        VStack(spacing:0) {
            Divider()
            HStack(spacing:14) {
                Button("返回模型",systemImage:"chevron.backward") { s.drawingFile=nil;s.show("返回模型") }
                Text("三视图").font(.headline)
                Text("A4 横向 · 毫米").foregroundStyle(.secondary)
                Spacer()
                Button("更换模型…"){s.open(forDrawing:true)}
                Button("俯视 DXF…"){s.saveDrawing(top:true)}
                Button("另存为 PDF…"){s.saveDrawing(asCopy:true)}.buttonStyle(.borderedProminent)
            }.padding(.horizontal,12).frame(height:43).background(barColor)
            Divider()
            PreviewPDF(url:file).id(file).id(s.drawingReset)
            Divider()
            HStack {
                Text(s.problem.isEmpty ? s.status:s.problem).foregroundStyle(s.problem.isEmpty ? Color.secondary:Color.red)
                Spacer()
                Text("外形尺寸校核图，俯视 DXF 仅含可见线。").foregroundStyle(.secondary)
            }.font(.system(size:11.5)).padding(.horizontal,9).frame(height:22).background(barColor)
        }
    }
}
