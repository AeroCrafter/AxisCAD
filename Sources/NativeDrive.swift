import AppKit
import SceneKit
import SwiftUI
import simd

struct SWDrive: Decodable {
  struct Motion: Decodable {
    let index: Int
    let axis, pivot: [Double]
    let gain: Double
    let wheel: Bool
    func transformed(_ pose: simd_float4x4, degrees: Double) -> simd_float4x4 {
      let a = SIMD3<Double>(axis[0],axis[1],axis[2])
      let c = SIMD3<Double>(pivot[0],pivot[1],pivot[2])
      let q = simd_quatd(angle: degrees * gain * .pi / 180, axis: simd_normalize(a))
      func transform(_ p: SIMD4<Float>, point: Bool = false) -> SIMD4<Float> {
        let v = SIMD3(Double(p.x),Double(p.y),Double(p.z))
        let r = point ? q.act(v - c) + c : q.act(v)
        return SIMD4(Float(r.x),Float(r.y),Float(r.z),p.w)
      }
      return simd_float4x4(columns:(transform(pose[0]),transform(pose[1]),transform(pose[2]),transform(pose[3],point:true)))
    }
  }
  let owner, driver, ownerSHA: String
  let gears: [String:Double]
  let members: [Motion]
  func groups(_ file:NativeSWFile) -> [[Int]] {
    let ids = members.filter { $0.wheel && file.items.indices.contains($0.index) }.map(\.index)
    let sets=Dictionary(grouping:ids){i in file.items[i].label.split(separator:"/").dropLast().joined(separator:"/")}
    return sets.keys.sorted().compactMap{sets[$0]}
  }
}

// Preview every occurrence from its saved frame. Never accumulate frame-to-frame errors.
final class SWDrivePreview: ObservableObject {
  @Published private(set) var degrees=0.0
  @Published private(set) var playing=false
  private var initial=[Int:simd_float4x4]()
  private var timer:Timer?
  deinit {timer?.invalidate()}
  func pause() {
    timer?.invalidate()
    timer=nil
    playing=false
  }
  func play(_ model:NativeDocument) {
    if playing {pause();return}
    guard !model.busy else{return}
    let origin = degrees >= 3240 ? 0 : degrees
    let start = ProcessInfo.processInfo.systemUptime
    playing=true
    let loop=Timer(timeInterval:1/30,repeats:true){[weak self, weak model] tick in
      guard let self,let model, !model.busy,model.pane==1 else{tick.invalidate();self?.pause();return}
      let delta=min(360.0,(ProcessInfo.processInfo.systemUptime-start)*60)
      self.set(origin+delta,model:model)
      if delta>=360{self.pause()}
    }
    timer=loop
    RunLoop.main.add(loop,forMode:.common)
  }
  func set(_ value:Double,model:NativeDocument) {
    guard let drive=model.drive,let display=model.display,value.isFinite,abs(value)<=3600 else{return}
    let amount = abs(value)<1e-6 ? 0 : value
    SCNTransaction.begin()
    SCNTransaction.disableActions=true
    for motion in drive.members where display.nodes.indices.contains(motion.index) {
      let node=display.nodes[motion.index]
      let pose=initial[motion.index] ?? node.simdTransform
      initial[motion.index]=pose
      node.simdTransform = amount==0 ? pose : motion.transformed(pose,degrees:amount)
    }
    SCNTransaction.commit()
    degrees=amount
    if model.driveEdited != (amount != 0) { model.driveEdited = amount != 0 }
    if amount==0 {initial.removeAll()}
    model.mouseView?.needsDisplay=true
  }
  func clear(_ model:NativeDocument) {
    pause()
    set(0,model:model)
  }
}

extension NativeDocument {
  var drive: SWDrive? { display?.file.drives?.first }
  var driveRequest: [String:Any]? {
    guard driveEdited,let drive else{return nil}
    return ["driver":drive.driver,"owner":drive.owner,"ownerSHA":drive.ownerSHA,"degrees":drivePreview.degrees]
  }
  func showDriveGroup(_ group:Int) {
    guard let drive,let file=display?.file else{return}
    let groups=drive.groups(file)
    driveFilter = groups.indices.contains(group) ? Set(groups[group]) : nil
    mouseSelection=[]
    isolated=nil
    original=false
  }
  func saveDrive(to target:URL?=nil) {
    drivePreview.pause()
    guard !busy,treeInputs.isEmpty,parameterInputs.isEmpty,changes.isEmpty,
          var job=driveRequest, let file=display?.file else{return}
    let input=source
    let url:URL
    if let target {url=target}
    else {
      let panel=NSSavePanel()
      panel.directoryURL=source.deletingLastPathComponent()
      panel.nameFieldLabel="新文件夹"
      panel.nameFieldStringValue=source.deletingPathExtension().lastPathComponent+" 传动"
      panel.message="另存当前角度下的整套装配和引用零件。原文件保持不变。"
      guard panel.runModal() == .OK,let path=panel.url else{return}
      url=path
    }
    job["sourceSHA"]=file.sourceSHA256
    guard let request=try? JSONSerialization.data(withJSONObject:job) else{return}
    busy=true
    problem=""
    status="正在求解并回读各级装配的齿轮位置…"
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let result=Result { () -> SWDriveReport in
        var data=Data()
        try NativeSWEngine.run(["drive",input.path,url.path],request:request,report:{data=$0})
        return try JSONDecoder().decode(SWDriveReport.self,from:data)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else{return}
        self.busy=false
        self.status=""
        switch result {
        case .failure(let error): self.problem=error.localizedDescription
        case .success(let report):
          self.drivePreview.clear(self)
          self.status="已保存传动位置，此标签保留原件。"
          let output=url.appendingPathComponent(input.lastPathComponent)
          if let owner=self.owner,let book=owner.book,book.current===owner,book.canSwitch {
            book.open([output])
            book.current.native?.openingReport=report.message
          } else {
            NSWorkspace.shared.activateFileViewerSelecting([output])
          }
        }
      }
    }
  }
}

struct SWDriveReport: Decodable {
  let instances,constraints:Int
  var message:String { "已保存齿轮传动 · \(instances) 个实例 · 已核对 \(constraints) 条关联配合" }
}

struct SWDriveControls: View {
  @ObservedObject var model:NativeDocument
  @ObservedObject var preview:SWDrivePreview
  let drive:SWDrive
  @State private var input=""
  @FocusState private var typing:Bool

  private func update(_ text:String) {
    input=text
    guard let angle=Double(text.replacingOccurrences(of:",",with:".")),angle.isFinite,abs(angle)<=3600 else{return}
    preview.pause()
    preview.set(angle,model:model)
  }
  var body: some View {
    let sets=drive.groups(model.display!.file)
    VStack(alignment:.leading,spacing:8) {
      Text((drive.owner as NSString).deletingPathExtension).font(.callout.bold()).lineLimit(1)
      Picker("显示",selection:Binding(get:{
        sets.firstIndex(where:{Set($0)==model.driveFilter}) ?? -1
      },set:{model.showDriveGroup($0)})) {
        Text("整机").tag(-1)
        ForEach(sets.indices,id:\.self) { i in Text("齿轮组 \(i+1)").tag(i) }
      }.labelsHidden().pickerStyle(.segmented)
      HStack {
        Label(drive.driver,systemImage:"gearshape.2").lineLimit(1).help(drive.driver)
        Spacer()
        TextField("转角",text:Binding(get:{typing ? input : String(format:"%.6g",preview.degrees)},set:update))
          .multilineTextAlignment(.trailing).frame(width:70).monospacedDigit().focused($typing)
          .onChange(of:typing){ _,active in if active {input=String(format:"%.9g",preview.degrees);preview.pause()} }
          .onSubmit{typing=false}
        Text("°")
      }
      Slider(value:Binding(get:{min(360,max(-360,preview.degrees))},set:{v in
        typing=false;preview.pause();preview.set(v,model:model)
      }),in:-360...360).accessibilityLabel("输入轴转角")
      ForEach(drive.gears.keys.sorted().filter{$0 != drive.driver},id:\.self) { key in
        HStack {
          Text(key).lineLimit(1)
          Spacer()
          Text(String(format:"%.3f°",preview.degrees*(drive.gears[key] ?? 0))).monospacedDigit()
        }.font(.callout)
      }
      HStack {
        Button {typing=false;model.original=false;preview.play(model)} label:{
          Label(preview.playing ? "暂停":"转一圈",systemImage:preview.playing ? "pause.fill":"play.fill")
        }
        Spacer()
        Button("归零"){typing=false;preview.clear(model)}
        Button("保存位置"){typing=false;model.saveCurrent()}.buttonStyle(.borderedProminent)
          .disabled(!model.driveEdited)
      }
      Text("从已保存位置开始转动 · 联动 \(drive.members.count) 个实例")
        .foregroundStyle(.secondary).font(.caption)
    }.controlSize(.small).font(.system(size:12.5))
      .onDisappear{preview.pause()}
  }
}

struct SWDriveOffset: View {
  @Binding var text:String
  let driver:String
  var body:some View {
    HStack {
      Image(systemName:"gearshape.2")
      Text(driver).lineLimit(1).help(driver)
      Spacer()
      TextField("0",text:$text).multilineTextAlignment(.trailing).frame(width:63)
      Text("°")
    }.help("可选。保存时按原齿轮配合一起转动。留空会保持现有转角。")
  }
}
