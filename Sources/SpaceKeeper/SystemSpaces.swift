// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 LayoutKeeper contributors
import AppKit

/// WindowServer fields for one window, read in a batch by the Mac adapter.
public struct WindowServerTraits: Codable, Equatable, Sendable {
    public var parentID: UInt32
    public var attributes: UInt64
    public var tags: UInt64
    public init(parentID: UInt32, attributes: UInt64, tags: UInt64) { self.parentID=parentID; self.attributes=attributes; self.tags=tags }

    // Undocumented bit meanings. The document-window / ordered-in combination follows the
    // observations published by yabai (MIT, Copyright (c) 2019 Åsmund Vikane; see NOTICE.md)
    // and was re-checked on macOS 27.0 (26A428): Chrome's address-bar and bubble popups are
    // parentless level-0 windows but lack the document bit, closed-but-retained windows lack the
    // ordered-in bit. Re-verify on every major macOS release.
    public var looksLikeDocumentWindow: Bool { tags & 0x1 != 0 || (tags & 0x2 != 0 && tags & 0x8000_0000 != 0) }
    public var isOrderedIn: Bool { attributes & 0x2 != 0 || tags & (UInt64(1) << 58) != 0 }
    public var minimizedHint: Bool { tags & (UInt64(1) << 60) != 0 }
}


final class SystemSpaces {
    private let handle: UnsafeMutableRawPointer?
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyWindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    public init() { handle=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",RTLD_LAZY | RTLD_LOCAL) }
    deinit { if let handle { dlclose(handle) } }
    private func function<T>(_ name: String, _ type: T.Type) -> T? { guard let handle, let symbol=dlsym(handle,name) else { return nil }; return unsafeBitCast(symbol,to:type) }
    public func spaces(displays: [Screen]) throws -> [Space] {
        guard let connection=function("SLSMainConnectionID",Connection.self), let copy=function("SLSCopyManagedDisplaySpaces",CopyDisplays.self),
              let array=copy(connection())?.takeRetainedValue() else { throw KeeperError("无法读取系统桌面") }
        guard let rows=array as? [[String: Any]], !rows.isEmpty else { throw KeeperError("无法读取系统桌面") }
        var result: [Space]=[]
        for row in rows {
            guard let identifier=row["Display Identifier"] as? String else { continue }
            let token=identifier == "Main" ? displays.first?.token : displays.first(where:{$0.token.caseInsensitiveCompare(identifier) == .orderedSame})?.token
            guard let token, let rawSpaces=row["Spaces"] as? [[String:Any]] else { continue }
            let current=(row["Current Space"] as? [String:Any])?["ManagedSpaceID"] as? NSNumber
            for raw in rawSpaces {
                guard let id=raw["ManagedSpaceID"] as? NSNumber, id.uint64Value > 0 else { continue }
                let kind: SpaceKind = (raw["type"] as? NSNumber)?.intValue == 0 ? .ordinary : ((raw["type"] as? NSNumber)?.intValue == 4 ? .fullScreenOrSplit : .unknown)
                let uuid=(raw["uuid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                result.append(Space(id:id.uint64Value,displayToken:token,kind:kind,active:id==current,uuid:uuid))
            }
        }
        guard !result.isEmpty else { throw KeeperError("无法读取系统桌面") }
        return result
    }
    public func membership(windowID: UInt32) throws -> [UInt64] {
        guard let connection=function("SLSMainConnectionID",Connection.self), let copy=function("SLSCopySpacesForWindows",CopyWindowSpaces.self),
              let array=copy(connection(),7,[NSNumber(value:windowID)] as CFArray)?.takeRetainedValue(), let ids=array as? [NSNumber] else { throw KeeperError("无法读取系统桌面") }
        return ids.map(\.uint64Value).sorted()
    }
    private typealias QueryWindows = @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    private typealias CopyQueryIterator = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias IteratorAdvance = @convention(c) (CFTypeRef) -> Bool
    private typealias IteratorUInt32 = @convention(c) (CFTypeRef) -> UInt32
    private typealias IteratorUInt64 = @convention(c) (CFTypeRef) -> UInt64
    /// Batch read of parent ID, attribute and tag words for the given windows.
    /// Returns nil when the SkyLight query functions are missing or the query fails, so callers can fall back.
    public func windowServerTraits(windowIDs: [UInt32]) -> [UInt32: WindowServerTraits]? {
        let requested=Array(Set(windowIDs.filter{$0 != 0}))
        guard !requested.isEmpty else { return [:] }
        guard let connection=function("SLSMainConnectionID",Connection.self),
              let query=function("SLSWindowQueryWindows",QueryWindows.self),
              let copyIterator=function("SLSWindowQueryResultCopyWindows",CopyQueryIterator.self),
              let advance=function("SLSWindowIteratorAdvance",IteratorAdvance.self),
              let windowID=function("SLSWindowIteratorGetWindowID",IteratorUInt32.self),
              let parentID=function("SLSWindowIteratorGetParentID",IteratorUInt32.self),
              let tags=function("SLSWindowIteratorGetTags",IteratorUInt64.self),
              let attributes=function("SLSWindowIteratorGetAttributes",IteratorUInt64.self) else { return nil }
        let wanted=Set(requested)
        let ids=requested.map{NSNumber(value:$0)} as CFArray
        guard let result=query(connection(),ids,Int32(requested.count))?.takeRetainedValue(),
              let iterator=copyIterator(result)?.takeRetainedValue() else { return nil }
        var traits=[UInt32: WindowServerTraits]()
        var steps=0
        while steps < requested.count, advance(iterator) {
            steps+=1
            let id=windowID(iterator)
            guard wanted.contains(id) else { continue }
            traits[id]=WindowServerTraits(parentID:parentID(iterator),attributes:attributes(iterator),tags:tags(iterator))
        }
        return traits
    }
}
