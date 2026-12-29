//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

#if canImport(FoundationEssentials)
import HummingbirdCore
import FoundationEssentials
#else
import Foundation
#endif

/// Error thrown from parsing URLEncoded forms
public struct URLEncodedFormError: Error, CustomStringConvertible, Equatable {
    public struct Code: Sendable, Equatable {
        fileprivate enum Internal: Equatable {
            case duplicateKeys
            case addingToInvalidType
            case failedToPercentDecode
            case corruptKeyValue
            case notSupported
            case invalidArrayIndex
            case unexpectedError
        }
        fileprivate let value: Internal

        /// encoded form has duplicate keys in it
        public static var duplicateKeys: Self { .init(value: .duplicateKeys) }
        /// trying to add an array or dictionary value to something isnt an array of dictionary
        public static var addingToInvalidType: Self { .init(value: .addingToInvalidType) }
        /// failed to percent decode key or value
        public static var failedToPercentDecode: Self { .init(value: .failedToPercentDecode) }
        /// corrupt dictionary key in form data
        public static var corruptKeyValue: Self { .init(value: .corruptKeyValue) }
        /// Form structure not supported eg maps inside arrays
        public static var notSupported: Self { .init(value: .notSupported) }
        /// Array includes an invalid array index
        public static var invalidArrayIndex: Self { .init(value: .invalidArrayIndex) }
        /// Unexpected errpr
        public static var unexpectedError: Self { .init(value: .unexpectedError) }
    }

    public let code: Code
    public let value: String

    package init(code: Code, value: String) {
        self.code = code
        self.value = value
    }

    init(code: Code, value: Substring) {
        self.code = code
        self.value = .init(value)
    }
}

extension URLEncodedFormError {
    public var description: String {
        switch self.code.value {
        case .duplicateKeys: "Found duplicate keys with name '\(self.value)'"
        case .addingToInvalidType: "Adding array or dictionary value to non array or dictionary value '\(self.value)'"
        case .failedToPercentDecode: "Failed to percent decode '\(self.value)'"
        case .corruptKeyValue: "Parsing dictionary key value failed '\(self.value)'"
        case .notSupported: "URLEncoded form structure not supported '\(self.value)'"
        case .invalidArrayIndex: "Invalid array index '\(self.value)'"
        case .unexpectedError:
            "Unexpected error with '\(self.value)' please add an issue at https://github.com/hummingbird-project/hummingbird/issues"
        }
    }
}
/// Internal representation of URL encoded form data used by both encode and decode
@available(hummingbird 2.0, *)
enum URLEncodedFormNode: CustomStringConvertible, Equatable {
    /// holds a value
    case leaf(NodeValue?)
    /// holds a map of strings to nodes
    case map(Map)
    /// holds an array of nodes
    case array(Array)
    // empty node
    case empty

    /// Initialize node from URL encoded form data
    /// - Parameter string: URL encoded form data
    init(from string: String) throws {
        self = try Self.decode(string)
    }

    var description: String {
        self.encode("")
    }

    /// Create `URLEncodedFormNode` from URL encoded form data
    /// - Parameter string: URL encoded form data
    private static func decode(_ string: String) throws -> URLEncodedFormNode {
        let split = string.splitSequence(separator: "&")
        let node = Self.map(.init())
        for element in split {
            if let equals = element.firstIndex(of: "=") {
                let before = element[..<equals].removingURLPercentEncoding()
                let afterEquals = element.index(after: equals)
                let after = element[afterEquals...].replacing("+", with: " ")
                guard let key = before else { throw URLEncodedFormError(code: .failedToPercentDecode, value: element[..<equals]) }

                guard let keys = KeyParser.parse(key) else { throw URLEncodedFormError(code: .corruptKeyValue, value: key) }
                guard let value = NodeValue(percentEncoded: after) else {
                    throw URLEncodedFormError(code: .failedToPercentDecode, value: after)
                }

                try node.addValue(keys: keys[...], value: value, key: key)
            }
        }
        return node
    }

    /// Add URL encoded string to node
    /// - Parameters:
    ///   - keys: Array of key parser types (array or map)
    ///   - value: value to add to leaf node
    private func addValue(keys: ArraySlice<KeyParser.KeyType>, value: NodeValue, key: String) throws {
        /// function for create `URLEncodedFormNode` from `KeyParser.Key.Type`
        func createNode(from key: KeyParser.KeyType) -> URLEncodedFormNode {
            switch key {
            case .array, .arrayWithIndices:
                return .array(.init())
            case .map:
                return .map(.init())
            }
        }
        var currentNode = self
        var currentKey = key
        for keyIndex in keys.indices {
            let keyType = keys[keyIndex]
            switch (currentNode, keyType) {
            case (.map(let map), .map(let key)):
                currentKey = String(key)
                if keyIndex == keys.count - 1 {
                    guard map.values[currentKey] == nil else { throw URLEncodedFormError(code: .duplicateKeys, value: currentKey) }
                    map.values[currentKey] = .leaf(value)
                } else {
                    if let node = map.values[currentKey] {
                        currentNode = node
                    } else {
                        let node = createNode(from: keys[keyIndex + 1])
                        map.values[currentKey] = node
                        currentNode = node
                    }
                }
            case (.array(let array), .array):
                if keyIndex == keys.count - 1 {
                    array.values.append(.leaf(value))
                } else if case .map = keys[keyIndex + 1] {
                    // currently don't support maps inside arrays
                    throw URLEncodedFormError(code: .notSupported, value: currentKey)
                } else {
                    // Nested array with empty brackets, eg `a[][]=1`. Empty brackets
                    // append a new element at every level, so each `a[][]` starts a
                    // new inner array. Use indices, eg `a[0][]`, to append to an
                    // existing inner array.
                    let node = createNode(from: keys[keyIndex + 1])
                    array.values.append(node)
                    currentNode = node
                }
            case (.array(let array), .arrayWithIndices(let index)):
                if keyIndex == keys.count - 1 {
                    guard array.values.count == index else {
                        throw URLEncodedFormError(code: .invalidArrayIndex, value: "\(currentKey)[\(index)]")
                    }
                    array.values.append(.leaf(value))
                } else if case .map = keys[keyIndex + 1] {
                    // currently don't support maps inside arrays
                    throw URLEncodedFormError(code: .notSupported, value: currentKey)
                } else if index >= 0, index < array.values.count {
                    currentNode = array.values[index]
                } else if index == array.values.count {
                    let node = createNode(from: keys[keyIndex + 1])
                    array.values.append(node)
                    currentNode = node
                } else {
                    throw URLEncodedFormError(code: .invalidArrayIndex, value: "\(currentKey)[\(index)]")
                }
            case (_, .arrayWithIndices), (_, .array):
                throw URLEncodedFormError(code: .addingToInvalidType, value: currentKey)
            case (_, .map):
                throw URLEncodedFormError(code: .addingToInvalidType, value: currentKey)
            }
        }
    }

    /// Create URL encoded string from node
    /// - Parameter prefix: Prefix for string
    /// - Returns: URL encoded string
    private func encode(_ prefix: String, indexed: Bool = false) -> String {
        switch self {
        case .leaf(let string):
            return string.map { "\(prefix)=\($0.percentEncoded)" } ?? ""
        case .array(let array):
            // Arrays of arrays and arrays of maps are encoded with indices, eg
            // `a[0][0]=1&a[0][1]=2`, as empty brackets cannot show where one
            // inner container ends.
            let useIndices =
                indexed
                || array.values.contains {
                    if case .leaf = $0 { false } else { true }
                }
            if useIndices {
                // An empty inner container encodes to an empty string, so skip
                // those entries rather than join in stray separators.
                return array.values.enumerated().compactMap { index, value in
                    let encoded = value.encode("\(prefix)[\(index)]", indexed: true)
                    return encoded.isEmpty ? nil : encoded
                }.joined(separator: "&")
            } else {
                // Every entry is a leaf carrying a value, so none encode to empty.
                return array.values.map {
                    $0.encode("\(prefix)[]")
                }.joined(separator: "&")
            }
        case .map(let map):
            if prefix.count == 0 {
                return map.values.compactMap {
                    let encoded = $0.value.encode("\($0.key)")
                    return encoded.isEmpty ? nil : encoded
                }.joined(separator: "&")
            } else {
                return map.values.compactMap {
                    let encoded = $0.value.encode("\(prefix)[\($0.key)]")
                    return encoded.isEmpty ? nil : encoded
                }.joined(separator: "&")
            }
        case .empty:
            return ""
        }
    }

    struct NodeValue: Equatable {
        /// string value of node (with percent encoding removed)
        let value: String

        init(_ value: some LosslessStringConvertible) {
            self.value = String(describing: value)
        }

        init?(percentEncoded value: some StringProtocol) {
            guard let value = value.removingURLPercentEncoding() else { return nil }
            self.value = value
        }

        var percentEncoded: String {
            self.value.addingPercentEncoding(forURLComponent: .queryItem)
        }

        static func == (lhs: URLEncodedFormNode.NodeValue, rhs: URLEncodedFormNode.NodeValue) -> Bool {
            lhs.value == rhs.value
        }
    }

    final class Map: Equatable {
        var values: [String: URLEncodedFormNode]
        init(values: [String: URLEncodedFormNode] = [:]) {
            self.values = values
        }

        func addChild(key: String, value: URLEncodedFormNode) {
            self.values[key] = value
        }

        static func == (lhs: URLEncodedFormNode.Map, rhs: URLEncodedFormNode.Map) -> Bool {
            lhs.values == rhs.values
        }
    }

    final class Array: Equatable {
        var values: [URLEncodedFormNode]
        init(values: [URLEncodedFormNode] = []) {
            self.values = values
        }

        func addChild(value: URLEncodedFormNode) {
            self.values.append(value)
        }

        static func == (lhs: URLEncodedFormNode.Array, rhs: URLEncodedFormNode.Array) -> Bool {
            lhs.values == rhs.values
        }
    }
}

/// Parse URL encoded key
enum KeyParser {
    enum KeyType: Equatable {
        case map(Substring)
        case array
        case arrayWithIndices(Int)
    }

    /// Maximum number of nested key components allowed in a single form key.
    /// A maliciously deep key (e.g. `x[a][a]...[a]`) builds a node tree so deep
    /// that constructing *or* deallocating it overflows the stack. Bounding the
    /// depth here caps the tree depth and closes that denial-of-service.
    static let maxKeyDepth = 64

    static func parse(_ key: String) -> [KeyType]? {
        var index = key.startIndex
        var values: [KeyType] = []

        guard let bracketIndex = key.firstIndex(of: "[") else {
            index = key.endIndex
            return [.map(key[...])]
        }
        values.append(.map(key[..<bracketIndex]))
        index = bracketIndex

        while index != key.endIndex {
            guard values.count < Self.maxKeyDepth else { return nil }
            guard key[index] == "[" else { return nil }
            index = key.index(after: index)
            // an open bracket is unexpected
            guard index != key.endIndex else { return nil }

            if key[index] == "]" {
                values.append(.array)
                index = key.index(after: index)
            } else {
                // an open bracket is unexpected
                guard let bracketIndex = key[index...].firstIndex(of: "]") else { return nil }
                // If key can convert to an integer assume it is an array index
                if let index = Int(key[index..<bracketIndex]) {
                    values.append(.arrayWithIndices(index))
                } else {
                    values.append(.map(key[index..<bracketIndex]))
                }
                index = bracketIndex
                index = key.index(after: index)
            }
        }
        return values
    }
}
