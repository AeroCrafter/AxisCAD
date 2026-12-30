import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct NativeDepth: Decodable {
  struct Field: Decodable {
    let key, feature, name, title: String
    struct Linked: Decodable { let feature, name: String }
    let linked: [Linked]?
    let configuration: String?
    let coordinates: String?
    let measured: Bool?
    let note: String?
    let mm: Double
  }
  let fields: [Field]?
  let basic: Bool?
  let embedded: String?
  let sha: String
  let mm: Double
  var label: String {
    if fields?.contains(where: { $0.key == "fillet" }) == true { return "孔位 · 圆角" }
    if mm == 0 { return fields?.first?.title ?? "直径" }
    return String(format: "%.7g mm", mm)
  }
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
    let role: String?
    var label: String {
      let measurement = unit == "m" ? value * 1000 : value
      let suffix = unit == "m" ? " mm" : (unit == "count" ? "" : " " + unit)
      return name + "   " + String(format: "%.7g", measurement) + suffix
    }
  }
  let number, name, type, state, config: String
  let dimensions: [Dimension]
  let curves, relations: Int?
  struct SketchText: Decodable {
    let index: Int
    let value: String
  }
  struct StoredSpline: Decodable {
    let index, degree: Int
    let poles: [[Double]]
  }
  let texts: [SketchText]?
  let splines: [StoredSpline]?
  let plane, segments: [[Double]]?
  let guides: [Bool]?
  let partial: Bool?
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
  func inspectTree(_ i:Int) {
    guard !busy, treeInputs.isEmpty, !hasNativeEdits, changes.isEmpty,
          let file=display?.file, file.items.indices.contains(i),
          let key=file.items[i].component, file.catalog?[key] != nil else {
      problem = "请先保存或还原当前修改，再打开其他特征树。"
      return
    }
    selectedRow=nil;selectedMate=""
    pane=0; isolated=i; treeInstance=i; original=false; problem=""; status=""
  }

  var treePart: URL? {
    if kind == .part { return source }
    guard let i=treeInstance, let file=display?.file, file.items.indices.contains(i),
          let path=file.items[i].part else { return nil }
    return URL(fileURLWithPath:path)
  }

  var selectedDepth:NativeDepth? {
    guard let file=display?.file else{return nil}
    if let path=treePart?.path {return file.editable?[path]}
    guard let i=treeInstance,file.items.indices.contains(i),let key=file.items[i].component else{return nil}
    return file.editable?["inline/"+key]
  }

  func saveTree(detach:Bool=false) {
    guard !busy, (!treeInputs.isEmpty || detach), let depth=selectedDepth else{return}
    guard let part = treePart ?? (depth.embedded == nil ? nil : source) else{return}
    var values=[String:Double]()
    for (key,raw) in treeInputs {
      let text=raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
      guard let value=Double(text), value.isFinite, value>0 else { problem="请输入有效的毫米数值。"; return }
      values[key]=value
    }
    let assembly=kind == .assembly && !detach
    let panel=NSSavePanel()
    panel.directoryURL=source.deletingLastPathComponent()
    let name=detach ? ((depth.embedded ?? "") as NSString).deletingPathExtension : source.deletingPathExtension().lastPathComponent
    panel.nameFieldStringValue = assembly ? name + " 特征修改" : name + " 修改"
    if assembly {
      panel.nameFieldLabel="新文件夹"
      panel.message="保存原生装配及关联文件，更新同一零件的所有实例。无法满足的配合会阻止保存。"
    } else {
      panel.allowedContentTypes=[UTType(filenameExtension:"sldprt") ?? .data]
      panel.message="另存原生零件。装配内的引用不会被替换。"
    }
    guard panel.runModal() == .OK,let url=panel.url else{return}
    if depth.basic == true {
      guard values.count == 1, let height=values["height"] else { return }
      saveDepth(part,depth,mm:height,to:url)
    } else {
      saveDepth(part,depth,mm:depth.mm,to:url,fields:values,detach:detach)
    }
  }

  func saveDepth(_ part: URL, _ depth: NativeDepth, mm: Double, to target: URL, fields: [String:Double]? = nil,detach:Bool=false) {
    guard let display, !busy, changes.isEmpty, !hasNativeEdits, display.file.editable?[depth.embedded.map{"inline/"+$0} ?? part.path]?.sha == depth.sha else { return }
    let input = source
    let project = kind == .assembly && !detach
    var coupling:[String:Any]?
    if project,let drive,!driveOffset.isEmpty {
      guard let angle=Double(driveOffset.replacingOccurrences(of:",",with:".")),angle.isFinite,abs(angle)<=3600 else {
        problem="请输入正负 3600° 以内的转角。"
        return
      }
      if abs(angle)>1e-6 {
        coupling=["driver":drive.driver,"owner":drive.owner,"ownerSHA":drive.ownerSHA,"degrees":angle]
      }
    }
    let driveJob=coupling
    let output = project ? target.appendingPathComponent(input.lastPathComponent) : target
    let oldSHA = display.file.sourceSHA256
    busy = true
    problem = ""
    status = project ? "正在重建零件并求解原配合…" : "正在保存并回读零件特征…"
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result { () -> String in
        var job: [String: Any] = ["sourceSHA": oldSHA, "part": part.path, "partSHA": depth.sha, "mm": mm]
        if let fields { job["fields"] = fields }
        if let key=depth.embedded { job["component"]=key;job["part"]=nil;job["detach"]=detach }
        if let driveJob { job["drive"] = driveJob }
        var info = Data()
        try NativeSWEngine.run([fields == nil ? "depth" : "features", input.path, target.path],
                               request: JSONSerialization.data(withJSONObject: job),report:{info = $0})
        return SWRebuildResult.message(info, assembly:project)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy = false
        self.status = ""
        switch result {
        case .failure(let error):
          self.problem = error.localizedDescription
        case .success(let message):
          self.treeInputs.removeAll()
          self.driveOffset=""
          self.status = "已另存原生修改，此标签保留原件。"
          if let owner = self.owner, let book = owner.book, book.current === owner, book.canSwitch {
            book.open([output],original:true)
            book.current.native?.openingReport = message
          } else {
            NSWorkspace.shared.activateFileViewerSelecting([output])
          }
        }
      }
    }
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

  private func depth(_ row:SWTreeRow) -> NativeDepth? {
    guard let i=row.index,file.items.indices.contains(i) else{return nil}
    let item=file.items[i]
    return (item.part ?? item.component.map{"inline/"+$0}).flatMap{file.editable?[$0]}
  }

  private func visible(_ filter: Bool) -> [Int] {
    var result = [Int]()
    var collapsed: Int?
    for (i, row) in rows.enumerated() {
      if filter {
        if model.editableOnly && depth(row) == nil { continue }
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
          model.mouseView?.select(row.index.map{Set([$0])} ?? [])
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
          if let value=depth(row) {
            Text(value.label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
          }
        }.padding(.leading, flat ? 10 : CGFloat(10 + min(5, row.depth)*12))
          .frame(height: 27).contentShape(Rectangle())
      }.buttonStyle(ToolButtonStyle(active: active || row.index.map(model.mouseSelection.contains)==true)).disabled(!row.assembly && row.index == nil)
       .simultaneousGesture(TapGesture(count:2).onEnded{
          if let index=row.index {model.inspectTree(index)}
          else if let path=row.path{model.owner?.book?.open([URL(fileURLWithPath:path)])}
       })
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
        }
        if let index = row.index, let key = file.items[index].component, file.catalog?[key] != nil {
          Button("在装配内查看特征树"){model.inspectTree(index)}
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
          Toggle("可编辑 \(count)", isOn: $model.editableOnly).toggleStyle(.button).controlSize(.small)
            .help("列出可在此装配树中直接修改尺寸的零件实例")
        }
      }.padding(.horizontal, 10).padding(.bottom, 6)
      HStack {
        Button("全部零件") { model.isolated = nil; model.mouseView?.select([]);model.original = false; model.search = ""; model.editableOnly = false }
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
      if let i = model.mouseSelection.first ?? model.isolated, file.items.indices.contains(i) {
        let item=file.items[i]
        Divider()
        VStack(alignment:.leading, spacing:7) {
          Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
          if let material = item.material { Text(material).foregroundStyle(.secondary) }
          if let texture = item.texture { Text(texture).font(.caption).foregroundStyle(.secondary) }
          if let key=item.component, let rows=file.catalog?[key] {
            let n=rows.reduce(0){$0+$1.dimensions.count}
            HStack {
              Button("原始特征树"){ model.inspectTree(i) }.controlSize(.small)
              Text("\(n) 个尺寸").font(.callout).foregroundStyle(.secondary)
              Spacer()
              if let path = item.part ?? item.component.map({"inline/"+$0}), file.editable?[path] != nil {
                Button("修改尺寸…"){model.inspectTree(i)}.buttonStyle(.borderedProminent).controlSize(.small)
              }
            }
          }
          if let path=item.part {
            Button("单独打开零件"){ model.owner?.book?.open([URL(fileURLWithPath:path)]) }.buttonStyle(.link)
          } else if let k=item.component,file.editable?["inline/"+k] != nil {
            Text("内嵌零件 · 随装配保存").font(.caption).foregroundStyle(.secondary)
          } else { Text("嵌入零件 · 只读").font(.caption).foregroundStyle(.secondary) }
        }.padding(12)
      }
      if file.items.contains(where: { $0.hidden }) {
        Toggle("包括隐藏件", isOn: $model.showHidden)
          .onChange(of: model.showHidden) { _, _ in model.isolated = nil }.padding(12)
      }
    }.font(.system(size: 12.5))
  }
}
