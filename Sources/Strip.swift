import SwiftUI
extension Project {
    static func strip()->Project{
        var f=Feature("strip","异向折弯支架",["w":50,"h":30,"t":2,"k":0.4],"","fold")
        f.points=[[90,2,20],[-90,3,25],[60,2,17]]
        f.openings=[[0,12,0,4,0],[2,15,2,4,10]]
        f.color="428C9A"
        return Project(features:[f])
    }
}
extension Feature {
    var unfolded:(Double,[Double],[Double]){
        var u=p["w"] ?? 50,starts=[0.0],bends=[Double]()
        for row in points where row.count>=3{
            let a=abs(row[0])*Double.pi/180*(row[1]+(p["t"] ?? 2)*(p["k"] ?? 0.4))
            bends.append(u+a/2);u+=a;starts.append(u);u+=row[2]
        }
        return (u,starts,bends)
    }
    func stripDXF()->String{
        let (w,starts,axes)=unfolded,h=(p["h"] ?? 30)/2
        var paths=[[0.0,0,-h,w,-h,w,h,0,h,0,-h]]
        for cut in openings ?? [] where cut.count==5 && starts.indices.contains(Int(cut[0])){
            let x=starts[Int(cut[0])]+cut[1],y=cut[2],r=cut[3]/2,hx=cut[4]/2-r
            if hx<0.000001{paths.append([0,x,y,r]);continue}
            paths += [[0,x-hx,y-r,x+hx,y-r],[0,x-hx,y+r,x+hx,y+r],[0,x+hx,y,r,270,90],[0,x-hx,y,r,90,270]]
        }
        return dxf(paths,axes.map{[0,$0,-h,$0,h]})
    }
}
struct StripPanel:View {
    @Binding var f:Feature
    func num(_ hole:Bool,_ a:Int,_ b:Int)->Binding<Double>{
        Binding(get:{let r=hole ? f.openings ?? []:f.points
            return r.indices.contains(a)&&r[a].indices.contains(b) ? r[a][b]:0
        },set:{v in
            if hole {if f.openings?.indices.contains(a)==true{f.openings?[a][b]=b==0 ? v.rounded():v}}
            else if f.points.indices.contains(a){f.points[a][b]=v}
        })
    }
    func headings(_ labels:[String])->some View{
        HStack(spacing:3){
            ForEach(labels,id:\.self){label in
                Text(label).frame(maxWidth:.infinity)
            }
        }.font(.caption.weight(.medium)).foregroundStyle(infoGray).lineLimit(1)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            Toggle("显示展开",isOn:Binding(get:{f.p["flat"]==1},set:{f.p["flat"]=$0 ? 1:0})).toggleStyle(.checkbox)
            Text("展开长度  "+fmt(f.unfolded.0)+" mm").font(.callout.monospacedDigit()).foregroundStyle(teal)
            headings(["折弯角 °","内半径","后直段"]).padding(.leading,21)
            ForEach(f.points.indices,id:\.self){i in
                HStack(spacing:3){Text("\(i+1)").font(.caption).frame(width:18)
                    ForEach(0..<3,id:\.self){j in Scalar(title:"",value:num(false,i,j),small:true)}
                }
            }
            HStack{Button("＋ 折弯"){f.points.append([90,2,20])}
                Button("减末段"){if f.points.count>1{f.points.removeLast()}}.disabled(f.points.count<=1)}.controlSize(.small)
            headings(["段号","起点距","横移","孔径","槽全长"]).padding(.trailing,21)
                .help("底板为第 0 段。横移从中线量起，槽长 0 为圆孔。")
            ForEach((f.openings ?? []).indices,id:\.self){i in
                HStack(spacing:3){ForEach(0..<5,id:\.self){j in Scalar(title:"",value:num(true,i,j),small:true)}
                    Button{if f.openings?.indices.contains(i)==true{f.openings?.remove(at:i)}}label:{Image(systemName:"minus.circle").frame(width:18)}.buttonStyle(.plain)
                }
            }
            Button("＋ 圆孔或长圆槽"){var a=f.openings ?? [];a.append([0,12,0,4,0]);f.openings=a}.controlSize(.small)
        }
    }
}
