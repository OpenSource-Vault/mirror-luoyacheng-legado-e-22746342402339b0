# 外部实现参考

仅借鉴架构和测试思路，未直接复制其他项目源码。先检查许可与上游版本，不引入未经评估的依赖。

| 项目 | 参考范围 | 决策 |
|---|---|---|
| [LegadoTeam/legado](https://github.com/LegadoTeam/legado) | 固定 330e606c4d57e08adc056ff8ab7a4132c784da9a；Android 原版契约 | 功能语义基准 |
| [Aminark/legado-ios](https://github.com/Aminark/legado-ios) | GPL-3.0；47175e18a6ae1665452b72b73a4b63155b2cbda6；WebKitSourceExecutor、ContentWebViewTests | 参考独立非持久会话、限时、生命周期及正文测试；不移植挑战绕过 |
| [CHANG-JUI-LIN/Yuedu-reader](https://github.com/CHANG-JUI-LIN/Yuedu-reader) | MPL-2.0；已定位 BookSourceFetcher+ChapterCache、ModernParser | 仅列为后续差分候选，未读取或采用源码 |
| [FactorCitrus/Juyue](https://github.com/FactorCitrus/Juyue) | 搜索结果定位，连接器返回 404 | 未取得源码，不声明采用 |

用户组织全量仓库列表查询未获允许；不宣称已检索全部收藏。已定位的公共仓库可独立参考，不将用户私有书源传入外部仓库。
