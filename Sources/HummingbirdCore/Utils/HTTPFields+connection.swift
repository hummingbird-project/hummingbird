//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

import HTTPTypes

extension HTTPFields {
    /// Whether any Connection field lists the `close` option.
    ///
    /// Connection options are case-insensitive tokens, and the field is a
    /// comma-separated list that may be split across several fields
    /// (RFC 9110 §7.6.1), so `Close` and `keep-alive, close` both ask for
    /// the connection to be closed.
    package var hasConnectionClose: Bool {
        for field in self {
            if field.name == .connection,
                field.value.splitSequence(separator: ",").contains(where: { option in
                    option.trimmingWhitespace().utf8.compareCaseInsensitiveASCIIBytes(to: "close".utf8)
                })
            {
                return true
            }
        }
        return false
    }
}

extension Substring {
    fileprivate func trimmingWhitespace() -> Substring {
        let isOptionCharacter: (Character) -> Bool = { $0 != " " && $0 != "\t" }
        guard let first = self.firstIndex(where: isOptionCharacter), let last = self.lastIndex(where: isOptionCharacter) else {
            return ""
        }
        return self[first...last]
    }
}
