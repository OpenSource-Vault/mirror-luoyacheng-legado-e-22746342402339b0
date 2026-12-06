# C70 分页与请求身份（未完成大阶段；仅基础设施，无真实 E2E）
基线 C69 0b92bdf；C68 完整 CI 成功。本轮按用户要求不改 .github/ios-ci-request，不发 Build/CI/Release。
镜像内 Android BookChapterList.kt 与 BookContent.kt：首响应若列出多个分页地址，则按列表顺序取结果，后续固定列表响应不递归提取 next；单地址则链式继续。本次共享 RuleRequestAddress.preparePaginationList：有界预检，顺序保留，静态编译，拒绝未授权请求与输出中的新 JS。目录与正文均使用，正文仍保留已知章节边界和请求指纹防循环。最多 8 页，顺序请求（非 Android 并发），后续链式响应多地址暂拒绝，明确为平台安全/预算差异，不宣称全兼容。新增生产链合成回归，覆盖导入、搜索、详情、三页目录、SQLite、三页正文、缓存、撤销，固定页忽略嵌套 next。尚未执行。
搜索结果 ID：静态已规范化 options 参与 hash，防止同一 URL 不同 POST body 在搜索/分组阶段被误去重；无 options 的既有搜索 ID 不变；等价但表达方式不同的 options 未做字节级归一。书架仍以 bookUrl 为主键，不能同时保存这类同 URL 不同 POST 的书籍，现有 INSERT 拒绝覆盖；后续必须兼容迁移书籍主键、章节外键、阅读进度、缓存与备份，不贸然改动。新增两种请求结果、重排 JSON 键后去重回归。未运行完整测试或真机。E4 真实 0/5，E5 真实 0/464，原始合集尚缺；E1–E6 验收不关闭。
