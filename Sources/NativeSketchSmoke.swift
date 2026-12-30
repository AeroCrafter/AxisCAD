#if AXIS_TEST
import Foundation

func testNativeProfiles(_ file:NativeSWFile, fixtures:URL, target:URL) throws {
  let kernel=AxisKernel()
  let volumeFile=fixtures.appendingPathComponent("volumes.json")
  let volumes=(try? JSONDecoder().decode([String:Double].self,from:Data(contentsOf:volumeFile))) ?? [:]
  func check(_ original:Project, _ name:String) throws {
    var project=original
    let request=try project.buildRequest(in:target)
    let result=kernel.request(request)
    guard let rows=result["bodies"] as? [Dict], !rows.isEmpty, result["error"]==nil else {
      throw SWFailure(name+" "+(result["error"] as? String ?? "没有几何"))
    }
    if project.features.last?.kind=="pad",let expected=volumes[name] {
      let keys = rows.compactMap{$0["key"] as? String}
      let mass = kernel.request(["action":"mass","keys":keys])
      let volume=mass["volume"] as? Double ?? 0
      print("PAD VOLUME",name,expected,volume)
      guard abs(volume-expected)<max(1e-5,expected*1e-7) else {throw SWFailure("重建后体积不一致")}
    }
    guard var net=project.features[0].net else {throw SWFailure("未生成可编辑线段")}
    for i in net.nodes.indices {net.nodes[i] *= 1.001}
    project.features[0].net=net
    let document=try JSONEncoder().encode(project)
    var copy=try JSONDecoder().decode(Project.self,from:document)
    let second=kernel.request(try copy.buildRequest(in:target))
    guard let edited=second["bodies"] as? [Dict], edited.count==rows.count, second["error"]==nil else {
      throw SWFailure("修改后重建失败")
    }
  }
  var native=0, imports=0, pads=0
  for (name,rows) in (file.catalog ?? [:]).sorted(by:{$0.key<$1.key}) {
    if let first=rows.filter({$0.editableOutline}).min(by:{($0.curves ?? 0)<($1.curves ?? 0)}) {
      do {
        try check(first.sketchCopy(),name)
        native+=1
        print("WIRE",name,first.number)
      } catch {print("WIRE FAIL",name,error.localizedDescription)}
    }
    if file.lineage?[name]?.kind != "导入实体" {continue}
    let path=fixtures.appendingPathComponent(name+".json")
    let faceSet=try JSONDecoder().decode(NativeFaceSet.self,from:Data(contentsOf:path))
    let first=faceSet.profiles[0]
    do {
      let sketch=try first.project(extrude:false)
      try check(sketch,name)
      try sketch.archiveData().write(to:target.appendingPathComponent(name+".axis"),options:.atomic)
      imports+=1
      print("RECOVERED",name,first.number,first.skipped)
    } catch {print("RECOVER FAIL",name,error.localizedDescription)}
    if let f=faceSet.profiles.first(where:{$0.depth != nil}) {
      do {
        let pad=try f.project(extrude:true)
        try check(pad,name)
        try pad.archiveData().write(to:target.appendingPathComponent(name+"-pad.axis"),options:.atomic)
        pads+=1
        print("PAD OK",name,f.number)
      } catch {print("PAD FAIL",name,error.localizedDescription)}
    }
    fflush(stdout)
  }
  print("PROFILE TOTAL",native,imports,pads)
  precondition(native==137 && imports==35 && pads>=7)
}
#endif
