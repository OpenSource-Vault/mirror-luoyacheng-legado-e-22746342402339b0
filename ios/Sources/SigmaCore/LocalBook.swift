// SPDX-License-Identifier: GPL-3.0-only
import Foundation
extension LibraryRecord {
    public var isLocalText:Bool {
        origin=="reader-local-txt" && id.hasPrefix("reader-local://txt/") && fields["readerLocalFormat"] == .string("txt")
    }
}
