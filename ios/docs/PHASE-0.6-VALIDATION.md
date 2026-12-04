# 0.6.1/0.6.2 初版验收

基准 57a2386：89 项测试及 iOS simulator 构建成功。新增 ContentCore、TypographyCore、ChapterReaderView，8 项测试，累计 97 项待 CI。

正文：明确授权同源 HTTPS，复用匿名限流客户端。静态 CSS/JSONPath 子集，明确拒绝 nextContentUrl、webJs、sourceRegex、replaceRegex、payAction、callback、图片解码及标记 VIP/付费章节。HTML 惰性解析（NONET）并转换文本；不执行脚本，不绕过访问控制。文本/响应上限 512 KiB。保留段落基本换行，不保证原版所有 HTML 语义。

缓存：Caches 目录，源完整定义+书籍+章节 SHA256 标识，128 条/32 MiB 默认 LRU，原子写入与手动清除；不等同永久离线下载。分页：Core Text 使用相同 attributed 内容测量和绘制，连续 UTF-16 字符跨度、组合字符边界、左右滑动/按钮，手动翻章。当前字号、行距固定，浅深色跟随系统；进度只在视图内，持久位置及书签归 0.6.4。暂未完成真实站点、iOS UI/旋转实际视觉验收、后台缓存、复杂正文、跨页正文及完整原版差分。新 CI 未运行完前不宣布完成验收。

0.6.2 c98d296 [CI 47328965903](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47328965903)：97/97，0 failures，XcodeGen 及模拟器完整编译通过。

## 0.6.3/0.6.4
新增全局阅读外观设置（字体三种、字号、行距、段距、边距、六种主题含自定义 HEX），本地 AppStorage 持久化；目录和书签列表、继续阅读、每次实际翻页保存、正文 SHA256 变化回到章首、CAS 防旧会话覆盖/删除重建、书签添加备注及删除。换源时旧书签归档，不自动迁移或提供恢复入口。书签最多500，旧源归档最多32组。未支持自定义字体文件、跨设备同步、后台强杀前保证写入、真实站点或真机 UI 验收。新增4项测试，累计101项待 CI。
复核：恢复按章节 URL 匹配（目录重排不按旧序号误定位），缺失地址时不沿用旧字符偏移；旧版无 URL 进度也从对应章首开始。缓存/网络返回后再次检查取消；书架返回时重载记录，换源采用最新快照。新增换源旧书签归档测试，累计102项。
0.6.4 effaa1b [CI 47330818699](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47330818699)：102/102，0 failures，模拟器完整编译通过。

## 0.6.5/0.6.6
纯文本替换/删除、标题/正文启停、按书名或来源精确作用域、规则顺序、简繁转换、原版 isRegex=false 且无 scope/excludeScope 导入子集。不执行任意正则，非 OpenCC 全量等价。显示文本与缓存分离，改变摘要从章首恢复，净化异常回退原文。多页正文单静态链接，最多8页/512KiB，目录边界与重复检测，拒绝跨源、循环、多链接及部分缓存。只读评论扩展：ruleReview.reviewUrl 需显式 {{chapterUrl}}（URL编码），可选 {{paragraphIndex}}（0起始，来源定义）；contentRule 静态选择器返回文本列表，需用户授权 GET。不声称原版段评协议兼容，不自动映射段落、评论数、头像/时间/回复/写操作。新增6项测试，累计108项待 CI。真实网站、设备及原版差分未验收。
收尾：拒绝同源 HTTP 重定向进入另一已知章节，新增重定向及跨源分页测试，累计109项待 CI。缓存键升级 content-v2，旧临时缓存不再复用，可手动清理；书架、书签及进度数据库不迁移或删除。
0.6.6 ebaaffd [CI 47332882190](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47332882190)：109/109，0 failures，XcodeGen 和完整 iOS simulator build 成功。