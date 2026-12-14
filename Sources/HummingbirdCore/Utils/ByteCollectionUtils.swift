//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

//===----------------------------------------------------------------------===//
//
// This source file is part of the SwiftNIO open source project
//
// Copyright (c) Apple Inc. and the SwiftNIO project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of SwiftNIO project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

// Adapted from SwiftNIO's Sources/NIOHTTP1/ByteCollectionUtils.swift, where
// this function is internal.

extension Sequence where Self.Element == UInt8 {
    /// Compares the collection of `UInt8`s to a case insensitive collection.
    ///
    /// This collection could be get from applying the `UTF8View`
    ///   property on the string protocol.
    ///
    /// The comparison folds case with `& 0xdf`, which is exact only where `to`
    /// holds ASCII letters, as it does for the header tokens it is used with.
    ///
    /// - Parameter to: The string constant in the form of a collection of `UInt8`
    /// - Returns: Whether the collection contains **EXACTLY** this array or no, but by ignoring case.
    @inlinable
    package func compareCaseInsensitiveASCIIBytes<T: Sequence>(to: T) -> Bool
    where T.Element == UInt8 {
        // fast path: we can get the underlying bytes of both
        let maybeMaybeResult = self.withContiguousStorageIfAvailable { lhsBuffer -> Bool? in
            to.withContiguousStorageIfAvailable { rhsBuffer in
                if lhsBuffer.count != rhsBuffer.count {
                    return false
                }

                for idx in 0..<lhsBuffer.count {
                    // let's hope this gets vectorised ;)
                    if unsafe lhsBuffer[idx] & 0xdf != rhsBuffer[idx] & 0xdf {
                        return false
                    }
                }
                return true
            }
        }

        if let maybeResult = maybeMaybeResult, let result = maybeResult {
            return result
        } else {
            return self.elementsEqual(to, by: { ($0 & 0xdf) == ($1 & 0xdf) })
        }
    }
}
