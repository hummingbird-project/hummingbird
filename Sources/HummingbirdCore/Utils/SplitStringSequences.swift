//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

/// A sequence that iterates over string components separated by a given character,
/// omitting empty components.
@usableFromInline
package struct SplitStringSequence<S: StringProtocol>: Sequence {
    @usableFromInline package let base: S
    @usableFromInline package let separator: Character

    @inlinable
    package init(_ base: S, separator: Character = "/") {
        self.base = base
        self.separator = separator
    }

    @inlinable
    package func makeIterator() -> Iterator {
        Iterator(base: base, separator: separator)
    }

    @usableFromInline
    package struct Iterator: IteratorProtocol {
        @usableFromInline package let base: S
        @usableFromInline package let endIndex: S.Index
        @usableFromInline package var currentIndex: S.Index
        @usableFromInline package let separator: Character

        @inlinable
        package init(base: S, separator: Character) {
            self.base = base
            self.separator = separator
            self.endIndex = base.endIndex
            // Skip leading separators
            var index = base.startIndex
            while index < base.endIndex && base[index] == separator {
                base.formIndex(after: &index)
            }
            self.currentIndex = index
        }

        @inlinable
        package mutating func next() -> S.SubSequence? {
            guard currentIndex < endIndex else { return nil }

            let start = currentIndex
            // Find next separator or end
            while currentIndex < endIndex && base[currentIndex] != separator {
                base.formIndex(after: &currentIndex)
            }

            let component = base[start..<currentIndex]

            // Skip trailing separators
            while currentIndex < endIndex && base[currentIndex] == separator {
                base.formIndex(after: &currentIndex)
            }

            return component
        }
    }
}

/// A sequence that iterates over string components separated by a given character,
/// omitting empty components.
@usableFromInline
package struct SplitStringMaxSplitsSequence<S: StringProtocol>: Sequence {
    @usableFromInline package let base: S
    @usableFromInline package let separator: Character
    @usableFromInline package let maxSplits: Int

    @inlinable
    package init(_ base: S, separator: Character, maxSplits: Int) {
        self.base = base
        self.separator = separator
        self.maxSplits = maxSplits
    }

    @inlinable
    package func makeIterator() -> Iterator {
        Iterator(base: self.base, separator: self.separator, maxSplits: self.maxSplits)
    }

    @usableFromInline
    package struct Iterator: IteratorProtocol {
        @usableFromInline package let base: S
        @usableFromInline package let endIndex: S.Index
        @usableFromInline package var currentIndex: S.Index
        @usableFromInline package var availableSplits: Int
        @usableFromInline package let separator: Character

        @inlinable
        package init(base: S, separator: Character, maxSplits: Int) {
            self.base = base
            self.separator = separator
            self.endIndex = base.endIndex
            // Skip leading separator
            var index = base.startIndex
            while index < base.endIndex && base[index] == separator {
                base.formIndex(after: &index)
            }
            self.currentIndex = index
            self.availableSplits = maxSplits + 1
        }

        @inlinable
        package mutating func next() -> S.SubSequence? {
            guard self.currentIndex < self.endIndex, self.availableSplits > 0 else { return nil }

            self.availableSplits -= 1
            if self.availableSplits == 0 {
                let component = base[self.currentIndex...]
                self.currentIndex = self.endIndex
                return component
            }

            let start = currentIndex
            // Find next separator or end
            while currentIndex < endIndex && base[currentIndex] != separator {
                base.formIndex(after: &currentIndex)
            }

            let component = base[start..<currentIndex]

            // Skip trailing separators
            while currentIndex < endIndex && base[currentIndex] == separator {
                base.formIndex(after: &currentIndex)
            }

            return component
        }
    }
}

extension StringProtocol {
    @inlinable
    package func splitSequence(separator: Character) -> SplitStringSequence<Self> {
        SplitStringSequence(self, separator: separator)
    }

    @inlinable
    package func splitMaxSplitsSequence(separator: Character, maxSplits: Int) -> SplitStringMaxSplitsSequence<Self> {
        SplitStringMaxSplitsSequence(self, separator: separator, maxSplits: maxSplits)
    }
}
