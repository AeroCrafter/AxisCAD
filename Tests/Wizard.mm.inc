static void wizardTests(){
    auto stock=op(@"a",@"pad",@{@"w":@100,@"h":@60,@"depth":@16});
    auto fail=[](NSArray *items){
        double prior=volume();
        return [engine request:@{@"action":@"build",@"features":items}][@"error"] && abs(volume()-prior)<1e-6;
    };
    // Additional volume of a conical ring around an existing straight bore.
    auto annulus=[](double small,double large,double angle=90.){
        const double h=(large-small)/tan(angle*M_PI/360.);
        return M_PI*h*(large-small)*(large+2*small)/3;
    };
    const double r=3.3,counter=5.5;
    auto seat=[&](double h,double depth){return M_PI*(r*r*h+(counter*counter-r*r)*depth);};
    auto settings=@{@"z":@16,@"d":@6.6,@"through":@1,@"head":@11,@"recess":@6,@"headGap":@0.5,
                    @"nearBore":@13,@"nearAngle":@90,@"bottomBore":@8.6,@"bottomAngle":@90,@"farBore":@8.6,@"farAngle":@90};
    auto seatOp=op(@"wizard",@"hole",settings);
    const double expected=seat(16,6.5)+annulus(counter,6.5)+2*annulus(r,4.3);
    build(@[stock]);
    auto preview=R(@{@"action":@"holePreview",@"feature":seatOp,@"before":@1});
    check(abs([preview[@"volume"] doubleValue]-96000+expected)<1e-4 && [preview[@"mesh"][@"newFaces"] count]>=5 && abs(volume()-96000)<1e-4,
          "wizard preview carves all three conical rings and leaves the workpiece intact");
    build(@[stock,seatOp]);
    check(abs(volume()-96000+expected)<1e-4,"three independent countersinks, shoulder and positive head allowance");
    NSMutableDictionary *options=[settings mutableCopy];
    options[@"headGap"]=@-1.25;options[@"nearAngle"]=@82;options[@"farAngle"]=@120;
    build(@[stock,op(@"wizard",@"hole",options)]);
    check(abs(volume()-96000+seat(16,4.75)+annulus(counter,6.5,82)+annulus(r,4.3)+annulus(r,4.3,120))<1e-4,
          "independent entry and exit angles with a shallower counterbore");
    auto axis=op(@"a",@"pad",@{@"axis":@2,@"w":@100,@"h":@60,@"depth":@16});
    options=[settings mutableCopy];options[@"axis"]=@2;options[@"x"]=@16;options[@"z"]=@0;
    build(@[axis,op(@"wizard",@"hole",options)]);
    check(abs(volume()-96000+expected)<1e-4,"exit follows a side wall on a YZ placement plane");
    options=[settings mutableCopy];options[@"z"]=@0;options[@"reverse"]=@1;
    build(@[stock,op(@"wizard",@"hole",options)]);
    check(abs(volume()-96000+expected)<1e-4,"exit from reverse drill on underside");
    auto pad=op(@"pad",@"pad",@{@"x":@-25,@"w":@40,@"h":@50,@"z":@-4,@"depth":@4,@"merge":@1});
    options=[settings mutableCopy];options[@"positions"]=@1;
    auto two=op(@"wizard",@"hole",options,@[@[@-25,@0],@[@25,@0]]);
    build(@[stock,pad,two]);
    check(abs(volume()-104000+2*expected+M_PI*r*r*4)<1e-4,"each far countersink finds the actual exit of stepped stock");
    for(NSArray *example in @[@[@"nearBore",@9],@[@"bottomBore",@12],@[@"farBore",@25],@[@"farAngle",@180],@[@"headGap",@-6],
                              @[@"through",@0],@[@"reverse",@1],@[@"slotHole",@1],@[@"cone",@1]]){
        NSMutableDictionary *invalid=[settings mutableCopy];
        invalid[example[0]]=example[1];
        if([example[0] isEqual:@"through"])invalid[@"depth"]=@13;
        check(fail(@[stock,op(@"bad",@"hole",invalid)]),[[@"invalid wizard dimension preserves last part: " stringByAppendingString:example[0]] UTF8String]);
    }
    auto tap=op(@"tap",@"hole",@{@"z":@16,@"d":@6.8,@"through":@0,@"depth":@12,@"drillPoint":@1,@"pointAngle":@118,
                                   @"nearBore":@8.4,@"nearAngle":@90});
    build(@[stock,tap]);
    const double pilot=M_PI*3.4*3.4*(12+3.4/tan(59*M_PI/180)/3)+annulus(3.4,4.2);
    check(abs(volume()-96000+pilot)<1e-4,"tapped pilot with a 118 degree tip and a separate entry cone");
    auto blind=op(@"pilot",@"hole",@{@"z":@16,@"d":@6.8,@"through":@0,@"depth":@0.5,@"nearBore":@8.4,@"nearAngle":@90});
    check(fail(@[stock,blind]),"entry cone exceeding the available depth leaves the prior hole unchanged");
}
