# P0 — Local source import / 文件选择到持久化
基线 RC.4 79a0d1e54fbb9dd2670c606d3f53b9e91c1bb357（run 47664892103 build/publish 成功）。用户真机报告本地导入无法选择/完成。现有 SwiftUI fileImporter 与预览 sheet 时序存在风险；无设备日志，不能断言唯一根因。
- 书源管理、订阅源管理、我的 JSON 与外部文件打开共用 SourceLocalImportPresenter。真正 UIKit UIDocumentPicker (asCopy)，允许通用文本/数据，delegate 持有文件访问权限；picker onDismiss 后再显示独立读取/预览会话。取消不导入；错误显示文件名/阶段，可重选。空列表增加可直接点击的本地导入入口。
- 混合文件明确选择书源/订阅源/全部，允许不同类型入口显式确认；保留原始条数、重复、排除项、已有/新增/更新。预览支持原始字段、分组、手动全选已有；保留本地 customOrder 的缺省状态以保证相同文件重复导入不产生伪更新。现有事务内快照校验与读回校验不变。
- 新增混合文件 BOM、去重计数、完整字段、事务持久化、重复导入及冲突回归。实际用户文件仍私有、不提交、不执行规则。
- 本轮先跑 E 验证，不覆盖 RC.4 或自动发布新版本。iPhone Files 选择、预览、确认、重启必须实际设备复测，源码/CI 不等同真机通过。UI 统一及动画留到 P1–P5。
