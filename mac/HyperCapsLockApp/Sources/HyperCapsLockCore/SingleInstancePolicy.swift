import Foundation

/// 同じアプリがすでに動いているとき、新しい起動を譲るかどうか。
public enum SingleInstancePolicy {
    /// 自分以外のプロセスがあれば、その先頭を返す。
    public static func existingProcessID(otherProcessIDs: [Int32], currentProcessID: Int32) -> Int32? {
        otherProcessIDs.first { $0 != currentProcessID }
    }

    public static func shouldYield(otherProcessIDs: [Int32], currentProcessID: Int32) -> Bool {
        existingProcessID(otherProcessIDs: otherProcessIDs, currentProcessID: currentProcessID) != nil
    }
}
