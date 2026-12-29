import SwiftUI

extension Studio{
    func toggleSection(){
        if sectionView{endSection();return}
        guard !hasCommand,!showing.isEmpty else{notice("请先完成特征并显示要剖切的实体。");return}
        clearSelection();sectionView=true;sectionAxis=1;sectionFlip=false
        resetStation()
    }
    func resetStation(){
        let a=sectionAxis
        let lo=showing.map{$0.lo[a]}.min() ?? 0,hi=showing.map{$0.hi[a]}.max() ?? 0
        stationRange=lo...max(lo+0.001,hi)
        station=(lo+hi)*0.5
        previewSection()
    }
    func previewSection(){
        guard sectionView,!busy else{return}
        let axis=sectionAxis,offset=station,flipped=sectionFlip
        run(["action":"clip","keys":showing.map(\.id),"offset":offset,"axis":axis,"flip":flipped],"正在生成剖面…"){[self] r in
            guard sectionView else{return}
            sectionBodies=(r["sections"] as? [Dict] ?? []).map(Piece.init)
            viewID+=1;show("截面视图 · "+["X","Y","Z"][axis]+" = "+fmt(offset)+" mm   ·   Esc 返回模型")
        }
    }
    func endSection(){
        guard sectionView else{return}
        sectionView=false;sectionBodies=[];viewID+=1;show("就绪")
    }
}
struct SectionPlaneBar:View{
    @ObservedObject var s:Studio
    var body:some View{
        HStack(spacing:8){
            Text("截面视图").bold()
            Picker("",selection:Binding(get:{s.sectionAxis},set:{s.sectionAxis=$0;s.resetStation()})){
                Text("X").tag(0);Text("Y").tag(1);Text("Z").tag(2)
            }.labelsHidden().pickerStyle(.segmented).frame(width:106)
            Button{s.sectionFlip.toggle();s.previewSection()}label:{Image(systemName:"arrow.left.arrow.right")}.help("反向剖切")
            Slider(value:$s.station,in:s.stationRange,onEditingChanged:{editing in if !editing{s.previewSection()}}).frame(minWidth:68,maxWidth:165)
            TextField("等距",value:$s.station,format:.number.precision(.fractionLength(0...3))).frame(width:62).onSubmit{s.previewSection()}
            Text("mm")
            Button{s.endSection()}label:{DeskGlyph("cancel","xmark",17)}.help("关闭截面")
        }.font(.system(size:12)).controlSize(.small).padding(6).background(barColor).border(lineColor)
    }
}
