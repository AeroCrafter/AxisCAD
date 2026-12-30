static void revolveLimitTests(){
    const auto origin=op(@"ref",@"pad",@{@"w":@4,@"h":@4,@"depth":@4,@"x":@2,@"z":@(-14)},@[],@"");
    const auto ahead=op(@"aft",@"pad",@{@"w":@4,@"h":@4,@"depth":@4,@"x":@2,@"z":@6},@[],@"");
    auto section=[](NSDictionary *refs,NSDictionary *settings=@{}){
        NSMutableDictionary *p=[@{@"profile":@3,@"angle":@90,@"solid":@1,@"pivot":@0} mutableCopy];
        [p addEntriesFromDictionary:settings];
        NSArray *points=@[@[@10,@(-2)],@[@20,@(-2)],@[@20,@2],@[@10,@2]];
        NSMutableDictionary *f=[op(@"spin",@"revolve",p,points,@"") mutableCopy];
        f[@"revolveRefs"]=refs;
        return f;
    };
    auto close=[](double a,double b){return abs(a-b)<1e-4;};
    auto volumeOf=[](){return [R(@{@"action":@"mass",@"keys":@[@"spin"]})[@"volume"] doubleValue];};
    auto failed=[](NSArray *items){return [engine request:@{@"action":@"build",@"features":items}][@"error"]!=nil;};
    auto pick=[](NSString *key,NSArray *location){
        auto nearest=R(@{@"action":@"nearest",@"id":key,@"face":@5,@"point":location,@"vertex":@YES});
        return @{@"body":key,@"kind":@"vertex",@"face":@5,@"vertex":nearest[@"index"]};
    };
    build(@[origin,ahead]);
    auto end=pick(@"ref",@[@0,@2,@(-10)]);
    auto opposite=pick(@"aft",@[@0,@2,@10]);
    auto quarter=section(@{@"forward":end});
    build(@[origin,ahead,quarter]);
    check(close(volumeOf(),300*M_PI),"revolve up to a vertex takes the signed quarter arc");
    build(@[origin,section(@{@"forward":end},@{@"flipRev":@1})]);
    check(close(volumeOf(),900*M_PI),"flipping direction reaches the same vertex on the long arc");
    build(@[origin,ahead,section(@{@"forward":end,@"back":opposite},@{@"revTwo":@1})]);
    check(close(volumeOf(),600*M_PI),"front and back revolutions reference independent vertices");
    auto shifted=op(@"ref",@"pad",@{@"w":@4,@"h":@4,@"depth":@4,@"x":@12,@"z":@(-14)},@[],@"");
    build(@[shifted,quarter]);
    check(close(volumeOf(),150*M_PI),"moving reference recomputes 90 to 45 degrees");
    auto bad=op(@"ref",@"pad",@{@"w":@4,@"h":@4,@"depth":@4,@"x":@2,@"z":@(-4)},@[],@"");
    check(failed(@[bad,quarter]) && close(volumeOf(),150*M_PI),"on-axis endpoint leaves previous revolution intact");
    check(failed(@[origin,section(@{@"forward":end},@{@"revTwo":@1,@"angle2":@300})]),"reject overlapping driven arcs");
    auto anchor=op(@"axis",@"pad",@{@"w":@4,@"h":@10,@"x":@2,@"depth":@4,@"z":@(-4)},@[],@"");
    build(@[anchor]);
    auto edge=R(@{@"action":@"nearest",@"id":@"axis",@"face":@5,@"point":@[@0,@0,@0]});
    auto about=@{@"body":@"axis",@"kind":@"edge",@"edge":edge[@"index"]};
    auto byEdge=section(@{@"axis":about},@{@"pivot":@(-100)});
    build(@[anchor,byEdge]);
    check(close(volumeOf(),300*M_PI),"straight model edge replaces typed pivot");
    auto outside=op(@"axis",@"pad",@{@"w":@4,@"h":@10,@"x":@2,@"depth":@4,@"z":@1},@[],@"");
    check(failed(@[outside,byEdge]),"reject axis edge outside sketch plane");
    auto faceAt=[](double x){
        return op(@"plane",@"pad",@{@"w":@3,@"h":@10,@"x":@(x+1.5),@"depth":@24,@"z":@(-25)},@[],@"");
    };
    build(@[faceAt(0)]);
    int left=-1;
    for(int i=0;i<6;i++){
        auto r=R(@{@"action":@"info",@"id":@"plane",@"face":@(i),@"point":@[@0,@0,@(-15)]});
        if(close([r[@"basis"][0] doubleValue],0))left=i;
    }
    auto stop=@{@"body":@"plane",@"kind":@"plane",@"face":@(left)};
    auto toPlane=section(@{@"forward":stop});
    build(@[faceAt(0),toPlane]);
    check(close(volumeOf(),300*M_PI),"radial planar face determines rotation angle");
    auto wedge=[](double cut){
        auto segment=[&](double r){return (r*r*acos(cut/r)-cut*sqrt(r*r-cut*cut))*.5;};
        return 4*(segment(20)-segment(10));
    };
    build(@[faceAt(5),toPlane]);
    check(close(volumeOf(),wedge(5)),"offset plane trims the exact annular sector");
    auto gap=@{@"body":@"plane",@"kind":@"offset",@"face":@(left),@"gap":@2};
    auto gapBack=@{@"body":@"plane",@"kind":@"offset",@"face":@(left),@"gap":@2,@"reverse":@YES};
    build(@[faceAt(5),section(@{@"forward":gap})]);
    check(close(volumeOf(),wedge(7)),"normal setback of a revolved face");
    build(@[faceAt(5),section(@{@"forward":gapBack})]);
    check(close(volumeOf(),wedge(3)),"reverse setback of a revolved face");
    build(@[faceAt(5),section(@{@"forward":gap},@{@"revTwo":@1,@"angle2":@30})]);
    check(close(volumeOf(),wedge(7)+100*M_PI),"plane and blind angles on opposite sides form a single solid");
    build(@[faceAt(5),section(@{@"forward":stop},@{@"solid":@0})]);
    check([R(@{@"action":@"info",@"id":@"spin",@"face":@(-1),@"point":@[@0,@0,@0]})[@"area"] doubleValue]>100,
          "revolved surface ends on an offset plane");
    check(failed(@[faceAt(16),toPlane]),"a plane that intersects the original profile cannot terminate the sweep");
    check(failed(@[faceAt(-14),toPlane]),"a plane that misses the inner radius is rejected");
}
