// Tests for model-space geometry, independent of screen coordinates.
static void modelingTests(){
    auto block=op(@"a",@"pad",@{@"w":@40,@"h":@20,@"depth":@6});
    build(@[block]);
    auto info=R(@{@"action":@"info",@"id":@"a",@"face":@5,@"point":@[@20,@0,@6]});
    int face=5;
    if(fabs([info[@"basis"][2] doubleValue]-6)>1e-6){
        face=4;info=R(@{@"action":@"info",@"id":@"a",@"face":@4,@"point":@[@20,@0,@6]});
    }
    check(fabs([info[@"basis"][2] doubleValue]-6)<1e-5,"top planar reference identified");
    auto top=@(face);
    auto nearest=R(@{@"action":@"nearest",@"id":@"a",@"face":top,@"point":@[@19.9,@9.8,@6],@"vertex":@YES});
    auto opposite=R(@{@"action":@"nearest",@"id":@"a",@"face":top,@"point":@[@-19.9,@9.9,@6],@"vertex":@YES});
    auto span=R(@{@"action":@"measure",@"id":@"a",@"other":@"a",@"vertex":nearest[@"index"],@"refVertex":opposite[@"index"]});
    check(fabs([span[@"distance"] doubleValue]-40)<1e-6,"vertex filter snaps to exact endpoints");
    auto edge=R(@{@"action":@"nearest",@"id":@"a",@"face":top,@"point":@[@19.8,@2,@6]});
    auto left=R(@{@"action":@"nearest",@"id":@"a",@"face":top,@"point":@[@-19.8,@-2,@6]});
    auto gap=R(@{@"action":@"measure",@"id":@"a",@"other":@"a",@"edge":edge[@"index"],@"refEdge":left[@"index"]});
    check(fabs([gap[@"distance"] doubleValue]-40)<1e-6,"edge filter measurement uses edges instead of supporting faces");
    auto ref=op(@"b",@"pad",@{@"w":@4,@"h":@3,@"x":@30,@"limitPlane":@1,@"endFace":top,@"endSense":@1},@[],@"",@"a");
    build(@[block,ref]);
    auto volB=[](){return [R(@{@"action":@"info",@"id":@"b",@"point":@[@0,@0,@0]})[@"volume"] doubleValue];};
    check(fabs(volB()-72)<1.e-5,"extrude up to parallel plane");
    auto changed=op(@"a",@"pad",@{@"w":@40,@"h":@20,@"depth":@11});
    build(@[changed,ref]);
    check(fabs(volB()-132)<1.e-5,"extrude end follows upstream depth");
    auto offset=op(@"b",@"pad",@{@"w":@4,@"h":@3,@"x":@30,@"limitPlane":@2,@"surfaceGap":@2,@"endFace":top,@"endSense":@1},@[],@"",@"a");
    build(@[changed,offset]);
    check(fabs(volB()-108)<1.e-5,"offset from referenced surface");
    auto wrong=op(@"b",@"pad",@{@"limitPlane":@1,@"endFace":@0},@[],@"",@"a");
    check([engine request:@{@"action":@"build",@"features":@[changed,wrong]}][@"error"] && fabs(volB()-108)<1.e-5,"reject rotated end plane without committing partial solids");
    build(@[block,op(@"edge",@"chamfer",@{@"r":@2,@"r2":@3,@"face":top,@"edge":edge[@"index"],@"chamferMode":@1})]);
    check(fabs(volume()-(4800-60))<1.e-4,"asymmetric chamfer volume");
    build(@[block,op(@"edge",@"chamfer",@{@"r":@2,@"face":top,@"edge":edge[@"index"],@"chamferAngle":@45,@"chamferMode":@2})]);
    check(fabs(volume()-(4800-40))<1.e-4,"distance angle chamfer volume");
    build(@[block,op(@"edge",@"fillet",@{@"r":@1,@"r2":@2,@"variable":@1,@"edge":edge[@"index"]})]);
    check(volume()>4780&&volume()<4796,"two end radii blend");
    {
        NSMutableDictionary *fillet=[op(@"blend",@"fillet",@{@"r":@1,@"r2":@1,@"variable":@1,@"edge":edge[@"index"]}) mutableCopy];
        fillet[@"blendPoints"]=@[@{@"percent":@50,@"radius":@3}];
        auto preview=R(@{@"action":@"edgePreview",@"before":@1,@"feature":fillet});
        NSArray *marks=preview[@"mesh"][@"blendMarkers"];
        check([preview[@"mesh"][@"newFaces"] count]==1 && [preview[@"mesh"][@"blendPath"] count]==2,"highlight only the new fillet surface and map its line of control");
        check(marks.count==3 && fabs([marks[1][@"point"][1] doubleValue])<1.e-5 && [marks[1][@"radius"] doubleValue]==3 && volume()>4780,"edge preview locates midpoint without changing model");
        build(@[block,fillet]);
        double v=volume();
        check(v<4780 && v>4759,"larger intermediate fillet radius removes more material");
        fillet[@"blendPoints"]=@[@{@"percent":@70,@"radius":@1},@{@"percent":@35,@"radius":@2}];
        build(@[block,fillet]);
        v=volume();
        check(v>4780 && v<4796,"two unsorted fillet stations");
        fillet[@"p"]=@{@"r":@1,@"r2":@1,@"variable":@1,@"edge":edge[@"index"],@"flipEnds":@1};
        auto reverse=R(@{@"action":@"edgePreview",@"before":@1,@"feature":fillet});
        NSArray *flipped=reverse[@"mesh"][@"blendMarkers"];
        check(flipped.count==4 && [marks[0][@"point"][1] doubleValue]*[flipped[0][@"point"][1] doubleValue]<0 &&
              fabs(fabs([flipped[1][@"point"][1] doubleValue])-3)<1.e-5,"reverse all fillet stations from the opposite end");
        build(@[block,fillet]);
        check(fabs(volume()-v)<0.02,"mirrored fillet volume");
        double safe=volume();
        for(NSArray *bad in @[@[@{@"percent":@0,@"radius":@2}],@[@{@"percent":@56,@"radius":@2},@{@"percent":@56,@"radius":@3}],@[@{@"percent":@60,@"radius":@-1}]]){
            fillet[@"blendPoints"]=bad;
            check([engine request:@{@"action":@"build",@"features":@[block,fillet]}][@"error"] && fabs(volume()-safe)<1e-6,"invalid fillet control leaves existing model intact");
        }
    }
    build(@[block,op(@"scale",@"scale",@{@"factor":@1.5})]);
    check(fabs(volume()-4800*3.375)<1e-5,"centered uniform scaling");
    build(@[block]);
    auto clipped=R(@{@"action":@"clip",@"keys":@[@"a"],@"axis":@2,@"offset":@3});
    check(fabs([clipped[@"sections"][0][@"mesh"][@"hi"][2] doubleValue]-3)<1e-5 && fabs(volume()-4800)<1e-5,"live section does not change the document");
    auto invalid=op(@"a",@"revolve",@{@"w":@8,@"h":@30,@"pivot":@12,@"revTwo":@1,@"angle":@220,@"angle2":@150});
    check([engine request:@{@"action":@"build",@"features":@[invalid]}][@"error"] && fabs(volume()-4800)<1e-5,"reject angular overlap");
    auto seed=op(@"hole",@"hole",@{@"d":@2,@"through":@1,@"x":@-15,@"y":@-5});
    NSMutableDictionary *array=[op(@"array",@"linear",@{@"patternFeature":@1,@"count":@6,@"rows":@3,@"dx":@6,@"pitch":@5},@[],@"a",@"hole") mutableCopy];
    array[@"seed"]=seed;
    build(@[block,seed,array]);
    double expect=4800-18*6*M_PI;
    check(fabs(volume()-expect)<1.e-4,"disjoint batch matches eighteen analytic bore volumes");
    array[@"p"]=@{@"patternFeature":@1,@"count":@7,@"rows":@3,@"dx":@6,@"pitch":@5};
    check([engine request:@{@"action":@"build",@"features":@[block,seed,array]}][@"error"] && fabs(volume()-expect)<1.e-4,"missed batch cutter rolls back");
    auto radial=op(@"rp",@"radial",@{@"count":@4,@"angle":@360,@"x":@60});
    auto inst=build(@[block,radial]);
    bool good=inst.count==4;
    for(NSDictionary *row in inst){
        NSDictionary *mesh=row[@"mesh"];
        NSData *verts=mesh[@"verts"];const float *v=(const float*)verts.bytes;
        NSData *normals=mesh[@"normals"];const float *n=(const float*)normals.bytes;
        for(NSUInteger i=0;i<verts.length/sizeof(float);i+=3){
            for(int j=0;j<3;j++)good=good&&v[i+j]>=[mesh[@"lo"][j] doubleValue]-1.e-4&&v[i+j]<=[mesh[@"hi"][j] doubleValue]+1.e-4;
            good=good&&fabs(n[i]*n[i]+n[i+1]*n[i+1]+n[i+2]*n[i+2]-1)<1.e-5;
        }
    }
    check(good,"rotated mesh instances retain positions and unit normals");
}
