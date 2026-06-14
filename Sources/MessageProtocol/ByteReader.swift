//
//  ByteReader.swift
//  GameStub
//
//  Created by AnemoFlower on 2026/6/14.
//

import Foundation

/// A byte reader abstraction used by message decoding.
public protocol ByteReader {
    func read(_ count: Int) throws -> [UInt8]
}

/// A byte reader that reads from a Unix Domain Socket file descriptor.
public struct SocketReader: ByteReader {
    private let fd: Int32
    
    public init(fd: Int32) {
        self.fd = fd
    }
    
    public func read(_ count: Int) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: count)
        var offset = 0
        
        while offset < count {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer in
                Darwin.read(fd, rawBuffer.baseAddress!.advanced(by: offset), count - offset)
            }
            if bytesRead == 0 {
                throw ReadError.unexpectedEOF
            } else if bytesRead < 0 {
                throw ReadError.readFailed(message: String(cString: strerror(errno)))
            }
            offset += bytesRead
        }
        
        return buffer
    }
    
    public enum ReadError: LocalizedError {
        case readFailed(message: String)
        case unexpectedEOF
        
        public var errorDescription: String? {
            switch self {
            case .readFailed(let message):
                return "Read failed: \(message)"
            case .unexpectedEOF:
                return "Unexpected EOF"
            }
        }
    }
}
