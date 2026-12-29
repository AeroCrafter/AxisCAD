// AP214 translation through XCAF. Always write to a temporary path and re-open before publishing.
#include <STEPCAFControl_Writer.hxx>
#include <STEPCAFControl_Reader.hxx>
#include <TDocStd_Document.hxx>
#include <TDataStd_Name.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <TDF_LabelSequence.hxx>
#include <Quantity_Color.hxx>
#include <iomanip>
static void xcName(TDF_Label l,NSString*name){
    TDataStd_Name::Set(l,TCollection_ExtendedString(name.UTF8String,true));
}
static void xcColor(Handle(XCAFDoc_ColorTool) co,TDF_Label l,string code){
    if(l.IsNull()||code.size()!=6)return;
    unsigned long num=strtoul(code.c_str(),nullptr,16);
    Quantity_Color c(((num>>16)&255)/255.,((num>>8)&255)/255.,(num&255)/255.,Quantity_TOC_sRGB);
    co->SetColor(l,c,XCAFDoc_ColorGen);
}
static int exportChecked(const Model&m,NSArray *keys,NSString*title,NSString*dest,bool assembly){
    need(keys.count>0,"请至少保留一个可见体");
    auto doc=Handle(TDocStd_Document)(new TDocStd_Document("BinXCAF"));
    auto s=XCAFDoc_DocumentTool::ShapeTool(doc->Main());
    auto color=XCAFDoc_DocumentTool::ColorTool(doc->Main());
    STEPCAFControl_Writer writer;
    Interface_Static::SetCVal("write.step.schema","AP214IS");
    Interface_Static::SetIVal("write.step.assembly",2);
    writer.SetNameMode(true);writer.SetColorMode(true);
    TDF_Label parent;
    vector<Shape> shapes;
    for(NSString*key in keys){
        auto o=get(m,str(key));
        for(TopExp_Explorer i(o.s,TopAbs_SOLID);i.More();i.Next())shapes.push_back(i.Current());
    }
    auto group=united(m,keys);
    if(assembly)parent=s->NewShape();
    else parent=s->AddShape(compound({group}),false,false);
    xcName(parent,title.length?title:@"AxisCAD");
    int number=0;
    for(NSString*key in keys){
        auto o=get(m,str(key));++number;
        NSString*n=[NSString stringWithFormat:@"P%05d_%@",number,ns(o.name)];
        if(assembly){
            auto child=s->AddShape(compound({o.s}),false,false);xcName(child,n);xcColor(color,child,o.color);
            auto instance=s->AddComponent(parent,child,TopLoc_Location());xcName(instance,n);
        }else{
            for(TopExp_Explorer i(o.s,TopAbs_SOLID);i.More();i.Next()){
                auto leaf=s->AddSubShape(parent,i.Current());
                if(!leaf.IsNull()){xcName(leaf,n);xcColor(color,leaf,o.color);}
            }
        }
    }
    s->UpdateAssemblies();
    need(writer.Transfer(doc,STEPControl_AsIs) && writer.Write(dest.fileSystemRepresentation)==IFSelect_RetDone,"无法写出 AP214");
    Shape back=readCAD(dest);
    need(countOf(back,TopAbs_SOLID)==int(shapes.size()),"STEP 回读实体数异常，未覆盖目标");
    if(shapes.empty())need(countOf(back,TopAbs_FACE)==countOf(group,TopAbs_FACE),"曲面回读数量不符");
    auto before=boxOf(group),after=boxOf(back);
    need(before.CornerMin().Distance(after.CornerMin())<.005 && before.CornerMax().Distance(after.CornerMax())<.005,"STEP 回读外形尺寸不符");
    if(!shapes.empty()){
        double v=vol(group),v2=vol(back);need(fabs(v2-v)<max(.005,5.e-5*v),"STEP 体积回读超差，未覆盖目标");
    }
    return (int)shapes.size();
}
#include "NativeShapes.hpp"
static D exchangeParts(const Model&m,D args){
    NSString*file=args[@"file"];NSArray*keys=args[@"keys"];
    bool isAssembly=[args[@"assembly"] boolValue];
    if([args[@"local2025"] boolValue])return native2025Parts(m,keys,isAssembly,[args[@"faceted"] boolValue],args[@"links"]);
    need(keys.count>0&&keys.count<=5000,"原生请求需要 1 至 5000 个实体组");
    NSMutableArray*counts=[NSMutableArray array];
    int n=isAssembly?int(keys.count):1;
    for(int i=0;i<n;i++){
        @autoreleasepool {
            NSArray *parts=isAssembly?@[keys[i]]:keys;
            for(NSString*k in parts)need(countOf(get(m,str(k)).s,TopAbs_SOLID)>0,"请先隐藏曲面和曲线");
            NSString *tag=[NSString stringWithFormat:@"P%05d",i+1];
            NSString *path=[file stringByAppendingPathComponent:[tag stringByAppendingString:@".STEP"]];
            int count=exportChecked(m,parts,tag,path,false);
            [counts addObject:@(count)];
        }
    }
    return @{@"counts":counts};
}
