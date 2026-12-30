static void convertedBoundaryTests(){
    auto locate=[](NSDictionary *stock,bool bottom=false){
        NSArray *ends=build(@[stock])[0][@"mesh"][@"ends"];
        for(NSUInteger i=0;i<ends.count;i++){
            auto q=R(@{@"action":@"info",@"id":@"a",@"point":@[@0,@0,@3],@"face":@(i)});
            NSArray *b=q[@"basis"];
            if(b && abs([b[2] doubleValue]-(bottom?0.:3.))<1e-6 &&
               abs([b[5] doubleValue])+abs([b[8] doubleValue])<1e-7)
                return @{@"kind":@"sketch",@"id":@"copy",@"supportID":@"a",@"basis":b,@"p":@{@"supportFace":@(i)}};
        }
        throw "missing plane";
    };
    auto derive=[](NSDictionary *stock,NSDictionary *sk,bool inner=true){
        return R(@{@"action":@"deriveBoundary",@"features":@[stock],@"trackSelections":@YES,@"boundary":sk,@"inner":@(inner)});
    };
    auto reproduce=[](NSDictionary *result){
        NSMutableArray *loops=[NSMutableArray array];
        for(NSDictionary *r in result[@"loops"]){
            NSMutableDictionary *f=[op(@"a",@"pad",r[@"p"],r[@"points"]?:@[]) mutableCopy];
            f[@"basis"]=result[@"basis"];
            if(r[@"chain"])f[@"chain"]=r[@"chain"];
            [loops addObject:f];
        }
        NSMutableDictionary *part=loops.firstObject,*p=[part[@"p"] mutableCopy];
        p[@"depth"]=@3;part[@"p"]=p;
        [loops removeObjectAtIndex:0];part[@"contours"]=loops;
        build(@[part]);return volume();
    };
    auto slot=[](double span,double diameter,double depth){
        NSMutableDictionary *m=[op(@"a",@"pad",@{@"profile":@6,@"span":@(span),@"d":@(diameter),
                                                @"rotation":@32,@"depth":@(depth)}) mutableCopy];
        m[@"contours"]=@[op(@"hole",@"sketch",@{@"profile":@1,@"d":@4})];
        return m;
    };
    auto original=slot(24,14,3);
    NSMutableDictionary *sk=[locate(original) mutableCopy];
    double start=volume();
    auto result=derive(original,sk);
    NSArray *chain=result[@"loops"][0][@"chain"];
    int arcs=0;
    for(NSArray *edge in chain)arcs+=edge.count==6;
    check(chain.count==4 && arcs==2 && [result[@"loops"] count]==2 && abs(start-3*(336+45*M_PI))<1.e-4,
          "convert an angled slot with two semicircles, two lines and an inner ring");
    sk[@"shapeLinks"]=result[@"links"];
    auto changed=derive(slot(34,18,8),sk);
    check(abs([changed[@"basis"][2] doubleValue]-8.)<1.e-7 && abs(volume()-start)<1.e-6,
          "updated boundary is evaluated before downstream features and stays private");
    check(abs(reproduce(changed)-3*(612+77*M_PI))<1.e-4,"changed slot width, span and circular hole survive re-extrusion");
    check(abs(reproduce(derive(original,sk,false))-3*(336+49*M_PI))<1.e-4,"outer-only conversion deliberately omits the bore");
    check(abs(reproduce(derive(original,locate(original,true)))-start)<1.e-4,"reversed bottom wire keeps its complete area");
    auto ell=op(@"a",@"pad",@{@"profile":@2,@"w":@12,@"h":@32,@"depth":@3});
    auto back=derive(ell,locate(ell,true));
    auto ellMass=R(@{@"action":@"mass",@"keys":@[@"a"]});
    check(abs([ellMass[@"volume"] doubleValue]-288*M_PI)<.000001 && abs(volume()-288*M_PI)<.000001,
          "elliptic prism volume matches its analytic area times thickness in inspection and mass properties");
    check([back[@"loops"][0][@"chain"][0][0] intValue]==10 && abs(reproduce(back)-288*M_PI)<.0001,
          "major axis and handedness survive elliptical conversion on the back face");
    auto smooth=op(@"a",@"pad",@{@"profile":@4,@"depth":@3},@[@[@-12,@0],@[@-4,@-10],@[@8,@-5],@[@15,@4],@[@3,@12],@[@-6,@7]]);
    auto path=locate(smooth);
    double before=volume();
    auto out=derive(smooth,path);
    check([out[@"loops"][0][@"chain"][0][0] intValue]==11 && abs(reproduce(out)-before)<1.e-4,
          "converted periodic cubic preserves its precise knot sequence and swept volume");
    NSMutableDictionary *bez=[op(@"a",@"pad",@{@"profile":@8,@"depth":@3}) mutableCopy];
    bez[@"chain"]=@[@[@9,@0,@1,@-10,@0,@-8,@12,@9,@9,@10,@0],@[@10,@0,@-10,@0]];
    auto bsk=locate(bez);double v=volume();
    check(abs(reproduce(derive(bez,bsk))-v)<1.e-4,"Bezier and line loop remain curved after conversion");
    NSMutableDictionary *bad=[sk mutableCopy];bad[@"supportID"]=@"missing";
    check([engine request:@{@"action":@"deriveBoundary",@"features":@[original],@"boundary":bad}][@"error"] &&
          abs(volume()-v)<1.e-4,"missing owner does not publish a partial model");
    check([engine request:@{@"action":@"trimCurve",@"source":@[@11,@0,@1,@3,@8000,@2,@0]}][@"error"] &&
          [engine request:@{@"action":@"trimCurve",@"source":@[@10,@0,@1,@0,@0,@0,@0,@8,@5,@1]}][@"error"],
          "invalid NURBS length and invalid ellipse frame rejected");
}
