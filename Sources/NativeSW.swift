import AppKit
import SceneKit
import SwiftUI
import UniformTypeIdentifiers
import simd

struct NativeSWFile: Decodable {
  struct Item: Decodable {
    let label: String
    let hidden: Bool
    var vertices, triangles: Int
    let linkedVertices, linkedTriangles: Int?
    let part, material, texture, appearance, component: String?
    // Only the uncached assembly reader emits placements. Cached meshes already use world coordinates.
    let meshIndex: Int?
    let placement: [Float]?
    let groups: [SWStripGroup]?
    var title: String {
      String(label.split(separator: "/").last?.split(separator: "@").first ?? "—")
    }
  }
  let sourceSHA256: String
  let items: [Item]
  var editable: [String: NativeDepth]? = nil
  var history: [SWFeatureRecord]? = nil
  var structure: [SWTreeRow]? = nil
  var catalog: [String:[SWFeatureRecord]]? = nil
  var lineage: [String:SWFeatureSource]? = nil
  var mateInfo: SWMateSummary? = nil
  var mateRows: [[String]]? = nil
  var mateDetails: [String]? = nil
  var gearPairs: [String:[Int]]? = nil
  var drives: [SWDrive]? = nil
  var records: [[String]]? = nil
  let properties: [String: String]
  let configurations, missing, warnings: [String]
  let unplaced, suppressed: Int
  var missingTextures: [String]? = nil
  var viewBasis: [Float]? = nil
  var lights: [SWSavedLight]? = nil
  var visible: Int { items.filter { !$0.hidden }.count }
  var faces: Int { items.filter { !$0.hidden }.reduce(0) { $0 + $1.triangles } }
}

struct SWFailure: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

// The isolated interpreter loads the signed app's local source archive. No user plug-ins.
enum NativeSWEngine {
  static let formats = ["sldprt", "sldasm"]
  static func run(_ arguments: [String], request: Data? = nil, report: ((Data) -> Void)? = nil) throws {
    let parametric = arguments.first == "parameters" || arguments.first == "features"
    let local = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/StepRelay/Native/py/bin/python").path
    let preferred = ["read","recognize","drive"].contains(arguments.first ?? "") ? [local] : []
    let python = (parametric ? [local] : preferred + [
      "/usr/local/bin/python3", "/opt/homebrew/bin/python3",
      "/Applications/FreeCAD.app/Contents/Resources/bin/python",
    ]).first {
      FileManager.default.isExecutableFile(atPath: $0)
    }
    let reader: String
    switch arguments.first {
    case "read": reader = "AssemblyReader"
    case "recognize": reader = "NativeRecognition"
    case "drive": reader = "NativeDrive"
    case "parameters": reader = "NativeParameters"
    case "depth", "features": reader = "NativeDepth"
    default: reader = "StepRelayNative"
    }
    guard let python,
      let script = Bundle.main.url(forResource: reader, withExtension: reader == "StepRelayNative" ? "pyz":"py")
    else {
      throw SWFailure("找不到本地读取器。请检查应用资源和 Python 3.11 或更新版本。")
    }
    let process = Process()
    let errors = Pipe()
    let input = Pipe()
    process.executableURL = URL(fileURLWithPath: python)
    process.arguments = ["-I", "-B", script.path] + arguments
    if report != nil { process.standardOutput = errors } else { process.standardOutput = FileHandle.nullDevice }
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
    report?(data)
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

// Native display triangles and exact modeling geometry remain separate.
final class SWDisplay {
  let scene = SCNScene()
  let camera = SCNNode()
  var nodes = [SCNNode]()
  var center = SCNVector3Zero
  private(set) var viewUp = SCNVector3(0,1,0)
  func frameVisible() {
    let visible = nodes.filter { !$0.isHidden }
    guard !visible.isEmpty else { return }
    var low = SCNVector3(CGFloat.infinity, CGFloat.infinity, CGFloat.infinity)
    var high = SCNVector3(-CGFloat.infinity, -CGFloat.infinity, -CGFloat.infinity)
    for node in visible {
      let (a,b) = node.boundingBox
      for x in [a.x,b.x] { for y in [a.y,b.y] { for z in [a.z,b.z] {
        let p = node.convertPosition(SCNVector3(x,y,z), to: nil)
        low = SCNVector3(min(p.x, low.x), min(p.y, low.y), min(p.z, low.z))
        high = SCNVector3(max(p.x, high.x), max(p.y, high.y), max(p.z, high.z))
      } } }
    }
    center = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
    let size = max(0.01, high.x - low.x, high.y - low.y, high.z - low.z)
    camera.camera?.orthographicScale = Double(size) * 0.62
    camera.camera?.zNear = Double(size) * 0.001
    camera.camera?.zFar = Double(size) * 30
    if let b = file.viewBasis, b.count == 9 {
      let up = SIMD3(b[1],b[4],b[7])
      let front = SIMD3(b[2],b[5],b[8])
      viewUp = SCNVector3(up)
      let focus = SIMD3<Float>(center)
      camera.simdPosition = focus + front * Float(size*3)
      camera.look(at:center, up:viewUp, localFront:SCNVector3(0,0,-1))
    } else {
      camera.position = SCNVector3(
        center.x + size * 0.72, center.y + size * 1.7, center.z + size * 3.0)
      camera.look(at: center)
    }
  }
  var variants = [Int:(SCNGeometry,SCNGeometry)]()
  var image: NSImage?
  let file: NativeSWFile
  let textureCount, textureFailures: Int

  @_optimize(speed)
  static func mesh(_ item: NativeSWFile.Item, _ data: Data) throws -> SCNGeometry {
    let n = item.vertices
    let faces = item.triangles
    guard n > 0, faces > 0, (n + faces) * 12 == data.count else { throw SWFailure("零件网格大小不匹配。") }
    // A welded display mesh shares positions across both sides of a
    // crease. Give each smooth fan its own normal and texture coordinates.
    let surface = try SWCreaseMesh(data, vertices: n, triangles: faces)
    let xyz = surface.positions.withUnsafeBytes { Data($0) }
    let count = surface.normals.count
    let vertices = SCNGeometrySource(
      data: xyz, semantic: .vertex, vectorCount: count, usesFloatComponents: true,
      componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
    let normals = SCNGeometrySource(
      data: surface.normals.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: count,
      usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0,
      dataStride: 16)
    let indices = SCNGeometryElement(indices: surface.indices, primitiveType: .triangles)
    var sources = [vertices,normals]
    let image = SWLook.texture(item.texture)
    if image != nil { sources.append(SWLook.uv(xyz,surface.normals)) }
    let geometry = SCNGeometry(sources:sources, elements: [indices])
    let paint = SCNMaterial()
    paint.isDoubleSided = true
    paint.lightingModel = .blinn
    paint.diffuse.contents = NSColor(calibratedRed: 0.60, green: 0.63, blue: 0.68, alpha: 1)
    paint.specular.contents = NSColor(white: 0.22, alpha: 1)
    SWLook.apply(paint,item,image)
    geometry.materials = [paint]
    return geometry
  }

  init(_ source: URL, library: URL? = nil) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "AxisRead-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let preview = folder.appendingPathComponent("preview.png")
    let decoded:NativeSWFile
    do {
      decoded = try NativeSWEngine.read(source, folder: folder, library: library)
    } catch {
      guard FileManager.default.fileExists(atPath:preview.path), NSImage(contentsOf:preview) != nil else {throw error}
      decoded = NativeSWFile(sourceSHA256:try NativeRequest.hash(source), items:[], properties:[:],
                             configurations:[], missing:[], warnings:[error.localizedDescription], unplaced:0, suppressed:0)
    }
    file = decoded
    image = NSImage(contentsOf: preview)
    let root = SCNNode()
    scene.rootNode.addChildNode(root)
    var geometries=[Int:SCNGeometry]()
    let textures = SWTextures(folder)
    for (i, item) in file.items.enumerated() {
      let key=item.meshIndex ?? i
      if geometries[key]==nil {
        let data=try Data(contentsOf:folder.appendingPathComponent("\(key).mesh"))
        if let groups = item.groups {
          geometries[key] = try Self.stripGeometry(item,groups,data,textures)
        } else {
          geometries[key] = try Self.mesh(item,data)
        }
      }
      let node=SCNNode(geometry:geometries[key])
      if let m=item.placement {
        guard m.count==16,m.allSatisfy({$0.isFinite && abs($0)<1e7}) else{throw SWFailure("装配位置无效")}
        node.simdTransform=simd_float4x4(columns: (
          SIMD4(m[0],m[1],m[2],0),SIMD4(m[4],m[5],m[6],0),SIMD4(m[8],m[9],m[10],0),
          SIMD4(m[12]*1000,m[13]*1000,m[14]*1000,1)))
      }
      if let count=item.linkedVertices, let triangles=item.linkedTriangles, let saved=node.geometry {
        var linked=item
        linked.vertices=count; linked.triangles=triangles
        let alt=try Self.mesh(linked,Data(contentsOf:folder.appendingPathComponent("\(i).linked")))
        // Different tessellation density alone must not replace an assembly-specific cut.
        let (lo,hi)=saved.boundingBox
        let (l,h)=alt.boundingBox
        let envelopeDelta=max(abs(lo.x-l.x),abs(lo.y-l.y),abs(lo.z-l.z),abs(hi.x-h.x),abs(hi.y-h.y),abs(hi.z-h.z))
        if envelopeDelta > 0.02 && item.texture != "carbonfiber.jpg" {
          variants[i]=(saved,alt)
        }
      }
      node.name = item.title
      node.isHidden = item.hidden
      nodes.append(node)
      root.addChildNode(node)
    }
    textureCount = textures.count
    textureFailures = textures.failed.count + (file.missingTextures?.count ?? 0)
    camera.camera = SCNCamera()
    camera.camera?.usesOrthographicProjection = true
    frameVisible()
    scene.rootNode.addChildNode(camera)
    if let lights = file.lights, lights.contains(where: { $0.direction != nil }) {
      for lamp in lights { lamp.attach(to: camera) }
    } else {
      for lamp in SWSavedLight.fallback { lamp.attach(to: scene.rootNode) }
    }
  }
}

private struct SWCanvas: NSViewRepresentable {
  let model: NativeDocument
  let display: SWDisplay
  let isolated: Int?
  let hidden: Bool
  let saved: Bool
  let featureView: Bool
  let gearSet:Set<Int>?
  final class Coordinator {
    var visible: [Bool] = []
    var saved: Bool?
    var featureView = false
  }
  func makeCoordinator() -> Coordinator {
    let state = Coordinator()
    state.visible = display.nodes.map { !$0.isHidden }
    return state
  }
  func makeNSView(context: Context) -> NativeMouseView {
    let v = NativeMouseView(frame:.zero)
    v.attach(model,display)
    return v
  }
  static func dismantleNSView(_ view:NativeMouseView, coordinator:Coordinator) {
    view.restoreAppearance()
  }
  func updateNSView(_ view: NativeMouseView, context: Context) {
    let flags = display.nodes.indices.map { i in
      gearSet?.contains(i) ?? isolated.map { $0 == i } ?? (!display.file.items[i].hidden || hidden)
    }
    let changed = context.coordinator.saved != saved && !display.variants.isEmpty
    guard flags != context.coordinator.visible || changed || featureView != context.coordinator.featureView else { return }
    view.restoreAppearance()
    context.coordinator.featureView = featureView
    if changed {
      context.coordinator.saved = saved
      for (i,pair) in display.variants { display.nodes[i].geometry = saved ? pair.0 : pair.1 }
    }
    context.coordinator.visible = flags
    for (i, node) in display.nodes.enumerated() { node.isHidden = !flags[i] }
    display.frameVisible()
    if featureView, let index = flags.firstIndex(of:true) {
      // View the sketch normal obliquely in part space so holes remain visible
      // even when the original assembly was saved nearly edge-on.
      let node = display.nodes[index]
      let forward = simd_normalize(node.simdConvertVector(SIMD3<Float>(0.48, -0.38, 1), to:nil))
      let up = simd_normalize(node.simdConvertVector(SIMD3<Float>(1,0,0), to:nil))
      let range = Float(display.camera.camera?.orthographicScale ?? 1)
      display.camera.simdPosition = SIMD3<Float>(display.center) + forward * (range*5)
      display.camera.look(at:display.center, up:SCNVector3(up), localFront:SCNVector3(0,0,-1))
    }
    if let gearSet,let motion=display.file.drives?.first?.members.first(where:{gearSet.contains($0.index)}) {
      let n=SIMD3<Float>(Float(motion.axis[0]),Float(motion.axis[1]),Float(motion.axis[2]))
      let top:SIMD3<Float> = abs(n.y)<0.95 ? [0,1,0] : [0,0,1]
      let forward=simd_normalize(-n+top*0.24+simd_cross(n,top)*0.28)
      let range=Float(display.camera.camera?.orthographicScale ?? 1)
      display.camera.simdPosition=SIMD3<Float>(display.center)+forward*(range*5)
      display.camera.look(at:display.center,up:SCNVector3(top),localFront:SCNVector3(0,0,-1))
    }
    view.adoptCamera()
    if gearSet != nil {view.fitMouseView()}
  }
}

final class NativeDocument: ObservableObject {
  weak var owner: Studio?
  var kind:DocumentKind {source.pathExtension.lowercased()=="sldasm" ? .assembly:.part}
  let exchange: URL?
  let source: URL
  @Published var display: SWDisplay?
  @Published var parameters: NativeParameters?
  @Published var parameterSelection = ""
  @Published var parameterInputs = [String:String]() { didSet { owner?.objectWillChange.send() } }
  var previewPositions = [Int:SIMD3<Float>]()
  @Published var problem = ""
  @Published var status = ""
  @Published var search = ""
  @Published var original = false
  weak var mouseView:NativeMouseView?
  @Published var mouseSelection=Set<Int>()
  @Published var isolated: Int? { didSet { if oldValue != isolated {mouseSelection=[]} } }
  @Published var showHidden = false
  let drivePreview=SWDrivePreview()
  @Published var driveOpen=false
  @Published var driveFilter:Set<Int>?
  @Published var driveEdited=false { didSet { owner?.objectWillChange.send() } }
  @Published var driveOffset=""
  @Published var pane = 0 { didSet { if pane != 1 {driveOpen=false;driveFilter=nil;drivePreview.pause()} } }
  @Published var editableOnly = false
  @Published var treeInstance: Int?
  @Published var treeInputs = [String:String]() { didSet { owner?.objectWillChange.send() } }
  var openingReport = ""
  @Published var expanded = Set<Int>()
  @Published var saved = true
  @Published var busy = false {didSet{owner?.objectWillChange.send()}}
  @Published var fields = [String: String]() {didSet{owner?.objectWillChange.send()}}
  var changes: [String: String] { fields.filter { display?.file.properties[$0.key] != $0.value } }
  init(_ url: URL) {
    source=url
    exchange=Self.exchangeFile(url)
    pane = kind == .part ? 1 : 0
  }
  static func exchangeFile(_ source:URL)->URL? {
    let parent=source.deletingLastPathComponent()
    let directories=source.pathExtension.lowercased()=="sldasm" ? [parent,parent.deletingLastPathComponent()]:[parent]
    let stem=source.deletingPathExtension().lastPathComponent
    for folder in directories {
      let candidates=(try? FileManager.default.contentsOfDirectory(at:folder,
        includingPropertiesForKeys:[.isSymbolicLinkKey,.isRegularFileKey],options:.skipsHiddenFiles)) ?? []
      let matches=candidates.filter{ item in
        guard ["step","stp"].contains(item.pathExtension.lowercased()),
              item.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(stem) == .orderedSame,
              let attrs=try? item.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        else{return false}
        return attrs.isRegularFile == true && attrs.isSymbolicLink == false
      }
      if !matches.isEmpty{return matches.count==1 ? matches[0]:nil}
    }
    return nil
  }
  func importSolid(){
    var selected=exchange
    if selected==nil{
      let p=NSOpenPanel()
      p.directoryURL=source.deletingLastPathComponent()
      p.allowedContentTypes=["step","stp"].compactMap{UTType(filenameExtension:$0)}
      p.message="选择此模型配套的 STEP。实体会在新的建模标签中打开。"
      guard p.runModal() == .OK else{return}
      selected=p.url
    }
    if let selected{owner?.book?.open([selected],as:kind)}
  }
  func canClose() -> Bool {
    if busy{return false}
    if changes.isEmpty && !hasNativeEdits && treeInputs.isEmpty { return true }
    let alert = NSAlert()
    alert.messageText = "放弃未保存的修改？"
    alert.addButton(withTitle: "继续编辑")
    alert.addButton(withTitle: "放弃修改")
    return alert.runModal() == .alertSecondButtonReturn
  }
  func load(_ library: URL? = nil) {
    guard !hasNativeEdits && treeInputs.isEmpty else { problem = "请先保存或还原原生修改。"; return }
    parameters = nil
    guard !busy else { return }
    problem = ""
    busy = true
    status = kind == .part ? "正在读取零件…":"正在读取装配树和引用零件…"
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
          self.mouseSelection=[]
          self.isolated=nil
          self.treeInstance=nil
          self.status = self.openingReport
          self.openingReport = ""
          self.showHidden=false
          self.saved=true
          self.original=data.nodes.isEmpty
          self.display = data
          #if !AXIS_TEST
          RecentModels.remember(file,nativePreview:data.image)
          NSDocumentController.shared.noteNewRecentDocumentURL(file)
          #endif
        case .failure(let error): self.problem = error.localizedDescription
        }
      }
    }
  }
  func editSolid(_ part:URL) {
    guard !busy else{return}
    let panel=NSSavePanel()
    panel.nameFieldStringValue=part.deletingPathExtension().lastPathComponent+".axis"
    panel.message="新建可直接改面的实体工程。原生草图、配合和历史不会写回原文件。"
    guard panel.runModal() == .OK,let target=panel.url else{return}
    guard target.pathExtension.lowercased()=="axis",!FileManager.default.fileExists(atPath:target.path) else{problem="请选择新的 .axis 文件名。";return}
    busy=true;status="正在提取并验证封闭实体…";problem=""
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let result=Result { try SWLook.convert(part,to:target) }
      DispatchQueue.main.async { [weak self] in
        guard let self else{return}
        self.busy=false;self.status=""
        switch result {
        case .success:
          self.status="已创建独立实体工程。"
          self.owner?.book?.open([target])
        case .failure(let error): self.problem=error.localizedDescription
        }
      }
    }
  }

  func chooseLibrary() {
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.canChooseFiles = false
    p.message = "选择存放引用零件或贴图的文件夹。"
    if p.runModal() == .OK, let url = p.url { load(url) }
  }
  static func writeCopy(_ file:URL,to destination:URL,sha:String,edits:[String:String])throws{
    let ext=file.pathExtension.lowercased()
    guard NativeSWEngine.formats.contains(ext), destination.pathExtension.lowercased()==ext,
          !FileManager.default.fileExists(atPath:destination.path) else{
      throw SWFailure("请选用同格式的新文件名。")
    }
    if !edits.isEmpty{
      try NativeSWEngine.save(file,destination,sha:sha,changes:edits)
      return
    }
    let bytes=try Data(contentsOf:file)
    guard try NativeRequest.hash(file)==sha else{throw SWFailure("原件已更改，请先重新打开。")}
    try bytes.write(to:destination,options:.withoutOverwriting)
    guard try NativeRequest.hash(destination)==sha else{throw SWFailure("副本校验未通过。")}
  }
  func save() {
    if !treeInputs.isEmpty { saveTree(); return }
    if driveEdited { saveDrive(); return }
    if hasNativeEdits { saveParameters(); return }
    guard let display, !busy else { return }
    let p = NSSavePanel()
    p.nameFieldStringValue =
      source.deletingPathExtension().lastPathComponent + " 副本." + source.pathExtension
    p.directoryURL = source.deletingLastPathComponent()
    p.allowedContentTypes=[UTType(filenameExtension:source.pathExtension) ?? .data]
    p.message = changes.isEmpty ? "保存原生文件的完整副本，引用文件仍需保持原有位置。":"仅写入修改的文件属性，保留原几何和引用。请使用新文件名。"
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
        try Self.writeCopy(file,to:destination,sha:display.file.sourceSHA256,edits:edits)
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
  @ObservedObject var model: NativeDocument
  @State private var reset = 0

  var body: some View {
    Group {
      if let display = model.display {
        workspace(display).id(ObjectIdentifier(display))
      } else if model.busy {
        ProgressView(model.status).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        VStack(spacing:12){
          Text("无法读取显示几何").font(.headline)
          Text(model.problem).frame(maxWidth:530).textSelection(.enabled)
          Button("查找引用…"){model.chooseLibrary()}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
      }
    }
    .frame(minWidth: 800, minHeight: 488)
    .background(Color.white, ignoresSafeAreaEdges: [])
  }
  var isAssembly: Bool { model.kind == .assembly }
  func workspace(_ display: SWDisplay) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text(model.source.pathExtension.uppercased()).font(.headline)
        Text(display.file.configurations.joined(separator: " · ")).foregroundStyle(.secondary)
        Spacer()
        Picker("显示", selection: $model.original) {
          Text("三维").tag(false)
          Text("原图").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 148).disabled(display.image == nil || display.nodes.isEmpty)
        Button {
          if model.treeInputs.isEmpty { model.treeInstance = nil; model.isolated = nil }
          model.original = false
          model.showHidden = false
          model.saved = true
          display.frameVisible()
          reset += 1
        } label: {
          Image(systemName: "viewfinder")
        }.help("还原视角和可见零件")
        Spacer()
        if isAssembly, let i = model.isolated, model.treeInstance == nil,
           display.file.items.indices.contains(i), let key=display.file.items[i].component,
           display.file.catalog?[key] != nil {
          Button("原始特征树"){ model.inspectTree(i) }.disabled(model.busy)
        }
        Menu("转换") {
          Button("恢复 AxisCAD 设计历史…") {
            model.owner?.book?.restoreDesign(model)
          }.disabled(model.busy)
          Divider()
          if let part = selectedPart(display) {
            Button("经 STEP 转为独立实体副本…"){model.editSolid(part)}
          }
          Button(model.exchange==nil ? "打开配套 STEP…":"打开同名 STEP"){model.importSolid()}
        }.fixedSize().disabled(model.busy)
        Button((model.hasNativeEdits || !model.treeInputs.isEmpty) ? "保存原生修改…" : "另存为 ."+model.source.pathExtension.uppercased()+"…") { model.save() }.disabled(model.busy)
      }.padding(.horizontal, 16).padding(.vertical, 10).background(Color.white,ignoresSafeAreaEdges:[])
      Divider()
      HStack(spacing: 0) {
        VStack(spacing: 0) {
          Picker("检查器", selection: $model.pane) {
            Text(isAssembly ? "装配树" : "零件").tag(0).disabled(model.driveEdited)
            Text(isAssembly ? "配合" : "特征").tag(1)
            Text("原生").tag(3).disabled(!model.changes.isEmpty || model.driveEdited)
            Text("属性").tag(2).disabled(model.hasNativeEdits)
          }.pickerStyle(.segmented).labelsHidden().padding(12)
            .disabled(!model.treeInputs.isEmpty || model.busy)
          if model.pane == 0, let i = model.treeInstance, display.file.items.indices.contains(i),
             let key = display.file.items[i].component, let rows = display.file.catalog?[key] {
            SWFeatureList(model:model, history:rows, instance:i)
          } else if model.pane == 3 {
            NativeParameterEditor(model:model)
          } else if model.pane == 1, let history = display.file.history, !history.isEmpty {
            SWFeatureList(model:model, history:history)
          } else if model.pane == 1, isAssembly, let summary=display.file.mateInfo,
                    let rows=display.file.mateRows, !rows.isEmpty {
            SWAssemblyMates(model:model, file:display.file, summary:summary, rows:rows)
          } else if model.pane == 1 {
            SWRecords(file:display.file,assembly:isAssembly, onEdit:{ model.selectParameter($0) })
          } else if model.pane == 2 {
            properties(display)
          } else if let tree = display.file.structure, !tree.isEmpty {
            SWComponentTree(model:model, file:display.file, rows:tree)
          } else {
            parts(display)
          }
        }.frame(width: 306).background(.background)
        Divider()
        if model.original || display.nodes.isEmpty, let image = display.image {
          Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
        } else {
          SWCanvas(model: model, display: display, isolated: model.isolated, hidden: model.showHidden, saved: model.saved,
                   featureView: model.pane == 0 && model.treeInstance != nil,gearSet:model.driveFilter).id(reset)
        }
      }
      Divider()
      HStack {
        if model.busy { ProgressView().controlSize(.small) }
        if !model.problem.isEmpty {
          Text(model.problem).foregroundStyle(.red).lineLimit(2).textSelection(.enabled)
        } else if !model.status.isEmpty {
          Text(model.status)
        } else if display.nodes.isEmpty {
          Text("仅有文件预览 · 暂未读到可显示的三维数据").foregroundStyle(.orange)
        } else if model.original {
          Text("文件内嵌的 SOLIDWORKS 预览")
        } else {
          if let i=model.mouseSelection.first,display.file.items.indices.contains(i){
            Text(model.mouseSelection.count==1 ? "已选  ·  "+display.file.items[i].title : "已选 \(model.mouseSelection.count) 个零部件")
          }else if let index=model.isolated,display.file.items.indices.contains(index){
            Text("单独显示  ·  "+display.file.items[index].title)
          }else{
            let visible=model.showHidden ? display.file.items.count:display.file.visible
            Text("显示网格  ·  \(visible) / \(display.file.items.count) 个零件  ·  已压缩 \(display.file.suppressed) 个引用")
          }
        }
        Spacer()
        if display.textureCount > 0 && !model.original {
          Text("贴图 \(display.textureCount)").help("装配中已加载的贴图，包括法线贴图")
        }
        if display.textureFailures > 0 {
          Text("未载入 \(display.textureFailures) 张贴图").foregroundStyle(.orange)
            .help((display.file.missingTextures ?? []).joined(separator: "\n"))
        }
        if display.file.unplaced > 0 {
          Text("未载入 \(display.file.unplaced) 个实例").foregroundStyle(.orange)
            .help(display.file.missing.joined(separator: "\n"))
        }
        if display.file.unplaced > 0 || display.textureFailures > 0 {
          Button("查找引用…") { model.chooseLibrary() }.disabled(model.busy)
        }
      }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8)
    }
  }
  func selectedPart(_ display:SWDisplay) -> URL? {
    if !isAssembly { return model.source }
    guard let i=model.isolated,display.file.items.indices.contains(i),let path=display.file.items[i].part else{return nil}
    return URL(fileURLWithPath:path)
  }

  func parts(_ display: SWDisplay) -> some View {
    let items=display.file.items
    let indices=items.indices.filter{model.search.isEmpty || items[$0].label.localizedCaseInsensitiveContains(model.search)}
    return VStack(alignment:.leading,spacing:0){
      if items.count>8{
        TextField("筛选零件",text:$model.search).textFieldStyle(.roundedBorder)
          .padding(.horizontal,10).padding(.bottom,8)
      }
      Button {
        model.isolated=nil
        model.original=false
      }label:{
        HStack(spacing:7){
          DeskGlyph("asm","square.stack.3d.up",16)
          Text(items.count>1 ? "全部零件":"零件视图").fontWeight(.medium)
          Spacer()
          Text("\(indices.count)").foregroundStyle(.secondary)
        }.padding(.horizontal,12).frame(height:28).contentShape(Rectangle())
      }.buttonStyle(.plain)
      Divider()
      ScrollView{
        LazyVStack(alignment:.leading,spacing:0){
          ForEach(indices,id:\.self){i in
            let item=items[i]
            Button{
              model.isolated=model.isolated==i ? nil:i
              model.original=false
            }label:{
              HStack(spacing:7){
                Image(systemName:item.hidden ? "eye.slash":"cube").frame(width:16).foregroundStyle(item.hidden ? infoGray:teal)
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
              }.padding(.horizontal,12).frame(height:26).contentShape(Rectangle())
            }.buttonStyle(ToolButtonStyle(active:model.isolated==i || model.mouseSelection.contains(i))).help(item.label)
              .contextMenu {
                if isAssembly, let part=item.part {
                  Button("打开零件与特征"){model.owner?.book?.open([URL(fileURLWithPath:part)])}
                  Button("经 STEP 转为独立实体副本…"){model.editSolid(URL(fileURLWithPath:part))}.disabled(model.busy)
                }
              }
          }
        }
      }
      if let i=model.isolated,display.file.items.indices.contains(i) {
        let info=display.file.items[i]
        VStack(alignment:.leading,spacing:5){
          if let m=info.material {Text(m).font(.callout)}
          if let tx=info.texture {Text(tx).font(.caption).foregroundStyle(.secondary)}
          if let p=info.part,isAssembly{Button("打开零件与特征"){model.owner?.book?.open([URL(fileURLWithPath:p)])}}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14)
      }
      if !display.variants.isEmpty {
        Toggle("使用装配缓存",isOn:$model.saved).help("默认使用装配保存时的几何。关闭可对比尺寸有差异的关联零件，碳板保持装配状态。")
          .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14).padding(.top,10)
      }
      if items.contains(where:{$0.hidden}){
        Divider()
        Toggle("包括隐藏件",isOn:$model.showHidden).onChange(of:model.showHidden){_,_ in
          model.isolated=nil;model.original=false
        }.padding(12)
      }
    }.font(.system(size:12.5))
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

struct NativeWorkspace:View {
    @ObservedObject var s:Studio
    @ObservedObject var book:DocumentBook
    @ObservedObject var model:NativeDocument
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:10){
                Text("AxisCAD").italic().font(.system(size:18,weight:.bold)).foregroundStyle(Color(nsColor:rgb("BC2026"))).padding(.leading,9)
                Button{s.chooseDocument()}label:{DeskGlyph("new","doc",18)}.help("新建  ⌘N")
                Button{s.open()}label:{DeskGlyph("open","folder",18)}.help("打开  ⌘O")
                Button{model.save()}label:{DeskGlyph("save","externaldrive",18)}.help("另存原生副本  ⌘S")
                    .disabled(model.display==nil || model.busy)
                Text(s.tabTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity).overlay(TitleDrag())
                CaptionButtons(studio:s)
            }.buttonStyle(.plain).frame(height:31).background(barColor).zIndex(10)
            DocumentTabs(book:book)
            Divider()
            SWInspector(model:model)
        }.background(Color.white)
    }
}
