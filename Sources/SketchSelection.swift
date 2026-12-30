import AppKit
import SwiftUI

extension Studio {
    var selectingInSketch:Bool{
        !trimming && !pickingLinks && sketchTool.isEmpty && !smartDimension && !adjustment.active && !slotSizing
    }
    func endChain(){
        guard drawingCurve else{return}
        curves.placing=[];curves.cursor=nil;curves.dragLine=false
        curves.line.away=false;curves.line.tangent=false
        show("已结束链，单击新起点继续绘制。")
    }
    func sketchGesture(_ id:String){
        guard sketching,!busy else{return}
        if id=="normal" || id=="fit"{goView(id=="normal" ? 8:5);return}
        if id=="sketch"{trigger(id);return}
        if transformEdit != nil || adjustment.active || trimming || pickingLinks{
            show("请先结束当前草图操作。");return
        }
        if editingEntity{endEntity()}
        if !["construction","addRelation"].contains(id){clearSketchSelection()}
        trigger(id)
    }
    func sketchContextMenu()->NSMenu{
        let menu=NSMenu()
        menu.add((supportVisible ? "隐藏":"显示")+supportTitle){[weak self] in
            guard let self else{return}
            self.setSupportVisible(!self.supportVisible)
        }
        menu.addItem(.separator())
        if drawingCurve && !curves.placing.isEmpty{
            menu.add("结束链"){[weak self] in self?.endChain()}
            menu.addItem(.separator())
        }
        for (id,name) in [("select","选择"),("smart","智能尺寸"),("trim","剪裁实体"),("extend","延伸实体"),("addRelation","添加几何关系"),("normal","正视于草图"),("fit","整屏显示全图"),("sketch","退出草图"),("cancel","取消草图")]{
            menu.add(name){[weak self] in
                guard let self else{return}
                switch id{
                case "select":if !self.selectingInSketch{self.escapeCommand()}else{self.clearSketchSelection()}
                case "cancel":self.cancel()
                case "fit":self.goView(5)
                case "normal":self.goView(8)
                default:self.trigger(id)
                }
            }
        }
        return menu
    }
    func clearSketchSelection(){
        curves.selection=nil;curves.picks=[]
    }
    // Keep the original parameters and constraints intact while selecting.
    // A combined graph is only adopted on an explicit editing operation.
    private func sketchSelection(_ graph:SketchNetwork,_ picks:[SketchPick],adding:Bool){
        var chosen=adding ? curves.picks:[]
        for pick in picks{
            if let i=chosen.firstIndex(of:pick){chosen.remove(at:i)}else{chosen.append(pick)}
        }
        curves.selection=chosen.isEmpty ? nil:graph;curves.picks=chosen
        show(chosen.isEmpty ? "选择草图实体":"已选 \(chosen.count) 个草图实体")
    }
    func sketchClick(_ q:CGPoint,adding:Bool){
        guard !sketchBlank,let f=displaySketch,let graph=try? f.unifiedNetwork(),
              let pick=selectCurve(UV(q),in:graph) else{
            if !adding{clearSketchSelection()};return
        }
        sketchSelection(graph,[pick],adding:adding)
    }
    func sketchWindow(_ rect:CGRect,crossing:Bool,adding:Bool){
        guard !sketchBlank,let f=displaySketch else{return}
        do{
            let graph=try f.unifiedNetwork(),projection=sketchCamera.projection
            let picks=graph.edges.indices.compactMap{ i -> SketchPick? in
                let curve=graph.curve(graph.edges[i])
                let points:[CGPoint]
                if curve.infinite{
                    guard crossing else{return nil}
                    let a=UV(projection.screen(curve.a.cg)),d=UV(projection.screen(curve.b.cg))-a
                    let length=d.mag
                    guard length>1e-8 else{return nil}
                    let span=(UV(rect.origin)-a).mag+hypot(rect.width,rect.height)
                    points=[(a-d*(span/length)).cg,(a+d*(span/length)).cg]
                }else if let span=curve.source{points=span.samples.map{projection.screen($0.cg)}}
                else{
                    let count=curve.center==nil ? 1 : min(2048,max(16,Int(ceil(abs(curve.sweep)*sqrt(curve.radius*projection.scale)))))
                    points=(0...count).map{projection.screen(curve.at(Double($0)/Double(count)).cg)}
                }
                let matches=crossing ? zip(points,points.dropFirst()).contains{OrbitView.intersects(rect,$0,$1)} : points.allSatisfy{rect.contains($0)}
                return matches ? .edge(i):nil
            }
            sketchSelection(graph,picks,adding:adding)
        }catch{show(error.localizedDescription)}
    }
}

extension SketchView {
    func drawSelectedCurves(_ ctx:inout GraphicsContext){
        guard let graph=s.curves.selection else{return}
        for pick in s.curves.picks{
            switch pick{
            case .edge(let i) where graph.edges.indices.contains(i):
                ctx.stroke(netPath(graph.curve(graph.edges[i])),with:.color(.orange),lineWidth:3)
            case .vertex(let i) where graph.nodes.indices.contains(i):
                let q=projection.screen(graph.nodes[i].cg)
                ctx.fill(Path(ellipseIn:CGRect(x:q.x-4,y:q.y-4,width:8,height:8)),with:.color(.orange))
            default:break
            }
        }
    }
}
