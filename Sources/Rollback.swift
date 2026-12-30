import SwiftUI

extension Project {
    // A stable reference to the first inactive feature keeps the insertion
    // point fixed even if several new features are inserted earlier.
    var activeCount:Int {
        guard let id=rollbackBefore else{return features.count}
        return features.firstIndex{$0.id == id} ?? features.count
    }
    var activeFeatures:ArraySlice<Feature> { features.prefix(activeCount) }
    mutating func insertFeature(_ f:Feature) {
        if rollbackBefore==nil {features.append(f)}
        else {features.insert(f,at:activeCount)}
    }
    mutating func historyRequest(in temp:URL,referenceKernel:AxisKernel?=nil) throws -> Dict {
        guard let key=rollbackBefore,let stop=features.firstIndex(where:{$0.id==key}) else{
            throw StatusError("无法定位回退栏引用的特征。")
        }
        var subset=self
        subset.rollbackBefore=nil
        // Values were solved against the complete set of names before slicing.
        subset.equations=nil
        subset.features=Array(features.prefix(stop))
        if let pins=fixed {
            let source=Set(subset.features.map(\.id))
            subset.fixed=pins.filter{entry in
                source.contains(entry.key) || source.contains{entry.key.hasPrefix($0+"_")}
            }
        }
        let result=try subset.buildRequest(in:temp,referenceKernel:referenceKernel)
        // Keep solved values on the active side. The unbuilt suffix is retained
        // byte-for-byte by value and never submitted to the modeling kernel.
        features.replaceSubrange(0..<stop,with:subset.features)
        return result
    }
}

extension Studio {
    var canRoll:Bool {
        modeling && !busy && !hasCommand && !doc.features.isEmpty && !sectionView
    }
    func roll(to proposed:Int) {
        guard canRoll else{return}
        let index=min(max(proposed,0),doc.features.count)
        if index==doc.activeCount {rollSelected=true;return}
        var next=doc
        next.rollbackBefore=index==next.features.count ? nil:next.features[index].id
        rebuild(next){[self] in
            rollSelected=true
            manager=0
            show(index==doc.features.count ? "已滚动到末尾":"回退栏    "+String(index)+" / "+String(doc.features.count))
        }
    }
    func rollKey(_ code:UInt16) -> Bool {
        guard rollSelected,canRoll else{return false}
        switch code{
        case 126:roll(to:doc.activeCount-1)
        case 125:roll(to:doc.activeCount+1)
        case 115:roll(to:0)
        case 119:roll(to:doc.features.count)
        case 53:rollSelected=false;show("就绪")
        default:rollSelected=false;return false
        }
        return true
    }
    func moveInTree(_ index:Int,by step:Int) {
        guard canRoll,index>=0,index<doc.activeCount,index+step>=0,index+step<doc.activeCount else{return}
        var next=doc
        let id=next.features[index].id
        next.features.swapAt(index,index+step)
        rebuild(next) { [self] in selectedFeature=id;manager=0;show("已调整特征顺序") }
    }
}

private struct TreePositions:PreferenceKey {
    static var defaultValue:[Int:CGRect] {[:]}
    static func reduce(value:inout [Int:CGRect],nextValue:()->[Int:CGRect]){
        value.merge(nextValue(),uniquingKeysWith:{_,new in new})
    }
}

struct FeatureHistory<Content:View>: View {
    @ObservedObject var s:Studio
    let row:(Int,Feature,Bool)->Content
    @State private var frames:[Int:CGRect]=[:]
    @State private var over=false
    @State private var target:Int?
    @State private var markerY:CGFloat?
    @State private var originalY:CGFloat?
    private let space="AxisFeatureHistory"
    init(s:Studio,@ViewBuilder row:@escaping(Int,Feature,Bool)->Content){self.s=s;self.row=row}
    private func drop(_ y:CGFloat)->Int{
        // Measure full rows, including expanded sketches. A drag may cross
        // several subtrees whose heights differ from a single feature row.
        (frames.filter{$0.value.midY<y}.keys.max().map{$0+1}) ?? 0
    }
    private func snapped(_ at:Int)->CGFloat{
        let lower=frames.filter{$0.key>=at}.values.map(\.minY).min()
        if let lower{return lower}
        return frames.values.map(\.maxY).max() ?? 0
    }
    private var active:Bool { target != nil || over || s.rollSelected || s.doc.rollbackBefore != nil }
    private func bar(highlight:Bool)->some View{
        ZStack {
            Rectangle().fill(highlight ? Color(nsColor:rgb("075BAB")):Color(nsColor:rgb("81B4E7"))).frame(height:highlight ? 3:2)
            Capsule().fill(highlight ? Color(nsColor:rgb("075BAB")):Color(nsColor:rgb("6599D0")))
                .frame(width:34,height:6)
            HStack(spacing:3){ForEach(0..<5,id:\.self){_ in Circle().fill(.white.opacity(0.9)).frame(width:1.6,height:1.6)}}
        }.frame(height:10).padding(.leading,15).padding(.trailing,4).contentShape(Rectangle())
    }
    private var handle:some View {
        bar(highlight:active)
            .opacity(target==nil ? 1:0.35)
            .background(GeometryReader{geo in
                let frame=geo.frame(in:.named(space))
                Color.clear.onAppear{originalY=frame.midY}
                    .onChange(of:frame.midY){_,v in if target==nil{originalY=v}}
            })
            .onHover{inside in
                over=inside
                if inside && s.canRoll {NSCursor.resizeUpDown.set()}else{NSCursor.arrow.set()}
            }
            .gesture(DragGesture(minimumDistance:2,coordinateSpace:.named(space))
                .onChanged{v in
                    guard s.canRoll else{return}
                    let point=drop(v.location.y)
                    target=point;markerY=snapped(point)
                }.onEnded{v in
                    let point=drop(v.location.y)
                    target=nil;markerY=nil
                    s.roll(to:point)
                })
            .onTapGesture{if s.canRoll{s.clearSelection();s.rollSelected=true;s.show("回退栏    ↑ ↓ 移动    End 滚动到末尾")}}
            .contextMenu{
                Button("回退到上一特征"){s.roll(to:s.doc.activeCount-1)}.disabled(s.doc.activeCount==0)
                Button("向前滚动"){s.roll(to:s.doc.activeCount+1)}.disabled(s.doc.rollbackBefore==nil)
                Button("滚动到末尾"){s.roll(to:s.doc.features.count)}.disabled(s.doc.rollbackBefore==nil)
            }
            .help("回退栏　拖动更改重建位置，或单击后按上、下方向键")
            .accessibilityLabel("回退栏")
            .accessibilityValue("\(s.doc.activeCount) / \(s.doc.features.count)")
            .accessibilityAdjustableAction{dir in s.roll(to:s.doc.activeCount+(dir == .increment ? 1 : -1))}
    }
    var body:some View{
        let count=s.doc.activeCount
        let search=s.search.trimmingCharacters(in:.whitespacesAndNewlines)
        let absorbed=s.doc.absorbed
        let names=Dictionary(s.doc.features.map{($0.id,$0.name)},uniquingKeysWith:{a,_ in a})
        VStack(spacing:0){
            ForEach(Array(s.doc.features.enumerated()),id:\.element.id){i,f in
                if i==count && search.isEmpty{handle}
                if !absorbed.contains(f.id) && (search.isEmpty || f.name.localizedCaseInsensitiveContains(search) ||
                    f.linkedIDs.contains(where:{names[$0]?.localizedCaseInsensitiveContains(search)==true})){
                    row(i,f,i>=count)
                        .background(GeometryReader{geo in Color.clear.preference(key:TreePositions.self,value:[i:geo.frame(in:.named(space))])})
                }
            }
            if !s.doc.features.isEmpty && count==s.doc.features.count && search.isEmpty{handle}
        }.coordinateSpace(name:space)
        .onPreferenceChange(TreePositions.self){if target==nil && $0 != frames{frames=$0}}
        .overlay(alignment:.top){
            if let y=markerY,let target {
                let at=target==s.doc.activeCount ? originalY ?? y:y
                bar(highlight:true).offset(y:at-5).allowsHitTesting(false)
            }
        }
    }
}
