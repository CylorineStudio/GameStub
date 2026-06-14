//
//  Protocol.swift
//  GameStub
//
//  Created by AnemoFlower on 2026/6/14.
//

import Foundation

/// A framed message exchanged between Runner and Launcher.
///
/// Message format:
/// - 4-byte length prefix
/// - 1-byte message type
/// - payload bytes
public enum Message {
    case stdout(content: Data)      // 0x00
    case stderr(content: Data)      // 0x01
    case stdin(content: Data)       // 0x02
    case exit(code: Int32)          // 0xFF
    
    /// Encodes the message into a length-prefixed byte frame.
    public func encoded() -> Data {
        let type: UInt8
        let body: Data
        
        switch self {
        case .stdout(let content):
            type = 0x00
            body = content
        case .stderr(let content):
            type = 0x01
            body = content
        case .stdin(let content):
            type = 0x02
            body = content
        case .exit(let code):
            type = 0xFF
            body = withUnsafeBytes(of: code.bigEndian) { Data($0) }
        }
        
        let length: UInt32 = .init(body.count)
        
        return withUnsafeBytes(of: length.bigEndian) { Data($0) } + [type] + body
    }
    
    /// Decodes a message from a byte reader.
    public static func decode<Reader: ByteReader>(from reader: inout Reader) throws(DecodingError) -> Message {
        let header: [UInt8]
        do {
            header = try reader.read(5)
        } catch { throw .readFailed(underlying: error) }
        
        let length = header[0..<4].withUnsafeBytes { Int($0.load(as: UInt32.self).bigEndian) }
        let type: UInt8 = header[4]
        guard [0x00, 0x01, 0x02, 0xFF].contains(type) else { throw .unknownType(type) }
        
        let body: Data
        do {
            body = Data(try reader.read(length))
        } catch { throw .readFailed(underlying: error) }
        
        switch type {
        case 0x00: return .stdout(content: body)
        case 0x01: return .stderr(content: body)
        case 0x02: return .stdin(content: body)
        case 0xFF:
            guard body.count >= 4 else { throw .incomplete(expected: 4, bytesRead: body.count) }
            return .exit(code: body[0..<4].withUnsafeBytes { $0.load(as: Int32.self).bigEndian })
        default: throw .unknownType(type)
        }
    }
    
    /// Errors thrown while decoding a message.
    public enum DecodingError: LocalizedError {
        case readFailed(underlying: Error)
        case unknownType(_ type: UInt8)
        case incomplete(expected: Int, bytesRead: Int)
        
        public var errorDescription: String? {
            switch self {
            case .readFailed(let underlying):
                return "Failed to read message: \(underlying.localizedDescription)"
            case .unknownType(let type):
                return "Unknown message type: 0x\(String(type, radix: 16))"
            case .incomplete(let expected, let bytesRead):
                return "Incomplete message payload: expected \(expected) bytes, got \(bytesRead)"
            }
        }
    }
}
