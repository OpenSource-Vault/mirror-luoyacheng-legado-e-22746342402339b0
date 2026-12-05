# B01 / B02 原版桥接契约盘点（第一版）

基准：CCSSNE/legado [aa8819f](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5).
iOS 实现对照：`50725bfc9d13c72e95e4e81538af4b2035f59933`。本清单是源码词法盘点，不是完整 Java/Rhino 可调用 API 清单，不是运行通过率。仅扫描以下三个 Kotlin 文件中匹配到的非 private 方法声明，并匹配三个 iOS 桥接模块的显式方法名称。可能包含仅供内部使用的成员，继承、扩展、泛型、多行声明、属性、返回对象和运行时全局另需盘点；同名不能证明参数、返回值、异常或权限语义一致。

## 当前证据

- 三个 Kotlin 文件合计 109 个去重方法名；其中 30 个名称在所检查的 iOS 工具、上下文或网络桥接入口中有同名匹配。其余 79 个未在这三处匹配，不能据此直接断言均未实现。
- 同名方法的每个重载、参数类型、空值处理、异常、网络授权与返回对象仍需契约测试。
- 本次不改变网络权限或 JavaScript 执行行为；先修 B10，CI 47543098512 对应上述代码提交。

## 逐方法入口索引

### JsExtensions.kt

[固定版本源码](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt) · 59 个去重方法名

| 方法 | 原版声明位置 | iOS 显式同名入口 | 契约验收 |
| --- | --- | --- | --- |
| `ajax` | [L93](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L93) | 网络桥接 | 待逐重载核验 |
| `ajaxAll` | [L113](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L113) | 网络桥接 | 待逐重载核验 |
| `androidId` | [L981](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L981) | 未在这三处匹配 | 待逐重载核验 |
| `base64Decode` | [L460](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L460)、[L464](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L464)、[L468](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L468) | 工具桥接 | 待逐重载核验 |
| `base64DecodeToByteArray` | [L472](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L472)、[L479](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L479) | 工具桥接 | 待逐重载核验 |
| `base64Encode` | [L486](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L486)、[L490](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L490) | 工具桥接 | 待逐重载核验 |
| `bytesToStr` | [L449](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L449)、[L453](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L453) | 工具桥接 | 待逐重载核验 |
| `cacheFile` | [L278](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L278)、[L286](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L286) | 未在这三处匹配 | 待逐重载核验 |
| `connect` | [L129](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L129)、[L145](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L145) | 网络桥接 | 待逐重载核验 |
| `deleteFile` | [L609](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L609) | 未在这三处匹配 | 待逐重载核验 |
| `downloadFile` | [L322](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L322)、[L357](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L357) | 未在这三处匹配 | 待逐重载核验 |
| `encodeURI` | [L527](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L527)、[L535](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L535) | 工具桥接 | 待逐重载核验 |
| `get` | [L378](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L378) | 上下文桥接 / 网络桥接 | 待逐重载核验 |
| `get7zByteArrayContent` | [L780](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L780) | 未在这三处匹配 | 待逐重载核验 |
| `get7zStringContent` | [L717](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L717)、[L723](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L723) | 未在这三处匹配 | 待逐重载核验 |
| `getCookie` | [L305](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L305)、[L309](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L309) | 未在这三处匹配 | 待逐重载核验 |
| `getFile` | [L566](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L566) | 未在这三处匹配 | 待逐重载核验 |
| `getRarByteArrayContent` | [L762](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L762) | 未在这三处匹配 | 待逐重载核验 |
| `getRarStringContent` | [L700](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L700)、[L706](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L706) | 未在这三处匹配 | 待逐重载核验 |
| `getSource` | [L85](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L85) | 未在这三处匹配 | 待逐重载核验 |
| `getTxtInFolder` | [L659](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L659) | 未在这三处匹配 | 待逐重载核验 |
| `getVerificationCode` | [L256](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L256) | 未在这三处匹配 | 待逐重载核验 |
| `getWebViewUA` | [L555](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L555) | 未在这三处匹配 | 待逐重载核验 |
| `getZipByteArrayContent` | [L734](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L734) | 工具桥接 / 网络桥接 | 待逐重载核验 |
| `getZipStringContent` | [L683](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L683)、[L689](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L689) | 工具桥接 / 网络桥接 | 待逐重载核验 |
| `head` | [L399](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L399) | 网络桥接 | 待逐重载核验 |
| `hexDecodeToByteArray` | [L495](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L495) | 工具桥接 | 待逐重载核验 |
| `hexDecodeToString` | [L500](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L500) | 工具桥接 | 待逐重载核验 |
| `hexEncodeToString` | [L505](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L505) | 工具桥接 | 待逐重载核验 |
| `htmlFormat` | [L543](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L543) | 未在这三处匹配 | 待逐重载核验 |
| `importScript` | [L264](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L264) | 未在这三处匹配 | 待逐重载核验 |
| `log` | [L954](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L954) | 工具桥接 | 待逐重载核验 |
| `logType` | [L966](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L966) | 未在这三处匹配 | 待逐重载核验 |
| `longToast` | [L946](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L946) | 未在这三处匹配 | 待逐重载核验 |
| `openUrl` | [L985](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L985)、[L990](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L990) | 未在这三处匹配 | 待逐重载核验 |
| `post` | [L420](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L420) | 网络桥接 | 待逐重载核验 |
| `queryBase64TTF` | [L802](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L802) | 未在这三处匹配 | 待逐重载核验 |
| `queryTTF` | [L813](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L813)、[L857](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L857) | 未在这三处匹配 | 待逐重载核验 |
| `randomUUID` | [L977](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L977) | 工具桥接 | 待逐重载核验 |
| `readFile` | [L581](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L581) | 未在这三处匹配 | 待逐重载核验 |
| `readTxtFile` | [L589](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L589)、[L598](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L598) | 未在这三处匹配 | 待逐重载核验 |
| `replaceFont` | [L867](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L867)、[L904](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L904) | 未在这三处匹配 | 待逐重载核验 |
| `s2t` | [L551](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L551) | 工具桥接 | 待逐重载核验 |
| `startBrowser` | [L233](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L233) | 未在这三处匹配 | 待逐重载核验 |
| `startBrowserAwait` | [L241](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L241)、[L249](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L249) | 未在这三处匹配 | 待逐重载核验 |
| `strToBytes` | [L440](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L440)、[L444](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L444) | 工具桥接 | 待逐重载核验 |
| `t2s` | [L547](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L547) | 工具桥接 | 待逐重载核验 |
| `timeFormat` | [L523](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L523) | 工具桥接 | 待逐重载核验 |
| `timeFormatUTC` | [L512](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L512) | 工具桥接 | 待逐重载核验 |
| `toast` | [L938](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L938) | 未在这三处匹配 | 待逐重载核验 |
| `toNumChapter` | [L916](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L916) | 工具桥接 | 待逐重载核验 |
| `toURL` | [L927](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L927)、[L931](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L931) | 工具桥接 | 待逐重载核验 |
| `un7zFile` | [L628](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L628) | 未在这三处匹配 | 待逐重载核验 |
| `unArchiveFile` | [L646](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L646) | 未在这三处匹配 | 待逐重载核验 |
| `unrarFile` | [L637](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L637) | 未在这三处匹配 | 待逐重载核验 |
| `unzipFile` | [L619](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L619) | 未在这三处匹配 | 待逐重载核验 |
| `webView` | [L170](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L170) | 未在这三处匹配 | 待逐重载核验 |
| `webViewGetOverrideUrl` | [L207](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L207) | 未在这三处匹配 | 待逐重载核验 |
| `webViewGetSource` | [L188](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/help/JsExtensions.kt#L188) | 未在这三处匹配 | 待逐重载核验 |

### AnalyzeRule.kt

[固定版本源码](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt) · 17 个去重方法名

| 方法 | 原版声明位置 | iOS 显式同名入口 | 契约验收 |
| --- | --- | --- | --- |
| `ajax` | [L819](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L819) | 网络桥接 | 待逐重载核验 |
| `evalJS` | [L774](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L774) | 未在这三处匹配 | 待逐重载核验 |
| `get` | [L754](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L754) | 上下文桥接 / 网络桥接 | 待逐重载核验 |
| `getElement` | [L332](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L332) | 上下文桥接 | 待逐重载核验 |
| `getElements` | [L367](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L367) | 上下文桥接 | 待逐重载核验 |
| `getParamSize` | [L728](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L728) | 未在这三处匹配 | 待逐重载核验 |
| `getSource` | [L812](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L812) | 未在这三处匹配 | 待逐重载核验 |
| `getString` | [L250](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L250)、[L256](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L256)、[L263](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L263) | 上下文桥接 | 待逐重载核验 |
| `getStringList` | [L163](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L163)、[L170](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L170) | 上下文桥接 | 待逐重载核验 |
| `makeUpRule` | [L659](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L659) | 未在这三处匹配 | 待逐重载核验 |
| `put` | [L740](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L740) | 上下文桥接 | 待逐重载核验 |
| `refreshTocUrl` | [L867](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L867) | 未在这三处匹配 | 待逐重载核验 |
| `reGetBook` | [L845](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L845) | 未在这三处匹配 | 待逐重载核验 |
| `setBaseUrl` | [L98](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L98) | 未在这三处匹配 | 待逐重载核验 |
| `setContent` | [L84](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L84) | 未在这三处匹配 | 待逐重载核验 |
| `setRedirectUrl` | [L105](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L105) | 未在这三处匹配 | 待逐重载核验 |
| `splitSourceRule` | [L485](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt#L485) | 未在这三处匹配 | 待逐重载核验 |

### AnalyzeUrl.kt

[固定版本源码](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt) · 40 个去重方法名

| 方法 | 原版声明位置 | iOS 显式同名入口 | 契约验收 |
| --- | --- | --- | --- |
| `evalJS` | [L348](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L348) | 未在这三处匹配 | 待逐重载核验 |
| `get` | [L382](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L382) | 上下文桥接 / 网络桥接 | 待逐重载核验 |
| `getBody` | [L797](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L797) | 未在这三处匹配 | 待逐重载核验 |
| `getByteArray` | [L562](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L562) | 未在这三处匹配 | 待逐重载核验 |
| `getByteArrayAwait` | [L555](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L555) | 未在这三处匹配 | 待逐重载核验 |
| `getCharset` | [L733](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L733) | 未在这三处匹配 | 待逐重载核验 |
| `getGlideUrl` | [L651](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L651) | 未在这三处匹配 | 待逐重载核验 |
| `getHeaderMap` | [L780](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L780) | 未在这三处匹配 | 待逐重载核验 |
| `getInputStream` | [L578](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L578) | 未在这三处匹配 | 待逐重载核验 |
| `getInputStreamAwait` | [L571](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L571) | 未在这三处匹配 | 待逐重载核验 |
| `getJs` | [L815](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L815) | 未在这三处匹配 | 待逐重载核验 |
| `getMethod` | [L725](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L725) | 未在这三处匹配 | 待逐重载核验 |
| `getOrigin` | [L741](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L741) | 未在这三处匹配 | 待逐重载核验 |
| `getResponse` | [L533](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L533) | 未在这三处匹配 | 待逐重载核验 |
| `getResponseAwait` | [L489](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L489) | 未在这三处匹配 | 待逐重载核验 |
| `getRetry` | [L749](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L749) | 未在这三处匹配 | 待逐重载核验 |
| `getServerID` | [L823](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L823) | 未在这三处匹配 | 待逐重载核验 |
| `getSource` | [L664](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L664) | 未在这三处匹配 | 待逐重载核验 |
| `getStrResponse` | [L476](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L476) | 未在这三处匹配 | 待逐重载核验 |
| `getStrResponseAwait` | [L400](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L400) | 未在这三处匹配 | 待逐重载核验 |
| `getType` | [L757](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L757) | 未在这三处匹配 | 待逐重载核验 |
| `getUserAgent` | [L656](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L656) | 未在这三处匹配 | 待逐重载核验 |
| `getWebJs` | [L807](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L807) | 未在这三处匹配 | 待逐重载核验 |
| `getWebViewDelayTime` | [L831](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L831) | 未在这三处匹配 | 待逐重载核验 |
| `initUrl` | [L140](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L140) | 未在这三处匹配 | 待逐重载核验 |
| `isPost` | [L660](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L660) | 未在这三处匹配 | 待逐重载核验 |
| `put` | [L373](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L373) | 上下文桥接 | 待逐重载核验 |
| `setBody` | [L788](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L788) | 未在这三处匹配 | 待逐重载核验 |
| `setCharset` | [L729](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L729) | 未在这三处匹配 | 待逐重载核验 |
| `setHeaders` | [L772](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L772) | 未在这三处匹配 | 待逐重载核验 |
| `setJs` | [L811](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L811) | 未在这三处匹配 | 待逐重载核验 |
| `setMethod` | [L721](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L721) | 未在这三处匹配 | 待逐重载核验 |
| `setOrigin` | [L737](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L737) | 未在这三处匹配 | 待逐重载核验 |
| `setRetry` | [L745](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L745) | 未在这三处匹配 | 待逐重载核验 |
| `setServerID` | [L819](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L819) | 未在这三处匹配 | 待逐重载核验 |
| `setType` | [L753](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L753) | 未在这三处匹配 | 待逐重载核验 |
| `setWebJs` | [L803](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L803) | 未在这三处匹配 | 待逐重载核验 |
| `setWebViewDelayTime` | [L827](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L827) | 未在这三处匹配 | 待逐重载核验 |
| `upload` | [L587](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L587) | 未在这三处匹配 | 待逐重载核验 |
| `useWebView` | [L761](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L761)、[L768](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeUrl.kt#L768) | 未在这三处匹配 | 待逐重载核验 |

## 已有测试入口（不代表全部通过）

### [ScriptTests.swift](../Tests/JavaScriptBridgeTests/ScriptTests.swift)

- `testEvaluation`
- `testFreshScope`
- `testInterruptAndRecovery`
- `testNoPrivilegedGlobals`
- `testJavaBridge`
- `testZipTextCharset`
- `testLocalZIPBridge`
- `testChapterNumberContract`
- `testJavaURLContract`
- `testBundledCryptoJSKnownVectors`
- `testCryptoAvailableInLibraryAndFreshContext`
- `testDigestAndHmacBridge`
- `testErrorsAndPromise`
- `testUtilityVectors`
- `testSourceLimit`

### [ScriptIntegrationTests.swift](../Tests/ScriptIntegrationTests/ScriptIntegrationTests.swift)

- `testAjaxTestAllAuthorized`
- `testContextAndLibrary`
- `testSharedContextRebindsHostState`
- `testVariablesAndRollback`
- `testSourceVariableContractAndRollback`
- `testNestedSelectorsWithSyntheticData`
- `testOriginPolicyRejectsNondefaultPortsAndLocalNames`
- `testNetworkDefaultDisabled`
- `testAjaxConnectAndHeaders`
- `testBatchAndQuota`
- `testCrossOriginAndCredentialsDenied`
- `testGetOverload`
- `testPOSTAndCancellation`

## 契约样本的最小字段

每个用例必须固定上游提交、方法及重载、输入/上下文、权限、预期返回类型和值、预期错误、是否发生网络或持久化副作用、超时/取消行为和实际双端结果。禁止将源站真实凭证或私人书源上传仓库；使用合成夹具、用户本地运行及脱敏结果。

| 优先级 | 下一步 | 验收证据 |
| --- | --- | --- |
| P0 | 选择、嵌套规则、变量、JS 组合及返回对象 | Android / iOS 同输入同输出；错误与超时测试 |
| P0 | HTTP 请求与响应对象、动态参数、重定向、Cookie、登录 | 先逐源授权契约；默认拒绝非授权请求；本地合成传输覆盖 |
| P0 | 用户真实书源运行诊断 | 分类为可达、失效、需要授权、规则不兼容；不把离线统计视为成功 |
| P1 | 文件、压缩、字体、WebView、系统交互及其余方法 | 沙盒路径、资源限额、合法平台替代、异常与回滚 |

## 注意

- B10 本轮 CI 正在进行，最终结果尚未获得。
- 网络同源及脚本资源限制维持现状。HTTP、跨域、登录需要后续明确授权设计及安全回归，不能全局放开。
- 当前无法在真实 iPhone 或 Android 对照实例执行契约；需可运行的 Android 基准环境、iOS 构建与实际安装。开发侧承担实现与自动化测试，不要求用户交付秘密凭证。

第二十六批：对照 AnalyzeRule NativeObject 分支，接入简单自有字段、标量、字符串列表和空规则返回；对照 JsExtensions.base64DecodeToByteArray 接入 null/blank，新增合成契约测试。保留 JSONPath 显式输入扩展，复杂 NativeObject、HTML4 unescape、对象类型、全部重载及真实 Android 差分仍未等效。B10 47543098512 已通过；本批待验收。

第二十七批：新增机读入口清单 `CCSSNE-BRIDGE-CONTRACTS.json`（116 个所属类/方法组合、109 个去重方法名）；未逐重载核实者明确标记待核实。修正 encodeURI 的安全字符/连续字符段编码、UTF-16 字节序与 BOM、未知字符集返回空串；添加合成测试。网络桥接增加脱敏错误类别，不扩大授权。Android 实机差分及本批 CI 尚未完成。

第二十八批：JSON 为状态单一事实源；本 Markdown 的历史入口表不再用于更新验收状态。CI #94（41eeb16）通过，encodeURI 合成测试记录已更新。新增 UTF-16 BOM 与 UTF-8 replacement 桥接、参数数量校验、NativeObject 空 URL 回退、变量隔离测试及 CI 机读契约报告；Hutool nullable/malformed 行为、Android 差分、完整授权模型仍待完成。新测试尚未验证。
