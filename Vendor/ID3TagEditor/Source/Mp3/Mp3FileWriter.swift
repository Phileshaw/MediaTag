//
//  Mp3FileWriter.swift
//
//  Created by Fabrizio Duroni on 19/07/2018.
//  2018 Fabrizio Duroni.
//

import Foundation

class Mp3FileWriter {
    func write(newId3TagData: Data, currentId3TagData: Data?, fromPath: String, toPath: String) throws {
        let validPath = URL(fileURLWithPath: toPath)
        guard validPath.pathExtension.caseInsensitiveCompare("mp3") == ComparisonResult.orderedSame else {
            throw ID3TagEditorError.invalidFileFormat
        }

        
        // Added for MediaTag 12 Dec 2026
        if toPath == fromPath,
           let currentTag = currentId3TagData,
           !currentTag.isEmpty,
           newId3TagData.count <= currentTag.count,
           let patchedTag = makeInPlacePatchedTag(
               newTagData: newId3TagData,
               targetTotalSize: currentTag.count
           ) {
            
            //print("current size: \(currentTag.count)  new size:  \(newId3TagData.count)  patched size: \(patchedTag.count)")
            
            let updateHandle = try FileHandle(forUpdating: validPath)
            defer {
                if #available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *) {
                    try? updateHandle.close()
                } else {
                    updateHandle.closeFile()
                }
            }

            try updateHandle.seek(toOffset: 0)
            try updateHandle.write(contentsOf: patchedTag)
            return
        }
        
        // Create a temporary file on the same volume/directory as the source MP3
        // modiified from ID3TagService 11 Dec 2026
        let temporaryPath = {
            if toPath != fromPath {
                return toPath
            }

            let sourceURL = URL(fileURLWithPath: fromPath)
            return sourceURL
                .deletingLastPathComponent()
                .appendingPathComponent(".\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
                .path
        }()

        defer {
            if temporaryPath != toPath {
                try? FileManager.default.removeItem(atPath: temporaryPath)
            }
        }

        try eventuallyCreateIntermediatesDirectoriesFor(path: temporaryPath)
        try newId3TagData.write(to: URL(fileURLWithPath: temporaryPath))

        // Create file handles
        let readHandle = try FileHandle(forReadingFrom: URL(fileURLWithPath: fromPath))
        defer {
            if #available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *) {
                try? readHandle.close()
            } else {
                readHandle.closeFile()
            }
        }

        let writeHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: temporaryPath))
        defer {
            if #available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *) {
                try? writeHandle.close()
            } else {
                writeHandle.closeFile()
            }
        }

        // Seek over the tag of the existing file, then copy the rest in chunks
        if #available(macOS 10.15.4, iOS 13.4, watchOS 6.2, tvOS 13.4, *) {
            try writeHandle.seekToEnd()
        } else {
            writeHandle.seekToEndOfFile()
        }

        if let currentId3TagData = currentId3TagData {
            if #available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *) {
                try readHandle.seek(toOffset: UInt64(currentId3TagData.count))
            } else {
                readHandle.seek(toFileOffset: UInt64(currentId3TagData.count))
            }
        }

        var isFinished = false
        while !isFinished {
            let work = {
                let chunk = try {
                    if #available(macOS 10.15.4, iOS 13.4, watchOS 6.2, tvOS 13.4, *) {
                        return try readHandle.read(upToCount: 131072) // 128 KB
                    } else {
                        return readHandle.readData(ofLength: 131072) // 128 KB
                    }
                }()

                if let chunk, !chunk.isEmpty {
                    if #available(macOS 10.15.4, iOS 13.4, watchOS 6.2, tvOS 13.4, *) {
                        try writeHandle.write(contentsOf: chunk)
                    } else {
                        writeHandle.write(chunk)
                    }
                } else {
                    isFinished = true
                }
            }

#if canImport(ObjectiveC)
            // autoreleasepool is only needed in Objective-C environment (not on Linux)
            try autoreleasepool(invoking: work)
#else
            try work()
#endif
        }

        // Replace the file
        if temporaryPath != toPath {
#if os(Linux)
            // For some reason the FileManager.replaceItemAt(_:withItemAt:) doesn't work on Linux and fails with `NSFileWriteUnknownError`
            let backupPath = URL(fileURLWithPath: toPath).appendingPathExtension("tmp").path
            try FileManager.default.copyItem(atPath: toPath, toPath: backupPath)
            defer {
                try? FileManager.default.removeItem(atPath: backupPath)
            }

            do {
                try FileManager.default.removeItem(atPath: toPath)
                try FileManager.default.copyItem(atPath: temporaryPath, toPath: toPath)
            } catch {
                try? FileManager.default.copyItem(atPath: backupPath, toPath: toPath)
                throw error
            }
#else
            _ = try FileManager.default.replaceItemAt(validPath, withItemAt: URL(fileURLWithPath: temporaryPath))
#endif
        }
    }

    private func eventuallyCreateIntermediatesDirectoriesFor(path: String) throws {
        let fileUrl = URL(fileURLWithPath: NSString(string: path).deletingLastPathComponent)
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) ||
            !isDirectory.boolValue {
            try FileManager.default.createDirectory(at: fileUrl, withIntermediateDirectories: true)
        }
    }
    
    //Added for MediaTag 12 Dec 2026
    private func makeInPlacePatchedTag(
        newTagData: Data,
        targetTotalSize: Int
    ) -> Data? {
        // Standard ID3v2 header is 10 bytes; synchsafe size is at bytes 6..<10
        guard newTagData.count >= 10,
              targetTotalSize >= 10,
              newTagData.count <= targetTotalSize else {
            return nil
        }

        // Reject if ID3v2 flags byte (index 5) has footer bit (0x10) or unsync/extended bits you aren't handling
        let flags = newTagData[5]
        guard (flags & 0x10) == 0 else {
            return nil
        }

        let bodySize = UInt32(targetTotalSize - 10)
        // Max 28-bit synchsafe integer is 0x0FFFFFFF (~268 MB)
        guard bodySize <= 0x0FFF_FFFF else {
            return nil
        }

        var patched = Data(newTagData)

        // Encode 28-bit size into four 7-bit synchsafe bytes
        let b0 = UInt8((bodySize >> 21) & 0x7F)
        let b1 = UInt8((bodySize >> 14) & 0x7F)
        let b2 = UInt8((bodySize >> 7) & 0x7F)
        let b3 = UInt8(bodySize & 0x7F)

        patched[6] = b0
        patched[7] = b1
        patched[8] = b2
        patched[9] = b3

        let paddingNeeded = targetTotalSize - patched.count
        if paddingNeeded > 0 {
            patched.append(Data(count: paddingNeeded))
        }

        return patched
    }
}
