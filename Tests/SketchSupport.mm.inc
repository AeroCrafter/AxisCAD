static void sketchSupportTests(){
    NSArray *frame=@[@0,@0,@12,@1,@0,@0,@0,@1,@0];
    auto plate=[](double depth,double x=0.){
        return op(@"a",@"pad",@{@"w":@80,@"h":@40,@"x":@(x),@"depth":@(depth)});
    };
    auto plate12=plate(12);
    build(@[plate12]);
    int top=-1;
    for(int i=0;i<6;i++){
        NSArray *b=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@12]})[@"basis"];
        if(abs([b[2] doubleValue]-12)<1.e-6)top=i;
    }
    check(top>=0,"find real top face before attaching a sketch");
    auto ring=[&](bool sketch){
        NSMutableDictionary *r=[op(sketch?@"sk":@"boss",sketch?@"sketch":@"pad",
                   @{@"supportFace":@(top),@"profile":@1,@"d":@20,@"depth":@6,@"merge":@(!sketch)}) mutableCopy];
        r[@"basis"]=frame;
        r[@"contours"]=@[@{@"p":@{@"profile":@1,@"d":@8},@"basis":frame}];
        if(sketch)r[@"supportID"]=@"a";else r[@"sketchSource"]=@"sk";
        return r;
    };
    NSMutableDictionary *sk=ring(true);
    NSMutableDictionary *boss=ring(false);
    auto start=R(@{@"action":@"build",@"trackSelections":@YES,@"features":@[plate12,sk,boss]});
    auto ringV=6*(100.-16.)*M_PI;
    check(abs(volume()-(38400+ringV))<1.e-4 && [start[@"resolvedBases"][@"sk"] isEqual:frame],
          "nested circular sketch and boss attach to plate");
    sk[@"shapeLinks"]=start[@"shapeLinks"][@"sk"];
    auto hole=op(@"drill",@"hole",@{@"x":@28,@"d":@8,@"through":@1});
    auto update=@{@"action":@"build",@"trackSelections":@YES,@"features":@[plate(17),hole,sk,boss]};
    auto changed=R(update);
    NSArray *origin=changed[@"resolvedBases"][@"sk"];
    const double expected=17*(3200.-16.*M_PI)+ringV;
    check(abs([origin[0] doubleValue])<1.e-8 && abs([origin[2] doubleValue]-17)<1.e-8 &&
          [origin isEqual:changed[@"resolvedBases"][@"boss"]] && abs(volume()-expected)<1.e-4,
          "thickness and off-centre drilling move both loops without lateral drift");
    int revised=[changed[@"shapeLinks"][@"sk"][@"supportFace"][@"index"] intValue];
    check(revised!=top,"support follows a renumbered planar face");
    NSMutableDictionary *recalled=[sk mutableCopy];
    recalled[@"basis"]=origin;
    recalled[@"shapeLinks"]=changed[@"shapeLinks"][@"sk"];
    NSMutableDictionary *props=[sk[@"p"] mutableCopy];props[@"supportFace"]=@(revised);recalled[@"p"]=props;
    recalled[@"contours"]=@[@{@"p":@{@"profile":@1,@"d":@8},@"basis":origin}];
    auto cached=R(@{@"action":@"build",@"trackSelections":@YES,@"features":@[plate(17),hole,recalled,boss]});
    check([cached[@"resolvedBases"][@"boss"] isEqual:origin] && abs(volume()-expected)<1.e-4,
          "cached parent still supplies its resolved frame to a child with a stale basis");
    NSMutableDictionary *bad=[sk mutableCopy];bad[@"supportID"]=@"missing";
    check([engine request:@{@"action":@"build",@"features":@[plate12,bad,boss]}][@"error"] && abs(volume()-expected)<1.e-4,
          "missing sketch support leaves the previous solid intact");
    bad=[sk mutableCopy];bad[@"basis"]=@[@0,@0,@12,@1,@0,@0,@0,@0,@1];
    check([engine request:@{@"action":@"build",@"features":@[plate12,bad,boss]}][@"error"] && abs(volume()-expected)<1.e-4,
          "inconsistent orientation cannot silently rotate a mounted sketch");
    auto shifted=R(@{@"action":@"build",@"features":@[plate(12,9),sk,boss]});
    check(abs([shifted[@"resolvedBases"][@"boss"][0] doubleValue]-9)<1.e-6 && abs(volume()-38400-ringV)<1.e-4,
          "in-plane translation of the stock carries the mounted profile");
    NSMutableDictionary *drill=[op(@"blind",@"hole",@{@"supportFace":@(top),@"d":@6,@"depth":@5,@"through":@0}) mutableCopy];
    drill[@"supportID"]=@"a";drill[@"basis"]=frame;drill[@"shapeLinks"]=sk[@"shapeLinks"];
    NSMutableDictionary *array=[op(@"row",@"linear",@{@"patternFeature":@1,@"count":@3,@"dx":@12},@[],@"a",@"blind") mutableCopy];
    array[@"seed"]=drill;
    auto patterned=R(@{@"action":@"build",@"features":@[plate(20),drill,array]});
    check(abs([patterned[@"resolvedBases"][@"blind"][2] doubleValue]-20)<1.e-6 &&
          abs(volume()-(64000-3*9*5*M_PI))<1.e-4,"a blind hole and its repeated cutters follow the face");
    NSMutableDictionary *loft=[op(@"loft",@"loft",@{@"solid":@1}) mutableCopy];
    loft[@"sections"]=@[@{@"kind":@"sketch",@"sketchSource":@"sk",@"basis":frame,@"p":@{@"profile":@1,@"d":@20}},
                         @{@"kind":@"sketch",@"p":@{@"z":@31,@"profile":@1,@"d":@20}}];
    R(@{@"action":@"build",@"features":@[plate(17),sk,loft]});
    double loftV=[R(@{@"action":@"info",@"id":@"loft",@"point":@[@0,@0,@17]})[@"volume"] doubleValue];
    check(abs(loftV-14*100*M_PI)<1.e-3,"loft uses individually resolved section planes");
}
