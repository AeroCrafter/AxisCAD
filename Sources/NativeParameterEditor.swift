import AppKit
import SceneKit
import SwiftUI
import UniformTypeIdentifiers

struct NativeParameters: Decodable {
  struct Field: Decodable {
    let name, role: String
    let mm: Double
  }
  struct Profile: Decodable, Identifiable {
    let id, title, number, sketch, sha: String
    let fields: [Field]
    func key(_ field: Field) -> String { id + ":" + field.name }
  }
  struct Slide: Decodable, Identifiable {
    let id: Int
    let name, guide, moving: String
    let axis: [Double]
    let gap: Double
    let released: Bool
    var key: String { "mate:\(id)" }
  }
  let sha: String
  let references: [String:String]?
  let profiles: [Profile]
  let slides: [Slide]

  static func scan(_ source: URL, sha: String) throws -> NativeParameters {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try NativeSWEngine.run(["parameters", "inspect", source.path, file.path],
                           request: JSONEncoder().encode(["sha":sha]))
    let result = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    guard result.sha == sha else { throw SWFailure("检查期间源文件发生变化。") }
    return result
  }

  static func number(_ text: String) -> Double? {
    let normal = text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
    guard let value = Double(normal), value.isFinite else { return nil }
    return value
  }

  func request(_ inputs: [String:String]) throws -> Data {
    var parts = [String:Any]()
    var gaps = [String:Double]()
    for profile in profiles {
      var fields = [String:Double]()
      for dim in profile.fields {
        guard let text = inputs[profile.key(dim)] else { continue }
        guard let value = Self.number(text), (0.01...500).contains(value) else {
          throw SWFailure("\(dim.name) 请输入 0.01 至 500 mm。")
        }
        if abs(value-dim.mm) > 1e-8 { fields[dim.name] = value }
      }
      if !fields.isEmpty { parts[profile.id] = ["sha":profile.sha,"dimensions":fields] }
    }
    for slide in slides {
      guard let text = inputs[slide.key] else { continue }
      guard let value = Self.number(text), (0...1000).contains(value) else {
        throw SWFailure("\(slide.name) 请输入 0 至 1000 mm。")
      }
      if abs(value-slide.gap) > 1e-8 || (slide.released && value == 0) {
        gaps[String(slide.id)] = value
      }
    }
    guard !parts.isEmpty || !gaps.isEmpty else { throw SWFailure("尺寸和配合没有变化。") }
    return try JSONSerialization.data(withJSONObject: [
      "parts": parts, "gaps": gaps, "sha": sha, "references": references ?? [:],
    ] as [String:Any])
  }
}

extension NativeDocument {
  var hasNativeEdits: Bool { !parameterInputs.isEmpty || driveEdited }

  func selectParameter(_ name: String = "") {
    guard !busy, !driveEdited else { return }
    parameterSelection = name
    pane = 3
    original = false
    isolated = nil
    scanParameters()
  }

  func scanParameters() {
    guard parameters == nil, !busy, let sha = display?.file.sourceSHA256 else { return }
    guard changes.isEmpty else { problem = "请先保存或还原属性修改。"; return }
    let url = source
    busy = true
    problem = ""
    status = "正在核对草图、定位标注和配合…"
    DispatchQueue.global(qos:.userInitiated).async {
      let result = Result { try NativeParameters.scan(url, sha:sha) }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy = false
        self.status = ""
        switch result {
        case .failure(let error): self.problem = error.localizedDescription
        case .success(let options):
          self.parameters = options
          if !self.parameterSelection.isEmpty &&
             !options.slides.contains(where: { $0.name == self.parameterSelection || $0.guide == self.parameterSelection }) &&
             !options.profiles.contains(where: { $0.sketch == self.parameterSelection }) {
            self.problem = "此记录暂不可编辑。下方仅列出可验证的项目。"
          }
        }
      }
    }
  }

  func setParameter(_ key:String, _ text:String, original value:Double) {
    guard !busy else { return }
    problem = ""
    let number = NativeParameters.number(text)
    if text == String(format:"%.8g",value) {
      parameterInputs.removeValue(forKey:key)
    } else {
      parameterInputs[key] = text
    }
    guard let slide = parameters?.slides.first(where:{ $0.key == key }), let display,
          let i = display.file.items.firstIndex(where:{ $0.title == slide.moving }),
          display.nodes.indices.contains(i), slide.axis.count == 3 else { return }
    // The reader returns world-space vertices for a cached assembly. Give the
    // original node a transient offset; the file is solved again on save.
    if previewPositions[i] == nil { previewPositions[i] = display.nodes[i].simdPosition }
    let gap = number.flatMap { (0...1000).contains($0) ? $0 : nil } ?? slide.gap
    let axis = SIMD3<Float>(Float(slide.axis[0]), Float(slide.axis[1]), Float(slide.axis[2]))
    display.nodes[i].simdPosition = (previewPositions[i] ?? .zero) + axis * Float(gap-slide.gap)
    original = false
    isolated = nil
  }

  func resetParameters() {
    if let display {
      for (index,p) in previewPositions where display.nodes.indices.contains(index) {
        display.nodes[index].simdPosition = p
      }
    }
    previewPositions = [:]
    parameterInputs = [:]
    problem = ""
  }

  func saveParameters(to location:URL? = nil) {
    guard !busy, let options = parameters, options.sha == display?.file.sourceSHA256 else { return }
    guard changes.isEmpty else { problem = "请先还原属性修改。"; return }
    let request:Data
    do { request = try options.request(parameterInputs) }
    catch { problem = error.localizedDescription; return }
    let assembly = kind == .assembly
    var dest = location
    if dest == nil {
      let panel = NSSavePanel()
      panel.directoryURL = source.deletingLastPathComponent()
      let name = source.deletingPathExtension().lastPathComponent
      panel.nameFieldStringValue = name + (assembly ? " 修改" : " 修改.SLDPRT")
      if assembly {
        panel.nameFieldLabel = "新文件夹"
        panel.message = "另存完整装配与引用零件，并在新标签中打开。"
      } else {
        panel.allowedContentTypes = [UTType(filenameExtension:"sldprt") ?? .data]
        panel.message = "保存修改后的原生零件，保留当前文件。"
      }
      guard panel.runModal() == .OK else { return }
      dest = panel.url
    }
    guard let dest, !FileManager.default.fileExists(atPath:dest.path) else {
      problem = "请选择未使用的新名称。"; return
    }
    let input = source
    let output = assembly ? dest.appendingPathComponent(input.deletingLastPathComponent().lastPathComponent)
      .appendingPathComponent(input.lastPathComponent) : dest
    busy = true
    problem = ""
    status = "正在写入原生副本并检查实体、特征和配合…"
    DispatchQueue.global(qos:.userInitiated).async {
      let result = Result {
        try NativeSWEngine.run(["parameters","write",input.path,dest.path],request:request)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy = false
        self.status = ""
        switch result {
        case .failure(let error): self.problem = error.localizedDescription
        case .success:
          self.resetParameters()
          self.status = "副本已保存并校验。此标签仍为原件。"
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

struct NativeParameterEditor: View {
  @ObservedObject var model: NativeDocument
  @State private var slideID = -1
  @State private var expanded = true
  private func input(_ key:String, title:String, original:Double) -> some View {
    let initial = String(format:"%.8g",original)
    let value = Binding<String>(get:{ model.parameterInputs[key] ?? initial },
      set:{ model.setParameter(key,$0,original:original) })
    return HStack {
      Text(title)
      Spacer()
      TextField(initial,text:value).multilineTextAlignment(.trailing)
        .monospacedDigit().frame(width:76).accessibilityLabel(title)
      Text("mm").foregroundStyle(.secondary)
    }
  }
  var body: some View {
    VStack(alignment:.leading,spacing:10) {
      ScrollView {
        VStack(alignment:.leading,spacing:12) {
          if let options = model.parameters {
            if options.profiles.isEmpty && options.slides.isEmpty {
              Text("当前结构仅支持查看。未找到受支持的矩形通槽或轴向配合。")
            }
            ForEach(options.profiles) { part in
              if model.kind == .assembly {
                Text(part.title).font(.headline).lineLimit(2)
              }
              DisclosureGroup(isExpanded:$expanded) {
                VStack(spacing:8) {
                  ForEach(part.fields,id:\.name) { field in
                    input(part.key(field), title:field.name + " · " + field.role,original:field.mm)
                  }
                }.padding(.top,8)
              } label: {
                Label(part.sketch,systemImage:"pencil.and.ruler").fontWeight(.medium)
              }
              Text("保持槽中心线和定位端不动。保存后重开检查实体。")
                .font(.caption).foregroundStyle(.secondary)
              Divider()
            }
            if let first = options.slides.first {
              let selected = options.slides.first { $0.id == slideID } ?? options.slides.first {
                $0.name == model.parameterSelection || $0.guide == model.parameterSelection
              } ?? first
              Label("轴向配合",systemImage:"arrow.up.and.down").font(.headline)
              Picker("配合",selection:Binding(get:{selected.id},set:{slideID=$0})) {
                ForEach(options.slides) { s in
                  Text(s.name+" · "+s.guide+(model.parameterInputs[s.key] == nil ? "" : " *")).tag(s.id)
                }
              }.labelsHidden()
              Text(selected.moving).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
              input(selected.key,title:"轴向间隙",original:selected.gap)
              let gap = NativeParameters.number(model.parameterInputs[selected.key] ?? String(selected.gap))
              HStack {
                Text(gap == 0 ? "重合" : "重合已压缩").foregroundStyle(.secondary)
                Spacer()
                Button("恢复重合") { model.setParameter(selected.key,"0",original:selected.gap) }
              }
              Text("保持同心。正值释放重合并沿轴移动，保存自由位置。输入 0 可让接触面重新贴合。")
                .font(.caption).foregroundStyle(.secondary)
            }
            Text("实验功能 · 仅保存新副本。请保留原件，尚未验证 SOLIDWORKS 完整重建。")
              .font(.caption).foregroundStyle(.secondary)
          } else if model.busy {
            ProgressView("识别原生参数…").controlSize(.small)
          } else {
            Text(model.problem.isEmpty ? "正在准备…" : model.problem).textSelection(.enabled)
            Button("重新检查") { model.scanParameters() }
          }
        }.padding(.horizontal,14).frame(maxWidth:.infinity,alignment:.leading)
      }
      Divider()
      HStack {
        Button("还原") { model.resetParameters() }
        Spacer()
        Button(model.kind == .assembly ? "保存整套装配…" : "保存 SLDPRT…") { model.saveParameters() }
          .buttonStyle(.borderedProminent)
      }.disabled(!model.hasNativeEdits).padding(.horizontal,14).padding(.bottom,12)
    }.font(.system(size:12.5)).disabled(model.busy).onAppear { model.scanParameters() }
  }
}
