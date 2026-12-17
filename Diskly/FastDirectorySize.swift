//
//  FastDirectorySize.swift
//  Diskly
//
//  Recursive on-disk size using `getattrlistbulk(2)`.
//
//  Foundation's `FileManager.enumerator` creates a URL + URLResourceValues per entry.
//  On metadata-heavy trees (Xcode DerivedData, caches) that dominates the scan.
//  `getattrlistbulk` returns many directory entries per syscall and we only touch
//  regular-file allocation sizes + directory names needed for recursion.
//
//  Falls back to the Foundation walk if a filesystem doesn't support it.
//

import Foundation
import Darwin

nonisolated enum FastDirectorySize {
    private static let openFlags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
    private static let bufferSize = 128 * 1024

    /// Returns nil when `getattrlistbulk` isn't supported on this filesystem.
    static func size(ofDirectory path: String) -> Int64? {
        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(UInt32(bitPattern: ATTR_CMN_NAME))
            | attrgroup_t(UInt32(bitPattern: ATTR_CMN_OBJTYPE))
        attrList.fileattr = attrgroup_t(UInt32(bitPattern: ATTR_FILE_ALLOCSIZE))

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        return walk(path, &attrList, buffer)
    }

    private static func walk(_ path: String,
                             _ attrList: inout attrlist,
                             _ buffer: UnsafeMutableRawPointer) -> Int64? {
        let fd = open(path, openFlags)
        guard fd >= 0 else { return 0 }        // unreadable / vanished: counts as empty

        var total: Int64 = 0
        var subdirectories: [String] = []
        var supported = true

        while true {
            if Task.isCancelled { break }
            let count = getattrlistbulk(fd, &attrList, buffer, bufferSize, 0)
            if count < 0 { supported = false; break }
            if count == 0 { break }

            var offset = 0
            for _ in 0..<count {
                let start = buffer + offset
                let length = Int(UInt32(littleEndian: start.loadUnaligned(as: UInt32.self)))
                guard length > 0, offset + length <= bufferSize else { break }
                offset += length

                var field = start + 4
                let common = UInt32(littleEndian: field.loadUnaligned(as: UInt32.self))
                let file = UInt32(littleEndian: (field + 12).loadUnaligned(as: UInt32.self))
                field += 20   // attribute_set_t (5 x UInt32)

                var nameReferenceField: UnsafeMutableRawPointer?
                if common & UInt32(bitPattern: ATTR_CMN_NAME) != 0 {
                    nameReferenceField = field
                    field += 8   // attrreference_t
                }

                var objectType: UInt32 = 0
                if common & UInt32(bitPattern: ATTR_CMN_OBJTYPE) != 0 {
                    objectType = UInt32(littleEndian: field.loadUnaligned(as: UInt32.self))
                    field += 4
                }

                if objectType == VREG.rawValue {
                    if file & UInt32(bitPattern: ATTR_FILE_ALLOCSIZE) != 0 {
                        total += Int64(littleEndian: field.loadUnaligned(as: Int64.self))
                    }
                } else if objectType == VDIR.rawValue, let refField = nameReferenceField {
                    let ref = refField.loadUnaligned(as: attrreference_t.self)
                    let namePtr = UnsafeRawPointer(refField.advanced(by: Int(ref.attr_dataoffset)))
                    let bytes = UnsafeRawBufferPointer(start: namePtr, count: Int(ref.attr_length))
                    let name = String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
                    if !name.isEmpty && name != "." && name != ".." {
                        subdirectories.append(path.hasSuffix("/") ? path + name : path + "/" + name)
                    }
                }
            }
        }
        close(fd)

        guard supported else { return nil }
        for subdirectory in subdirectories {
            if Task.isCancelled { break }
            guard let sub = walk(subdirectory, &attrList, buffer) else { return nil }
            total += sub
        }
        return total
    }
}
