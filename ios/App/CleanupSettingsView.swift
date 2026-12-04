import SwiftUI
import ContentCore

struct CleanupSettingsView:View {
    @Binding var preferences:CleanupPreferences
    @Environment(\.dismiss) private var dismiss
    @State private var draft=CleanupPreferences()
    @State private var raw=""
    @State private var error=""
    var body:some View{
        NavigationStack{
            Form{
                Section("简繁转换"){
                    Picker("文字转换",selection:$draft.conversion){
                        Text("原文").tag(ChineseConversion.original)
                        Text("简体").tag(ChineseConversion.simplified)
                        Text("繁体").tag(ChineseConversion.traditional)
                    }
                }
                Section("纯文本替换（按列表顺序）"){
                    ForEach($draft.rules){$rule in
                        DisclosureGroup(rule.name.isEmpty ? "未命名":rule.name){
                            TextField("名称",text:$rule.name)
                            TextField("查找文字",text:$rule.pattern)
                            TextField("替换为（留空删除）",text:$rule.replacement)
                            TextField("限定书名或来源（留空全局）",text:$rule.scope)
                            Toggle("启用",isOn:$rule.enabled)
                            Toggle("作用于标题",isOn:$rule.title)
                            Toggle("作用于正文",isOn:$rule.body)
                        }
                    }.onDelete{draft.rules.remove(atOffsets:$0)}.onMove{draft.rules.move(fromOffsets:$0,toOffset:$1)}
                    Button("新增规则"){draft.rules.append(LiteralReplacement(name:"新规则",pattern:""))}.disabled(draft.rules.count>=64)
                }
                Section("导入原版非正则规则"){
                    TextEditor(text:$raw).frame(minHeight:80)
                    Button("解析并追加"){
                        do{
                            let items=try CleanupPreferences.importLiteral(raw)
                            guard draft.rules.count+items.count<=64 else{throw CleanupError.limit}
                            draft.rules+=items;raw="";error=""
                        }catch{self.error="导入失败：仅支持明确 isRegex=false、无原版 scope/excludeScope 的规则"}
                    }.disabled(raw.isEmpty)
                }
                Section{Text("仅改变显示正文，原始章节缓存不变。替换改变字符位置时，将从章首恢复。暂不执行任意正则。").font(.caption)
                    if !error.isEmpty{Text(error).foregroundStyle(.red)}
                }
            }.navigationTitle("正文净化").toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.primaryAction){EditButton()}
                ToolbarItem(placement:.confirmationAction){Button("应用"){
                    guard draft.rules.allSatisfy(\.valid),let data=try? JSONEncoder().encode(draft),data.count<=256*1024 else{error="规则不完整或超出限制";return}
                    preferences=draft;dismiss()
                }}
            }.task{draft=preferences}
        }
    }
}
