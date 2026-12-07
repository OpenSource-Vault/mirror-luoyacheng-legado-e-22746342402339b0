// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import StorageCore

@MainActor struct SourceFieldEditor:View{
    let kind:SourceKind
    let original:SourceDocument?
    let repository:SourceRepository
    let onSave:([SourceDocument])->Void
    @Environment(\.dismiss) private var dismiss
    @State private var fields:[String:JSONValue]
    @State private var target:FieldTarget?
    @State private var newKey=""
    @State private var busy=false
    @State private var error:String?
    private struct FieldTarget:Identifiable{
        let group:String?
        let key:String
        let value:JSONValue?
        var id:String{(group ?? "")+"/"+key}
    }
    init(kind:SourceKind,original:SourceDocument?,repository:SourceRepository,onSave:@escaping ([SourceDocument])->Void){
        self.kind=kind;self.original=original;self.repository=repository;self.onSave=onSave
        let urlKey=kind == .book ? "bookSourceUrl":"sourceUrl",nameKey=kind == .book ? "bookSourceName":"sourceName"
        _fields=State(initialValue:original?.fields ?? [urlKey:.string(""),nameKey:.string(""),"enabled":.bool(false)])
    }
    private var identity:String{kind == .book ? "bookSourceUrl":"sourceUrl"}
    private var common:[String]{kind == .book ? ["bookSourceName","bookSourceUrl","bookSourceGroup","bookSourceType","enabled","enabledExplore","customOrder","searchUrl","exploreUrl","header","loginUrl","loginUi","loginCheckJs","concurrentRate","jsLib","mainJs","bookSourceComment"] : ["sourceName","sourceUrl","sourceIcon","sourceGroup","sourceComment","enabled","variableComment","jsLib","enabledCookieJar","concurrentRate","header","loginUrl","loginUi","loginCheckJs","coverDecodeJs","sortUrl","singleUrl","articleStyle","ruleArticles","ruleNextPage","ruleTitle","rulePubDate","ruleDescription","ruleImage","ruleLink","ruleContent","contentWhitelist","contentBlacklist","shouldOverrideUrlLoading","style","enableJs","loadWithBaseUrl","injectJs","lastUpdateTime","customOrder"]}
    private var ruleGroups:[String:[String]]{kind == .book ? [
        "ruleSearch":["bookList","name","author","bookUrl","coverUrl","intro","kind","lastChapter","wordCount"],
        "ruleExplore":["bookList","name","author","bookUrl","coverUrl","intro","kind","lastChapter","wordCount"],
        "ruleBookInfo":["init","name","author","intro","kind","lastChapter","coverUrl","tocUrl","wordCount"],
        "ruleToc":["chapterList","chapterName","chapterUrl","isVolume","isVip","isPay","nextTocUrl","preUpdateJs","formatJs"],
        "ruleContent":["content","title","subContent","nextContentUrl","replaceRegex","webJs","imageDecode","contentBatch","maxBatchSize"],
        "ruleReview":["reviewUrl","reviewSummaryUrl","reviewDetailUrl","reviewDetailNextPageUrl","postReviewUrl","deleteUrl"]
    ]:[:]}
    var body:some View{
        NavigationStack{
            Form{
                Section("基本信息与执行配置"){
                    ForEach(common,id:\.self){key in row(group:nil,key:key,value:fields[key])}
                }
                ForEach(ruleGroups.keys.sorted(),id:\.self){group in
                    if let existing=fields[group],case .object=existing{
                        ruleSection(group)
                    }else if fields[group]==nil{
                        ruleSection(group)
                    }else{
                        Section(group){row(group:nil,key:group,value:fields[group])}
                    }
                }
                Section("其他原始字段"){
                    ForEach(fields.keys.filter{!common.contains($0) && ruleGroups[$0]==nil}.sorted(),id:\.self){key in row(group:nil,key:key,value:fields[key])}
                    TextField("新增字段名",text:$newKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("添加字段"){
                        let key=newKey.trimmingCharacters(in:.whitespacesAndNewlines)
                        guard !key.isEmpty,key.utf8.count<=256,!key.contains("\0"),fields[key]==nil else{error="字段名无效或已存在";return}
                        target=FieldTarget(group:nil,key:key,value:nil);newKey=""
                    }
                }
                Text("只编辑数据，不执行规则。未修改字段保持原值；复杂对象可按 JSON 编辑。").font(.caption)
            }.disabled(busy).navigationTitle(original == nil ? "新建来源":"书源字段编辑").readerThemedNavigation()
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
                    ToolbarItem(placement:.confirmationAction){Button("保存"){save()}.disabled(busy)}
                }
                .sheet(item:$target){item in
                    SourceFieldValueView(key:item.key,value:item.value){value in
                        if let group=item.group{
                            var object:[String:JSONValue]=[:]
                            if case .object(let old)=fields[group]{object=old}
                            object[item.key]=value
                            fields[group] = .object(object)
                        }else{fields[item.key]=value}
                    }
                }
                .alert("书源编辑",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(busy)
    }
    private func ruleSection(_ group:String)->some View{
        let object:[String:JSONValue]
        if case .object(let old)=fields[group]{object=old}else{object=[:]}
        let keys=(ruleGroups[group] ?? [])+object.keys.filter{!(ruleGroups[group] ?? []).contains($0)}.sorted()
        return Section(group){
            ForEach(keys,id:\.self){key in row(group:group,key:key,value:object[key])}
        }
    }
    private func row(group:String?,key:String,value:JSONValue?)->some View{
        Button{target=FieldTarget(group:group,key:key,value:value)}label:{
            HStack{
                Text(key).font(.subheadline)
                Spacer()
                Text(value?.string.map{String($0.prefix(80))} ?? (value==nil ? "未设置":"JSON 值")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.disabled(original != nil && group==nil && key==identity)
    }
    private func save(){
        let document=SourceDocument(kind:kind,fields:fields)
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{
                let checked=try SourceDocument.parseSingle(document.editableJSON(),kind:kind,expectedID:original?.id)
                onSave(try await repository.save(checked,expected:original));dismiss()
            }catch{self.error=error.localizedDescription}
        }
    }
}
@MainActor private struct SourceFieldValueView:View{
    let key:String
    let value:JSONValue?
    let onSave:(JSONValue?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var raw=""
    @State private var jsonMode=false
    @State private var error=false
    var body:some View{
        NavigationStack{
            Form{
                Toggle("按 JSON 值编辑",isOn:$jsonMode)
                TextEditor(text:$raw).font(.system(.body,design:.monospaced)).frame(minHeight:200).autocorrectionDisabled().textInputAutocapitalization(.never)
                Button("移除此字段",role:.destructive){onSave(nil);dismiss()}
            }.navigationTitle(key).readerThemedNavigation()
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button("应用"){
                        guard raw.utf8.count<=512*1024 else{error=true;return}
                        if jsonMode{
                            guard let parsed=try? JSONDecoder().decode(JSONValue.self,from:Data(raw.utf8)) else{error=true;return}
                            onSave(parsed)
                        }else{onSave(.string(raw))}
                        dismiss()
                    }}
                }
                .task{
                    if let value{
                        if case .string(let text)=value{raw=text}
                        else{jsonMode=true;let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];raw=(try? encoder.encode(value)).map{String(decoding:$0,as:UTF8.self)} ?? ""}
                    }
                }
                .alert("无效 JSON 或字段过大",isPresented:$error){Button("确定",role:.cancel){}}
        }
    }
}
