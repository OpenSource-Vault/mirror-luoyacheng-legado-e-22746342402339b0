// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Charts
import SigmaCore
import StorageCore

@MainActor struct ReadingStatisticsView:View {
    let repository:SourceRepository
    let openBook:(LibraryRecord)->Void
    @State private var history:[ReaderHistoryEntry]=[]
    @State private var activity:[ReaderActivityEntry]=[]
    @State private var books:[LibraryRecord]=[]
    @State private var range=7
    @State private var refreshedAt=Date()
    @State private var error:String?
    @AppStorage("reader.history.enabled") private var recording=true
    @AppStorage("reader.statistics.goalMinutes") private var goal=30
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.readerChrome) private var chrome
    private var days:[ReaderActivityDay]{ReaderActivityCalendar.days(activity,count:range,now:refreshedAt)}
    private var today:ReaderActivityDay?{days.last}
    private var recent:[ReaderHistoryEntry]{history.sorted{$0.lastRead>$1.lastRead}}
    private var readingTotal:Int{history.reduce(0){$0+max(0,$1.seconds)}}
    private var listeningTotal:Int{activity.filter{$0.kind == .listening}.reduce(0){$0+max(0,$1.seconds)}}

    var body:some View {
        ScrollView {
            VStack(spacing:18) {
                todayCard
                trendCard
                booksCard
                if let error {
                    HStack {Text(error);Spacer();Button("重试"){Task{await reload()}}}.foregroundStyle(.secondary)
                }
            }.padding(16)
        }.navigationTitle("阅读统计").readerThemedNavigation(root:true)
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                NavigationLink { statisticsSettings } label:{Image(systemName:"slider.horizontal.3")}.accessibilityLabel("统计设置")
            }
        }
        .task{await reload()}
        .refreshable{await reload()}
        .onChange(of:scenePhase){_,phase in if phase == .active{Task{await reload()}}}
    }

    private var todayCard:some View {
        VStack(spacing:22) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text("今日阅读").font(.headline)
                    Text(duration(today?.readingSeconds ?? 0)).font(.system(.largeTitle,design:.rounded,weight:.semibold)).monospacedDigit()
                    Text("目标 \(max(1,goal)) 分钟").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                ZStack {
                    Circle().stroke(chrome.accent.opacity(0.12),lineWidth:10)
                    Circle().trim(from:0,to:min(1,Double(today?.readingSeconds ?? 0)/Double(max(1,goal)*60)))
                        .stroke(chrome.accent,style:StrokeStyle(lineWidth:10,lineCap:.round)).rotationEffect(.degrees(-90))
                    Image(systemName:"book.fill").font(.title2).foregroundStyle(chrome.accent)
                }.frame(width:88,height:88).accessibilityLabel("今日目标完成 \(min(100,(today?.readingSeconds ?? 0)*100/(max(1,goal)*60)))%")
            }
            HStack(spacing:8) {
                metric("今日听书",value:duration(today?.listeningSeconds ?? 0),symbol:"headphones")
                Divider()
                metric("连续阅读",value:"\(ReaderActivityCalendar.streak(activity,now:refreshedAt)) 天",symbol:"flame")
                Divider()
                metric("阅读书籍",value:"\(Set(history.map(\.id)+activity.map(\.bookID)).count) 本",symbol:"books.vertical")
            }.frame(height:62)
        }.padding(20).readerGlass(radius:24)
    }

    private func metric(_ title:String,value:String,symbol:String)->some View {
        VStack(spacing:4) {
            Label(value,systemImage:symbol).font(.subheadline.weight(.medium)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity)
    }

    private var trendCard:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack{Text("阅读趋势").font(.headline);Spacer();Text(duration(days.reduce(0){$0+$1.totalSeconds})).font(.subheadline).monospacedDigit()}
            Picker("统计范围",selection:$range){Text("7 天").tag(7);Text("30 天").tag(30);Text("90 天").tag(90)}.pickerStyle(.segmented)
            if activity.isEmpty {
                ContentUnavailableView("从这次阅读开始",systemImage:"chart.bar",description:Text("开始阅读后，这里会显示每天的阅读与听书时间。"))
                    .frame(minHeight:170)
            } else {
                Chart(days) { day in
                    BarMark(x:.value("日期",day.date,unit:.day),y:.value("分钟",Double(day.readingSeconds)/60))
                        .foregroundStyle(by:.value("方式","阅读"))
                    BarMark(x:.value("日期",day.date,unit:.day),y:.value("分钟",Double(day.listeningSeconds)/60))
                        .foregroundStyle(by:.value("方式","听书"))
                }.chartForegroundStyleScale(["阅读":chrome.accent,"听书":Color.orange])
                    .chartXAxis{AxisMarks(values:.automatic(desiredCount:range==7 ? 7:5)){_ in AxisValueLabel(format:.dateTime.month(.defaultDigits).day())}}
                    .chartYAxisLabel("分钟").frame(height:190)
                    .accessibilityLabel("最近 \(range) 天，阅读 \(duration(days.reduce(0){$0+$1.readingSeconds}))，听书 \(duration(days.reduce(0){$0+$1.listeningSeconds}))")
            }
            HStack {
                metric("累计阅读",value:duration(readingTotal),symbol:"book")
                metric("累计听书",value:duration(listeningTotal),symbol:"headphones")
            }
        }.padding(20).readerGlass(radius:24)
    }

    private var booksCard:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("最近在读").font(.headline)
                Spacer()
                NavigationLink("全部记录") { OriginalLibraryRecordsView(repository:repository,bookmarks:false,openBook:openBook) }
                    .font(.subheadline)
            }
            if recent.isEmpty {Text("读过的书会显示在这里").foregroundStyle(.secondary).padding(.vertical,12)}
            ForEach(Array(recent.prefix(8))) { entry in
                NavigationLink {
                    bookStatistics(entry)
                } label:{
                    HStack(spacing:12) {
                        Image(systemName:"book.closed.fill").font(.title2).foregroundStyle(chrome.accent)
                            .frame(width:44,height:58).background(chrome.accent.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                        VStack(alignment:.leading,spacing:5) {
                            Text(entry.title.isEmpty ? "未命名":entry.title).font(.headline).foregroundStyle(.primary)
                            Text(entry.chapter.isEmpty ? entry.author:entry.chapter).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(duration(entry.seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if entry.id != recent.prefix(8).last?.id{Divider()}
            }
        }.padding(20).readerGlass(radius:24)
    }

    private func bookStatistics(_ entry:ReaderHistoryEntry)->some View {
        let measured=activity.filter{$0.bookID==entry.id}
        return List {
            Section {
                Text(entry.title).font(.title2.weight(.semibold))
                if !entry.author.isEmpty{LabeledContent("作者",value:entry.author)}
                LabeledContent("累计阅读",value:duration(entry.seconds))
                LabeledContent("累计听书",value:duration(measured.filter{$0.kind == .listening}.reduce(0){$0+$1.seconds}))
                LabeledContent("最近章节",value:entry.chapter)
                LabeledContent("最近阅读",value:entry.lastRead.formatted(date:.abbreviated,time:.shortened))
                if let book=books.first(where:{$0.id==entry.id}) {
                    Button("继续阅读",systemImage:"book"){openBook(book)}
                }
            }
            Section("最近 30 天") {
                ForEach(ReaderActivityCalendar.days(measured,count:30,now:refreshedAt).reversed().filter{$0.totalSeconds>0}) { day in
                    LabeledContent(day.date.formatted(date:.abbreviated,time:.omitted),value:duration(day.totalSeconds))
                }
            }
        }.navigationTitle("单书统计").readerThemedNavigation()
    }

    private var statisticsSettings:some View {
        Form {
            Section {
                Toggle("记录阅读与听书时间",isOn:$recording)
                Stepper("每日目标：\(max(1,goal)) 分钟",value:$goal,in:5...240,step:5)
            }
            Section {
                DisclosureGroup("统计说明") {
                    Text("阅读只统计正文在前台显示的时间。听书按实际播放时间单独记录，暂停后不计时。旧版累计时长继续保留；按日趋势从此版本开始记录，不推算旧记录的日期。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("统计设置").readerThemedNavigation()
    }
    private func duration(_ seconds:Int)->String {
        if seconds<60{return "\(max(0,seconds)) 秒"}
        if seconds<3600{return "\(seconds/60) 分钟"}
        return "\(seconds/3600) 小时 \(seconds%3600/60) 分"
    }
    private func reload()async {
        do {
            history=try await repository.readingHistory()
            activity=try await repository.readingActivity()
            books=try await repository.libraryBooks()
            refreshedAt=Date();error=nil
        } catch { self.error="统计暂时无法读取" }
    }
}
