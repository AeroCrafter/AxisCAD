import Foundation

// D1, D2, ... are display labels. Links in a saved equation identify the
// feature and parameter (or actual sketch constraint) even after a rename.
struct EquationTarget:Hashable,Codable {
    var feature:String
    var key:String
    init(_ feature:String,_ key:String){self.feature=feature;self.key=key}
}

struct DesignRule:Identifiable,Codable,Equatable {
    var id=UUID().uuidString
    var variable=""
    var target:EquationTarget?
    var input=""
    var note=""
    var disabled=false
    var links:[String:EquationTarget]?
}

struct DesignDimension:Identifiable {
    let id:EquationTarget
    let featureIndex:Int
    let name:String
    let caption:String
    let value:EquationValue
    let integer:Bool
    func validated(_ proposed:EquationValue)throws->EquationValue{
        guard proposed.plain || (proposed.length==value.length && proposed.angle==value.angle) else{
            throw StatusError(name+" 的单位应为 "+(value.plain ? "无单位数值":value.unit)+"。")
        }
        let n=proposed.number
        guard n.isFinite,abs(n)<1e6 else{throw StatusError(name+" 超出尺寸范围。")}
        if integer && (abs(n.rounded()-n)>1e-8 || n<1){throw StatusError(name+" 的数量应为正整数。")}
        return EquationValue(integer ? n.rounded():n,value.length,value.angle)
    }
}

extension Feature {
    func designDimensions(_ index:Int)->[DesignDimension]{
        if convertInner != nil{return []}
        guard p.values.allSatisfy({$0.isFinite && abs($0)<1e6}) else{return []}
        var result=[DesignDimension]()
        func add(_ key:String,_ label:String,_ value:EquationValue,integer:Bool=false){
            let title="D\(result.count+1)@"+name
            result.append(DesignDimension(id:EquationTarget(id,key),featureIndex:index,name:title,caption:label,value:value,integer:integer))
        }
        var keys=dims
        if kind=="helix"{
            let mode=Int(p["helixMode"] ?? 0)
            keys=guides?.profile==nil ? ["d"]:[]
            if mode != 4{
                if mode != 1{keys.append("pitch")}
                if mode==1 || mode==2{keys.append("height")}
                if mode != 2{keys.append("turns")}
            }
            keys.append("startAngle")
        }
        if kind=="rib"{keys=["thickness","height","draftAngle"]}
        if kind=="split"{keys=["distance"]}
        if kind=="dome"{keys=["height"]}
        if kind=="thicken"{keys=["thickness"]}
        if kind=="revolve"{
            if p["revTwo"]==1 && revolveRefs?["back"]==nil{keys.append("angle2")}
            if revolveRefs?["axis"]==nil{keys.append("axisAngle")}
            if revolveRefs?["forward"]?.kind == .offset{keys.append("revGap")}
            if revolveRefs?["back"]?.kind == .offset{keys.append("revGap2")}
        }
        if ["pad","cut","surface"].contains(kind){if p["secondDir"]==1 {keys.append("depth2")};keys.append("startOffset")}
        if p["thin"]==1{keys.append("wall");if p["wallMode"]==2{keys.append("wall2")}}
        if (kind=="fillet" && p["variable"]==1) || (kind=="chamfer" && p["chamferMode"]==1){keys.append("r2")}
        if kind=="chamfer",p["chamferMode"]==2{keys.append("chamferAngle")}
        if limited,p["limitPlane"]==2{keys.append("surfaceGap")}
        let labels=["threadDepth":"螺纹深度","headGap":"头部间隙","nearBore":"近端直径","nearAngle":"近端夹角","bottomBore":"肩部直径",
                    "bottomAngle":"肩部夹角","farBore":"远端直径","farAngle":"远端夹角","revGap":"方向 1 等距","revGap2":"方向 2 等距","draftAngle":"拔模角度","angle2":"反向角度","axisAngle":"轴线角度","height":"高度","wall":"壁厚","wall2":"另一侧厚度","surfaceGap":"等距距离","chamferAngle":"倒角角度",
                    "thickness":"厚度","r2":"终点半径","turns":"圈数","startAngle":"起始角度"]
        let countKeys=["sides","count","rows"]
        for k in keys {
            guard let n=p[k],(sketchID==nil || !profileKeys.contains(k)),
                  (!linkedOffset || !profileKeys.contains(k)),(net==nil || !profileKeys.contains(k)) else{continue}
            let a=["angle","angle2","chamferAngle","draftAngle","startAngle","axisAngle","rotation","rx","ry","rz","nearAngle","farAngle","bottomAngle"].contains(k)
            let scalar=countKeys.contains(k) || ["k","turns","factor"].contains(k)
            let label=k=="pitch" && kind=="helix" ? "螺距":(labels[k] ?? dimNames[k] ?? k)
            add(k,label,EquationValue(n,a || scalar ? 0:1,a ? 1:0),integer:countKeys.contains(k))
        }
        if let spec=mirrorSpec{
            add("mirrorOffset","镜向面等距",EquationValue(p["mirrorOffset"] ?? 0,1))
            if spec.planes.count==2{add("mirrorOffset2","第二镜向面等距",EquationValue(p["mirrorOffset2"] ?? 0,1))}
        }
        for item in shellOverrides{
            if let t=item.thickness{add(item.dimension,item.title+" 厚度",EquationValue(t,1))}
        }
        if perEdgeRadii{
            for item in extraEdges ?? []{add(item.dimension,"边线<"+String(item.edge)+"> 半径",EquationValue(item.radius,1))}
        }
        if variableBlend{
            for (index,point) in (blendPoints ?? []).enumerated(){
                add(point.positionKey,"控制点 \(index+1) 位置 %",EquationValue(point.percent,0))
                add(point.radiusKey,"控制点 \(index+1) 半径",EquationValue(point.radius,1))
            }
        }
        if sketchID==nil && holeLocations==nil {
            for r in net?.pointRules ?? relations ?? [] where [3,4,5,9,14,15].contains(r.type){
                add("relation."+r.id,r.description,r.type==9 ? EquationValue(r.goal,0,1):EquationValue(r.goal,1))
            }
            for link in net?.links ?? [] where link.kind.dimensional{
                add("link."+link.id.uuidString,link.title,link.kind == .angle ? EquationValue(link.value,0,1):EquationValue(link.value,1))
            }
        }
        return result
    }
    mutating func setDimension(_ target:EquationTarget,_ value:Double)throws{
        if target.key.hasPrefix("relation.") {
            let key=String(target.key.dropFirst(9))
            if let i=net?.pointRules?.firstIndex(where:{$0.id==key}) {net?.pointRules?[i].goal=value}
            else if let i=relations?.firstIndex(where:{$0.id==key}){relations?[i].goal=value}
            else{throw StatusError("找不到引用的尺寸关系。")}
        }else if target.key.hasPrefix("link."){
            let key=String(target.key.dropFirst(5))
            guard let i=net?.links.firstIndex(where:{$0.id.uuidString==key}) else{throw StatusError("找不到引用的草图尺寸。")}
            net?.links[i].value=value
        }else if target.key.hasPrefix("wallThickness."){
            guard kind=="shell",let i=shellFaces?.firstIndex(where:{$0.dimension==target.key && $0.thickness != nil}) else{
                throw StatusError("未找到方程式引用的抽壳壁。")
            }
            shellFaces?[i].thickness=value
        }else if target.key.hasPrefix("edgeRadius."){
            guard perEdgeRadii,let index=extraEdges?.firstIndex(where:{$0.dimension==target.key}) else{
                throw StatusError("未找到驱动的圆角边线。")
            }
            extraEdges?[index].radius=value
        }else if target.key.hasPrefix("filletPosition.") || target.key.hasPrefix("filletRadius."){
            guard variableBlend,let i=blendPoints?.firstIndex(where:{$0.radiusKey==target.key || $0.positionKey==target.key}) else{
                throw StatusError("找不到引用的圆角控制点。")
            }
            if target.key.hasPrefix("filletPosition."){blendPoints?[i].percent=value}else{blendPoints?[i].radius=value}
        }else{p[target.key]=value}
    }
}

struct SolvedRules {
    var values=[String:EquationValue]()
    var order=[String]()
    var rules:[DesignRule]
    var error=""
}

private final class RuleEvaluator {
    var answer:SolvedRules
    var dimensions=[EquationTarget:DesignDimension]()
    var names=[String:[EquationTarget]]()
    var globals=[String:Int]()
    var driven=[EquationTarget:Int]()
    var inProgress=[Int]()
    init(_ rules:[DesignRule]){answer=SolvedRules(rules:rules)}
    func resolve(_ items:[DesignDimension])throws{
        guard answer.rules.count<=256 else{throw StatusError("每个配置最多容纳 256 条方程式。")}
        for d in items{
            guard dimensions[d.id]==nil else{throw StatusError("尺寸引用重复。")}
            dimensions[d.id]=d;names[d.name.lowercased(),default:[]].append(d.id)
        }
        var identifiers=Set<String>()
        for (i,r) in answer.rules.enumerated(){
            guard identifiers.insert(r.id).inserted else{throw StatusError("方程式标识重复。")}
            if r.disabled{continue}
            if let target=r.target {
                guard dimensions[target] != nil else{throw StatusError("找不到方程式的目标尺寸。请先压缩或删除该方程式。")}
                guard driven[target]==nil else{throw StatusError("同一个尺寸只能由一条方程式控制。")}
                driven[target]=i
            }else{
                let name=r.variable.trimmingCharacters(in:.whitespacesAndNewlines)
                let key=name.lowercased()
                guard !key.isEmpty,key.count<=96,!key.contains("@"),!key.contains("\""),
                      !key.contains("\n"),key != "pi",key != "π",key.first?.isNumber != true else{
                    throw StatusError("请为全局变量填写名称，名称不能以数字开头或含 @、双引号。")
                }
                guard globals[key]==nil else{throw StatusError("全局变量重名　"+name)}
                globals[key]=i
                answer.rules[i].variable=name
            }
        }
        for i in answer.rules.indices where !answer.rules[i].disabled{_=try value(i)}
    }
    func label(_ i:Int)->String{
        let r=answer.rules[i]
        return r.target.flatMap{dimensions[$0]?.name} ?? r.variable
    }
    func value(_ i:Int)throws->EquationValue{
        let rule=answer.rules[i]
        if let v=answer.values[rule.id]{return v}
        if let j=inProgress.firstIndex(of:i){
            throw StatusError("循环引用　"+(Array(inProgress[j...])+[i]).map(label).joined(separator:" → "))
        }
        guard inProgress.count<48 else{throw StatusError("变量引用层级过多。")}
        inProgress.append(i)
        defer{inProgress.removeLast()}
        var links=[String:EquationTarget]()
        let source=EquationParser.normalized(rule.input)
        var parser=try EquationParser(source){ [self] token in
            let name=token.lowercased()
            if let j=globals[name]{return try value(j)}
            let target:EquationTarget
            if let bound=rule.links?[token] {target=bound}
            else {
                guard let matches=names[name] else{throw StatusError("找不到变量或尺寸　"+token)}
                guard matches.count==1 else{throw StatusError("尺寸名称不唯一，请先重命名特征　"+token)}
                target=matches[0]
            }
            guard let d=dimensions[target] else{throw StatusError("引用的尺寸已不存在　"+token)}
            links[token]=target
            if let j=driven[target]{return try value(j)}
            return d.value
        }
        do{
            var n=try parser.evaluate()
            if let id=rule.target,let d=dimensions[id]{n=try d.validated(n)}
            answer.values[rule.id]=n
            answer.order.append(rule.id)
            // Keep links in the other branch of an IF even when it was not evaluated.
            for (key,binding) in rule.links ?? [:] where source.contains("\""+key+"\""){links[key]=binding}
            answer.rules[i].links=links.isEmpty ? nil:links
            answer.rules[i].input=source
            return n
        } catch {
            if answer.error.isEmpty{answer.error=label(i)+"　"+error.localizedDescription}
            throw error
        }
    }
}

extension Project {
    var designDimensions:[DesignDimension] {
        features.enumerated().flatMap{index,item in item.designDimensions(index)}
    }
    func computedRules(_ rules:[DesignRule])->SolvedRules{
        guard !rules.isEmpty else{return SolvedRules(rules:[])}
        let resolver=RuleEvaluator(rules)
        do{try resolver.resolve(designDimensions)}
        catch{if resolver.answer.error.isEmpty{resolver.answer.error=error.localizedDescription}}
        return resolver.answer
    }
    func equationDrives(_ feature:String,_ parameter:String)->Bool{
        let match=EquationTarget(feature,parameter)
        return equations?.contains(where:{!$0.disabled && $0.target==match})==true
    }
    func controlledEdit(_ f:Feature)->Bool{
        guard let rules=equations,!rules.isEmpty,let old=features.first(where:{$0.id==f.id}) else{return false}
        let modified=f.designDimensions(0)
        return old.designDimensions(0).contains{d in
            rules.contains{!$0.disabled && $0.target==d.id} &&
            modified.first(where:{$0.id==d.id})?.value != d.value
        }
    }
    mutating func applyEquations()throws{
        guard let rules=equations,!rules.isEmpty else{return}
        let result=computedRules(rules)
        if !result.error.isEmpty{throw StatusError(result.error)}
        let stop=activeCount
        let table=Dictionary(features.enumerated().map{($0.element.id,$0.offset)},uniquingKeysWith:{a,_ in a})
        for rule in result.rules where !rule.disabled{
            guard let t=rule.target,let i=table[t.feature],i<stop,let v=result.values[rule.id] else{continue}
            try features[i].setDimension(t,v.number)
        }
        equations=result.rules
    }
    mutating func rewriteDimensionNames(){
        guard let existing=equations,!existing.isEmpty else{return}
        let map=Dictionary(designDimensions.map{($0.id,$0.name)},uniquingKeysWith:{a,_ in a})
        equations=existing.map{ r in
            guard let refs=r.links else{return r}
            var fresh=r
            var keys=[String:EquationTarget]()
            var fields=r.input.components(separatedBy:"\"")
            for i in fields.indices where i%2==1{
                if let id=refs[fields[i]],let title=map[id]{
                    fields[i]=title;keys[title]=id
                }
            }
            fresh.input=fields.joined(separator:"\"")
            for (key,value) in refs where map[value]==nil || !r.input.contains("\""+key+"\""){keys[key]=value}
            fresh.links=keys
            return fresh
        }
    }
}

// Plain text exchange uses one quoted name and one expression per line.
// Resolve every name into this model before returning any changed rows.
enum EquationFile {
    static func read(_ url:URL,dimensions:[DesignDimension],existing:[DesignRule])throws->[DesignRule]{
        let handle=try FileHandle(forReadingFrom:url)
        defer{try? handle.close()}
        guard let data=try handle.read(upToCount:524289),data.count<=524288 else{
            throw StatusError("方程式文件为空或超过 512 KB。")
        }
        let wide=data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff])
        guard let string=String(data:data,encoding:wide ? .utf16:.utf8) else{
            throw StatusError("请使用 UTF-8 或带字节顺序标记的 UTF-16 文本。")
        }
        return try parse(string,dimensions:dimensions,existing:existing)
    }
    static func parse(_ input:String,dimensions:[DesignDimension],existing:[DesignRule])throws->[DesignRule]{
        var rules=existing,used=Set<String>()
        let space=CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}"))
        for (i,row) in input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").components(separatedBy:"\n").enumerated(){
            var text=row.trimmingCharacters(in:space)
            if text.isEmpty || text.hasPrefix("'") || text.hasPrefix("//"){continue}
            let line="第 \(i+1) 行　"
            guard text.first=="\"" else{throw StatusError(line+"名称需要双引号。")}
            text.removeFirst()
            guard let end=text.firstIndex(of:"\"") else{throw StatusError(line+"名称缺少结束引号。")}
            let name=String(text[..<end]).trimmingCharacters(in:space)
            guard !name.isEmpty,used.insert(name.lowercased()).inserted else{throw StatusError(line+"名称为空或重复。")}
            text=String(text[text.index(after:end)...]).trimmingCharacters(in:space)
            guard text.first=="=" else{throw StatusError(line+"名称后缺少等号。")}
            text.removeFirst()
            var inQuote=false,note=""
            for j in text.indices{
                if text[j]=="\""{inQuote.toggle()}
                if !inQuote,text[j]=="'"{
                    note=String(text[text.index(after:j)...]).trimmingCharacters(in:space)
                    text=String(text[..<j])
                    break
                }
            }
            let expression=text.trimmingCharacters(in:space)
            guard !expression.isEmpty,!inQuote else{throw StatusError(line+"表达式为空或引号不成对。")}
            let target:EquationTarget?
            if name.contains("@"){
                let matches=dimensions.filter{$0.name.lowercased()==name.lowercased()}
                guard matches.count==1 else{throw StatusError(line+"尺寸不存在或有重名　"+name)}
                target=matches[0].id
            }else{target=nil}
            var rule=DesignRule(variable:target==nil ? name:"",target:target,input:expression,note:note)
            if let j=rules.firstIndex(where:{target==nil ? $0.target==nil && $0.variable.lowercased()==name.lowercased():$0.target==target}){
                rule.id=rules[j].id
                rules[j]=rule
            }else{rules.append(rule)}
            guard rules.count<=256 else{throw StatusError("方程式数量过多。")}
        }
        guard !used.isEmpty else{throw StatusError("没有读到可用的方程式。")}
        return rules
    }
    static func text(_ rules:[DesignRule],dimensions:[DesignDimension])throws->String{
        var rows=[String]()
        for rule in rules where !rule.disabled {
            var name=rule.variable
            if let target=rule.target{
                guard let d=dimensions.first(where:{$0.id==target}) else{throw StatusError("找不到目标尺寸。")}
                name=d.name
            }
            guard !name.contains("\""),!name.contains("\n"),!rule.input.contains("\n") else{
                throw StatusError("名称或表达式含有无法导出的引号或换行。")
            }
            var expression=rule.input.trimmingCharacters(in:.whitespacesAndNewlines)
            if expression.first=="="{expression.removeFirst()}
            let comment=rule.note.components(separatedBy:.newlines).joined(separator:" ")
            rows.append("\""+name+"\" = "+expression+(comment.isEmpty ? "":" ' "+comment))
        }
        guard !rows.isEmpty else{throw StatusError("没有可导出的有效方程式。")}
        return rows.joined(separator:"\r\n")+"\r\n"
    }
}

extension Project {
    static func equationPlate()->Project{
        let sketch=Feature("sketch","草图1",["axis":0,"profile":0,"w":100,"h":64],"","outline")
        var pad=Feature("pad","凸台-拉伸1",["depth":10],"","plate")
        pad.useSketch(sketch)
        let fillet=Feature("fillet","圆角1",["edges":1,"r":6],"plate","edge")
        let holes=Feature("hole","安装孔组",["d":8,"four":1,"through":1,"px":72,"py":36],"plate","holes")
        var doc=Project(features:[sketch,pad,fillet,holes],revision:12,material:Material.examples[0])
        doc.equations=[
            DesignRule(variable:"板宽",input:"100mm",note:"修改此值可联动全板"),
            DesignRule(variable:"边距",input:"\"板宽\" * 0.14",note:"孔心到板边"),
            DesignRule(target:EquationTarget("outline","w"),input:"\"板宽\""),
            DesignRule(target:EquationTarget("outline","h"),input:"\"板宽\" * 0.64"),
            DesignRule(target:EquationTarget("plate","depth"),input:"\"板宽\" / 10"),
            DesignRule(target:EquationTarget("edge","r"),input:"\"板宽\" * 0.06"),
            DesignRule(target:EquationTarget("holes","d"),input:"IF(\"板宽\" >= 120mm, 10mm, 8mm)",note:"按板宽选孔径"),
            DesignRule(target:EquationTarget("holes","px"),input:"\"D1@草图1\" - 2 * \"边距\""),
            DesignRule(target:EquationTarget("holes","py"),input:"\"D2@草图1\" - 2 * \"边距\"")]
        return doc
    }
}

extension DesignRule {
    // Rename complete reference tokens only. A variable named "A" must not change
    // the function ATAN, the units of a literal, or part of "AA".
    static func renaming(_ variable:DesignRule,to newName:String,in rules:[DesignRule])->[DesignRule]{
        let before=variable.variable.trimmingCharacters(in:.whitespacesAndNewlines)
        let after=newName.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !before.isEmpty,!after.isEmpty,before != after,
              !after.contains("\""),!after.contains("@"),!after.contains("\n"),
              !rules.contains(where:{$0.id != variable.id && $0.variable.lowercased()==after.lowercased()}) else{return rules}
        let literal=NSRegularExpression.escapedPattern(for:before)
        let pattern="\"([^\"]*)\"|(?<![\\p{L}\\p{N}_@.])("+literal+")(?![\\p{L}\\p{N}_@]|\\s*\\()"
        guard let regex=try? NSRegularExpression(pattern:pattern,options:.caseInsensitive) else{return rules}
        return rules.map{ row in
            var item=row
            let source=EquationParser.normalized(row.input)
            let ns=source as NSString
            let revised=NSMutableString(string:source)
            for m in regex.matches(in:source,range:NSRange(location:0,length:ns.length)).reversed(){
                if m.range(at:1).location != NSNotFound{
                    guard ns.substring(with:m.range(at:1)).lowercased()==before.lowercased() else{continue}
                }else{
                    let left=ns.substring(to:m.range.location).trimmingCharacters(in:.whitespaces)
                    if left.last?.isNumber==true{continue}
                }
                revised.replaceCharacters(in:m.range,with:"\""+after+"\"")
            }
            item.input=revised as String
            if item.id==variable.id{item.variable=after}
            return item
        }
    }
}
