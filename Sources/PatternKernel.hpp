// Try one multi-tool cut for disjoint pattern instances. Verify that every tool
// contributed a face. Interacting or ambiguous tools use the original serial
// evaluation so a missed cut cannot be committed as a successful pattern.
static Shape patternCut(const Shape &base,const vector<Shape>&tools){
    auto serial=[&](){
        Shape result=base;
        for(const Shape &tool:tools)result=booleanOp(result,tool,"cut");
        return result;
    };
    if(tools.size()<3)return serial();
    vector<Bnd_Box> boxes;
    TopTools_ListOfShape operands,cutters;
    operands.Append(base);
    for(const auto &tool:tools){
        Bnd_Box box=boxOf(tool);
        for(const auto &other:boxes)if(!box.IsOut(other))return serial();
        boxes.push_back(box);
        cutters.Append(tool);
    }
    try{
        BRepAlgoAPI_Cut cut;cut.SetNonDestructive(true);
        cut.SetArguments(operands);cut.SetTools(cutters);cut.Build();
        if(cut.IsDone() && !cut.Shape().IsNull() && countOf(cut.Shape(),TopAbs_SOLID)>0){
            TopTools_IndexedMapOfShape faces;
            TopExp::MapShapes(cut.Shape(),TopAbs_FACE,faces);
            bool complete=true;
            for(const Shape &tool:tools){
                bool used=false;
                for(TopExp_Explorer it(tool,TopAbs_FACE);it.More()&&!used;it.Next()){
                    if(faces.Contains(it.Current())){used=true;break;}
                    for(const Shape &face:cut.Modified(it.Current())){
                        if(faces.Contains(face)){used=true;break;}
                    }
                }
                if(!used){complete=false;break;}
            }
            if(complete){
                Shape result=clean(cut.Shape());
                if(valid(result) && vol(result)+1e-8<vol(base))return result;
            }
        }
    }catch(const Standard_Failure&){ /* retry with the conservative path */ }
    return serial();
}
