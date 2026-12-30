static void shapeLinksTests(){
    auto board=op(@"a",@"pad",@{@"w":@80,@"h":@40,@"depth":@12});
    auto bore=op(@"drill",@"hole",@{@"d":@8,@"through":@1});
    auto rebuild=[&](NSArray *ops){return R(@{@"action":@"build",@"features":ops,@"trackSelections":@YES});};
    auto attach=[](NSDictionary *original,NSDictionary *result){
        NSMutableDictionary *f=[original mutableCopy];
        f[@"shapeLinks"]=result[@"shapeLinks"][original[@"id"]];
        return f;
    };
    auto number=[](NSDictionary *result,NSString *owner,NSString *field){
        return [result[@"shapeLinks"][owner][field][@"index"] intValue];};
    auto nearest=[](int face,NSArray *point,bool vertex=false)->NSNumber*{
        return R(@{@"action":@"nearest",@"id":@"a",@"face":@(face),@"point":point,@"vertex":@(vertex)})[@"index"];};
    auto top=[](){
        for(int face=0;face<9;face++){
            auto info=R(@{@"action":@"info",@"id":@"a",@"face":@(face),@"point":@[@0,@0,@12]});
            if(info[@"basis"] && abs([info[@"basis"][2] doubleValue]-12)<.0001)return face;
        }
        return -1;
    };
    rebuild(@[board]);
    int plateTop=top();
    NSArray *front=@[@3,@20,@12];
    auto picked=nearest(plateTop,front);
    auto pointIndex=nearest(plateTop,@[@40,@20,@12],true);
    auto fillet=op(@"round",@"fillet",@{@"edge":picked,@"r":@3});
    auto initial=rebuild(@[board,fillet]);
    auto linked=attach(fillet,initial);
    check(number(initial,@"round",@"edge")==[picked intValue],"capture a selected top edge on the original blank");
    auto datum=op(@"b",@"pad",@{@"w":@8,@"h":@5,@"x":@55,@"limitPlane":@1,@"endFace":@(plateTop),@"endSense":@1},@[],@"",@"a");
    auto planeRef=attach(datum,rebuild(@[board,datum]));
    auto vertexOp=op(@"c",@"pad",@{@"w":@5,@"h":@5,@"x":@60,@"limitPlane":@3,@"endFace":@(plateTop),@"endVertex":pointIndex},@[],@"",@"a");
    auto vertexRef=attach(vertexOp,rebuild(@[board,vertexOp]));
    rebuild(@[board,bore]);
    auto newTop=top();
    auto newEdge=nearest(newTop,front);
    auto newVertex=nearest(newTop,@[@40,@20,@12],true);
    printf("REFERENCE index edge %d -> %d, face %d -> %d, vertex %d -> %d\n",[picked intValue],[newEdge intValue],plateTop,newTop,[pointIndex intValue],[newVertex intValue]);
    auto changed=rebuild(@[board,bore,planeRef,vertexRef,linked]);
    check(number(changed,@"round",@"edge")==[newEdge intValue] && number(changed,@"b",@"endFace")==newTop &&
          number(changed,@"c",@"endVertex")==[newVertex intValue] && number(changed,@"c",@"endFace")==newTop,"reconnect a face, edge and supported vertex after a hole changes topology indices");
    check([picked intValue]!=[newEdge intValue] && plateTop!=newTop && [pointIndex intValue]!=[newVertex intValue],"the topology test really changes the initial numbering");
    check(fabs(volume()-(80*40*12-M_PI*16*12-80*9*(1.-M_PI/4)))<.001,"fillet remains on the long rear edge after drilling");
    auto big=op(@"a",@"pad",@{@"w":@110,@"h":@60,@"depth":@14});
    rebuild(@[big,bore,planeRef,vertexRef,linked]);
    check(fabs(volume()-(110*60*14-M_PI*16*14-110*9*(1.-M_PI/4)))<.001,"edge position follows a simultaneous width, height and thickness edit");
    double before=volume();
    auto bevel=op(@"bevel",@"chamfer",@{@"edge":picked,@"r":@1});
    auto missing=[engine request:@{@"action":@"build",@"features":@[board,bevel,linked],@"trackSelections":@YES}];
    check(missing[@"error"] && abs(volume()-before)<1.e-6,"a removed edge never silently transfers to a different side");
    NSMutableDictionary *bad=[linked mutableCopy];
    bad[@"shapeLinks"]=@{@"edge":@{@"owner":@"a",@"index":picked,@"signature":@[@0]}};
    auto damaged=[engine request:@{@"action":@"build",@"features":@[board,bad],@"trackSelections":@YES}];
    check(damaged[@"error"] && abs(volume()-before)<1e-6,"reject truncated reference records without replacing the committed solid");
}
