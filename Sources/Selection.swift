import AppKit
import SwiftUI

enum SelectionFilter:Int,CaseIterable,Identifiable {
    case none,vertex,edge,face,body
    var id:Int{rawValue}
    var label:String{["清除所有过滤器","过滤顶点  V","过滤边线  E","过滤面  X","过滤实体"][rawValue]}
    var icon:String{["cancel","vertexFilter","edgeFilter","faceFilter","body"][rawValue]}
    var symbol:String{["xmark","circle.fill","line.diagonal","square.fill","cube.fill"][rawValue]}
}
extension Studio{
    func selectPointer(_ hit:Pick?,adding:Bool){
        guard adding,!hasCommand,!pickingMate,!pickingPair,let first=focus else{select(hit);return}
        guard let hit else{return}
        if !boxIDs.isEmpty{
            var ids=selectedBodies
            if !ids.insert(hit.id).inserted{ids.remove(hit.id)}
            select(ids.sorted().first.map{Pick(id:$0)})
            boxIDs=ids
            if ids.count==2{second=Pick(id:ids.sorted()[1])}
        }else{
            var picks=[first]+[second].compactMap{$0}+morePicks
            if let index=picks.firstIndex(where:{$0.id==hit.id && ($0.face==hit.face || hit.vertex>0 || hit.edge>0) && $0.vertex==hit.vertex && $0.edge==hit.edge}){
                picks.remove(at:index)
            }else{picks.append(hit)}
            select(picks.first)
            if picks.count>=2{second=picks[1]}
            morePicks=Array(picks.dropFirst(2))
        }
        let count=boxIDs.isEmpty ? [focus,second].compactMap{$0}.count+morePicks.count:boxIDs.count
        show(count==0 ? "已清除选择":"已选 \(count) 个对象")
    }
    func toggleFilter(_ kind:SelectionFilter){
        selectionFilter=selectionFilter==kind ? .none:kind
        if selectionFilter != .none{showFilters=true}
        show(selectionFilter == .none ? "已清除选择过滤器":selectionFilter.label+"   ·   F6 关闭")
        native?.status=status
    }
    func filtered(_ p:Pick?,tolerance:Double)->Pick?{
        let snapToVertex=(pickingLimit && draft?.termination==3) || turnSelection == .vertex
        let snapToEdge=turnSelection == .edge || pickingBlendEdge || pickingArrayEdge || (draft?.surfaceSpec != nil && draft?.edgeBoundary==true && draft?.sketchID==nil)
        guard var pick=p,!busy,(!hasCommand || snapToVertex || snapToEdge) else{return p}
        let filter:SelectionFilter=snapToVertex ? .vertex:snapToEdge ? .edge:selectionFilter
        switch filter{
        case .none,.face:return pick
        case .body:return Pick(id:pick.id)
        case .edge,.vertex:
            let r=kernel.request(["action":sourceEdgeMode ? "pickEdgeBefore":"nearest","before":edgeBefore,"id":pick.id,"face":pick.face,"point":pick.point,"vertex":filter == .vertex])
            guard let distance=r["distance"] as? Double,distance<=tolerance,let hit=r["point"] as? [Double],let index=r["index"] as? Int else{return nil}
            if filter == .vertex{pick.vertex=index}else{pick.edge=index}
            pick.point=hit
            return pick
        }
    }
}

struct SelectionBar:View{
    @ObservedObject var s:Studio
    var body:some View{
        HStack(spacing:2){
            Text("选择过滤器").padding(.horizontal,7)
            Divider().frame(height:18)
            ForEach(SelectionFilter.allCases){filter in
                Button{s.toggleFilter(filter)}label:{
                    DeskGlyph(filter.icon,filter.symbol,19).frame(width:27,height:25)
                }.buttonStyle(ToolButtonStyle(active:filter != .none && filter==s.selectionFilter))
                    .help(filter.label).accessibilityLabel(filter.label)
            }
            Text(s.selectionFilter == .none ? "":s.selectionFilter.label).foregroundStyle(infoGray).padding(.leading,6)
            Spacer()
            Button("清除  F6"){s.toggleFilter(.none)}.buttonStyle(.plain)
            Button{s.showFilters=false}label:{Image(systemName:"xmark").frame(width:24,height:22)}.buttonStyle(.plain).help("隐藏选择过滤器  F5")
        }.font(.system(size:12)).frame(height:27).background(barColor).border(lineColor)
    }
}

struct DocumentStrip:View{
    @ObservedObject var s:Studio
    @State var page=0
    @State var turn=0.0
    @State var original=0.0
    @State var playing=false
    @State var started=Date()
    private func change(_ i:Int){
        if page==2 && i != 2{playing=false}
        if i==2 && page != 2{original=s.orbit?.eye ?? 0;turn=0}
        page=i
    }
    private func rotate(_ value:Double){
        turn=value
        s.orbit?.eye=original+value*2*Double.pi
        s.orbit?.locate()
    }
    var body:some View{
        VStack(spacing:0){
            if page==1{
                HStack(spacing:6){
                    ForEach(Array(Studio.directions.enumerated()),id:\.offset){i,id in
                        Button{ s.goView(id) }label:{
                            HStack(spacing:3){
                                DeskGlyph(["front","back","left","right","top","bottom","iso","normal"][i],"cube",17)
                                Text(Studio.viewNames[i])
                            }.padding(4)
                        }.buttonStyle(ToolButtonStyle(active:s.orientation==id))
                    }
                    Spacer()
                    Button("关闭"){change(0)}.buttonStyle(.plain)
                }.padding(.horizontal,12).frame(height:35).background(.white).border(lineColor)
            }
            if page==2{
                HStack(spacing:8){
                    Text("旋转视图").padding(.leading,9)
                    Button{playing=false;rotate(0)}label:{Image(systemName:"backward.end.fill")}.help("返回起点")
                    Button{
                        if playing{playing=false}
                        else{
                            if turn>=1{rotate(0)}
                            started=Date().addingTimeInterval(-8*turn);playing=true
                        }
                    }label:{Image(systemName:playing ? "pause.fill":"play.fill")}.help("播放或暂停")
                    Slider(value:Binding(get:{turn},set:{playing=false;rotate($0)}),in:0...1)
                    Text(fmt(turn*8,2)+" s / 8 s").frame(width:95).monospacedDigit()
                    Button("关闭"){change(0)}.buttonStyle(.plain)
                }.padding(.trailing,12).frame(height:38).background(.white).border(lineColor)
                .task(id:playing){
                    guard playing else{return}
                    while !Task.isCancelled && playing{
                        let time=min(1,max(0,Date().timeIntervalSince(started)/8))
                        rotate(time)
                        if time>=1{playing=false;break}
                        try? await Task.sleep(nanoseconds:16_666_667)
                    }
                }
            }
            HStack(spacing:0){
                Button{change(max(0,page-1))}label:{Image(systemName:"arrowtriangle.left.fill").font(.system(size:8)).frame(width:22)}
                Button{change(min(2,page+1))}label:{Image(systemName:"arrowtriangle.right.fill").font(.system(size:8)).frame(width:22)}
                    .disabled(s.parts.isEmpty || s.sketching)
                ForEach(0..<3,id:\.self){i in
                    Button{change(i)}label:{
                        Text(["模型","三维视图","运动算例 1"][i]).fontWeight(page==i ? .medium:.regular)
                            .padding(.horizontal,15).frame(height:21).background(page==i ? .white:Color(nsColor:rgb("DDDDDD"))).border(lineColor)
                    }.disabled(i != 0 && (s.parts.isEmpty || s.sketching))
                }
                Spacer()
            }.buttonStyle(.plain).frame(height:21).background(barColor)
        }.font(.system(size:11.5)).controlSize(.small)
        .onChange(of:s.viewID){_,_ in change(0)}.onChange(of:s.sketching){_,_ in change(0)}
    }
}
