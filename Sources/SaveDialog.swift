import AppKit
import UniformTypeIdentifiers

extension NSSavePanel {
    // A type change can append its preferred lowercase extension to a name
    // already ending in .SLDPRT. Set the full filename only after the type.
    static func nativeCopy(of source: URL, suffix: String, folder: Bool = false) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.directoryURL = source.deletingLastPathComponent()
        let stem = source.deletingPathExtension().lastPathComponent + suffix
        if folder {
            panel.nameFieldLabel = "新文件夹"
            panel.nameFieldStringValue = stem
        } else {
            let ext = source.pathExtension
            panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
            panel.isExtensionHidden = false
            panel.nameFieldStringValue = stem + "." + ext
        }
        return panel
    }
}

/// The document determines the initial format. Keep the user's name when
/// switching formats, including any dots that belong to the name itself.
final class ModelSaveDialog: NSObject {
    let panel = NSSavePanel()
    let format = NSPopUpButton()
    private let assembly: Bool
    private let options: NSStackView
    private let extensions: [String]
    private var selection = 0

    init(assembly: Bool, name: String, options: NSStackView) {
        self.assembly = assembly
        self.options = options
        // Local assemblies are directories containing the file and its references.
        extensions = [assembly ? "" : "SLDPRT", "axis", "step"]
        super.init()
        format.addItems(withTitles: [
            assembly ? "SOLIDWORKS 装配体 (.SLDASM)" : "SOLIDWORKS 零件 (.SLDPRT)",
            "AxisCAD 工程 (.axis)", "STEP (.step)"
        ])
        format.target = self
        format.action = #selector(changeFormat)
        format.setAccessibilityLabel("文件格式")
        let row = NSStackView(views: [NSTextField(labelWithString: "文件格式"), format])
        let controls = NSStackView(views: [row, options])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 10
        controls.edgeInsets = NSEdgeInsets(top: 6, left: 20, bottom: 8, right: 20)
        controls.setFrameSize(controls.fittingSize)
        panel.prompt = "保存"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = false
        panel.accessoryView = controls
        panel.nameFieldStringValue = name
        changeFormat()
    }

    @objc private func changeFormat() {
        var name = panel.nameFieldStringValue
        let old = extensions[selection]
        if !old.isEmpty && name.lowercased().hasSuffix("." + old.lowercased()) {
            name.removeLast(old.count + 1)
        }
        selection = format.indexOfSelectedItem
        let ext = extensions[selection]
        panel.allowedContentTypes = ext.isEmpty ? [] : [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = ext.isEmpty ? name : name + "." + ext
        panel.nameFieldLabel = ext.isEmpty ? "新文件夹" : "存储为"
        options.isHidden = selection != 0
        switch selection {
        case 1: panel.message = "保存可编辑的草图、特征、配置和引用资产。"
        case 2: panel.message = "只导出可见几何，保存后回读检查实体。"
        default:
            panel.message = assembly
                ? "在新文件夹中保存同名 .SLDASM 和引用零件。Mac 实验版，请在 SOLIDWORKS 中复核。"
                : "保存可见实体。请在对应版本的 SOLIDWORKS 中复核草图和拉伸。"
        }
    }

    func present(in studio: Studio, native: @escaping (URL) -> Void) {
        let submit: (URL) -> Void = { [self] url in
            switch selection {
            case 1: studio.archive(to: url)
            case 2: studio.export(assembly ? "assembly" : "step", to: url)
            default: native(url)
            }
        }
        let finish: (NSApplication.ModalResponse) -> Void = { [self] result in
            studio.savePanel = nil
            #if AXIS_TEST
            studio.auditSave=nil
            #endif
            guard result == .OK, let url=panel.url else{return}
            submit(url)
        }
        #if AXIS_TEST
        if let destination=studio.auditDestination {
            panel.directoryURL=destination.deletingLastPathComponent()
            studio.auditSave=submit
        }
        #endif
        studio.savePanel = panel
        if let window = studio.ownerWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }
}

extension Studio {
    func saveProblem(_ message: String, offerProject: Bool = false) {
        notice(message)
        guard let window = ownerWindow ?? NSApp.mainWindow, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "未能保存“" + basename + "”"
        alert.informativeText = message
        if offerProject { alert.addButton(withTitle: "另存为 AxisCAD 工程…") }
        alert.addButton(withTitle: offerProject ? "取消" : "好")
        alert.beginSheetModal(for: window) { [weak self] response in
            if offerProject && response == .alertFirstButtonReturn { self?.archive(asCopy: true) }
        }
    }
}
