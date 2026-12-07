// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NetworkCore
import StorageCore

public enum WebDAVError:Error,LocalizedError{
    case invalid,refused(Int),mismatch
    public var errorDescription:String?{
        switch self{case .invalid:return "需要有效 HTTPS 备份文件地址及凭据";case .refused(let status):return "服务器拒绝请求（HTTP \(status)）";case .mismatch:return "上传后下载校验不一致"}
    }
}
public struct WebDAVEndpoint:Sendable{
    public let url:URL
    private let authorization:String?
    public init(address:String,username:String="",password:String="",allowBookExport:Bool=false)throws{
        guard address.utf8.count<=8192,let url=URL(string:address),HTTPSOrigin(url) != nil,
              (allowBookExport ? ["txt","epub","jpg"]:["readerbackup","readerprogress"]).contains(url.pathExtension.lowercased()),url.query==nil,url.fragment==nil,
              !username.contains(":"),username.utf8.count<=1024,password.utf8.count<=4096,
              !username.contains("\r"),!username.contains("\n"),!password.contains("\r"),!password.contains("\n"),
              !username.isEmpty || password.isEmpty else{throw WebDAVError.invalid}
        self.url=url
        authorization=username.isEmpty ? nil:"Basic "+Data((username+":"+password).utf8).base64EncodedString()
    }
    public func request(method:String,data:Data?=nil)throws->URLRequest{
        guard ["HEAD","GET","PUT"].contains(method),(method == "PUT") == (data != nil), (data?.count ?? 0)<=EncryptedBackup.maxBytes else{throw WebDAVError.invalid}
        var request=URLRequest(url:url)
        request.httpMethod=method;request.httpBody=data
        request.setValue(authorization,forHTTPHeaderField:"Authorization")
        if method=="PUT"{
            request.setValue("*",forHTTPHeaderField:"If-None-Match")
            request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        }
        return request
    }
}
private final class DAVDelegate:NSObject,URLSessionTaskDelegate,@unchecked Sendable{
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
public actor WebDAVClient{
    private let session:URLSession
    public init(){
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.urlCache=nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=60;config.timeoutIntervalForResource=300
        session=URLSession(configuration:config,delegate:DAVDelegate(),delegateQueue:nil)
    }
    deinit{session.invalidateAndCancel()}
    private func send(_ request:URLRequest,limit:Int)async throws->(Int,Data){
        #if canImport(Darwin)
        let (bytes,response)=try await session.bytes(for:request)
        guard response.expectedContentLength<=Int64(limit) || request.httpMethod=="HEAD" else{bytes.task.cancel();throw BackupError.limit}
        var data=Data()
        do{for try await byte in bytes{try Task.checkCancellation();guard data.count<limit else{throw BackupError.limit};data.append(byte)}}catch{bytes.task.cancel();throw error}
        #else
        let (data,response)=try await session.data(for:request)
        #endif
        guard let http=response as? HTTPURLResponse,http.url==request.url,data.count<=limit else{throw WebDAVError.invalid}
        return (http.statusCode,data)
    }
    public func list(_ directory:WebDAVDirectory)async throws->[WebDAVBackupEntry]{
        let (status,data)=try await send(directory.request(),limit:1024*1024)
        guard status==207 else{throw WebDAVError.refused(status)}
        return try directory.parse(data)
    }
    public func probe(_ endpoint:WebDAVEndpoint)async throws->Bool{
        let (status,_)=try await send(endpoint.request(method:"HEAD"),limit:4096)
        if status==404{return false}
        guard (200..<300).contains(status) else{throw WebDAVError.refused(status)}
        return true
    }
    public func download(_ endpoint:WebDAVEndpoint)async throws->Data{
        guard endpoint.url.pathExtension.lowercased()=="readerbackup" else{throw WebDAVError.invalid}
        let (status,data)=try await send(endpoint.request(method:"GET"),limit:EncryptedBackup.maxBytes)
        guard status==200 else{throw WebDAVError.refused(status)}
        try EncryptedBackup.validateTransport(data)
        return data
    }
    public func downloadProgress(_ endpoint:WebDAVEndpoint)async throws->BookProgressTransfer{
        guard endpoint.url.pathExtension.lowercased()=="readerprogress" else{throw WebDAVError.invalid}
        let (status,data)=try await send(endpoint.request(method:"GET"),limit:BookProgressTransfer.maxBytes)
        guard status==200 else{throw WebDAVError.refused(status)}
        return try BookProgressTransfer.decode(data)
    }
    public func uploadProgress(_ value:BookProgressTransfer,to endpoint:WebDAVEndpoint)async throws{
        guard endpoint.url.pathExtension.lowercased()=="readerprogress" else{throw WebDAVError.invalid}
        let data=try value.data()
        guard !(try await probe(endpoint)) else{throw WebDAVError.refused(412)}
        let (status,_)=try await send(endpoint.request(method:"PUT",data:data),limit:65536)
        guard [200,201,204].contains(status) else{throw WebDAVError.refused(status)}
        let result=try await downloadProgress(endpoint)
        guard result==value else{throw WebDAVError.mismatch}
    }
    /// Separate explicit book-export path. Never treats a book as a database backup.
    public func uploadBookExport(_ data:Data,to endpoint:WebDAVEndpoint)async throws{
        guard ["txt","epub","jpg"].contains(endpoint.url.pathExtension.lowercased()),!data.isEmpty,data.count<=EncryptedBackup.maxBytes else{throw WebDAVError.invalid}
        guard !(try await probe(endpoint)) else{throw WebDAVError.refused(412)}
        let (status,_)=try await send(endpoint.request(method:"PUT",data:data),limit:65536)
        guard [200,201,204].contains(status) else{throw WebDAVError.refused(status)}
        let (returnedStatus,returned)=try await send(endpoint.request(method:"GET"),limit:EncryptedBackup.maxBytes)
        guard returnedStatus==200,BackupFormat.digest(returned)==BackupFormat.digest(data) else{throw WebDAVError.mismatch}
    }
    public func uploadNew(_ data:Data,to endpoint:WebDAVEndpoint)async throws{
        guard endpoint.url.pathExtension.lowercased()=="readerbackup" else{throw WebDAVError.invalid}
        try EncryptedBackup.validateTransport(data)
        let exists=try await probe(endpoint)
        guard !exists else{throw WebDAVError.refused(412)}
        let (status,_)=try await send(endpoint.request(method:"PUT",data:data),limit:65536)
        guard [200,201,204].contains(status) else{throw WebDAVError.refused(status)}
        let returned=try await download(endpoint)
        guard BackupFormat.digest(data)==BackupFormat.digest(returned) else{throw WebDAVError.mismatch}
    }
}
