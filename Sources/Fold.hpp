// A developable strip with consecutive signed parallel bends.
// Track the geometric mid-surface for the solid, neutral-axis length for the flat pattern.
struct Flange {
    P start;
    V along,normal;
    double length;
};
struct CutEntry{int panel;double u,v,r,half;};
static Shape foldedStrip(Plane plane,D f){
    D p=f[@"p"];double base=pos(p,@"w"),width=pos(p,@"h"),t=pos(p,@"t");
    double k=val(p,@"k",.4);need(k>=0&&k<=1,"K 系数超出 0 至 1");
    NSArray *bends=f[@"points"];need(bends.count>=1&&bends.count<=24,"多道折弯需要 1 至 24 行");
    struct Bend{double angle,r,length,start;};vector<Bend>rows;
    double flatLen=base;
    for(NSArray*a in bends){
        need(a.count>=3,"每行输入角度、内半径、直段");
        double ang=[a[0] doubleValue]*M_PI/180.,r=[a[1] doubleValue],l=[a[2] doubleValue];
        need(abs(ang)>.0001&&abs(ang)<M_PI-.0001&&r>0&&l>0,"角度绝对值应在 0° 与 180° 之间，半径及直段长度须为正");
        flatLen+=abs(ang)*(r+k*t);
        rows.push_back({ang,r,l,flatLen});flatLen+=l;
    }
    double a=0;P start=plane.pt(-base*.5,0,.5*t);
    P cur=start.Translated(base*plane.u);
    auto n=[&](double angle){return cos(angle)*plane.n-sin(angle)*plane.u;};
    auto u=[&](double angle){return cos(angle)*plane.u+sin(angle)*plane.n;};
    vector<Flange>panels{{start,plane.u,plane.n,base}};
    vector<TopoDS_Edge> high,low;
    auto line=[&](P a,P b){return BRepBuilderAPI_MakeEdge(a,b).Edge();};
    auto corner=[&](P a,P b,P c){return BRepBuilderAPI_MakeEdge(GC_MakeArcOfCircle(a,b,c).Value()).Edge();};
    auto edgePoint=[&](P q,double theta,int s){return q.Translated((s*t/2)*n(theta)-width*.5*plane.v);};
    for(int s:{-1,1}) (s>0?high:low).push_back(line(edgePoint(start,0,s),edgePoint(cur,0,s)));
    for(auto q:rows){
        double radius=copysign(q.r+t*.5,q.angle);
        P center=cur.Translated(radius*n(a));
        auto mid=[&](double theta){return center.Translated(-radius*n(theta));};
        double end=a+q.angle;
        P next=mid(end).Translated(q.length*u(end));
        for(int s:{-1,1}){
            auto&es=s>0?high:low;
            double h=.5*(a+end);
            es.push_back(corner(edgePoint(cur,a,s),edgePoint(mid(h),h,s),edgePoint(mid(end),end,s)));
            es.push_back(line(edgePoint(mid(end),end,s),edgePoint(next,end,s)));
        }
        panels.push_back({mid(end),u(end),n(end),q.length});
        cur=next;a=end;
    }
    BRepBuilderAPI_MakeWire outline;
    for(auto&e:low)outline.Add(e);
    outline.Add(line(edgePoint(cur,a,-1),edgePoint(cur,a,1)));
    for(auto i=high.rbegin();i!=high.rend();++i)outline.Add(TopoDS::Edge(i->Reversed()));
    outline.Add(line(edgePoint(start,0,1),edgePoint(start,0,-1)));
    need(outline.IsDone(),"无法闭合板厚轮廓");
    auto face=BRepBuilderAPI_MakeFace(outline.Wire()).Face();
    need(valid(face),"折弯截面自交，请改变翻边方向或长度");
    Shape body;
    if(val(p,@"flat")){
        auto rect=polygon({plane.pt(-base/2,-width/2),plane.pt(flatLen-base/2,-width/2),
                          plane.pt(flatLen-base/2,width/2),plane.pt(-base/2,width/2)},true);
        body=BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(rect).Face(),t*plane.n).Shape();
        for(size_t j=1;j<panels.size();j++)panels[j]={start.Translated(rows[j-1].start*plane.u),plane.u,plane.n,rows[j-1].length};
    }else body=BRepPrimAPI_MakePrism(face,width*plane.v).Shape();
    vector<CutEntry>existing;
    for(NSArray *item in f[@"openings"]){
        need(item.count>=5,"孔参数不完整");
        int i=[item[0] intValue];double x=[item[1] doubleValue],y=[item[2] doubleValue];
        double r=[item[3] doubleValue]/2,L=[item[4] doubleValue],half=L>0?L/2-r:0;
        need(i>=0&&i<(int)panels.size()&&[item[0] doubleValue]==i&&r>.001&&half>=0,"孔所在的段号、孔径或槽长无效");
        const auto&b=panels[i];
        need(x>r+half+.001&&x+r+half<b.length-.001&&abs(y)+r<width*.5-.001,"孔或槽跨过板边或折弯切线，请移回直段");
        for(auto&prev:existing)if(prev.panel==i){
            double gap=hypot(max(0.,abs(x-prev.u)-prev.half-half),y-prev.v);
            need(gap>r+prev.r+.001,"同一面上的孔槽重叠");
        }
        existing.push_back({i,x,y,r,half});
        P center=b.start.Translated(x*b.along+y*plane.v-(t*.5+.001)*b.normal);
        TopoDS_Wire wire;
        if(half<1.e-6)wire=circle(center,b.normal,r);
        else{
            auto at=[&](double x,double y){return center.Translated(x*b.along+y*plane.v);};
            BRepBuilderAPI_MakeWire w;
            w.Add(line(at(-half,-r),at(half,-r)));
            w.Add(corner(at(half,-r),at(half+r,0),at(half,r)));
            w.Add(line(at(half,r),at(-half,r)));
            w.Add(corner(at(-half,r),at(-half-r,0),at(-half,-r)));
            wire=w.Wire();
        }
        Shape tool=BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(wire).Face(),(t+.002)*b.normal).Shape();
        double v=vol(body);body=booleanOp(body,tool,"cut");
        need(abs(v-vol(body)-t*(M_PI*r*r+4*r*half))<.001,"孔槽切到了其他面，请调整");
    }
    return body;
}
