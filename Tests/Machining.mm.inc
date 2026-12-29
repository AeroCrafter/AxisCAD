static void machiningTests(){
    auto stock=op(@"a",@"pad",@{@"w":@60,@"h":@40,@"depth":@10});
    auto positions=@[@[@-18,@-10],@[@0,@6],@[@16,@-8]];
    auto drill=op(@"bore",@"hole",@{@"z":@10,@"positions":@1,@"d":@4,@"head":@9,@"cone":@1,@"sinkAngle":@82,@"through":@1},positions);
    build(@[stock,drill]);
    const double taper=2.5/tan(41*M_PI/180.);
    const double removed=(10-taper)*4*M_PI+M_PI*taper*(4.5*4.5+4.5*2+4)/3;
    check(fabs(volume()-24000+removed*3)<.0001,"three free countersunk positions at an 82 degree included angle");
    auto invalid=op(@"bore",@"hole",@{@"z":@10,@"positions":@1,@"d":@4},@[@[@0,@0],@[@58,@0]]);
    check([engine request:@{@"action":@"build",@"features":@[stock,invalid]}][@"error"] && fabs(volume()-24000+3*removed)<.0001,"missed custom hole rolls back the complete set");
    auto recess=op(@"drill",@"hole",@{@"z":@10,@"through":@0,@"drillPoint":@1,@"pointAngle":@118,@"tipIncluded":@1,@"d":@6,@"depth":@7,@"head":@10,@"recess":@2});
    build(@[stock,recess]);
    const double tip=3/tan(59*M_PI/180.);
    check(fabs(volume()-24000+M_PI*(9*(7-2*tip/3)+32))<.0001,"counterbore with included drill point depth");
    build(@[stock,op(@"drill",@"hole",@{@"z":@10,@"through":@0,@"drillPoint":@1,@"pointAngle":@90,@"d":@4,@"depth":@6})]);
    check(fabs(volume()-24000+M_PI*4*(6+2./3))<.0001,"drill shoulder depth excludes the point");
    auto slot=op(@"slot",@"hole",@{@"z":@10,@"slotHole":@1,@"span":@16,@"rotation":@35,@"through":@1,@"d":@4,@"head":@8,@"recess":@2});
    build(@[stock,slot]);
    check(fabs(volume()-24000+8*(4*M_PI+64)+2*(16*M_PI+128))<.0001,"rotated slotted counterbore");
    auto bevel=op(@"slot",@"hole",@{@"z":@10,@"slotHole":@1,@"span":@16,@"rotation":@-12,@"through":@1,@"d":@4,@"head":@8,@"cone":@1});
    build(@[stock,bevel]);
    check(fabs(volume()-24000+8*(4*M_PI+64)+2*(28.*M_PI/3+96))<.001,"countersunk slot has tapered straight walls and circular ends");
    auto box=op(@"a",@"pad",@{@"w":@40,@"h":@30,@"depth":@10});
    auto draft=op(@"taper",@"draft",@{@"useBasePlane":@1,@"allSides":@1,@"draftAngle":@5});
    build(@[box]);double before=volume();
    check([R(@{@"action":@"draftPreview",@"feature":draft})[@"mesh"][@"solids"] intValue]==1 && fabs(volume()-before)<1.e-6,"draft preview does not mutate the original body");
    build(@[box,draft]);double c=20*tan(5*M_PI/180);
    check(fabs(volume()-10*(1200-35*c+c*c/3))<1.e-4,"neutral plane draft on four box walls");
    build(@[box,op(@"taper",@"draft",@{@"useBasePlane":@1,@"allSides":@1,@"flipDraft":@1,@"draftAngle":@5})]);
    check(fabs(volume()-10*(1200+35*c+c*c/3))<1.e-4,"draft pull direction reverses the taper");
    build(@[box]);int bottom=-1,wall=-1;
    for(int i=0;i<6;i++){
        auto meta=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@0]});
        NSArray *b=meta[@"basis"];
        if(b.count==9 && fabs([b[2] doubleValue])<1.e-6)bottom=i;
        if(b.count==9 && fabs([b[0] doubleValue]-20)<1.e-6)wall=i;
    }
    check(bottom>=0 && wall>=0,"find planar neutral and side references");
    NSMutableDictionary *single=[op(@"taper",@"draft",@{@"neutralFace":@(bottom),@"draftAngle":@5}) mutableCopy];
    single[@"draftFaces"]=@[@(wall)];build(@[box,single]);
    check(fabs(volume()-12000+30*10*c/4)<1.e-5,"selective wall draft uses the picked neutral face");
    single[@"draftFaces"]=@[@(bottom)];
    check([engine request:@{@"action":@"build",@"features":@[box,single]}][@"error"] && fabs(volume()-12000+30*10*c/4)<1.e-5,"invalid neutral face selection keeps the previous draft");
    auto cylinder=op(@"a",@"pad",@{@"profile":@1,@"d":@30,@"depth":@10});
    build(@[cylinder,draft]);double r=15-c/2;
    check(fabs(volume()-10*M_PI*(225+15*r+r*r)/3)<1.e-4,"cylindrical face drafts to an exact conical frustum");
}
