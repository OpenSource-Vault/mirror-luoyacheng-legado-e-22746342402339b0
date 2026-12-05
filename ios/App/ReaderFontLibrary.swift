// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import UIKit
import CoreText
import CryptoKit

/// App-private, user-selected font files only. No network or global installation.
@MainActor final class ReaderFontLibrary{
    static let shared=ReaderFontLibrary()
    private let folder=URL.applicationSupportDirectory.appendingPathComponent("Reader/Fonts-v1",isDirectory:true)
    private var registered:[String:URL]=[:]
    private let maxFile=12*1024*1024
    private let maxTotal=48*1024*1024
    enum FontError:Error{case invalid,limit,duplicate,registration}
    var names:[String]{registered.keys.sorted()}
    private func files()throws->[URL]{
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        return try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey],options:[.skipsHiddenFiles]).filter{
            let name=$0.deletingPathExtension().lastPathComponent
            guard ["ttf","otf"].contains($0.pathExtension),name.utf8.count==64,
                  name.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),
                  let props=try? $0.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  props.isRegularFile==true,props.isSymbolicLink != true,(props.fileSize ?? 0)>0,(props.fileSize ?? 0)<=maxFile else{return false}
            return true
        }.sorted{$0.lastPathComponent<$1.lastPathComponent}
    }
    private func bytes(_ url:URL)throws->Data{
        let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
        let data=try handle.read(upToCount:maxFile+1) ?? Data()
        guard data.count>=12,data.count<=maxFile else{throw FontError.limit}
        let header=Array(data.prefix(4))
        guard header==[0,1,0,0] || header==Array("OTTO".utf8) else{throw FontError.invalid}
        return data
    }
    private func name(_ data:Data)throws->String{
        guard let provider=CGDataProvider(data:data as CFData),let font=CGFont(provider),let raw=font.postScriptName else{throw FontError.invalid}
        let name=raw as String
        guard !name.isEmpty,name.utf8.count<=128,!name.contains("\0") else{throw FontError.invalid}
        return name
    }
    private func hash(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    private func register(_ url:URL,name:String)throws{
        if registered[name]==url{return}
        guard registered[name]==nil,UIFont(name:name,size:16)==nil else{throw FontError.duplicate}
        var error:Unmanaged<CFError>?
        guard CTFontManagerRegisterFontsForURL(url as CFURL,.process,&error) else{
            _=error?.takeRetainedValue();throw FontError.registration
        }
        registered[name]=url
    }
    func restore(){
        var total=0
        for url in (try? files())?.prefix(16) ?? []{
            do{
                let data=try bytes(url)
                guard hash(data)==url.deletingPathExtension().lastPathComponent,data.count<=maxTotal-total else{continue}
                total+=data.count
                try register(url,name:name(data))
            }catch{continue}
        }
    }
    func importFile(_ url:URL)throws->String{
        let ext=url.pathExtension.lowercased()
        guard ["ttf","otf"].contains(ext) else{throw FontError.invalid}
        let scoped=url.startAccessingSecurityScopedResource();defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let data=try bytes(url),name=try name(data)
        let stored=try files(),target=folder.appendingPathComponent(hash(data)+"."+ext)
        if registered[name]==target{return name}
        let used=try stored.reduce(0){sum,file in sum+(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)}
        guard stored.count<16,data.count<=maxTotal-used else{throw FontError.limit}
        guard !FileManager.default.fileExists(atPath:target.path),UIFont(name:name,size:16)==nil else{throw FontError.duplicate}
        try data.write(to:target,options:[.atomic,.completeFileProtection])
        do{try register(target,name:name);return name}
        catch{try? FileManager.default.removeItem(at:target);throw error}
    }
    func remove(_ name:String)throws{
        guard let url=registered[name] else{throw FontError.invalid}
        var error:Unmanaged<CFError>?
        guard CTFontManagerUnregisterFontsForURL(url as CFURL,.process,&error) else{
            _=error?.takeRetainedValue();throw FontError.registration
        }
        do{try FileManager.default.removeItem(at:url);registered.removeValue(forKey:name)}
        catch{registered.removeValue(forKey:name);try? register(url,name:name);throw error}
    }
}
