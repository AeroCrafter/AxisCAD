import Foundation

// The same catalog describes MCP tools, CLI flags and validation in the GUI.
// Never pass the caller's dictionary directly to the geometry kernel.
struct AgentTool {
    let name: String
    let title: String
    let description: String
    let fields: [String:Dict]
    let required: [String]

    init(_ name:String, _ title:String, _ description:String, _ fields:[String:Dict] = [:], _ required:[String] = []) {
        self.name=name
        self.title=title
        self.description=description
        self.required=required
        var properties=fields
        properties["revision"]=["type":"string","description":"Pass the last returned revision to reject intervening edits."]
        self.fields=properties
    }

    var definition: Dict {
        let schema:Dict=["type":"object","properties":fields,"required":required,"additionalProperties":false]
        let hints:Dict=["readOnlyHint":["inspect","measure"].contains(name),"openWorldHint":false]
        return ["name":name,"title":title,"description":description,"inputSchema":schema,"annotations":hints]
    }

    static let all: [AgentTool] = {
        let text:Dict=["type":"string"], number:Dict=["type":"number"]
        let positive:Dict=["type":"number","minimum":0.0005]
        let target:Dict=["type":"string","description":"Body ID. May be omitted if there is only one visible body."]
        let plane:Dict=["type":"string","enum":["xy","xz","yz"],"description":"Default xy. Positive normals are +Z, -Y, +X respectively."]
        let placement=["x":number,"y":number,"z":number,"plane":plane]
        let profile:Dict=["type":"string","enum":["rectangle","circle","ellipse","slot","polygon","polyline"]]
        let vertex:Dict=["type":"array","items":number,"minItems":2,"maxItems":2]
        let points:Dict=["type":"array","items":vertex,"minItems":3,"maxItems":256]
        let sides:Dict=["type":"integer","minimum":3,"maximum":100]
        let count:Dict=["type":"integer","minimum":2,"maximum":300]
        let op:Dict=["type":"string","enum":["new","join","cut"]]
        let sketch:Dict=["type":"string","description":"Sketch ID. Defaults to the most recent enabled sketch."]
        let edges:Dict=["type":"string","enum":["vertical","all"]]
        let edgeOptions=["target":target,"radius":positive,"edges":edges,"plane":plane]
        func located(_ more:[String:Dict])->[String:Dict]{placement.merging(more){_,new in new}}
        return [
            AgentTool("inspect","读取模型","Read the active document, feature IDs, editable dimensions, body bounds and revision. Units are mm and degrees."),
            AgentTool("sketch","绘制草图","Create an editable, centered profile. Rectangle/ellipse need width and height, circle needs diameter, slot needs diameter and span (center spacing), regular polygon needs diameter and sides. Polyline uses closed local [u,v] points. Origin defaults to (0,0,0).",
                located(["profile":profile,"width":positive,"height":positive,"diameter":positive,"span":positive,"sides":sides,"points":points]),["profile"]),
            AgentTool("extrude","拉伸","Extrude a linked sketch by signed depth. Default new body. join/cut affect the target body.",
                ["sketch":sketch,"depth":number,"operation":op,"target":target],["depth"]),
            AgentTool("revolve","旋转","Revolve a linked sketch about its local V axis offset by pivot along U. Angle defaults to 360 degrees. Default new body.",
                ["sketch":sketch,"pivot":number,"angle":positive,"operation":op,"target":target],["pivot"]),
            AgentTool("hole","钻孔","Drill at (x,y,z). Omit depth for through both ways. Blind holes start at the given point along the negative plane normal.",
                located(["target":target,"diameter":positive,"depth":positive]),["diameter"]),
            AgentTool("fillet","圆角","Round edges parallel to the plane normal (default Z), or all edges.",edgeOptions,["radius"]),
            AgentTool("chamfer","倒角","Chamfer parallel edges (default Z), or all edges, by equal distances.",edgeOptions,["radius"]),
            AgentTool("pattern","特征阵列","Pattern a hole or extruded cut by feature ID. Count includes the source. Linear takes dx/dy/dz, radial takes center x/y/z, plane and angle (default 360).",
                located(["source":text,"mode":["type":"string","enum":["linear","radial"]],"count":count,"dx":number,"dy":number,"dz":number,"angle":number]),["source","mode","count"]),
            AgentTool("move","移动旋转","Rotate a floating body around its center in degrees and then translate in mm.",
                ["target":target,"x":number,"y":number,"z":number,"rx":number,"ry":number,"rz":number]),
            AgentTool("combine","组合实体","Combine two bodies. Consumes the other body.",
                ["target":target,"other":text,"operation":["type":"string","enum":["union","cut","intersect"]]],["target","other","operation"]),
            AgentTool("edit","修改尺寸","Change a dimension listed in inspect.editable using the exact key (w, h, d, depth, r, etc). Downstream features rebuild.",
                ["feature":text,"dimension":text,"value":number],["feature","dimension","value"]),
            AgentTool("measure","测量实体","Return total volume (mm³), surface area (mm²) and center (mm) of visible solids or a specific body.",["target":target]),
            AgentTool("undo","撤销上一步","Undo the latest uninterrupted Agent modeling step."),
            AgentTool("redo","重做一步","Redo an Agent modeling step undone by this interface."),
            AgentTool("export","导出副本","Default is sldprt for a part or sldasm for an assembly on this Mac. Experimental SP5 writer for closed solids and assemblies. Complex shapes use imported bodies. Set curves to facet to allow approximate curved geometry. Embedded feature and mate history reopens in AxisCAD only. Use package for offline conversion or choose an exchange format. Outputs go to Downloads/AxisCAD. Use a filename stem without extension. Never overwrites.",
                ["name":text,"curves":["type":"string","enum":["exact","facet"]],"history":["type":"string","enum":["embed","omit"]],"format":["type":"string","enum":["sldprt","sldasm","package","axis","step","stl","brep","iges"]]],["name"])
        ]
    }()

    func validate(_ args:Dict)throws {
        for key in required where args[key]==nil {throw StatusError("缺少参数 \(key)")}
        for (key,value) in args {
            guard let field=fields[key] else{throw StatusError("未知参数 \(key.prefix(50))")}
            switch field["type"] as? String {
            case "string":
                guard let s=value as? String,!s.isEmpty,s.utf8.count<=256,
                      s.rangeOfCharacter(from:.controlCharacters)==nil,
                      (field["enum"] as? [String])?.contains(s) != false else{throw StatusError("\(key) 字符串无效")}
            case "array":
                guard let rows=value as? [[Any]],(3...256).contains(rows.count),
                      rows.allSatisfy({$0.count==2 && $0.allSatisfy{Self.numeric($0) != nil}}) else{
                    throw StatusError("points 需要 3 至 256 组 [u, v] 坐标")
                }
            default:
                guard let n=Self.numeric(value),
                      n >= ((field["minimum"] as? NSNumber)?.doubleValue ?? -1e6),
                      n <= ((field["maximum"] as? NSNumber)?.doubleValue ?? 1e6),
                      field["type"] as? String != "integer" || n.rounded()==n else{throw StatusError("\(key) 数值无效")}
            }
        }
    }

    static func numeric(_ value:Any)->Double? {
        guard let n=value as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite,abs(n.doubleValue)<1e6 else{return nil}
        return n.doubleValue
    }
}
