// SPDX-License-Identifier: GPL-3.0-only
#if DEBUG && targetEnvironment(simulator)
import Foundation
import ZIPFoundation

/// Real ZIP and manifest, processed by the same importer as a Files selection.
public enum EPUBSimulatorSample {
    public static func build() throws -> Data {
        let archive=try Archive(accessMode:.create)
        func add(_ path:String,_ value:String)throws {
            let data=Data(value.utf8)
            try archive.addEntry(with:path,type:.file,uncompressedSize:Int64(data.count),compressionMethod:.none){position,size in
                data.subdata(in:Int(position)..<min(data.count,Int(position)+size))
            }
        }
        try add("mimetype","application/epub+zip")
        try add("META-INF/container.xml",#"<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>"#)
        try add("book.opf","""
        <package version="3.0"><metadata><title>潮汐手记</title><creator>海岸观察站</creator></metadata>
        <manifest><item id="a" href="coast.xhtml" media-type="application/xhtml+xml"/>
        <item id="b" href="notes.xhtml" media-type="application/xhtml+xml"/></manifest>
        <spine><itemref idref="a"/><itemref idref="b"/></spine></package>
        """)
        try add("coast.xhtml","""
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>初潮</title></head><body>
        <h2>港口的清晨</h2><p>薄雾散尽，第一艘小船缓缓驶进了<ruby>港<rt>gǎng</rt></ruby>湾。</p>
        <table><caption>潮汐记录</caption><tr><th>日期</th><th>潮位</th></tr>
        <tr><td>初一</td><td>两米</td></tr><tr><td>初二</td><td>三米</td></tr></table>
        <p><a id="ref" role="doc-noteref" href="notes.xhtml#note">潮位注释</a></p>
        </body></html>
        """)
        try add("notes.xhtml","""
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>注释</title></head><body>
        <aside role="doc-footnote" id="note"><p>潮位以港口基准面为零点。</p>
        <a href="coast.xhtml#ref">回到记录</a></aside></body></html>
        """)
        guard let data=archive.data else{throw EPUBError.invalid}
        return data
    }
}
#endif
