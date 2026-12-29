#if AXIS_TEST
import Foundation

// Export editable input, exchange geometry and measurements together. The
// readback test opens the STEP files independently in FreeCAD's Part workbench.
func verifyExamples(_ dir: URL, temporary: URL) throws {
    let root = dir.appendingPathComponent("Examples",isDirectory:true)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    let input: [(String,Project)] = [
        ("01-Sleeve",.rotarySleeve()), ("02-Spring",.spring()), ("03-Nozzle",.nozzle()),
        ("04-Plate",.moldPlate()), ("05-Bracket",.ribbedBracket()), ("06-Coupling",.coupling())]
    var table = [Dict]()
    for (name,input) in input {
        var doc = input
        doc.revision = doc.fileRevision
        let base = root.appendingPathComponent(name)
        let project = base.appendingPathExtension("axis")
        let file = base.appendingPathExtension("step")
        try JSONEncoder().encode(doc).write(to:project,options:.atomic)
        doc = try Project.readProject(project)
        let engine = AxisKernel()
        func evaluate(_ query:Dict)throws->Dict{
            let response=engine.request(query)
            if let message=response["error"] as? String {throw StatusError(name+"  "+message)}
            return response
        }
        let model = try evaluate(doc.buildRequest(in:temporary))
        let pieces = (model["bodies"] as! [Dict]).map(Piece.init).filter { ($0.surf["solids"] as? Int ?? 0)>0 }
        precondition(pieces.count==1)
        let keys=pieces.map(\.id)
        let mass=try evaluate(["action":"mass","keys":keys])
        _=try evaluate(["action":"export","format":"step","keys":keys,"file":file.path])
        table.append(["name":name,"solids":pieces[0].surf["solids"]!,"lo":pieces[0].lo,
                      "hi":pieces[0].hi,"volume":mass["volume"]!,"revision":doc.revision])
    }
    try JSONSerialization.data(withJSONObject:table,options:[.sortedKeys,.prettyPrinted])
        .write(to:root.appendingPathComponent("Expected.json"),options:.atomic)
    print("PASS six editable projects rebuilt and exported with reference measurements")
}
#endif
