# 用 Agent 在 AxisCAD 中建模

1. 打开零件或装配体。第一次试用建议新建空白零件。
2. 点窗口底部的 **Agent**，开启 **允许本机控制**。右侧显示操作来源、时间、尺寸、执行状态和失败原因。点成功记录可在当前设计树中定位仍存在的特征。
3. 使用 **复制 CLI** 或 **复制 MCP 配置**。二者连接同一份应用，不需要另装 Python、Node 或后台服务。切换标签时自动断开控制，原标签保留记录。回到该标签后可再次开启，关闭文档时清空记录。要停止后续调用，可随时从系统菜单 **Agent** 关闭控制。已经开始的内核计算会执行完。

想直接看效果，可在开启控制的空白零件中点击 **逐步生成安装板**。示例分十步写入当前零件，可逐步撤销。

## 试做一块带孔安装板

在终端粘贴「复制 CLI」得到的命令可直接检查连接。下面的函数适用于在源码目录用 `bash build.sh` 构建的应用。使用打包的应用时，用所复制命令的可执行文件路径替换第一行的路径。

```sh
axis_executable="$PWD/.build/AxisCAD.app/Contents/MacOS/AxisCAD"
axis_model() { "$axis_executable" --cli "$@"; }
axis_model inspect
axis_model sketch --profile rectangle --width 80 --height 50
axis_model extrude --depth 8
axis_model fillet --radius 5
axis_model hole --diameter 12
axis_model measure
axis_model export --format step --name Mount
axis_model export --format axis --name Mount
```

每条命令的参数也可以写成一个 JSON 对象，如 `axis_model hole '{"diameter":5,"x":30,"y":15}'`。成功时标准输出返回 JSON。失败时错误写入标准错误，退出码为 1。

批量执行可用 `--cli run`。每行单独重建、单独写入撤销历史，成功后输出一行 JSON。下一行自动携带上一行返回的模型修订标识。发生错误立即停止，保留之前成功的步骤。以下示例从空白零件开始。

```sh
axis_model run <<'END'
{"tool":"sketch","arguments":{"profile":"circle","diameter":60}}
{"tool":"extrude","arguments":{"depth":10}}
{"tool":"hole","arguments":{"diameter":18}}
END
```

## MCP 客户端

在面板中选择 **复制 MCP 配置 → Codex · TOML**，把该段合入客户端配置。已有同名条目时更新原条目。其他使用 `mcpServers` 的客户端选择 **通用 · JSON**，也可以用 `axis_model config` 输出配置。路径由当前应用生成，移动应用后要重新复制。客户端通过标准输入输出启动同一个可执行文件，参数为 `--mcp`。工具列表可离线读取，建模时须先开启控制。

可以直接告诉 Agent：

> 先 inspect，记住 revision。用 80 × 50 mm 矩形拉伸 8 mm，四角做 R5 圆角，中心钻 Ø12 贯穿孔。每步带上一步返回的 revision。测量体积，导出 Mount.axis 和 Mount.step。报错先停下检查。

## 指令速查

`--cli help` 显示说明，`--cli tools` 输出完整参数定义。长度单位为毫米，角度单位为度。草图以给定的 (x, y, z) 为原点，默认位于 XY 平面。xy、xz、yz 的正法向分别为 +Z、−Y、+X。

| 指令 | 用法 |
| --- | --- |
| `inspect` | 读取文档、配置、特征、可编辑尺寸、实体边界和 revision。ID 按返回值使用。 |
| `sketch` | `profile` 可选 rectangle、ellipse、circle、slot、polygon、polyline。矩形和椭圆用 width、height。圆用 diameter。直槽口还需 span，正多边形还需 sides。折线用 points 数组自动闭合。 |
| `extrude` / `revolve` | 使用指定 sketch 或最近的有效草图。拉伸用有符号 depth。旋转用 pivot 指定偏离草图 V 轴的距离，angle 默认 360°。operation 可选 new、join、cut。 |
| `hole` | 指定 diameter 和坐标，默认双向贯穿。给出正 depth 时从指定位置沿负法向钻盲孔。 |
| `fillet` / `chamfer` | radius 指定半径或等距倒角距离。edges 默认 vertical，选择与基准面法向平行的边，也可填 all。 |
| `pattern` | source 为孔或拉伸切除的特征 ID。linear 用 dx、dy、dz，radial 用轴心坐标、plane 和 angle。count 含原特征。 |
| `move` / `combine` | 浮动实体可按 rx、ry、rz 旋转后平移 x、y、z。组合需指定 target、other 和 operation（union、cut、intersect），消耗第二个实体。 |
| `edit` | 用 feature、dimension、value 修改 inspect 中 editable 列出的尺寸。关联轮廓要编辑驱动草图。 |
| `measure` | 计算体积、面积和体积中心。未指定 target 时统计全部可见实体，重叠体积重复计入。 |
| `undo` / `redo` | 逐步撤销和重做连续的 Agent 建模操作。手动编辑后，Agent 无法再撤销之前的步骤。手动 ⌘Z 沿用应用原有历史。 |
| `export` | 只填 name 时默认按文档类型在 Mac 写入 .SLDPRT 或 .SLDASM。[本机直写](Mac-Save.md) 需个人的 2025 SP5 样件，支持单壳实体和多件装配。curves 默认 exact，facet 允许分面近似。history 默认 embed，完整导出会包含 AxisCAD 特征、配置、配合与资产，仅在 AxisCAD 中恢复。对外分享可用 omit 关闭。format 还可指定 package、axis、step、stl、iges、brep。name 只填文件名，不含路径。保存到“下载/AxisCAD”，同名拒绝覆盖。 |

## 边界与并发

- 仅在开启期间提供同一 macOS 用户、同一份应用的 Unix 域套接字。没有网络端口。同一账户下的本机进程都可调用，请只在信任的环境开启。不会为客户端开放任意路径读写或执行脚本。
- 独立调用可传 `revision`。多人或多个 Agent 操作时，每次都应传上次成功返回的值。遇到过期、忙碌、连接超时或客户端中断，先重新 `inspect`，确认结果后再继续，避免重复创建。未提交的草稿和打开的对话框会阻止操作。
- 每次只处理一个建模操作。内核拒绝的步骤不会进入撤销历史。记录仅在当前窗口内保留最近 200 步，关闭面板不撤销授权。工具调用只操作当前已授权的建模标签。原生查看标签和工程图不接受几何操作。
- 协议实现参考 [MCP stdio](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio)、[服务发现](https://modelcontextprotocol.io/specification/2026-07-28/server/discover) 和 [初始化握手](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle)。

## 回归测试

在登录的 macOS 图形会话里运行。测试使用独立的临时文档和导出目录，结束时关闭测试窗口。

```sh
AXIS_BUILTIN_ICONS=1 bash build.sh test
python3 Tests/Agent.py .build/AxisCAD.app
bash build.sh
```
