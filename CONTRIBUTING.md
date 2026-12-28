# Contributing to AxisCAD

Start with [the workflow checklist](Docs/WORKFLOWS.md). A useful issue starts with a blank document or one of the built-in samples, lists each click or key, and gives a measurable expectation. Issues and pull requests can be written in English or Chinese.

1. Read [LICENSE](LICENSE). Only submit work you may share under the AxisCAD Community License. Contributions retain their authorship. No commercial use or processing by Claude or Anthropic is licensed. This applies to code review tools and integrations too.
2. Fork the repository, create a branch, and reproduce the issue. Keep models, application bundles, SDKs, proprietary assets, screenshots of third-party products, absolute personal paths and credentials out of commits.
3. Make one reviewable change. Keep millimetres as the geometry unit, validate input before rebuilding, and retain the last good model when a feature fails. New persisted fields need a compatible decoder or a migration test.
4. Run `bash build.sh test` on Apple silicon in a logged-in graphical session. Run `bash build.sh` for the application without the smoke driver. Describe untested behavior explicitly. For interaction changes, include before and after images of AxisCAD and reproduce at both 940 × 650 and 1360 × 862.
5. Open a pull request describing how another contributor can verify the change. If you cannot build locally, documentation, translations and small reproductions are welcome.

## 从哪里开始

- **熟悉 SwiftUI**。看 `Sources/CommandBar.swift` 和 `Sources/Workspace.swift`。从命令按钮追到 `Studio.trigger`。
- **了解参数化建模**。在 `Sources/Workflow.swift` 搜索 `resolveSketch`，再看 `Studio.rebuild` 怎样把有序特征送进内核。改动前后分别测量一次体积。
- **学习几何算法**。看 `Sources/Kernel.mm` 的 `Plane`、`profile`、`makeShape` 与 `tessellate`，对照 `Tests/KernelTests.mm` 的解析解。
- **改交互**。输入事件从 `Shortcuts.swift`、`Viewport.swift` 和 `Sketch.swift` 进入。测试输入焦点、取消、撤销、重做，以及保存后重新打开。

请用自己制作的最小模型描述问题。不要上传工作项目、未授权图标、厂商程序或安装包。提交即表示你有权按仓库许可贡献这些内容。不得将本项目交给 Claude 或 Anthropic 工具处理。
