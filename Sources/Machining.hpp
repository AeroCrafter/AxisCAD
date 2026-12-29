#pragma once
#include <BRepOffsetAPI_DraftAngle.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <gp_Pln.hxx>

// All offsets and depths for a hole series are measured from its placement
// plane. A drill-point depth may include the apex or stop at the shoulder.
namespace machining {
static Shape prism(const Plane &frame,double radius,double distance,double angle,V direction,double height) {
    need(height>1.e-6 && radius>1.e-5,"孔深及孔径必须为正");
    if(distance<=0)return BRepPrimAPI_MakeCylinder(gp_Ax2(frame.o,direction),radius,height).Shape();
    auto loop=profile(frame,@{@"p":@{@"profile":@6,@"span":@(distance),@"d":@(2*radius),@"rotation":@(angle)}});
    return BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(loop).Face(),height*direction).Shape();
}
static Shape taper(const Plane &frame,double r0,double r1,double distance,double angle,V direction,double height) {
    need(height>1.e-6 && r0>r1 && r1>=0,"锥孔尺寸无效");
    if(distance<=0)return BRepPrimAPI_MakeCone(gp_Ax2(frame.o,direction),r0,r1,height).Shape();
    BRepOffsetAPI_ThruSections skin(true,true,1.e-7);
    Plane bottom=frame;bottom.o=frame.o.Translated(height*direction);
    auto section=[&](Plane plane,double radius){
        return profile(plane,@{@"p":@{@"profile":@6,@"span":@(distance),@"d":@(2*radius),@"rotation":@(angle)}});
    };
    skin.AddWire(section(frame,r0));skin.AddWire(section(bottom,r1));skin.Build();
    need(skin.IsDone(),"锥形沉头槽口构造失败");
    return skin.Shape();
}
static vector<Shape> holes(D f) {
    D p=f[@"p"];Plane placement(f);
    const double r=pos(p,@"d",4)/2,outer=val(p,@"head")/2;
    double span=val(p,@"slotHole")?pos(p,@"span",12):0;
    double angle=val(p,@"rotation");
    V n=val(p,@"reverse")?placement.n:-placement.n;
    bool through=val(p,@"through",1);
    bool pointed=!through && span==0 && val(p,@"drillPoint");
    double tip=0;
    if(pointed){
        double opening=pos(p,@"pointAngle",118);
        need(opening>=10 && opening<=179,"钻尖夹角应为 10° 至 179°");
        tip=r/tan(opening*M_PI/360.);
    }
    double blind=through?0:pos(p,@"depth",5)-(val(p,@"tipIncluded")?tip:0);
    need(through || blind>.001,"给定深度须大于钻尖高度");
    need(outer==0 || outer>r+.0001,"沉头直径必须大于孔径");
    double depth=0,slope=0;
    if(outer>0){
        if(val(p,@"cone")){
            double opening=pos(p,@"sinkAngle",90);
            need(opening>=10 && opening<=179,"沉头夹角应为 10° 至 179°");
            slope=tan(opening*M_PI/360.);depth=(outer-r)/slope;
        }else depth=pos(p,@"recess",2);
        need(through || depth<blind-1.e-6,"沉头深度必须小于直孔深度");
    }
    vector<P> centers;
    if(val(p,@"positions")){
        NSArray *items=f[@"points"];
        need(items.count>0 && items.count<=256,"请指定 1 至 256 个孔位置");
        for(NSArray *pair in items){
            need(pair.count==2,"孔位置需要两个平面坐标");
            auto pt=placement.pt([pair[0] doubleValue],[pair[1] doubleValue]);
            for(const auto &other:centers)need(pt.Distance(other)>1.e-5,"孔位置重复");
            centers.push_back(pt);
        }
    }else if(val(p,@"four")){
        for(int i:{-1,1})for(int j:{-1,1})centers.push_back(placement.pt(i*pos(p,@"px",37)/2,j*pos(p,@"py",17)/2));
    }else centers.push_back(placement.o);
    vector<Shape> result;
    for(auto center:centers){
        auto [lo,hi]=throughSpan(f,center,n);
        const double margin=.01;
        double start=(through && !val(p,@"oneWayHole"))?lo:-margin;
        Plane frame=placement;
        frame.o=center.Translated(start*n);
        Shape tool=prism(frame,r,span,angle,n,(through?hi:blind)-start);
        if(pointed){
            frame.o=center.Translated(blind*n);
            auto pointTool=taper(frame,r,0,0,0,n,tip);
            tool=booleanOp(tool,pointTool,"union");
        }
        if(outer>0){
            frame.o=center.Translated(-margin*n);
            auto head=slope>0?taper(frame,outer+margin*slope,r,span,angle,n,depth+margin)
                             :prism(frame,outer,span,angle,n,depth+margin);
            tool=booleanOp(tool,head,"union");
        }
        result.push_back(tool);
    }
    return result;
}

static Shape draft(const Shape &source,D f) {
    D p=f[@"p"];
    double angle=pos(p,@"draftAngle",3);
    need(angle>=.001 && angle<89,"拔模角度应为 0.001° 至 89° 之间");
    // Work on a private copy. DraftAngle can update same-parameter information
    // on edges. The history and any displayed mesh must remain untouched.
    Shape body=BRepBuilderAPI_Copy(source,true,false).Shape();
    vector<TopoDS_Face> faces;
    for(TopExp_Explorer ex(body,TopAbs_FACE);ex.More();ex.Next())faces.push_back(TopoDS::Face(ex.Current()));
    int neutralIndex=int(val(p,@"neutralFace",-1));
    Plane basis(f);
    P origin=basis.o;
    V axis=basis.n;
    if(neutralIndex>=0){
        need(neutralIndex<int(faces.size()),"中性面已改变，请重新选择");
        auto ref=faces[neutralIndex];BRepAdaptor_Surface surf(ref);
        need(surf.GetType()==GeomAbs_Plane,"中性面必须是平面");
        origin=surf.Plane().Location();axis=V(surf.Plane().Axis().Direction());
        if(ref.Orientation()!=TopAbs_REVERSED)axis.Reverse();
    }else{
        need(val(p,@"useBasePlane"),"请先指定拔模中性面");
        origin=origin.Translated(val(p,@"neutralOffset")*axis);
    }
    if(val(p,@"flipDraft"))axis.Reverse();
    gp_Pln neutral(origin,axis);
    BRepOffsetAPI_DraftAngle op(body);
    vector<int> indices;
    if(val(p,@"allSides")){
        for(int i=0;i<int(faces.size());++i){
            if(i==neutralIndex)continue;
            BRepAdaptor_Surface surf(faces[i]);
            if((surf.GetType()==GeomAbs_Plane && abs(axis.Dot(surf.Plane().Axis().Direction()))<1.e-7) ||
               (surf.GetType()==GeomAbs_Cylinder && abs(axis.Dot(surf.Cylinder().Axis().Direction()))>1.-1.e-7)){
                indices.push_back(i);
            }
        }
    }else{
        NSArray *selected=f[@"draftFaces"];
        need(selected.count<=512,"请减少本次选择的拔模面数量");
        for(NSNumber *num in selected){
            int i=num.intValue;
            need(i>=0 && i<int(faces.size()) && i!=neutralIndex,"拔模面已改变或与中性面重合");
            if(find(indices.begin(),indices.end(),i)==indices.end())indices.push_back(i);
        }
    }
    need(!indices.empty(),"请选择要拔模的侧面");
    bool started=false;
    for(int i:indices){
        const auto &face=faces[i];
        BRepAdaptor_Surface surf(face);
        need(surf.GetType()==GeomAbs_Plane || surf.GetType()==GeomAbs_Cylinder || surf.GetType()==GeomAbs_Cone,"只支持平面、圆柱面和圆锥面拔模");
        if(surf.GetType()==GeomAbs_Plane)
            need(abs(axis.Dot(surf.Plane().Axis().Direction()))<1.-1.e-8,"拔模面不能平行于中性面");
        bool propagated=false;
        if(started)for(const auto &record:op.ModifiedFaces())if(record.IsSame(face)){propagated=true;break;}
        if(propagated)continue;
        op.Add(face,axis,angle*M_PI/180,neutral,true);started=true;
        need(op.AddDone(),"拔模失败，请检查相切面或减小角度");
    }
    op.Build();
    need(op.IsDone() && !op.Shape().IsNull() && valid(op.Shape()),"拔模失败，请减小角度或重新选择面");
    need(vol(op.Shape())>1.e-7 && countOf(source,TopAbs_SOLID)==countOf(op.Shape(),TopAbs_SOLID),"拔模会使实体消失，请减小角度");
    return op.Shape();
}
}
