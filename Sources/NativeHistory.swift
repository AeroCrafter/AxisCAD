import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct NativeDepth: Decodable {
  let sha: String
  let mm, outer, bore, volume: Double
  var label: String { String(format: "%.7g mm", mm) }
}

struct SWTreeRow: Decodable {
  let label, name: String
  let depth: Int
  let suppressed, assembly: Bool
  let path: String?
  let index: Int?
}

struct SWFeatureRecord: Decodable {
  struct Dimension: Decodable {
    let name, unit: String
    let value: Double
    var label: String {
      let measurement = unit == "m" ? value * 1000 : value
      let suffix = unit == "m" ? " mm" : (unit == "count" ? "" : " " + unit)
      return name + "   " + String(format: "%.7g", measurement) + suffix
    }
  }
  let number, name, type, state, config: String
  let dimensions: [Dimension]
  var symbol: String {
    if type.contains("Folder") { return "folder" }
    if type.contains("RefPlane") { return "square.on.square" }
    if type.contains("Origin") { return "scope" }
    if type.contains("Profile") { return "pencil.and.ruler" }
    if type == "moExtrusion_c" { return "cube" }
    return "square.stack.3d.up"
  }
}

extension NativeDocument {
  func editDepth(_ part: URL, _ depth: NativeDepth) {
    guard !busy, let display else { return }
    guard changes.isEmpty else {
      problem = "请先保存或还原属性修改，再单独修改拉伸。"
      return
    }
    let assembly = kind == .assembly
    let count = display.file.items.filter { $0.part == part.path }.count
    let alert = NSAlert()
    alert.messageText = "修改拉伸深度 D1（毫米）"
    let tip = assembly
      ? "将更新引用此零件的 \(count) 个实例，并在新文件夹中保存原生装配和引用文件。保留原配合和位置，尚不重新求解配合。"
      : "将保留原草图和特征编号，另存为新的 SLDPRT。"
    alert.informativeText = "\(part.lastPathComponent)\n当前 \(depth.label)。\(tip)\n实验性写入，保存后请复核装配间隙。"
    let input = NSTextField(string: String(format:"%.9g", depth.mm))
    input.frame = NSRect(x: 0, y: 0, width: 320, height: 26)
    input.setAccessibilityLabel("新拉伸深度（毫米）")
    alert.accessoryView = input
    alert.window.initialFirstResponder = input
    alert.addButton(withTitle: "选择保存位置…")
    alert.addButton(withTitle: "取消")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let mm = Double(text.replacingOccurrences(of: ",", with: ".")), mm.isFinite,
          mm > 0, mm < 10000, abs(mm-depth.mm) > 1e-8 else {
      problem = "请输入不同的正数深度（毫米）。"
      return
    }
    let panel = NSSavePanel()
    panel.directoryURL = source.deletingLastPathComponent()
    let name = source.deletingPathExtension().lastPathComponent
    panel.nameFieldStringValue = assembly ? name + " 原生修改" : name + " 修改.SLDPRT"
    if assembly {
      panel.nameFieldLabel = "新文件夹"
      panel.message = "新建文件夹，保留总装和引用零件的原文件名。"
    } else {
      panel.allowedContentTypes = [UTType(filenameExtension: "sldprt") ?? .data]
    }
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    saveDepth(part, depth, mm: mm, to: destination)
  }

  func saveDepth(_ part: URL, _ depth: NativeDepth, mm: Double, to target: URL) {
    guard let display, !busy, changes.isEmpty, display.file.editable?[part.path]?.sha == depth.sha else { return }
    let input = source
    let project = kind == .assembly
    let output = project ? target.appendingPathComponent(input.lastPathComponent) : target
    let oldSHA = display.file.sourceSHA256
    busy = true
    problem = ""
    status = project ? "正在更新拉伸、校验配合并保存整套装配…" : "正在保存并回读零件特征…"
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result {
        let job: [String: Any] = ["sourceSHA": oldSHA, "part": part.path, "partSHA": depth.sha, "mm": mm]
        try NativeSWEngine.run(["depth", input.path, target.path],
                               request: JSONSerialization.data(withJSONObject: job))
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy = false
        self.status = ""
        switch result {
        case .failure(let error):
          self.problem = error.localizedDescription
        case .success:
          self.status = "已另存原生修改，此标签保留原件。"
          if let owner = self.owner, let book = owner.book, book.current === owner, book.canSwitch {
            book.open([output])
          } else {
            NSWorkspace.shared.activateFileViewerSelecting([output])
          }
        }
      }
    }
  }
}

struct SWFeatureList: View {
  @ObservedObject var model: NativeDocument
  let history: [SWFeatureRecord]
  @State private var showFolders = false
  var body: some View {
    let depth = model.display?.file.editable?[model.source.path]
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("原始特征树").fontWeight(.medium)
        Spacer()
        Toggle("显示文件夹", isOn: $showFolders).controlSize(.small)
      }.padding(.horizontal, 14)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(history.indices, id: \.self) { i in
            let row = history[i]
            if i == 0 || history[i-1].config != row.config {
              Text(row.config).font(.caption).foregroundStyle(.secondary).padding(.vertical, 5)
            }
            if showFolders || (!row.type.contains("Folder") && !row.type.contains("Cabinet")) {
              HStack(spacing: 8) {
                Image(systemName: row.symbol).frame(width: 16).foregroundStyle(teal)
                if row.type == "moProfileFeature_c", row.state == "active" {
                  Button(row.name) { model.selectParameter(row.name) }.buttonStyle(.link)
                    .help("检查可编辑的原生草图尺寸")
                } else {
                  Text(row.name).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if row.state == "suppressed" { Text("已压缩").foregroundStyle(.secondary).font(.caption) }
              }.frame(height: 26).help(row.name + " · ID " + row.number)
              ForEach(row.dimensions.indices, id: \.self) { j in
                Text(row.dimensions[j].label).font(.callout).monospacedDigit()
                  .foregroundStyle(.secondary).padding(.leading, 24).padding(.bottom, 5)
              }
            }
          }
        }.padding(.horizontal, 14)
      }
      Divider()
      if let depth {
        NativeDepthControl(model: model, part: model.source, depth: depth)
      } else {
        Text("点选草图或切换到「原生」检查可编辑的尺寸。")
          .font(.callout).foregroundStyle(.secondary).padding(12)
      }
    }.font(.system(size: 12.5))
  }
}

struct NativeDepthControl: View {
  @ObservedObject var model: NativeDocument
  let part: URL
  let depth: NativeDepth
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text("拉伸 D1").fontWeight(.medium)
        Spacer()
        Text(depth.label).monospacedDigit()
      }
      Button(model.kind == .assembly ? "修改并另存整套装配…" : "修改并另存零件…") {
        model.editDepth(part, depth)
      }.disabled(model.busy)
      Text("保留原特征和配合 · 不重新求解").font(.caption).foregroundStyle(.secondary)
    }.padding(.horizontal, 14).padding(.vertical, 9)
  }
}

struct SWComponentTree: View {
  @ObservedObject var model: NativeDocument
  let file: NativeSWFile
  let rows: [SWTreeRow]

  private func part(_ row: SWTreeRow) -> String? {
    guard let i = row.index, file.items.indices.contains(i) else { return nil }
    return file.items[i].part
  }

  private func visible(_ filter: Bool) -> [Int] {
    var result = [Int]()
    var collapsed: Int?
    for (i, row) in rows.enumerated() {
      if filter {
        if model.editableOnly && part(row).flatMap({ file.editable?[$0] }) == nil { continue }
        if !model.search.isEmpty && !row.label.localizedCaseInsensitiveContains(model.search) { continue }
      } else {
        if let depth = collapsed, row.depth > depth { continue }
        collapsed = row.assembly && !model.expanded.contains(i) ? row.depth : nil
      }
      result.append(i)
    }
    return result
  }

  @ViewBuilder private func entry(_ i: Int, flat: Bool) -> some View {
    let row = rows[i]
    let local = part(row)
    let active = row.index != nil && row.index == model.isolated
    let hidden = row.index.map { file.items.indices.contains($0) && file.items[$0].hidden } ?? false
    HStack(spacing: 5) {
      Button {
        if row.assembly {
          if !model.expanded.insert(i).inserted { model.expanded.remove(i) }
          if flat, let path = row.path { model.owner?.book?.open([URL(fileURLWithPath: path)]) }
        } else {
          model.isolated = active ? nil : row.index
          model.original = false
        }
      } label: {
        HStack(spacing: 5) {
          if row.assembly && !flat {
            Image(systemName: model.expanded.contains(i) ? "chevron.down" : "chevron.right")
              .font(.caption).frame(width: 10)
          }
          Image(systemName: row.assembly ? "square.stack.3d.up" : (row.suppressed ? "minus.square" : (hidden ? "eye.slash" : "cube")))
            .foregroundStyle(row.suppressed || hidden ? infoGray : teal).frame(width: 16)
          Text(row.name).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 0)
          if row.suppressed { Text("已压缩").font(.caption).foregroundStyle(.secondary) }
          if let local, let value = file.editable?[local] {
            Text(value.label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
          }
        }.padding(.leading, flat ? 10 : CGFloat(10 + min(5, row.depth)*12))
          .frame(height: 27).contentShape(Rectangle())
      }.buttonStyle(ToolButtonStyle(active: active)).disabled(!row.assembly && row.index == nil)
      if let path = row.path {
        Button { model.owner?.book?.open([URL(fileURLWithPath: path)]) } label: {
          Image(systemName: "arrow.up.right.square")
        }.buttonStyle(.borderless).help("打开子装配和配合")
      }
    }.padding(.trailing, 10).help(row.label)
      .contextMenu {
        if let path = row.path ?? local {
          Button(row.assembly ? "打开子装配和配合" : "打开零件与特征") {
            model.owner?.book?.open([URL(fileURLWithPath: path)])
          }
          if let d = file.editable?[path] {
            Button("修改拉伸并另存整套装配…"){ model.editDepth(URL(fileURLWithPath: path), d) }
          }
        }
      }
  }

  var body: some View {
    let flat = !model.search.isEmpty || model.editableOnly
    let indices = visible(flat)
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        TextField("筛选零件或子装配", text: $model.search).textFieldStyle(.roundedBorder)
        if let count = file.editable?.count, count > 0 {
          Toggle("可改拉伸 \(count)", isOn: $model.editableOnly).toggleStyle(.button).controlSize(.small)
            .help("只列出支持原生拉伸修改的零件实例")
        }
      }.padding(.horizontal, 10).padding(.bottom, 6)
      HStack {
        Button("全部零件") { model.isolated = nil; model.original = false; model.search = ""; model.editableOnly = false }
          .buttonStyle(.plain).fontWeight(.medium)
        Spacer()
        Text("\(flat ? indices.count : file.items.count) 个实例").foregroundStyle(.secondary)
      }.padding(.horizontal, 14).frame(height: 28)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(indices, id: \.self) { i in entry(i, flat: flat) }
          if indices.isEmpty { Text("没有匹配项").foregroundStyle(.secondary).padding() }
        }
      }
      if let i = model.isolated, file.items.indices.contains(i), let path = file.items[i].part {
        let url = URL(fileURLWithPath: path)
        Divider()
        if let material = file.items[i].material {
          Text(material).lineLimit(1).font(.callout).padding(.horizontal, 14).padding(.top, 8)
        }
        if let texture = file.items[i].texture {
          Text(texture).lineLimit(1).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14)
        }
        Button("打开零件与特征") { model.owner?.book?.open([url]) }
          .padding(.horizontal, 14).padding(.top, 9)
        if let depth = file.editable?[path] { NativeDepthControl(model: model, part: url, depth: depth) }
      }
      if file.items.contains(where: { $0.hidden }) {
        Toggle("包括隐藏件", isOn: $model.showHidden)
          .onChange(of: model.showHidden) { _, _ in model.isolated = nil }.padding(12)
      }
    }.font(.system(size: 12.5))
  }
}
