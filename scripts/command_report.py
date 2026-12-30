#!/usr/bin/env python3
"""Build a local acceptance log from the running app's TSV and an optional local command table."""
import argparse
import csv
import html
import re
from pathlib import Path

# IDs describe reference operations. A correspondence is not a claim of parity.
REFERENCE = dict(
    sketch=45, smart=38, line=43, rect=79, centerRect=2794, circle=46, ellipse=87, arc=80,
    corner3=2793, center3=2795, parallelogram=294,
    centerLine=49, midpointLine=3118, perimeterCircle=545,
    spline=47, slot=2864, centerSlot=2865, polygon=305, convert=57, convertAll=57,
    mirrorSketch=61, linearSketch=172, polarSketch=173, moveSketch=502, copySketch=559,
    rotateSketch=503, scaleSketch=504, repairSketch=380, rapidSketch=2835, instant2D=3188,
    shadedSketch=3189, surfaceSketchOffset=3190, sketchPoint=72, sketchText=109,
    member=465, trimMember=466, endCap=570, cutList=463, meshSlice=124,
    note3D=36, balloon=37, weldSymbol=131, datumTag=114, finishTag=112,
    toggleNotes=404, capture3D=3141,
    trim=59, extend=63, sketchFillet=62, sketchOffset=76, construction=102,
    relations=60, addRelation=71, autoRelations=52, snap=41,
    pad=8, cut=10, fillet=9, chamfer=11, hole=39, shell=32, draft=40, mirror=83,
    push=538, linear=18, radial=73, revolve=24, revolveCut=48, sweep=64, sweepCut=65,
    loft=25, loftCut=82, surface=106, offsetSurface=105, planar=168, knit=156, thickCut=98, helix=94, reference=23, rib=125,
    thicken=97, section=306, split=397, heal=393, scale=350, dome=137, boolean=407,
    curve=128, paint=2821, material=501, measure=92, mass=343, sectionProps=383, equations=51, collision=344, drawing=461, flat=138,
    move=20, insert=13, fix=957, mate=90, explode=135, isolate=2726, bom=88,
)
GROUPS = [
    ("草图", "sketch line centerLine midpointLine rect centerRect corner3 center3 parallelogram circle perimeterCircle ellipse arc spline slot centerSlot polygon convert convertAll sketchOffset sketchFillet construction relations solve smart snap autoRelations addRelation trim extend"),
    ("草图编辑", "mirrorSketch linearSketch polarSketch moveSketch copySketch rotateSketch scaleSketch repairSketch rapidSketch instant2D shadedSketch surfaceSketchOffset sketchPoint sketchText"),
    ("焊件", "member trimMember endCap cutList weldSymbol"),
    ("网格建模", "meshLines meshReport meshSlice"),
    ("标注和三维视图", "note3D balloon datumTag finishTag boxDims dimX dimY dimZ edgeDim diameter3D toggleNotes noteList savedViews capture3D viewPDF"),
    ("本机扩展", "localExtensions agentTools nativeSetup"),
    ("零件与曲面", "planar fillSurface offsetSurface knit thickCut pad cut push hole fillet chamfer shell draft linear radial mirror boolean revolveCut sweepCut loftCut paint scale instant reference curve loft sweep revolve surface offset sphere section helix rib split dome heal thicken intersect"),
    ("钣金", "sheet strip flat flatDXF"),
    ("装配", "insert fix duplicate move mate explode isolate collision"),
    ("评估与外观", "measure mass sectionProps equations material flow flow3 dim"),
    ("出图与交换", "drawing group step assembly iges stl brep bom"),
]
CATEGORY = {key: group for group, names in GROUPS for key in names.split()}
LIMITS = {
    "repairSketch": "本项核对删除重复直线。不会自动删除带有约束的图元。",
    "surfaceSketchOffset": "只测平面轮廓的等距操作，不支持任意曲面的测地偏移。",
    "member": "仅检查一段直线型材的剖面和体积。另有六种截面回归。",
    "trimMember": "调整单根构件的长度。未执行多构件相贯修剪。",
    "endCap": "使用所选平面的外轮廓。未测试带圆弧的组合边界。",
    "cutList": "数量与尺寸来自已有实体。相同名称和尺寸的行会合并。",
    "instant2D": "本项只检验开关。直接编辑仅限可选择尺寸的草图边。",
    "localExtensions": "核对本机扩展入口，不加载 Windows COM 插件。",
    "capture3D": "核对本机工程中的命名视图，未验证外部 PMI。",
    "viewPDF": "输出当前三维视图的平面 PDF，保留注解。不能在 PDF 中旋转模型。",
    "diameter3D": "直径为创建时实测值。修改孔径后需重新添加。",
    "edgeDim": "边长为添加时实测值。改变几何后需重新添加。",
    "meshReport": "按显示三角网格统计。曲面面积受离散精度影响。",
    "equations": "命令检查只验证变量驱动深度。四种板宽的几何与读回请另见方程式测试。",
    "sectionProps": "命令检查使用单一平面。带孔及共面区域另由几何测试覆盖。",
    "group": "只检查保存面板。未在 Windows 上打开或重建输出文件。",
    "material": "仅检查面板打开，未测每种材料。", "instant": "只检查开关状态。",
    "smart": "本行检查边线选取和输入框。尺寸写入与撤销另做窗口测试。",
    "dim": "检查快捷尺寸面板是否指向正确特征。",
    "flow": "教学示例。未校验流体计算精度。", "flow3": "教学示例。未校验流体计算精度。",
    "solve": "检查矩形的剩余自由度。其他约束另作数值测试。",
    "insert": "自动指定文件，未操作系统文件对话框。",
    "trim": "本行检查剪裁到最近端。其他模式另作几何与窗口测试。",
}
EXPORT = {"stl", "iges", "assembly", "step", "brep", "bom", "flatDXF"}

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("results", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sp5", type=Path, help="Optional local swCommands_e text export")
    args=parser.parse_args()
    names={}
    if args.sp5:
        body=args.sp5.read_text(encoding="utf-8-sig").split("enum swCommands_e",1)[1].split("}",1)[0]
        names={int(i):n for n,i in re.findall(r"swCommands_(\w+)\s*=\s*(-?\d+)",body)}
    with args.results.open(encoding="utf-8-sig") as f:
        rows=list(csv.DictReader(f,delimiter="\t"))
    keys=[r["命令"] for r in rows]
    if not keys or len(keys)!=len(set(keys)):
        raise ValueError("Empty or duplicate command records")
    escape=html.escape
    passed=sum(r["结果"]=="通过" for r in rows)
    data=[]
    headings=[name for name,_ in GROUPS]+["其他"]
    for r in sorted(rows,key=lambda row:headings.index(CATEGORY.get(row["命令"],"其他"))):
        key=r["命令"]
        group=CATEGORY.get(key,"其他")
        num=REFERENCE.get(key)
        reference=f'{num} · {names[num]}' if num in names else str(num or "—")
        note=LIMITS.get(key,"")
        multiple=r.get("验证")=="多步"
        if multiple:
            note={
                "group":"用测试目录替代系统选址。核对 .SLDPRT、.SLDASM 和两个引用零件。未在 Windows 中重建。",
                "material":"调用材质面板的应用操作，读回 .axis 文件中的两种密度。",
                "instant":"通过窗口发送按下、拖动和松开事件，检查撤销历史。",
                "dim":"在快捷尺寸输入框按回车，检查重建后的实体。",
                "smart":"通过窗口选边并输入尺寸，验证拉伸后的体积。",
            }.get(key,"")
        if key in EXPORT:
            note="自动指定文件路径。"+("核对导出回读结果。" if key in {"step","assembly"} else "检查输出文件存在和大小。")
        result=r["结果"]
        kind="bad" if result!="通过" else "entry" if not multiple and key in {"group","material","instant","dim","smart"} else "ok"
        data.append(f'<tr data-group="{group}" data-multiple="{int(multiple)}" class="{kind}"><td>{group}</td><th>{escape(r["名称"])}</th>'
                    f'<td><span>{escape(result)}</span></td><td>{escape(r["检查内容"])}<small>{escape(note)}</small></td>'
                    f'<td>{escape(r["反馈"])}</td><td>{escape(reference)}</td></tr>')
    options="".join(f'<option>{name}</option>' for name in headings if name in {CATEGORY.get(k,"其他") for k in keys})
    doc="""<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>AxisCAD · 命令检查</title>
<style>
*{box-sizing:border-box}body{font:14px/1.55 -apple-system,BlinkMacSystemFont,sans-serif;color:#202125;max-width:1240px;margin:auto;padding:42px 28px}
header{font-weight:600;color:#1263ab;letter-spacing:.05em}h1{font-size:32px;line-height:1.25;margin:14px 0}
p{max-width:870px;color:#50545c;margin:8px 0}nav{display:flex;gap:10px;align-items:center;margin:26px 0 14px;flex-wrap:wrap}
input,select{font:inherit;color:inherit;border:1px solid #ccd0d5;border-radius:7px;padding:7px 11px;background:white}
input{flex:1;max-width:355px;min-width:150px}output{margin-left:auto;font-variant-numeric:tabular-nums}
div{overflow:auto;max-height:69vh}table{border-collapse:separate;border-spacing:0;width:100%;min-width:870px;text-align:left}
thead{position:sticky;top:0;background:#f3f5f7;z-index:1}
td,th{padding:11px 12px;vertical-align:top;border-bottom:1px solid #e4e7eb}
td:nth-child(1),td:last-child,small{color:#666d77;font-size:12px}td:last-child{max-width:201px;overflow-wrap:anywhere}
small{display:block;margin-top:2px}td:first-child,td:nth-child(3),th{white-space:nowrap}
span{color:#116a45}.bad span{color:#b33b26}.entry span{color:#88560b}
tr:hover{background:#f4f9fe}footer{margin-top:24px;color:#666d77}a{color:#1263ab}
</style><header>AxisCAD　/　macOS</header>
<h1>命令检查　__PASS__ / __TOTAL__</h1>
<p>每个命令使用一份新试件。自动测试调用功能区的命令处理程序，尺寸输入、草图落点和拖动使用窗口事件。每行只代表所列操作，多步检查会验证修改后的几何、质量、位置或文件。旧记录中只测入口和开关的项目以黄色标记。</p>
<p>SP5 列来自安装介质的参考命令号。空白映射用“—”表示。Windows 程序未在这台 Mac 上运行，表中未评估与完整 SOLIDWORKS 的功能等价性。</p>
<nav><select id="group" aria-label="选择分类"><option value="">全部分类</option>__OPTIONS__</select>
<label><input type="checkbox" id="multiple"> 只看多步检查</label>
<input id="filter" type="search" placeholder="搜索名称、反馈或 SP5 命令号" aria-label="搜索"><output id="count"></output></nav>
<div><table><thead><tr><th>分类</th><th>命令</th><th>结果</th><th>检查内容</th><th>实际反馈</th><th>SP5 参考</th></tr></thead>
<tbody>__ROWS__</tbody></table></div>
<footer>本页可以离线打开。<a href="https://help.solidworks.com/2025/English/SolidWorks/Sldworks/HIDD_TRIM_CHOICES.htm">剪裁选项</a>　<a href="https://help.solidworks.com/2025/English/Solidworks/sldworks/c_Description_of_Sketch_Relations.htm">草图关系</a></footer>
<script>
const select=document.querySelector('select'),search=document.querySelector('#filter'),multi=document.querySelector('#multiple'),rows=[...document.querySelectorAll('tbody tr')];
function update(){let shown=0;for(const row of rows){row.hidden=!!((multi.checked&&row.dataset.multiple!=='1')||(select.value&&row.dataset.group!==select.value)||!row.textContent.toLowerCase().includes(search.value.trim().toLowerCase()));if(!row.hidden)shown++}
document.querySelector('output').textContent=shown+' 项'}
multi.parentElement.hidden=!rows.some(r=>r.dataset.multiple==='1');
multi.onchange=select.onchange=search.oninput=update;update();
</script></html>"""
    args.output.write_text(doc.replace("__PASS__",str(passed)).replace("__TOTAL__",str(len(rows))).replace("__OPTIONS__",options).replace("__ROWS__","\n".join(data)),encoding="utf-8")
    print(f"{passed}/{len(rows)} cases, {sum(REFERENCE.get(k) in names for k in keys)} reference IDs checked, {len(set(keys)-CATEGORY.keys())} unclassified")

if __name__=="__main__":
    main()
