// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum ReaderActivityKind:String,Codable,CaseIterable,Sendable {
    case reading, listening
}

/// A measured daily total. Legacy all-time history is deliberately not assigned
/// to a date: doing so would invent a reading trend when upgrading the app.
public struct ReaderActivityEntry:Codable,Equatable,Sendable,Identifiable {
    public let bookID:String
    public let title:String
    public let author:String
    public let day:String
    public let kind:ReaderActivityKind
    public let seconds:Int
    public let lastRead:Date
    public var id:String { day + ":" + kind.rawValue + ":" + bookID }
    public init(bookID:String,title:String,author:String,day:String,kind:ReaderActivityKind,seconds:Int,lastRead:Date) {
        self.bookID=bookID;self.title=title;self.author=author;self.day=day
        self.kind=kind;self.seconds=seconds;self.lastRead=lastRead
    }
}

public struct ReaderActivityDay:Equatable,Sendable,Identifiable {
    public let date:Date
    public let id:String
    public let readingSeconds:Int
    public let listeningSeconds:Int
    public var totalSeconds:Int { readingSeconds + listeningSeconds }
}

/// Counts only explicitly started intervals. Repeated stop notifications and
/// late ticks cannot restart the clock or count a paused interval.
public struct ReaderActivityClock: Sendable {
    private var measuredAt: TimeInterval?
    private var fraction: TimeInterval = 0
    public init() {}

    public mutating func start(at now: TimeInterval) {
        guard measuredAt == nil, now.isFinite else { return }
        measuredAt = now
    }

    public mutating func measure(at now: TimeInterval, stopping: Bool = false) -> Int {
        guard let previous=measuredAt else { return 0 }
        if stopping { measuredAt=nil }
        guard now.isFinite, now >= previous else { return 0 }
        if !stopping { measuredAt=now }
        let elapsed=fraction+now-previous
        guard elapsed < Double(Int.max) else { return 0 }
        let whole=Int(elapsed)
        fraction=elapsed-Double(whole)
        return whole
    }
}

public enum ReaderActivityCalendar {
    /// The writer may run after midnight. Retain the observed end time and
    /// give each bounded write its own interval, oldest first.
    public static func pulses(seconds:Int,endingAt end:Date)->[(seconds:Int,end:Date)]{
        guard (1...86400).contains(seconds),end.timeIntervalSince1970.isFinite else{return []}
        return stride(from:0,to:seconds,by:60).map{start in
            let count=min(60,seconds-start)
            return (count,end.addingTimeInterval(Double(start+count-seconds)))
        }
    }

    public static func dayKey(_ date:Date,calendar:Calendar = .current)->String {
        var gregorian=Calendar(identifier:.gregorian)
        gregorian.timeZone=calendar.timeZone
        let value=gregorian.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",value.year ?? 0,value.month ?? 0,value.day ?? 0)
    }

    /// Recording pulses are bounded to 60 seconds. Sampling the middle of each
    /// measured second splits a pulse crossing local midnight without counting
    /// the same second on both dates (also works across DST changes).
    public static func split(seconds:Int,endingAt date:Date,calendar:Calendar = .current)->[String:Int] {
        guard (1...60).contains(seconds),date.timeIntervalSince1970.isFinite else{return [:]}
        var result:[String:Int]=[:]
        for offset in 0..<seconds {
            let sample=date.addingTimeInterval(Double(offset-seconds)+0.5)
            result[dayKey(sample,calendar:calendar),default:0] += 1
        }
        return result
    }

    public static func days(_ entries:[ReaderActivityEntry],count:Int,now:Date=Date(),calendar:Calendar = .current)->[ReaderActivityDay] {
        let grouped=Dictionary(grouping:entries,by:\.day)
        let today=calendar.startOfDay(for:now)
        return (0..<min(366,max(0,count))).reversed().compactMap { offset in
            guard let date=calendar.date(byAdding:.day,value:-offset,to:today) else{return nil}
            let key=dayKey(date,calendar:calendar),items=grouped[key] ?? []
            return ReaderActivityDay(date:date,id:key,
                readingSeconds:items.filter{$0.kind == .reading}.reduce(0){$0+max(0,$1.seconds)},
                listeningSeconds:items.filter{$0.kind == .listening}.reduce(0){$0+max(0,$1.seconds)})
        }
    }

    public static func streak(_ entries:[ReaderActivityEntry],now:Date=Date(),calendar:Calendar = .current)->Int {
        let active=Set(entries.filter{$0.seconds>0}.map(\.day))
        var cursor=calendar.startOfDay(for:now)
        if !active.contains(dayKey(cursor,calendar:calendar)) {
            guard let yesterday=calendar.date(byAdding:.day,value:-1,to:cursor) else{return 0}
            cursor=yesterday
        }
        var result=0
        while active.contains(dayKey(cursor,calendar:calendar)) {
            result += 1
            guard let previous=calendar.date(byAdding:.day,value:-1,to:cursor) else{break}
            cursor=previous
        }
        return result
    }
}
