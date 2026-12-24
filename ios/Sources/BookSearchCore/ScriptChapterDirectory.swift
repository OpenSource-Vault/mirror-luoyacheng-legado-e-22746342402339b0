// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import JavaScriptRuntime
import ScriptContextCore
import ScriptNetworkCore
import SigmaCore

/// One getChapters invocation. Transfer only the fields consumed by the reader,
/// never a second evaluation of the source or the entire object graph.
final class ScriptChapterDirectory: @unchecked Sendable {
    struct Row: Decodable {
        let title: String
        let url: String
        let flags: Int
        var volume: Bool { flags & 1 != 0 }
        var vip: Bool { flags & 2 != 0 }
        var paid: Bool { flags & 4 != 0 }
    }

    private static let window = 128
    private static let byteLimit = 4 * 1024 * 1024
    private let lock = NSLock()
    private var declared: Int?
    private var size = 0
    private var count = 0
    private var parts: [(rows:Int, data:Data)] = []
    private var rejected = false
    var didReject: Bool {
        lock.lock(); defer { lock.unlock() }
        return rejected
    }

    // The length and each offset are verified again in Swift. A chunk is
    // serialized as a string to keep row decoding outside the JS time budget.
    static let expression = """
    (() => {
      let rows = getChapters(book);
      if (typeof rows === 'string') {
        try { rows = JSON.parse(rows); } catch (_) { return 0; }
      }
      if (!Array.isArray(rows)) return 0;
      const total = rows.length;
      if (total > \(OfflineJob.maximumChapters)) return -1;
      const flag = v => v === true || v === 1 || v === 'true' || v === '1';
      let buffer = [], units = 0, offset = 0;
      function flush() {
        java.__readerTOCWindow(offset,total,buffer.length,JSON.stringify(buffer));
        offset += buffer.length;
        buffer = [];
        units = 0;
      }
      for (let i = 0; i < total; ++i) {
        const row = rows[i] || {};
        const title = typeof row.title === 'string' ? row.title : '';
        const url = typeof row.url === 'string' ? row.url : '';
        if (title.length > 8192 || url.length > 8192) return -1;
        if (buffer.length && (buffer.length === \(window) || units + title.length + url.length > 24576)) flush();
        const flags = (flag(row.isVolume) ? 1 : 0) | (flag(row.isVip) ? 2 : 0) | (flag(row.isPay) ? 4 : 0);
        buffer.push({title, url, flags});
        units += title.length + url.length;
      }
      if (buffer.length) flush();
      return total;
    })()
    """

    private func append(_ args:[JSONValue]) -> String {
        lock.lock(); defer { lock.unlock() }
        guard !rejected, args.count == 4, let offset = args[0].int, offset == count,
              let total = args[1].int, (1...OfflineJob.maximumChapters).contains(total),
              declared == nil || declared == total,
              let n = args[2].int, (1...Self.window).contains(n), n <= total - count,
              let payload = args[3].string, payload.utf8.count <= Self.byteLimit - size,
              parts.count < 512 else {
            rejected = true
            return ScriptEnvelope.fail("Directory limit")
        }
        let data = Data(payload.utf8)
        declared = total
        parts.append((n,data))
        size += data.count
        count += n
        return ScriptEnvelope.ok(.bool(true))
    }

    func consume(_ result:JSONValue, receive:(Row) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        guard !rejected, result.int != -1 else { throw SearchFailure.limit }
        guard count > 0, result.int == count, declared == count else { throw SearchFailure.invalidResponse }
        let decoder = JSONDecoder()
        for part in parts {
            try Task.checkCancellation()
            guard let rows = try? decoder.decode([Row].self,from:part.data), rows.count == part.rows else {
                throw SearchFailure.invalidResponse
            }
            for row in rows {
                guard (0...7).contains(row.flags),row.title.utf8.count <= 8192,row.url.utf8.count <= 8192 else {
                    throw SearchFailure.limit
                }
                try receive(row)
            }
        }
    }

    /// Only installed for a directory operation. Forward the original network
    /// bridge intact, preserving its origin, cancellation and request budget.
    struct Bridge: ScriptUtilityProvider {
        let directory: ScriptChapterDirectory
        let network: SourceScriptNetwork?
        var additionalMethods: [String] { ["__readerTOCWindow"] + (network?.additionalMethods ?? []) }
        func invoke(_ request:String) -> String { ScriptEnvelope.fail("Controlled invocation required") }
        func invoke(_ request:String, control:ScriptCallControl) -> String {
            guard !control.isCancelled, let (name,args) = try? ScriptEnvelope.decode(request) else {
                return ScriptEnvelope.fail("Invalid directory request")
            }
            if name == "__readerTOCWindow" { return directory.append(args) }
            return network?.invoke(request,control:control) ?? ScriptEnvelope.fail("No network permission")
        }
    }
}
