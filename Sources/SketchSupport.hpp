#pragma once

// Translate only the supporting frame. Contour coordinates, including constrained
// curves, stay in their original local coordinates. Recomputing the origin from
// the new face's centre of mass would move the sketch after an off-centre bore.
namespace sketchSupport {
static D atFrame(D record,NSArray *basis) {
    NSMutableDictionary *result=nil;
    if(![basis isEqual:record[@"basis"]]){
        result=[record mutableCopy];result[@"basis"]=basis;
    }
    NSArray *loops=record[@"contours"];
    NSMutableArray *changed=nil;
    for(NSUInteger i=0;i<loops.count;i++){
        D loop=loops[i];
        if([basis isEqual:loop[@"basis"]])continue;
        if(!changed)changed=[loops mutableCopy];
        NSMutableDictionary *next=[loop mutableCopy];next[@"basis"]=basis;changed[i]=next;
    }
    if(changed){
        if(!result)result=[record mutableCopy];
        result[@"contours"]=changed;
    }
    return result ?: record;
}
static NSArray *plane(D record,D link){
    using linkedShape::Description;
    Description face(link[@"signature"]);
    need(face.type==32+GeomAbs_Plane,"请选择平面作为草图基准。");
    NSArray *b=record[@"basis"];
    need(b.count==9,"缺少草图平面坐标系。");
    for(NSNumber *v in b)need([v isKindOfClass:NSNumber.class] && isfinite(v.doubleValue) &&
                                abs(v.doubleValue)<1.e9,"草图平面坐标无效。");
    P origin=Description::position(b,0);
    V u(Description::position(b,3).XYZ()),v(Description::position(b,6).XYZ());
    need(abs(u.Magnitude()-1)<1.e-6 && abs(v.Magnitude()-1)<1.e-6 && abs(u.Dot(v))<1.e-6 &&
         u.Crossed(v).Dot(face.direction)>1.-1.e-7,"支撑面方向已变，请编辑草图平面。");
    D linkBefore=record[@"shapeLinks"][@"supportFace"];
    if([linkBefore[@"owner"] isEqual:record[@"supportID"]] &&
       [linkBefore[@"index"] isEqual:record[@"p"][@"supportFace"]] && [linkBefore[@"signature"] count]==20){
        Description old(linkBefore[@"signature"]);
        // A rigidly translated body also carries its in-plane origin.
        V delta(old.parent.lo,face.parent.lo);
        if(old.parent.hi.Translated(delta).Distance(face.parent.hi)<1.e-6 &&
           old.part.lo.Translated(delta).Distance(face.part.lo)<1.e-6 &&
           old.part.hi.Translated(delta).Distance(face.part.hi)<1.e-6)
            origin.Translate(delta);
    }
    double gap=V(origin,face.anchor).Dot(face.direction);
    origin.Translate(face.direction*gap);
    if(origin.Distance(Description::position(b,0))<1.e-10)return b;
    NSMutableArray *next=[vec(origin) mutableCopy];
    [next addObjectsFromArray:[b subarrayWithRange:NSMakeRange(3,6)]];
    return next;
}
// Resolve nested sketch references before building a feature. A sweep can have
// a different frame for each input, as can each section of a loft.
static D follow(D input,D frames){
    if(!frames.count || [input[@"skip"] boolValue])return input;
    NSString *key=input[@"sketchSource"] ?: input[@"id"];
    NSArray *frame=key ? frames[key]:nil;
    D current=frame ? atFrame(input,frame):input;
    NSMutableDictionary *out=nil;
    for(NSString *role in @[@"seed",@"circle",@"section",@"rail"]){
        id rec=current[role];
        if(![rec isKindOfClass:NSDictionary.class])continue;
        D next=follow(rec,frames);
        if(next!=rec){if(!out)out=[current mutableCopy];out[role]=next;}
    }
    NSArray *sections=current[@"sections"];
    NSMutableArray *revised=nil;
    for(NSUInteger i=0;i<sections.count;i++){
        id section=sections[i];
        if(![section isKindOfClass:NSDictionary.class])continue;
        D next=follow(section,frames);
        if(next!=section){if(!revised)revised=[sections mutableCopy];revised[i]=next;}
    }
    if(revised){if(!out)out=[current mutableCopy];out[@"sections"]=revised;}
    return out ?: current;
}
static D mount(D record,D previous){
    if(!record[@"supportID"] || [record[@"skip"] boolValue])return record;
    D link=record[@"shapeLinks"][@"supportFace"];
    need(link!=nil,"支撑面不存在。");
    return atFrame(record,plane(previous,link));
}
static void remember(D record,NSMutableDictionary *frames){
    NSString *source=record[@"sketchSource"];
    if(!record[@"id"] || [record[@"skip"] boolValue])return;
    if(record[@"supportID"] || (source && frames[source]))frames[record[@"id"]]=record[@"basis"];
}
}
