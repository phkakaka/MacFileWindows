import Foundation
import UniformTypeIdentifiers

enum FileSortColumn: String, CaseIterable, Sendable {
    case name
    case dateModified
    case kind
    case size
}

struct FileSortDescriptor: Equatable, Sendable {
    var column: FileSortColumn
    var ascending: Bool

    static let `default` = FileSortDescriptor(column: .name, ascending: true)
}

struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isHidden: Bool
    let isPackage: Bool
    let isSymbolicLink: Bool
    let size: Int64?
    let dateModified: Date?
    let kindDescription: String

    var id: URL { url }

    /// 目录（且非 App/Package 包）在排序时视为文件夹始终置顶
    var isFolderForSorting: Bool {
        isDirectory && !isPackage
    }

    var formattedSize: String {
        if isFolderForSorting {
            return "--"
        }
        guard let size else { return "--" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    static func sort(_ items: [FileItem], by descriptor: FileSortDescriptor) -> [FileItem] {
        items.sorted { lhs, rhs in
            // 核心规则：文件夹始终排在文件之前，不受升降序影响
            if lhs.isFolderForSorting != rhs.isFolderForSorting {
                return lhs.isFolderForSorting && !rhs.isFolderForSorting
            }

            let comparison: ComparisonResult
            switch descriptor.column {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .dateModified:
                let lDate = lhs.dateModified ?? .distantPast
                let rDate = rhs.dateModified ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let kindCmp = lhs.kindDescription.localizedStandardCompare(rhs.kindDescription)
                comparison = kindCmp == .orderedSame
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : kindCmp
            case .size:
                let lSize = lhs.size ?? -1
                let rSize = rhs.size ?? -1
                if lSize == rSize {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lSize < rSize ? .orderedAscending : .orderedDescending
                }
            }

            if descriptor.ascending {
                return comparison == .orderedAscending
            } else {
                return comparison == .orderedDescending
            }
        }
    }
}
