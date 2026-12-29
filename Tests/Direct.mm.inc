static void directTests(){
    auto block=op(@"a",@"pad",@{@"w":@50,@"h":@30,@"depth":@12});
    auto rib=op(@"stiffener",@"rib",@{@"z":@12,@"height":@10,@"height2":@6,@"uneven":@1,@"thickness":@4},@[@[@-15,@0],@[@15,@0]]);
    build(@[block,rib]);
    check(fabs(volume()-18000-30*8*4)<1.e-4,"sloped straight rib joins the planar support");
    auto tapered=op(@"stiffener",@"rib",@{@"z":@12,@"height":@10,@"ribDraft":@1,@"draftAngle":@4,@"thickness":@5},@[@[@-15,@0],@[@15,@0]]);
    build(@[block,tapered]);
    check(fabs(volume()-18000-30*10*(5-10*tan(4*M_PI/180)))<.001,"both sides of a rib follow the draft angle");
    auto detached=op(@"r",@"rib",@{@"z":@16},@[@[@-5,@0],@[@5,@0]]);
    check([engine request:@{@"action":@"build",@"features":@[block,detached]}][@"error"]!=nil,"floating ribs are rejected");
    auto cut=op(@"s",@"split",@{@"distance":@8});
    auto parts=build(@[block,cut]);
    auto full=R(@{@"action":@"mass",@"keys":@[@"a",@"s"]});
    check(parts.count==2 && fabs(volume()-12000)<1e-4 && fabs([full[@"volume"] doubleValue]-18000)<1e-4,"plane split returns two addressable bodies and conserves volume");
    build(@[block,op(@"s",@"split",@{@"axis":@2,@"distance":@-3,@"keepSide":@2})]);
    check(fabs(volume()-28*30*12)<1e-4,"offset right plane retains specified half");
    check([engine request:@{@"action":@"build",@"features":@[block,op(@"s",@"split",@{@"distance":@30})]}][@"error"] && fabs(volume()-28*30*12)<1e-4,"nonintersecting split rolls back");
    auto blank=op(@"a",@"pad",@{@"d":@30,@"profile":@1,@"depth":@15});
    build(@[blank]);int top=-1;
    for(int i=0;i<3;i++){
       auto info=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@15]});
       if(info[@"basis"] && fabs([info[@"basis"][2] doubleValue]-15)<1.e-6)top=i;
    }
    check(top>=0,"pick a circular cap");
    auto ball=op(@"ball",@"dome",@{@"face":@(top),@"height":@7});
    build(@[blank,ball]);double cap=M_PI*7*(3*225+49)/6;
    check(fabs(volume()-M_PI*225*15-cap)<1e-4,"spherical cap has analytical volume");
    build(@[blank,op(@"dimple",@"dome",@{@"face":@(top),@"height":@7,@"lower":@1})]);
    check(fabs(volume()-M_PI*225*15+cap)<1e-4,"reversed dome removes a spherical segment");
    auto bore=op(@"bore",@"hole",@{@"d":@6,@"through":@1,@"z":@12});
    build(@[block,bore]);int cylinder=-1;
    for(int i=0;i<7;i++){
        auto info=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@3,@0,@6]});
        if(info[@"diameter"])cylinder=i;
    }
    check(cylinder>=0,"select a bore face to heal");
    build(@[block,bore,op(@"restore",@"heal",@{@"face":@(cylinder)})]);
    check(fabs(volume()-18000)<1e-4,"delete and patch the cylindrical wall of a through hole");
    auto sheet=op(@"a",@"surface",@{@"d":@16,@"profile":@1,@"depth":@20});
    auto thick=op(@"wall",@"thicken",@{@"thickness":@2});
    auto tube=build(@[sheet,thick]);
    double first=volume();
    check(tube.count==1 && (fabs(first-20*M_PI*36)<.01 || fabs(first-20*M_PI*28)<.01),"thickening a cylindrical sheet yields an annulus");
    build(@[sheet,op(@"wall",@"thicken",@{@"thickness":@2,@"reverse":@1})]);
    check(fabs(first+volume()-20*M_PI*(36+28))<.01,"reversing thickness changes the correct side");
}
