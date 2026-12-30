#if AXIS_TEST
import Foundation

private func solvedPlateVolume(_ width:Double)->Double{
    let r=width*0.06,holeRadius=width>=120 ? 5.0:4.0
    return (width*width*0.64-(4-Double.pi)*r*r-4*Double.pi*holeRadius*holeRadius)*width/10
}
func verifyPlate(_ s:Studio,_ width:Double){
    let volume=s.kernel.request(["action":"mass","keys":["plate"]])["volume"] as! Double
    precondition(abs(volume-solvedPlateVolume(width))<1e-4)
    precondition(abs(s.parts[0].hi[0]-s.parts[0].lo[0]-width)<0.001)
    precondition(s.doc.features[1].p["w"]==width && s.doc.features[1].p["depth"]==width/10)
    precondition(s.doc.features[3].p["d"]==(width>=120 ? 10:8))
}

func checkEquations(_ folder:URL,temporary:URL)throws{
    func math(_ formula:String,_ expected:Double,_ unit:String="")throws{
        var parser=try EquationParser(formula){_ in EquationValue(24,1)}
        let result=try parser.evaluate()
        precondition(abs(result.number-expected)<1e-6 && result.unit==unit)
    }
    try math("2^3^2",512)
    try math("-2^2+3*4",8)
    try math("sqrt((3mm)^2 + (4mm)^2)",5,"mm")
    try math("=cos(60°) * 1in",12.7,"mm")
    try math("1e-2m+2.5cm",35,"mm")
    try math("=“D1@草图1”/3",8,"mm")
    try math("IF(宽度=2.4cm, 1in, 0/0)",25.4,"mm")
    try math("=IIF(1=0,1/0,INT(10.7))",10)
    try math("=asin(0.5)",30,"°")
    try math("=sin(1.5707963267948966rad)",1)
    try math("=1+6/-2",-2)
    try math("=2^-2",0.25)
    try math("=MAX(12mm, 2cm, 5)",20,"mm")
    try math("=π*5mm^2",Double.pi*25,"mm²")
    for bad in ["","1/0","sqrt(-1)","sqrt(2mm)","abc()","log(0)","5mm+30deg","1mm/0mm","(2+3",")","2.5.5mm","2^1e9","tan(90)","cos(2mm)","1e1000","1;2","left(2)","IF(1,2)","IF(1,2,)","\"bad\"","2**3","2 3",String(repeating:"(",count:111)+"1"]{
        var parser=try EquationParser(bad){_ in throw StatusError("missing")}
        precondition((try? parser.evaluate())==nil,bad)
    }
    print("PASS equation arithmetic, units, trigonometry, conditionals, powers and invalid input")
    var plate=Project.equationPlate()
    try plate.applyEquations()
    let rules=plate.equations!
    var shuffled=Array(rules.reversed())
    let sorted=plate.computedRules(shuffled)
    precondition(sorted.error.isEmpty && sorted.order.count==rules.count)
    precondition(sorted.order.firstIndex(of:rules[0].id)!<sorted.order.firstIndex(of:rules[8].id)!)
    shuffled.append(DesignRule(target:EquationTarget("plate","depth"),input:"12mm"))
    precondition(!plate.computedRules(shuffled).error.isEmpty)
    let cycle=[DesignRule(variable:"a",input:"b"),DesignRule(variable:"b",input:"a")]
    precondition(plate.computedRules(cycle).error.contains("循环引用"))
    precondition(plate.computedRules([DesignRule(target:EquationTarget("outline","w"),input:"20deg")]).error.contains("单位"))
    precondition(!plate.computedRules([DesignRule(variable:"a",input:"0/0")]).error.isEmpty)
    var broken=plate
    broken.equations![0].input="1/0"
    precondition((try? broken.applyEquations())==nil && broken.features==plate.features)
    var changed=plate.features[0];changed.p["w"]=12
    precondition(plate.controlledEdit(changed))
    precondition(!plate.controlledEdit(plate.features[0]))
    print("PASS dependency ordering, duplicate drivers, cycle rejection, unit safety and controlled edits")
    let renamedRules=DesignRule.renaming(rules[0],to:"底板宽",in:rules)
    precondition(plate.computedRules(renamedRules).error.isEmpty)
    precondition(renamedRules[1].input.contains("底板宽") && renamedRules[0].variable=="底板宽")
    let a=DesignRule(variable:"A",input:"0.5")
    let b=DesignRule(variable:"AA",input:"atan(A)+1deg")
    let c=DesignRule(variable:"结果",input:"\"AA\"+\"A\"*1deg")
    let tokens=DesignRule.renaming(a,to:"半值",in:[a,b,c])
    precondition(tokens[1].input=="atan(\"半值\")+1deg" && tokens[2].input=="\"AA\"+\"半值\"*1deg")
    var sketch=Project.constrained()
    let sketchSizes=sketch.designDimensions
    let sketchWidth=sketchSizes.first{$0.id.feature=="base" && $0.id.key.hasPrefix("relation.") && abs($0.value.number-84)<1e-6}!
    sketch.equations=[DesignRule(variable:"宽度",input:"106mm"),DesignRule(target:sketchWidth.id,input:"宽度")]
    let changedSketch=try sketch.buildRequest(in:temporary)
    let shapes=AxisKernel().request(changedSketch)
    precondition(shapes["error"]==nil)
    let plateBody=(shapes["bodies"] as! [Dict]).map(Piece.init).first{$0.id=="base"}!
    precondition(abs(plateBody.hi[0]-plateBody.lo[0]-106)<0.001)
    print("PASS equation-driven fully constrained rectangle and live variable rename")
    var renamed=plate
    renamed.features[0].name="底板轮廓"
    renamed.rewriteDimensionNames()
    try renamed.applyEquations()
    precondition(renamed.equations![7].input.contains("D1@底板轮廓"))
    var missing=plate;missing.features.remove(at:0)
    precondition((try? missing.applyEquations())==nil)
    var disabled=plate
    disabled.equations![4].disabled=true
    disabled.equations![0].input="120mm"
    try disabled.applyEquations()
    precondition(disabled.features[1].p["depth"]==10 && disabled.features[0].p["w"]==120)
    try plate.switchConfig("加大",create:true)
    plate.equations![0].input="14cm"
    plate.rollbackBefore="plate"
    let partial=try plate.buildRequest(in:temporary)
    precondition((partial["features"] as? [Dict])?.count==1)
    precondition(plate.features[0].p["w"]==140 && plate.features[1].p["depth"]==10)
    plate.rollbackBefore=nil
    _=try plate.buildRequest(in:temporary)
    precondition(plate.features[1].p["depth"]==14)
    try plate.switchConfig("默认")
    try plate.applyEquations()
    precondition(plate.features[0].p["w"]==100 && plate.fileRevision==12)
    print("PASS formula links across feature rename, suppression, rollback and configuration switch")
    let file=folder.appendingPathComponent("PlateEquations.txt")
    let text=try EquationFile.text(rules,dimensions:plate.designDimensions)
    try text.write(to:file,atomically:true,encoding:.utf8)
    let fromFile=try EquationFile.read(file,dimensions:plate.designDimensions,existing:[])
    precondition(fromFile.count==rules.count && plate.computedRules(fromFile).error.isEmpty)
    let utf16=folder.appendingPathComponent("UTF16.txt")
    try text.write(to:utf16,atomically:true,encoding:.utf16)
    let second=try EquationFile.read(utf16,dimensions:plate.designDimensions,existing:rules)
    precondition(second.map(\.id)==rules.map(\.id) && second.map(\.input)==rules.map(\.input))
    for bad in ["a = 1","\"a\"","\"a\" =","\"D999@草图1\" = 3","\"a\" = 1\n\"A\" = 2","' input"] {
        precondition((try? EquationFile.parse(bad,dimensions:plate.designDimensions,existing:rules))==nil)
    }
    print("PASS equation text exchange, including UTF-8, UTF-16, CRLF and atomic import rejection")
    let engine=AxisKernel()
    for w in [80.0,100,120,150]{
        plate.equations![0].input=String(w)+"mm"
        let result=engine.request(try plate.buildRequest(in:temporary))
        precondition(result["error"]==nil)
        let volume=engine.request(["action":"mass","keys":["plate"]])["volume"] as! Double
        precondition(abs(volume-solvedPlateVolume(w))<1e-4)
        let file=folder.appendingPathComponent("Plate-\(Int(w))")
        try plate.archiveData().write(to:file.appendingPathExtension("axis"),options:.atomic)
        let saved=engine.request(["action":"export","format":"step","keys":["plate"],"file":file.appendingPathExtension("step").path])
        precondition(saved["error"]==nil)
    }
    print("PASS four driven plates with analytic volume, fillets, conditional holes, pitch and STEP")
}
#endif
