import SwiftUI

extension NativeReplaySource {
    func binding(for field:NativeDepth.Field,sketch:Feature)->(SketchLink,Double)?{
        guard let step=plan.steps.first(where:{$0.id==sketch.id && $0.number==field.feature}),
              let graph=baseline.features.first(where:{$0.id==step.id})?.net,
              let rule=step.links?.first(where:{$0.name==field.name}),let link=rule.link(in:graph),
              let current=sketch.net,current.edges==graph.edges,link.kind.dimensional,link.kind != .angle,
              current.links.contains(where:{$0.kind==link.kind && $0.picks==link.picks}) else{return nil}
        let scale=rule.kind=="diameter" ? 2.0:1.0
        guard abs(abs(link.value)*scale-field.mm)<1e-6 else{return nil}
        return (link,scale)
    }
}

extension Studio {
    func changeNativeDimension(_ field:NativeDepth.Field,to mm:Double){
        guard let draft,sketching,let original=nativeReplay, var graph=draft.net,
              let (link,factor)=original.binding(for:field,sketch:draft) else{return}
        guard mm.isFinite,mm>0.0001,mm<100000 else{notice("请输入有效的毫米尺寸。");return}
        do{
            let n=try graph.constrain(link.kind,link.picks,goal:mm/factor*(link.value<0 ? -1:1))
            setNetwork(graph,freedom:n)
            show(draft.name+" · "+field.name+" = "+fmt(mm)+" mm")
        }catch{notice(error.localizedDescription)}
    }
}

struct NativeSketchDimensions:View{
    @ObservedObject var s:Studio
    let source:NativeReplaySource
    let sketch:Feature
    var body:some View{
        let rows=source.plan.fields.filter{source.binding(for:$0,sketch:sketch) != nil}
        if !rows.isEmpty{
            Caption("SOLIDWORKS 原始尺寸")
            ForEach(rows,id:\.key){field in
                if let (link,scale)=source.binding(for:field,sketch:sketch),let graph=sketch.net,
                   let measured=try? graph.link(link.kind,link.picks){
                    Scalar(title:field.name+"  "+field.title,value:Binding(
                        get:{abs(measured.value)*scale},set:{s.changeNativeDimension(field,to:$0)}))
                        .help(sketch.name+" · "+field.name+"（毫米）")
                }
            }
        }
    }
}
