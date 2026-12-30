#include <initializer_list>
#import "../Sources/Kernel.h"
#include <cmath>
static AxisKernel *engine;
static NSDictionary *R(NSDictionary *q){
    auto r=[engine request:q];if(r[@"error"]){NSLog(@"FAIL %@  %@",q,r[@"error"]);exit(1);}return r;
}
static NSDictionary *op(NSString *n,NSString*k,NSDictionary*p,NSArray*pts=@[],NSString *target=@"a",NSString *other=@"b"){
    return @{@"id":n,@"kind":k,@"p":p,@"name":k,@"points":pts,@"target":target,@"other":other,@"color":@"14717E"};
}
static NSArray *build(NSArray *ops){return R(@{@"action":@"build",@"features":ops})[@"bodies"];}
static double volume(){return [R(@{@"action":@"info",@"id":@"a",@"point":@[@0,@0,@0]})[@"volume"] doubleValue];}
static void check(bool ok,const char*tag){printf("%s %s\n",ok?"PASS":"FAIL",tag);fflush(stdout);if(!ok)exit(1);}
#include "More.mm.inc"
#include "ShapeLinks.mm.inc"
#include "EdgeSet.mm.inc"
#include "FaceBlends.mm.inc"
#include "SketchSupport.mm.inc"
#include "ConvertedBoundary.mm.inc"
#include "WallShell.mm.inc"
#include "MirrorFeatures.mm.inc"
#include "SurfaceOps.mm.inc"
#include "Wizard.mm.inc"
#include "FeatureArray.mm.inc"
#include "Modeling.mm.inc"
#include "EndConditions.mm.inc"
#include "Revolve.mm.inc"
#include "Guides.mm.inc"
#include "Machining.mm.inc"
#include "Direct.mm.inc"
#include "Properties.mm.inc"
static void checkSlotProjection(){
    // The two round ends cross different quadrants and one sweep wraps through zero.
    NSArray *top=R(@{@"action":@"export",@"keys":@[@"a"],@"format":@"drawing"})[@"views"][0];
    int arcs=0,lines=0;
    for(NSArray *path in top){
        if([path[0] intValue])continue;
        if(path.count==5){++lines;continue;}
        check(path.count==6 && fabs([path[3] doubleValue]-4)<1.e-7,"slot preserves analytic 4 mm radius");
        double start=[path[4] doubleValue],end=[path[5] doubleValue];
        double sweep=fmod(end-start+360,360),mid=(start+sweep/2)*M_PI/180;
        double outward=cos(mid)*[path[1] doubleValue]+sin(mid)*[path[2] doubleValue];
        check(fabs(sweep-180)<1.e-7 && fabs(outward-12)<1.e-7,"projected semicircle faces outwards");
        ++arcs;
    }
    check(arcs==2 && lines==2,"rotated slot projects to two arcs and two straight edges");
}
int main(int argc,char**argv){@autoreleasepool{
    engine=[AxisKernel new];surfaceTests();wizardTests();featureArrayTests();mirrorFeatureTests();wallShellTests();convertedBoundaryTests();sketchSupportTests();faceBlendsTests();edgeSetTests();shapeLinksTests();revolveLimitTests();endConditionTests();physicalTests();directTests();machiningTests();guideTests();modelingTests();relationTests();test3D();testStrip();auto plate=op(@"a",@"pad",@{@"w":@40,@"h":@20,@"depth":@2});
    auto slot=op(@"a",@"pad",@{@"profile":@6,@"span":@24,@"d":@8,@"rotation":@37,@"depth":@-7,@"secondDir":@1,@"depth2":@3,@"startOffset":@2});
    NSDictionary *data=build(@[slot])[0][@"mesh"];
    check(fabs(volume()-10*(24*8+16*M_PI))<1e-5 && fabs([data[@"lo"][2] doubleValue]+5)<1e-5 && fabs([data[@"hi"][2] doubleValue]-5)<1e-5,"rotated obround, signed start and asymmetric extrusion");
    checkSlotProjection();
    build(@[op(@"a",@"pad",@{@"profile":@7,@"sides":@6,@"d":@20,@"rotation":@15,@"depth":@4})]);
    check(fabs(volume()-600*sqrt(3.0))<1e-5,"analytic hexagonal prism");
    check([engine request:@{@"action":@"build",@"features":@[op(@"a",@"pad",@{@"profile":@7,@"sides":@2})]}][@"error"] && fabs(volume()-600*sqrt(3.0))<1e-5,"invalid polygon leaves previous model intact");
    auto pocket=op(@"p",@"cut",@{@"profile":@1,@"x":@-12,@"z":@1,@"d":@4,@"depth":@-2,@"through":@1,@"oneWay":@1});
    build(@[plate,pocket]);
    check(fabs(volume()-(1600-4*M_PI))<1e-5,"directional through cut only removes lower half");
    NSMutableDictionary *pattern=[op(@"row",@"linear",@{@"patternFeature":@1,@"count":@4,@"dx":@8},@[],@"a",@"p") mutableCopy];
    pattern[@"seed"]=pocket;
    check(build(@[plate,pocket,pattern]).count==1 && fabs(volume()-(1600-16*M_PI))<1e-5,"linear feature pattern cuts the same body");
    pattern[@"p"]=@{@"patternFeature":@1,@"count":@4,@"dx":@50};
    check([engine request:@{@"action":@"build",@"features":@[plate,pocket,pattern]}][@"error"] && fabs(volume()-(1600-16*M_PI))<1e-5,"missed cut cancels entire pattern");
    // Three levels of nesting, deliberately not in size order.
    NSMutableDictionary *regions=[plate mutableCopy];
    regions[@"boundaryKey"]=@"frame";
    auto ring=@{@"p":@{@"profile":@1,@"d":@12},@"boundaryKey":@"ring"};
    auto disc=@{@"p":@{@"profile":@1,@"d":@6},@"boundaryKey":@"disc"};
    regions[@"contours"]=@[disc,ring];
    NSArray *cells=R(@{@"action":@"sketchRegions",@"feature":regions})[@"regions"];
    check(cells.count==3 && [cells[1][@"parent"] intValue]==2 && [cells[2][@"parent"] intValue]==0 &&
          fabs([cells[2][@"area"] doubleValue]-27*M_PI)<1e-6,"nested regions classify the nearest enclosing loop and exact area");
    regions[@"selectedRegions"]=@[@"ring"];
    build(@[regions]);
    check(fabs(volume()-54*M_PI)<1e-5,"selected inner annulus preserves island");
    regions[@"selectedRegions"]=@[@"frame",@"ring"];
    build(@[regions]);
    check(fabs(volume()-(1600-18*M_PI))<1e-5,"selected adjacent cells remove shared boundary but retain inner hole");
    regions[@"selectedRegions"]=@[@"frame",@"ring",@"disc"];
    NSDictionary *full=build(@[regions])[0][@"mesh"];
    check(fabs(volume()-1600)<1e-5 && [full[@"solids"] intValue]==1 && [full[@"ends"] count]==6,
          "all regions form one six-face prism without internal walls");
    for(NSArray *bad in @[@[@"absent"],@[@"ring",@"ring"],@[]]){
        regions[@"selectedRegions"]=bad;
        check([engine request:@{@"action":@"build",@"features":@[regions]}][@"error"] && fabs(volume()-1600)<1e-5,
              "invalid region selection preserves the preceding model");
    }
    regions[@"kind"]=@"cut";regions[@"id"]=@"pocket";
    regions[@"selectedRegions"]=@[@"disc"];
    build(@[plate,regions]);
    check(fabs(volume()-(1600-18*M_PI))<1e-5,"cut only the selected inner disk");
    NSMutableDictionary *multi=[plate mutableCopy];
    auto c1=op(@"one",@"sketch",@{@"profile":@1,@"d":@4,@"x":@-8});
    auto c2=op(@"two",@"sketch",@{@"profile":@1,@"d":@4,@"x":@8});
    multi[@"contours"]=@[c1,c2];
    check(build(@[multi]).count==1 && fabs(volume()-(1600-16*M_PI))<1e-5,"nested sketch profiles produce through holes");
    multi[@"contours"]=@[op(@"outside",@"sketch",@{@"profile":@1,@"d":@4,@"x":@32})];
    check(build(@[multi]).count==1 && fabs(volume()-(1600+8*M_PI))<1e-5,"disjoint sketch profiles");
    multi[@"contours"]=@[op(@"bad",@"sketch",@{@"profile":@1,@"d":@4,@"x":@20})];
    check([engine request:@{@"action":@"build",@"features":@[multi]}][@"error"] && fabs(volume()-(1600+8*M_PI))<1e-5,"crossing profiles preserve previous solid");
    build(@[plate]);
    auto mass=R(@{@"action":@"mass",@"keys":@[@"a"]});
    check(fabs([mass[@"volume"] doubleValue]-1600)<1e-5 && fabs([mass[@"area"] doubleValue]-1840)<1e-5 && fabs([mass[@"center"][2] doubleValue]-1)<1e-5,"solid volume, area and centroid");
    auto sweptCut=op(@"pipe",@"sweep",@{@"d":@2,@"subtract":@1,@"spline":@0},@[@[@0,@0,@-5],@[@0,@0,@5]]);
    check(build(@[plate,sweptCut]).count==1 && fabs(volume()-(1600-2*M_PI))<1e-5,"subtractive sweep");
    auto holes=op(@"h",@"hole",@{@"d":@2,@"four":@1,@"px":@30,@"py":@12});
    check(build(@[plate]).count==1&&fabs(volume()-1600)<1e-5,"40x20x2");
    check(build(@[plate,holes]).count==1&&fabs(volume()-(1600-8*M_PI))<1e-5,"hole pitch + analytical volume");
    int top=-1,inner=-1;
    for(int f=0;f<10;f++){
        auto r=R(@{@"action":@"info",@"id":@"a",@"point":@[@0,@0,@2],@"face":@(f)});
        if(r[@"diameter"] && [r[@"diameter"] doubleValue]<2.01)inner=f;
        if(r[@"basis"] && [r[@"basis"][2] doubleValue]>1.99)top=f;
    }
    check(top>=0&&inner>=0,"explicit face picking");
    build(@[plate,holes,op(@"push",@"push",@{@"distance":@2,@"face":@(top)})]);
    check(fabs(volume()-2*(1600-8*M_PI))<1.e-4,"extrude existing top face");
    build(@[plate,holes,op(@"bore",@"resize",@{@"d":@3,@"face":@(inner)})]);
    check(fabs(volume()-(1600-10.5*M_PI))<1.e-4,"direct bore resize");
    build(@[plate,holes]);
    auto dr=R(@{@"action":@"export",@"format":@"drawing",@"keys":@[@"a"]});
    check([dr[@"views"] count]==3&&[dr[@"views"][0] count]>=8,"HLR drawing");
    auto fail=[engine request:@{@"action":@"build",@"features":@[plate,op(@"h",@"hole",@{@"x":@200})]}];
    check(fail[@"error"]&&fabs(volume()-(1600-8*M_PI))<1e-5,"invalid cut does not mutate current revision");
    for(NSString*key in @[@"fillet",@"chamfer"]){
        build(@[plate,holes,op(@"edge",key,@{@"r":@1,@"edges":@1})]);check(volume()<1575,key.UTF8String);
    }
    auto cyl=op(@"b",@"pad",@{@"profile":@1,@"d":@5,@"depth":@7});
    check(build(@[plate,cyl]).count==2,"multi-body");
    check(fabs([R(@{@"action":@"collision",@"id":@"a",@"other":@"b"})[@"volume"] doubleValue]-12.5*M_PI)<1e-4,"interference");
    auto tr=op(@"tr",@"move",@{@"z":@4},@[],@"b");
    build(@[plate,cyl,tr]);
    check(fabs([R(@{@"action":@"measure",@"id":@"a",@"other":@"b"})[@"distance"] doubleValue]-2.)<1.e-5,"minimum distance");
    auto mate=op(@"mate",@"mate",@{@"face":@4,@"ref":@2});
    check(build(@[plate,cyl,tr,mate]).count==2,"mate on planar faces");
    check(build(@[plate,op(@"arr",@"linear",@{@"count":@4,@"dx":@55,@"rows":@2})]).count==8,"two-row array");
    check(build(@[plate,op(@"arr",@"radial",@{@"count":@6,@"x":@50})]).count==6,"polar array");
    for(int n:{1,2}){
        build(@[op(@"a",@"sheet",@{@"t":@1.5,@"r":@2,@"w":@40,@"h":@30,@"leg":@15,@"bends":@(n)})]);
        check(fabs(volume()-30*1.5*(40+n*(15+M_PI*.5*2.75)))<1e-4,"folded sheet");
        build(@[op(@"a",@"sheet",@{@"t":@1.5,@"r":@2,@"w":@40,@"h":@30,@"leg":@15,@"bends":@(n),@"flat":@1})]);
        check(fabs(volume()-30*1.5*(40+n*(15+M_PI*.5*2.6)))<1e-4,"K-factor unfold");
    }
    NSArray*sec=@[@[@0,@0,@0,@20,@20],@[@25,@5,@0,@30,@23],@[@40,@0,@0,@18,@18]];
    check(build(@[op(@"a",@"loft",@{@"solid":@1},sec)]).count==1&&volume()>6000,"solid loft");
    check(build(@[op(@"a",@"loft",@{@"solid":@0},sec)]).count==1,"surface loft");
    auto pts=@[@[@0,@0],@[@22,@11],@[@50,@4]];
    check(build(@[op(@"a",@"sweep",@{@"d":@4},pts)]).count==1&&volume()>500,"spline sweep");
    check(build(@[op(@"a",@"curve",@{@"spline":@2},pts)]).count==1,"three point arc");
    check(build(@[op(@"a",@"revolve",@{@"w":@8,@"h":@30,@"pivot":@12})]).count==1&&volume()>10000,"revolve");
    auto rod=op(@"a",@"pad",@{@"profile":@1,@"d":@20,@"depth":@10});
    build(@[rod]);
    auto sim=R(@{@"action":@"flow",@"id":@"a",@"re":@30,@"steps":@1100});
    NSLog(@"flow peak %@ residual %@ inside %@",sim[@"peak"],sim[@"delta"],sim[@"occupied"]);
    check([sim[@"peak"] doubleValue]>1.01&&[sim[@"peak"] doubleValue]<3&&[sim[@"occupied"] intValue]>850,"2D flow around a circular cylinder");
    auto fixture=[NSString stringWithUTF8String:argv[1]];
    build(@[plate,holes,cyl, tr]);
    R(@{@"action":@"export",@"format":@"step",@"keys":@[@"a",@"b"],@"file":fixture});
    auto parts=build(@[@{@"kind":@"import",@"id":@"a",@"name":@"Fixture",@"file":fixture}]);
    check(parts.count==2,"two solid STEP fixture");
    auto save=[NSString stringWithUTF8String:argv[2]];
    R(@{@"action":@"export",@"format":@"step",@"keys":[parts valueForKey:@"key"],@"file":save});
    check(build(@[@{@"kind":@"import",@"id":@"b",@"name":@"Fixture",@"file":save}]).count==2,"STEP round trip");
    if(argc>3){
        auto doc=build(@[@{@"kind":@"import",@"id":@"c",@"name":@"External",@"file":[NSString stringWithUTF8String:argv[3]]}]);
        printf("External %ld\n",long(doc.count));check(doc.count==1052,"loaded large optional assembly");
    }
}}
