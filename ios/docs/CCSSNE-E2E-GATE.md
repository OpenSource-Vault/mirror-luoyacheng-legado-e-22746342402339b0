# CCSSNE 原版等效 E1–E5 门禁

基准：CCSSNE/legado aa8819f383933923c4355801420e531aa80482f5。原版 UI 与功能语义不改。构建成功不等于移植完成。

| 阶段 | 关闭条件 | 当前 |
|---|---|---|
| E1 | 并行独立操作租约，所有网络出口无旁路，撤销/过期不交付，Cookie 同步失效 | 部分实现，待 CI；旧 nil lease、即时清理、WebKit 子资源等未关闭 |
| E2 | Jsoup Document/Element/Elements 高频链与 DOM 句柄；至少 3 条真实源双端对照 | 未验收 |
| E3 | AnalyzeUrl 动态模板表达式及完整生成请求差分 | 未验收 |
| E4 | 至少 5 条真实源逐步导入、搜索、详情、目录、正文，与 Android 对照 | 未验收 |
| E5 | 依据 E4 的缺口扩对象/登录/webJs，再进入外围模块与 464 源验收 | 未验收 |

## B01/B02 PR 强制证据

真实源端到端记录至少一条，或者明确声明“仅基础设施，无 E2E”。每条记录保留：脱敏书源 ID/固定输入版本、关键词标识、原版提交及 Android 运行记录、iOS 提交/设备与运行记录、导入、授权、搜索、详情、目录、正文、失败点、差异分类。正文仅保存必要的脱敏摘要或哈希，不保存凭证、Cookie、完整响应或私有 URL。

### 本次真实源记录

没有执行 Android/iOS 真实源 E2E，不能填写成功或真实失败结果。CI #98 是合成测试与构建证据，不是 E2E。本次仅基础设施，无 E2E。

## 差异分类

- 有意安全限制：默认拒绝明文 HTTP、跨域、IP 字面量、任意 Packages/Class.forName；HTTPS host 校验不等于完整内网/DNS 防护。
- 未移植：见 CCSSNE-CODE-ISSUES.md；必须有代码修复和可重复测试才能关闭。
- 近似替代：UI 布局、分页、平台 API 差异须逐页对照，不能直接声明像素等效。

E1 未关闭前不发行候选 IPA，不提前把 B01/B02 标完成。后续优先 E2/E3/E4。

### E1 后续候选

正文与预加载继承用户确认租约；离线任务/批量脚本/持久正文保存前检查租约；手动批量更新、目录刷新、音频加载接线。仍有独立网络出口及旧可选租约，未关闭 E1；未运行真实源 E2E。

### 媒体后续候选

HLS 代理及独立 CDN 请求接入操作租约，新增匿名图片范围回归。仍待 CI、HLS 真机测试、全入口强制授权与真实 E2E。未完成能力报告规范见 CCSSNE-UNFINISHED.md。

### #102 与 E1 收尾

#102 完整 CI 通过，3868349 作为已验证开发基线；C30–C32 候选新增持久代际、HTTP 取消及定时联网授权。仍无真机与双端 E2E，不关闭 E1。后续 E2 代码候选仅可独立验证，不视为 E1 门禁已经通过。

### E2 隔离候选

C33–C35 提供 Jsoup 只读链和作用域内 DOM 句柄，另有 List/Map 读取。仅合成测试候选；跨阶段节点语义、完整选择器及 Android 真实源证据仍缺。E1 未关闭，E2 不标完成，不发行。

### E2 跨规则实现候选

在线搜索列表、详情初始化和目录列表接入响应级节点值；受限高级 CSS 与新回归已编写。真实书源双端对照仍未执行；E2 不标完成，E1 旧网络出口/平台验收仍保留。

#107 通过；E3 扩展混合 URL / option.js / 发现模板 / GBK key，候选待验收。未执行双端请求差分、真实源 E2E 或真机 WebView。

C45–C47 reference-guided candidate: local fixture tests for retained request options and compound classes; no real source E2E. Original Android remains sole parity target. Aminark/legado-ios only technical reference.

## C67 E4/E5 集中验收入口

五组全链路合成回归（JSON GET、POST、动态 JS、HTML DOM、目录与正文分页），使用生产 SearchPlan / BookDetailPlan / ChapterLoader、SQLite 重开和缓存；测试不替代真实 Android/iOS E2E。私有 E5 合集通过环境变量输入，不提交数据；仅静态审计输出脱敏 464 行。真实 E4 和 E5 仍需原始样本、Android 对照和实际 Apple 平台记录。详见 C67-E4-E5-CHAIN.md。E1–E3 未关闭，不进入 F 发行。

## C71 证据版本与批次
E4/E5 v2 私有 manifest 绑定原始输入 SHA-256 与 Android 固定提交；E4 五个样本、E5 每批 1–20 个显式选择的样本。逐阶段比较搜索、详情、完整目录元数据、正文及 SQLite 重开，报告只含序号、分类、输入摘要及操作者提供的版本。未提供实际原始输入及参考结果，E4/E5 仍未关闭。见 C71-E4-E5-EVIDENCE.md。
