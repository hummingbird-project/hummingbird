//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

import Foundation
import Hummingbird
import Testing

extension URLEncodedFormTests {
    struct EncoderTests {
        static func expectEncodedEqual(
            _ lhs: String,
            _ rhs: String,
            sourceLocation: SourceLocation
        ) {
            let lhs = lhs.split(separator: "&")
                .sorted { $0 < $1 }
                .joined(separator: "&")
            let rhs = rhs.split(separator: "&")
                .sorted { $0 < $1 }
                .joined(separator: "&")
            #expect(lhs == rhs, sourceLocation: sourceLocation)
        }

        func testForm(
            _ value: some Encodable,
            query: String,
            encoder: URLEncodedFormEncoder = .init(),
            fileID: String = #fileID,
            filePath: String = #filePath,
            line: Int = #line,
            column: Int = #column
        ) {
            #expect(throws: Never.self) {
                let query2 = try encoder.encode(value)
                Self.expectEncodedEqual(query2, query, sourceLocation: .init(fileID: fileID, filePath: filePath, line: line, column: column))
            }
        }

        @Test func testSimpleStructureEncode() {
            struct Test: Codable {
                let a: String
                let b: Int

                private enum CodingKeys: String, CodingKey {
                    case a = "A"
                    case b = "B"
                }
            }
            let test = Test(a: "Testing", b: 42)
            self.testForm(test, query: "A=Testing&B=42")
        }

        @Test func testNumbers() {
            struct Test: Codable, Equatable {
                let b: Bool
                let i: Int
                let i8: Int8
                let i16: Int16
                let i32: Int32
                let i64: Int64
                let u: UInt
                let u8: UInt8
                let u16: UInt16
                let u32: UInt32
                let u64: UInt64
                let f: Float
                let d: Double
            }
            let test = Test(b: true, i: 34, i8: 23, i16: 9, i32: -6872, i64: 23, u: 0, u8: 255, u16: 7673, u32: 88222, u64: 234, f: -1.1, d: 8)
            self.testForm(test, query: "b=true&i=34&i8=23&i16=9&i32=-6872&i64=23&u=0&u8=255&u16=7673&u32=88222&u64=234&f=-1.1&d=8.0")
        }

        @Test func testNumberArrays() {
            struct Test: Codable, Equatable {
                let b: [Bool]
                let i: [Int]
                let i8: [Int8]
                let i16: [Int16]
                let i32: [Int32]
                let i64: [Int64]
                let u: [UInt]
                let u8: [UInt8]
                let u16: [UInt16]
                let u32: [UInt32]
                let u64: [UInt64]
                let f: [Float]
                let d: [Double]
            }
            let test = Test(
                b: [true],
                i: [34],
                i8: [23],
                i16: [9],
                i32: [-6872],
                i64: [23],
                u: [0],
                u8: [255],
                u16: [7673],
                u32: [88222],
                u64: [234],
                f: [-1.1],
                d: [8]
            )
            self.testForm(
                test,
                query: "b[]=true&i[]=34&i8[]=23&i16[]=9&i32[]=-6872&i64[]=23&u[]=0&u8[]=255&u16[]=7673&u32[]=88222&u64[]=234&f[]=-1.1&d[]=8.0"
            )
        }

        @Test func testStringSpecialCharactersEncode() {
            struct Test: Codable {
                let a: String
            }
            let test = Test(a: "adam+!@£$%^&*()_=")
            self.testForm(test, query: "a=adam+!@%C2%A3$%25%5E%26*()_%3D")
        }

        @Test func testContainingStructureEncode() {
            struct Test: Codable {
                let a: Int
                let b: String
            }
            struct Test2: Codable {
                let t: Test
            }
            let test = Test2(t: Test(a: 42, b: "Life"))
            self.testForm(test, query: "t[a]=42&t[b]=Life")
        }

        @Test func testEnumEncode() {
            struct Test: Codable {
                enum TestEnum: String, Codable {
                    case first
                    case second
                }

                let a: TestEnum
            }
            let test = Test(a: .second)
            // NB enum names don't change to rawValue (not sure how to fix)
            self.testForm(test, query: "a=second")
        }

        @Test func testArrayEncode() {
            struct Test: Codable {
                let a: [Int]
            }
            let test = Test(a: [9, 8, 7, 6])
            self.testForm(test, query: "a[]=9&a[]=8&a[]=7&a[]=6")
        }

        @Test func testArrayOfArraysEncode() {
            struct Test: Codable {
                let a: [[String]]
            }
            let test = Test(a: [["test11", "test12"], ["test21", "test22", "test32"]])
            self.testForm(test, query: "a[0][0]=test11&a[0][1]=test12&a[1][0]=test21&a[1][1]=test22&a[1][2]=test32")
        }

        @Test func testArrayOfMapsEncode() {
            struct Test: Codable {
                let a: [[String: Int]]
            }
            let test = Test(a: [["one": 1], ["two": 2]])
            self.testForm(test, query: "a[0][one]=1&a[1][two]=2")
        }

        @Test func testEmptyInnerArrayEncode() throws {
            struct Test: Codable {
                let a: [[String]]
            }
            // An empty inner array has no representation, but it must not
            // leave a stray separator or shift the indices of later entries.
            let encoded = try URLEncodedFormEncoder().encode(Test(a: [[], ["test"]]))
            #expect(encoded == "a[1][0]=test")
        }

        @Test func testEmptyArrayEncode() throws {
            struct Test: Codable {
                let a: [Int]
                let b: Int
            }
            // An empty array field must not leave a stray separator.
            let encoded = try URLEncodedFormEncoder().encode(Test(a: [], b: 1))
            #expect(encoded == "b=1")
        }

        @Test func testDictionaryEncode() {
            struct Test: Codable {
                let a: [String: Int]
            }
            let test = Test(a: ["one": 1, "two": 2, "three": 3])
            self.testForm(test, query: "a[one]=1&a[three]=3&a[two]=2")
        }

        @Test func testDateEncode() {
            struct Test: Codable {
                let d: Date
            }
            let test = Test(d: Date(timeIntervalSinceReferenceDate: 2_387_643))
            self.testForm(test, query: "d=2387643.0")
            self.testForm(test, query: "d=980694843000.0", encoder: .init(dateEncodingStrategy: .millisecondsSince1970))
            self.testForm(test, query: "d=980694843.0", encoder: .init(dateEncodingStrategy: .secondsSince1970))
            self.testForm(test, query: "d=2001-01-28T15:14:03Z", encoder: .init(dateEncodingStrategy: .iso8601))

            let dateFormatter = DateFormatter()
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
            dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            #if !canImport(FoundationEssentials) || FullFoundation
            self.testForm(test, query: "d=2001-01-28T15:14:03.000Z", encoder: .init(dateEncodingStrategy: .formatted(dateFormatter)))
            #endif
            self.testForm(test, query: "d=2001-01-28T15:14:03Z", encoder: .init(dateEncodingStrategy: .formatStyle(.iso8601)))
        }

        @Test func testDataBlobEncode() {
            struct Test: Codable {
                let a: Data
            }
            let data = Data("Testing".utf8)
            let test = Test(a: data)
            self.testForm(test, query: "a=VGVzdGluZw%3D%3D")
        }

        @Test func testOptional() {
            struct Test: Encodable, Equatable {
                let name: String
                let age: Int?
            }
            let test = Test(name: "John", age: nil)
            self.testForm(test, query: "name=John")
        }

        @Test func testURLEncode() throws {
            struct URLForm: Encodable, Equatable {
                let site: URL

                init(site: URL) {
                    self.site = site
                }

                enum CodingKeys: CodingKey {
                    case site
                }

                func encode(to encoder: any Encoder) throws {
                    var container = encoder.container(keyedBy: CodingKeys.self)
                    try container.encode(self.site, forKey: .site)
                }
            }

            let test = URLForm(site: URL(string: "https://hummingbird.codes")!)

            self.testForm(test, query: "site=https://hummingbird.codes")
        }
    }
}
