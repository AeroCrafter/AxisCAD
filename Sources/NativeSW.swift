import AppKit
import SceneKit
import SwiftUI
import UniformTypeIdentifiers
import simd

struct NativeSWFile: Decodable {
  struct Item: Decodable {
    let label: String
    let hidden: Bool
    let vertices, triangles: Int
    var title: String {
      String(label.split(separator: "/").last?.split(separator: "@").first ?? "—")
    }
  }
  let sourceSHA256: String
  let items: [Item]
  let properties: [String: String]
  let configurations, missing, warnings: [String]
  let unplaced, suppressed: Int
  var visible: Int { items.filter { !$0.hidden }.count }
  var faces: Int { items.filter { !$0.hidden }.reduce(0) { $0 + $1.triangles } }
}

private struct SWFailure: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

// The isolated interpreter loads the signed app's local source archive. No user plug-ins.
enum NativeSWEngine {
  static let formats = ["sldprt", "sldasm"]
  static func run(_ arguments: [String], request: Data? = nil) throws {
    let python = [
      "/usr/local/bin/python3", "/opt/homebrew/bin/python3",
      "/Applications/FreeCAD.app/Contents/Resources/bin/python",
    ].first {
      FileManager.default.isExecutableFile(atPath: $0)
    }
    guard let python,
      let script = Bundle.main.url(forResource: "StepRelayNative", withExtension: "pyz")
    else {
      throw SWFailure("找不到本地读取器。请检查应用资源和 Python 3.11 或更新版本。")
    }
    let process = Process()
    let errors = Pipe()
    let input = Pipe()
    process.executableURL = URL(fileURLWithPath: python)
    process.arguments = ["-I", "-B", script.path] + arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = errors
    process.standardInput = input
    try process.run()
    if let request { try input.fileHandleForWriting.write(contentsOf: request) }
    try input.fileHandleForWriting.close()
    let data = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
      let reason = String(decoding: data.suffix(800), as: UTF8.self)
      throw SWFailure(reason.isEmpty ? "本地读取器已退出。" : reason)
    }
  }

  static func read(_ url: URL, folder: URL, library: URL? = nil) throws -> NativeSWFile {
    var args = ["read", url.path, folder.path]
    if let library { args.append(library.path) }
    try run(args)
    return try JSONDecoder().decode(
      NativeSWFile.self, from: Data(contentsOf: folder.appendingPathComponent("result.json")))
  }

  static func save(_ url: URL, _ destination: URL, sha: String, changes: [String: String]) throws {
    let request = try JSONSerialization.data(withJSONObject: [
      "sourceSHA256": sha, "edits": changes,
    ])
    try run(["save", url.path, destination.path], request: request)
  }
}

// Keep the indexed, world-space display triangles out of the editable solid kernel.
final class SWDisplay {
  let scene = SCNScene()
  let camera = SCNNode()
  var nodes = [SCNNode]()
  var center = SCNVector3Zero
  func frameVisible() {
    let visible = nodes.filter { !$0.isHidden }
    guard let first = visible.first else { return }
    var (low, high) = first.boundingBox
    for node in visible.dropFirst() {
      let (a, b) = node.boundingBox
      low = SCNVector3(min(a.x, low.x), min(a.y, low.y), min(a.z, low.z))
      high = SCNVector3(max(b.x, high.x), max(b.y, high.y), max(b.z, high.z))
    }
    center = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
    let size = max(0.01, high.x - low.x, high.y - low.y, high.z - low.z)
    camera.camera?.orthographicScale = Double(size) * 0.62
    camera.camera?.zNear = Double(size) * 0.001
    camera.camera?.zFar = Double(size) * 30
    camera.position = SCNVector3(
      center.x + size * 0.72, center.y + size * 1.7, center.z + size * 3.0)
    camera.look(at: center)
  }
  var image: NSImage?
  let file: NativeSWFile

  @_optimize(speed)
  static func mesh(_ item: NativeSWFile.Item, _ data: Data) throws -> SCNGeometry {
    let n = item.vertices
    let faces = item.triangles
    guard n > 0, faces > 0, (n + faces) * 12 == data.count else { throw SWFailure("零件网格大小不匹配。") }
    var normal = [SIMD3<Float>](repeating: .zero, count: n)
    try data.withUnsafeBytes { raw in
      let f = raw.bindMemory(to: Float.self)
      let ids = raw.bindMemory(to: UInt32.self)
      func vertex(_ i: Int) -> SIMD3<Float> { SIMD3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2]) }
      for offset in stride(from: 3 * n, to: ids.count, by: 3) {
        let a = Int(ids[offset])
        let b = Int(ids[offset + 1])
        let c = Int(ids[offset + 2])
        guard a < n, b < n, c < n else { throw SWFailure("三角面索引超出范围。") }
        let cross = simd_cross(vertex(b) - vertex(a), vertex(c) - vertex(a))
        normal[a] += cross
        normal[b] += cross
        normal[c] += cross
      }
    }
    for i in normal.indices {
      let length = simd_length(normal[i])
      normal[i] = length > 0 ? normal[i] / length : SIMD3(0, 1, 0)
    }
    let vertices = SCNGeometrySource(
      data: Data(data.prefix(n * 12)), semantic: .vertex, vectorCount: n, usesFloatComponents: true,
      componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
    let normals = SCNGeometrySource(
      data: normal.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: n,
      usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0,
      dataStride: 16)
    let indices = SCNGeometryElement(
      data: Data(data.suffix(faces * 12)), primitiveType: .triangles, primitiveCount: faces,
      bytesPerIndex: 4)
    let geometry = SCNGeometry(sources: [vertices, normals], elements: [indices])
    let paint = SCNMaterial()
    paint.isDoubleSided = true
    paint.lightingModel = .blinn
    paint.diffuse.contents = NSColor(calibratedRed: 0.60, green: 0.63, blue: 0.68, alpha: 1)
    paint.specular.contents = NSColor(white: 0.22, alpha: 1)
    geometry.materials = [paint]
    return geometry
  }

  init(_ source: URL, library: URL? = nil) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "AxisRead-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    file = try NativeSWEngine.read(source, folder: folder, library: library)
    image = NSImage(contentsOf: folder.appendingPathComponent("preview.png"))
    let root = SCNNode()
    scene.rootNode.addChildNode(root)
    for (i, item) in file.items.enumerated() {
      let data = try Data(contentsOf: folder.appendingPathComponent("\(i).mesh"))
      let node = SCNNode(geometry: try Self.mesh(item, data))
      node.name = item.title
      node.isHidden = item.hidden
      nodes.append(node)
      root.addChildNode(node)
    }
    camera.camera = SCNCamera()
    camera.camera?.usesOrthographicProjection = true
    frameVisible()
    scene.rootNode.addChildNode(camera)
    for (type, power, position) in [
      (SCNLight.LightType.ambient, 280.0, SCNVector3Zero),
      (.directional, 920, SCNVector3(3, 5, 6)), (.directional, 480, SCNVector3(-4, 2, -2)),
    ] {
      let light = SCNNode()
      light.light = SCNLight()
      light.light?.type = type
      light.light?.intensity = power
      light.position = position
      if type != .ambient { light.look(at: SCNVector3Zero) }
      scene.rootNode.addChildNode(light)
    }
  }
}

private struct SWCanvas: NSViewRepresentable {
  let display: SWDisplay
  let isolated: Int?
  let hidden: Bool
  final class Coordinator {
    var visible: [Bool] = []
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> SCNView {
    let v = SCNView()
    v.scene = display.scene
    v.pointOfView = display.camera
    v.backgroundColor = .windowBackgroundColor
    v.antialiasingMode = .multisampling4X
    v.allowsCameraControl = true
    v.defaultCameraController.target = display.center
    v.defaultCameraController.automaticTarget = false
    v.defaultCameraController.interactionMode = .orbitTurntable
    return v
  }
  func updateNSView(_ view: SCNView, context: Context) {
    let flags = display.nodes.indices.map { i in
      isolated.map { $0 == i } ?? (!display.file.items[i].hidden || hidden)
    }
    guard flags != context.coordinator.visible else { return }
    context.coordinator.visible = flags
    for (i, node) in display.nodes.enumerated() { node.isHidden = !flags[i] }
    display.frameVisible()
    view.defaultCameraController.target = display.center
    view.pointOfView = display.camera
  }
}

final class SWWindow: NSWindowController, NSWindowDelegate, ObservableObject {
  static var openWindows = [SWWindow]()
  static var current: SWWindow? { NSApp.keyWindow?.delegate as? SWWindow }
  let source: URL
  @Published var display: SWDisplay?
  @Published var problem = ""
  @Published var status = ""
  @Published var busy = false
  @Published var fields = [String: String]()
  var changes: [String: String] { fields.filter { display?.file.properties[$0.key] != $0.value } }
  init(_ url: URL) {
    source = url
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1130, height: 742),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    super.init(window: window)
    window.title = url.lastPathComponent
    window.representedURL = url
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 820, height: 530)
    window.contentView = NSHostingView(rootView: SWInspector(model: self))
    let area = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 820)
    window.setContentSize(
      NSSize(width: min(1170, area.width * 0.89), height: min(780, area.height * 0.84)))
    window.delegate = self
    window.center()
  }
  required init?(coder: NSCoder) { fatalError() }
  static func open(_ url: URL) {
    if let old = openWindows.first(where: { $0.source == url }) {
      old.showWindow(nil)
      return
    }
    let controller = SWWindow(url)
    openWindows.append(controller)
    controller.showWindow(nil)
    controller.load()
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if changes.isEmpty { return true }
    let alert = NSAlert()
    alert.messageText = "放弃未保存的属性修改？"
    alert.addButton(withTitle: "继续编辑")
    alert.addButton(withTitle: "放弃修改")
    return alert.runModal() == .alertSecondButtonReturn
  }
  func windowWillClose(_ notification: Notification) {
    Self.openWindows.removeAll { $0 === self }
    window?.contentView = nil
  }
  func load(_ library: URL? = nil) {
    guard !busy else { return }
    problem = ""
    busy = true
    status = "正在读取本机零件…"
    let file = source
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result { try SWDisplay(file, library: library) }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy = false
        self.status = ""
        switch result {
        case .success(let data):
          if self.display == nil { self.fields = data.file.properties }
          self.display = data
        case .failure(let error): self.problem = error.localizedDescription
        }
      }
    }
  }
  func chooseLibrary() {
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.canChooseFiles = false
    p.message = "选择存放引用零件的文件夹。"
    if p.runModal() == .OK, let url = p.url { load(url) }
  }
  func save() {
    guard let display, !busy, !changes.isEmpty else { return }
    let p = NSSavePanel()
    p.nameFieldStringValue =
      source.deletingPathExtension().lastPathComponent + " 副本." + source.pathExtension
    p.directoryURL = source.deletingLastPathComponent()
    p.message = "仅写入修改的文件属性，保留原几何和引用。请使用新文件名。"
    guard p.runModal() == .OK, let destination = p.url else { return }
    guard !FileManager.default.fileExists(atPath: destination.path),
      destination.pathExtension.lowercased() == source.pathExtension.lowercased()
    else {
      problem = "请选择未被使用的同格式文件名。"
      return
    }
    let edits = changes
    let file = source
    busy = true
    status = "正在校验副本…"
    problem = ""
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result {
        try NativeSWEngine.save(file, destination, sha: display.file.sourceSHA256, changes: edits)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy = false
        self.status = ""
        switch result {
        case .success:
          self.fields = display.file.properties
          self.status = "已保存副本，当前仍显示原件。"
          NSWorkspace.shared.activateFileViewerSelecting([destination])
        case .failure(let error): self.problem = error.localizedDescription
        }
      }
    }
  }
}

private struct SWInspector: View {
  @ObservedObject var model: SWWindow
  @State private var original = false
  @State private var isolated: Int?
  @State private var showHidden = false
  @State private var attributes = false
  @State private var reset = 0

  var body: some View {
    Group {
      if let display = model.display {
        workspace(display).id(ObjectIdentifier(display))
      } else if model.busy {
        ProgressView(model.status).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView(
          "无法打开模型", systemImage: "cube.transparent", description: Text(model.problem))
      }
    }
    .frame(minWidth: 800, minHeight: 488)
    .onChange(of: model.display.map(ObjectIdentifier.init)) { _, _ in isolated = nil }
  }
  func workspace(_ display: SWDisplay) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text(model.source.pathExtension.uppercased()).font(.headline)
        Text(display.file.configurations.joined(separator: " · ")).foregroundStyle(.secondary)
        Spacer()
        Picker("显示", selection: $original) {
          Text("三维").tag(false)
          Text("原图").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 148).disabled(display.image == nil)
        Button {
          isolated = nil
          original = false
          showHidden = false
          reset += 1
        } label: {
          Image(systemName: "viewfinder")
        }.help("还原视角和可见零件")
        Spacer()
        Button("属性另存为…") { model.save() }.disabled(model.busy || model.changes.isEmpty)
      }.padding(.horizontal, 16).padding(.vertical, 10)
      Divider()
      HStack(spacing: 0) {
        VStack(spacing: 0) {
          Picker("检查器", selection: $attributes) {
            Text("零件").tag(false)
            Text("属性").tag(true)
          }.pickerStyle(.segmented).labelsHidden().padding(12)
          if attributes {
            properties(display)
          } else {
            parts(display)
          }
        }.frame(width: 272).background(.background)
        Divider()
        if original, let image = display.image {
          Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
        } else {
          SWCanvas(display: display, isolated: isolated, hidden: showHidden).id(reset)
        }
      }
      Divider()
      HStack {
        if model.busy { ProgressView().controlSize(.small) }
        if !model.problem.isEmpty {
          Text(model.problem).foregroundStyle(.red).lineLimit(2).textSelection(.enabled)
        } else if !model.status.isEmpty {
          Text(model.status)
        } else if original {
          Text("文件内嵌的 SOLIDWORKS 预览")
        } else {
          Text("显示网格  ·  \(display.file.visible) 个可见件  ·  \(display.file.faces) 个三角面")
        }
        Spacer()
        if display.file.unplaced > 0 {
          Text("缺少 \(display.file.unplaced) 个实例").foregroundStyle(.orange)
            .help(display.file.missing.joined(separator: "\n"))
          Button("查找引用…") { model.chooseLibrary() }.disabled(model.busy)
        }
      }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8)
    }
  }
  func parts(_ display: SWDisplay) -> some View {
    VStack(spacing: 0) {
      List {
        Button {
          isolated = nil
          original = false
        } label: {
          Label(display.file.items.count > 1 ? "全部零件" : "零件视图", systemImage: "square.3.layers.3d")
            .fontWeight(.medium)
        }.buttonStyle(.plain)
        ForEach(display.file.items.indices, id: \.self) { i in
          let item = display.file.items[i]
          Button {
            isolated = isolated == i ? nil : i
            original = false
          } label: {
            Label(item.title, systemImage: item.hidden ? "eye.slash" : "cube")
              .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
              .foregroundColor(
                isolated == i ? Color.accentColor : (item.hidden ? .secondary : .primary)
              )
              .lineLimit(1).help(item.label)
          }.buttonStyle(.plain)
        }
      }.listStyle(.sidebar)
      if display.file.items.contains(where: { $0.hidden }) {
        Toggle("包括隐藏件", isOn: $showHidden).onChange(of: showHidden) { _, _ in
          isolated = nil
          original = false
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
      }
    }
  }
  func properties(_ display: SWDisplay) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text("只修改副本的文件属性。几何、配合和配置保持原样。").foregroundStyle(.secondary)
        if !display.file.warnings.isEmpty { Text("此文件版本尚未验证，请在原软件复核副本。").foregroundStyle(.orange) }
        if display.file.properties.isEmpty { Text("未找到可编辑的属性。") }
        ForEach(display.file.properties.keys.sorted(), id: \.self) { key in
          VStack(alignment: .leading, spacing: 4) {
            Text(key).font(.callout).foregroundStyle(.secondary)
            TextField(
              key, text: Binding(get: { model.fields[key] ?? "" }, set: { model.fields[key] = $0 })
            )
            .labelsHidden().textFieldStyle(.roundedBorder).disabled(model.busy)
          }
        }
        Button("还原属性") { model.fields = display.file.properties }.disabled(
          model.busy || model.changes.isEmpty)
      }.padding(14)
    }
  }
}
