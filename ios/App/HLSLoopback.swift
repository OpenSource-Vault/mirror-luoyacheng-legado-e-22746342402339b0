// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network
import NetworkCore
import VideoCore
import BookSearchCore

/// One temporary, tokenized, loopback-only media session. AVPlayer receives
/// no remote URLs, source cookies, credentials or script-controlled headers.
@MainActor final class HLSLoopback{
    private let token=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()+UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
    private let queue=DispatchQueue(label:"reader.hls.loopback")
    private let client:SourceHTTPClient
    private let origin:HTTPSOrigin
    private let authorization:SourceAuthorizationLease
    private let context:AuthorizedRequestContext
    private var authorizationWatch:Task<Void,Never>?
    private var authorizationLost:(@MainActor ()->Void)?
    private let headers:[String:String]
    private let playlist:HLSMediaPlaylist
    let digest:String
    var duration:Double{playlist.duration}
    private var listener:NWListener?
    private var connections:[UUID:NWConnection]=[:]
    private var jobs:[UUID:Task<Void,Never>]=[:]
    private var ready=false,failed=false,stopped=false
    private var receivedBytes=0,requests=0
    private static let port:NWEndpoint.Port=18766
    private var prefix:String{"/"+token+"/"}
    private init(client:SourceHTTPClient,origin:HTTPSOrigin,context:AuthorizedRequestContext,headers:[String:String],playlist:HLSMediaPlaylist,digest:String){
        self.client=client;self.origin=origin;self.context=context;self.authorization=context.lease;self.headers=headers;self.playlist=playlist;self.digest=digest
    }
    static func prepare(request:SourceRequest,origin:HTTPSOrigin,authorization:SourceAuthorizationLease,sourceID:String,issuer:SourceAuthorizationStore,variant:Int=0)async throws->HLSLoopback{
        guard authorization.allows(request,capability:.page),request.method == .get,request.body==nil,origin.allows(request.url),
              request.headers.keys.allSatisfy({["accept","accept-language","user-agent","referer"].contains($0.lowercased())}) else{throw SearchFailure.permission}
        let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:3,maxBytes:12*1024*1024,loginOrigin:origin)
        let context=try AuthorizedRequestContext(sourceID:sourceID,origin:origin,lease:authorization,issuer:issuer,capability:.page)
        let first=try await SourceRequestExecutor.execute(request,context:context,client:client,responseLimit:512*1024)
        guard authorization.allows(request,capability:.page),first.status==200,origin.allows(first.url) else{throw SearchFailure.permission}
        var identity=Data(first.url.absoluteString.utf8)+first.data
        let media:HLSMediaPlaylist
        switch try HLSPlaylist.parse(first.data,base:first.url,origin:origin){
        case .media(let value):media=value
        case .master(let variants):
            let url=try HLSPlaylist.variant(variants,choice:variant)
            let variantRequest=SourceRequest(url:url,headers:request.headers)
            let next=try await SourceRequestExecutor.execute(variantRequest,context:context,client:client,responseLimit:512*1024)
            guard authorization.allows(variantRequest,capability:.page),next.status==200,origin.allows(next.url),case .media(let value)=try HLSPlaylist.parse(next.data,base:next.url,origin:origin) else{throw SearchFailure.unsupported}
            identity.append(Data(next.url.absoluteString.utf8));identity.append(next.data);media=value
        }
        guard authorization.isActive(capability:.page) else{throw SearchFailure.permission}
        return HLSLoopback(client:client,origin:origin,context:context,headers:request.headers,playlist:media,digest:VideoPlan.digest(identity))
    }
    var hasActiveAuthorization:Bool{!stopped && authorization.isActive(capability:.page)}
    func start(onAuthorizationLost:@escaping @MainActor ()->Void = {})async throws->URL{
        guard authorization.isActive(capability:.page) else{throw SearchFailure.permission}
        guard listener==nil,!stopped else{throw SearchFailure.invalidResponse}
        let params=NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:Self.port)
        let instance=try NWListener(using:params)
        listener=instance;authorizationLost=onAuthorizationLost
        instance.stateUpdateHandler={[weak self] state in
            Task{@MainActor in
                guard let self,!self.stopped else{return}
                switch state{case .ready:self.ready=true;case .failed,.cancelled:self.failed=true;default:break}
            }
        }
        instance.newConnectionHandler={[weak self] connection in
            Task{@MainActor in
                guard let self,!self.stopped else{connection.cancel();return}
                guard self.authorization.isActive(capability:.page) else{connection.cancel();self.invalidateAuthorization();return}
                guard self.connections.count<4 else{connection.cancel();return}
                self.accept(connection)
            }
        }
        instance.start(queue:queue)
        authorizationWatch=Task{@MainActor [weak self] in
            while !Task.isCancelled{
                guard let active=self?.authorization.isActive(capability:.page) else{return}
                if !active{self?.invalidateAuthorization();return}
                do{try await Task.sleep(nanoseconds:250_000_000)}catch{return}
            }
        }
        do{
            for _ in 0..<50{
                try Task.checkCancellation()
                guard authorization.isActive(capability:.page) else{throw SearchFailure.permission}
                if failed{throw SearchFailure.invalidResponse}
                if ready,let url=URL(string:"http://127.0.0.1:18766"+prefix+"index.m3u8"){return url}
                try await Task.sleep(nanoseconds:50_000_000)
            }
            throw SearchFailure.invalidResponse
        }catch{if !authorization.isActive(capability:.page){invalidateAuthorization()}else{stop()};throw error}
    }
    private func invalidateAuthorization(){
        guard !stopped else{return}
        let callback=authorizationLost
        stop();callback?()
    }
    func stop(){
        authorizationLost=nil;stopped=true;authorizationWatch?.cancel();authorizationWatch=nil;listener?.cancel();listener=nil
        for task in jobs.values{task.cancel()};jobs.removeAll()
        for connection in connections.values{connection.cancel()};connections.removeAll()
    }
    private func accept(_ connection:NWConnection){
        let id=UUID();connections[id]=connection;connection.start(queue:queue)
        Task{@MainActor [weak self] in
            try? await Task.sleep(nanoseconds:35_000_000_000)
            self?.close(id)
        }
        receive(id,buffer:Data())
    }
    private func close(_ id:UUID){jobs.removeValue(forKey:id)?.cancel();connections.removeValue(forKey:id)?.cancel()}
    private func receive(_ id:UUID,buffer:Data){
        guard let connection=connections[id] else{return}
        connection.receive(minimumIncompleteLength:1,maximumLength:4096){[weak self] data,_,done,error in
            Task{@MainActor in
                guard let self,self.connections[id] != nil else{return}
                var bytes=buffer;bytes.append(data ?? Data())
                guard bytes.count<=8192 else{self.reply(id,status:"413 Payload Too Large");return}
                if bytes.range(of:Data("\r\n\r\n".utf8)) != nil{
                    self.jobs[id]=Task{@MainActor [weak self] in if let self{await self.respond(id,bytes:bytes)}}
                }else if done || error != nil{self.close(id)}
                else{self.receive(id,buffer:bytes)}
            }
        }
    }
    private func respond(_ id:UUID,bytes:Data)async{
        guard authorization.isActive(capability:.page) else{invalidateAuthorization();return}
        guard let split=bytes.range(of:Data("\r\n\r\n".utf8)),split.upperBound==bytes.count,
              let raw=String(data:bytes[..<split.lowerBound],encoding:.utf8) else{reply(id,status:"400 Bad Request");return}
        let lines=raw.components(separatedBy:"\r\n"),first=lines.first?.split(separator:" ") ?? []
        guard first.count==3,first[2]=="HTTP/1.1" || first[2]=="HTTP/1.0",
              first[0]=="GET" || first[0]=="HEAD" else{reply(id,status:"400 Bad Request");return}
        var fields:[String:String]=[:]
        for line in lines.dropFirst(){
            guard let colon=line.firstIndex(of:":") else{reply(id,status:"400 Bad Request");return}
            let key=line[..<colon].lowercased(),value=line[line.index(after:colon)...].trimmingCharacters(in:.whitespaces)
            guard fields.updateValue(value,forKey:key)==nil else{reply(id,status:"400 Bad Request");return}
        }
        guard fields["host"]=="127.0.0.1:18766",fields["origin"]==nil,fields["transfer-encoding"]==nil,
              fields["content-length"]==nil || fields["content-length"]=="0",
              first[1].hasPrefix(prefix) else{reply(id,status:"403 Forbidden");return}
        let path=String(first[1].dropFirst(prefix.count)),head=first[0]=="HEAD"
        if path=="index.m3u8"{reply(id,status:"200 OK",body:playlist.localManifest(),mime:"application/vnd.apple.mpegurl",head:head);return}
        guard path.hasPrefix("s"),path.hasSuffix(".ts"),let index=Int(path.dropFirst().dropLast(3)),
              playlist.segments.indices.contains(index),path=="s\(index).ts",
              requests<5000,receivedBytes<1024*1024*1024 else{reply(id,status:"404 Not Found");return}
        requests+=1
        do{
            let request=SourceRequest(url:playlist.segments[index].url,headers:headers)
            let lease=authorization
            let response=try await SourceRequestExecutor.execute(request,context:context,client:client,responseLimit:min(12*1024*1024,1024*1024*1024-receivedBytes))
            guard lease.allows(request,capability:.page),origin.allows(response.url),response.status==200 else{throw SearchFailure.permission}
            try HLSMediaPlaylist.validateSegment(response.data)
            guard response.data.count<=1024*1024*1024-receivedBytes else{throw SearchFailure.limit}
            receivedBytes+=response.data.count
            try Task.checkCancellation()
            if let range=fields["range"]{
                guard range.hasPrefix("bytes="),!range.contains(",") else{reply(id,status:"416 Range Not Satisfiable");return}
                let parts=range.dropFirst(6).split(separator:"-",omittingEmptySubsequences:false)
                guard parts.count==2,let start=Int(parts[0]),start>=0,start<response.data.count,
                      let end=parts[1].isEmpty ? response.data.count-1:Int(parts[1]),end>=start,end<response.data.count else{reply(id,status:"416 Range Not Satisfiable");return}
                reply(id,status:"206 Partial Content",body:response.data.subdata(in:start..<(end+1)),mime:"video/mp2t",head:head,extra:"Content-Range: bytes \(start)-\(end)/\(response.data.count)\r\n")
            }else{reply(id,status:"200 OK",body:response.data,mime:"video/mp2t",head:head)}
        }catch{if !authorization.isActive(capability:.page){invalidateAuthorization()}else{reply(id,status:"502 Bad Gateway")}}
    }
    private func reply(_ id:UUID,status:String,body:Data=Data(),mime:String="text/plain",head:Bool=false,extra:String=""){
        guard authorization.isActive(capability:.page) else{invalidateAuthorization();return}
        guard let connection=connections[id] else{return}
        let header="HTTP/1.1 \(status)\r\nContent-Type: \(mime)\r\nContent-Length: \(body.count)\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\nConnection: close\r\n"+extra+"\r\n"
        connection.send(content:Data(header.utf8)+(head ? Data():body),completion:.contentProcessed{[weak self] _ in Task{@MainActor in self?.close(id)}})
    }
}
