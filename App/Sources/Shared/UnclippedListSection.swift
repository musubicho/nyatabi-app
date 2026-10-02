import UIKit

extension NSCollectionLayoutSection {
    // insetGrouped masks a section's first and last cells with its own corner radius, cutting cards that cells draw themselves
    static func unclippedList(placedLike grouped: NSCollectionLayoutSection, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        var plain = UICollectionLayoutListConfiguration(appearance: .plain)
        plain.backgroundColor = .clear
        plain.showsSeparators = false
        let section = list(using: plain, layoutEnvironment: environment)
        section.contentInsetsReference = grouped.contentInsetsReference
        section.contentInsets = grouped.contentInsets
        return section
    }
}
