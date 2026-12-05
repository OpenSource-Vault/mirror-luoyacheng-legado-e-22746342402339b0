// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Five numeric fields, matching upstream CronSchedule.kt syntax and DOM/DOW
/// star semantics. Calendar iteration preserves repeated local minutes and
/// skips non-existent local times. Search horizon: eight years.
public struct ReaderCronSchedule:Sendable{
    private let minute:Set<Int>,hour:Set<Int>,day:Set<Int>,month:Set<Int>,weekday:Set<Int>
    private let dayStar:Bool,weekStar:Bool
    public init(_ expression:String)throws{
        let fields=expression.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        guard expression.utf8.count<=256,fields.count==5 else{throw SourceEditError.invalid}
        func parse(_ value:String,_ min:Int,_ max:Int,sunday:Bool=false)throws->Set<Int>{
            var result=Set<Int>()
            for item in value.split(separator:",",omittingEmptySubsequences:false){
                let pair=item.split(separator:"/",omittingEmptySubsequences:false)
                guard (1...2).contains(pair.count),!pair[0].isEmpty else{throw SourceEditError.invalid}
                func number(_ raw:Substring)throws->Int{
                    guard !raw.isEmpty,raw.utf8.allSatisfy({(48...57).contains($0)}),let n=Int(raw) else{throw SourceEditError.invalid}
                    return n
                }
                let step=pair.count==2 ? try number(pair[1]):1
                guard step>0,step<=100000 else{throw SourceEditError.invalid}
                let range=pair[0].split(separator:"-",omittingEmptySubsequences:false)
                let lo:Int,hi:Int
                if pair[0]=="*"{lo=min;hi=max}
                else if range.count==2{lo=try number(range[0]);hi=try number(range[1])}
                else if range.count==1{lo=try number(range[0]);hi=pair.count==2 ? max:lo}
                else{throw SourceEditError.invalid}
                guard lo>=min,hi<=max,lo<=hi else{throw SourceEditError.invalid}
                for n in stride(from:lo,through:hi,by:step){result.insert(sunday && n==7 ? 0:n)}
            }
            guard !result.isEmpty else{throw SourceEditError.invalid};return result
        }
        minute=try parse(fields[0],0,59);hour=try parse(fields[1],0,23)
        day=try parse(fields[2],1,31);month=try parse(fields[3],1,12)
        weekday=try parse(fields[4],0,7,sunday:true)
        dayStar=fields[2].hasPrefix("*");weekStar=fields[4].hasPrefix("*")
    }
    public func next(after date:Date,zone:TimeZone = .current)->Date?{
        guard date.timeIntervalSince1970.isFinite else{return nil}
        var cal=Calendar(identifier:.gregorian);cal.timeZone=zone
        let threshold=Date(timeIntervalSince1970:floor(date.timeIntervalSince1970/60)*60+60)
        var current=cal.startOfDay(for:threshold)
        for _ in 0..<(8*366){
            guard let end=cal.date(byAdding:.day,value:1,to:current),end>current else{return nil}
            let fields=cal.dateComponents([.month,.day,.weekday],from:current)
            if let m=fields.month,let d=fields.day,let w=fields.weekday,month.contains(m){
                let dm=day.contains(d),wm=weekday.contains(w-1)
                if dayStar || weekStar ? dm && wm:dm || wm{
                    var candidate=max(current,threshold)
                    while candidate<end{
                        let time=cal.dateComponents([.hour,.minute],from:candidate)
                        if let h=time.hour,let n=time.minute,hour.contains(h),minute.contains(n){return candidate}
                        candidate=candidate.addingTimeInterval(60)
                    }
                }
            }
            current=end
        }
        return nil
    }
}
