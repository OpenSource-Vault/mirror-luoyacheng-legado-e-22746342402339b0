import SwiftUI
import UniformTypeIdentifiers
import VideoCore

struct TimedTextPanel:View{
    let time:Double
    @Binding var track:TimedText?
    let formats:[TimedTextFormat]
    @State private var picking=false
    @State private var message=""
    var body:some View{
        VStack(spacing:4){
            if let track{
                ForEach(Array(track.active(at:time).enumerated()),id:\.offset){_,line in Text(line).font(.callout).multilineTextAlignment(.center)}
            }
            HStack{
                Button("导入时间轴文本"){picking=true}
                if track != nil{Button("清除"){track=nil;message=""}}
            }.font(.caption)
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
        }.fileImporter(isPresented:$picking,allowedContentTypes:[.data]){result in
            do{
                let url=try result.get()
                guard let format=TimedTextFormat(rawValue:url.pathExtension.lowercased()),formats.contains(format) else{throw TimedTextError.invalid}
                let scoped=url.startAccessingSecurityScopedResource()
                defer{if scoped{url.stopAccessingSecurityScopedResource()}}
                let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
                let bytes=try handle.read(upToCount:256*1024+1) ?? Data()
                track=try TimedText(data:bytes,format:format);message="已导入 \(format.rawValue.uppercased())（本次会话）"
            }catch{message="导入失败：UTF-8 时间轴格式不支持或超过 256 KiB"}
        }
    }
}
