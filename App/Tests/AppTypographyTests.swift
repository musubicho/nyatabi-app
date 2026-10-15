import SwiftUI
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class AppTypographyTests: XCTestCase {
    func testStandardSizesContinueFollowingTheRequestedSize() {
        for category in [UIContentSizeCategory.extraSmall, .large, .extraExtraExtraLarge] {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            let expected = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
            XCTAssertEqual(UIFont.appPreferredFont(forTextStyle: .body, compatibleWith: traits).pointSize, expected.pointSize)
        }
        let small = UIFont.appPreferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraSmall))
        let large = UIFont.appPreferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        XCTAssertLessThan(small.pointSize, large.pointSize)
    }

    func testAccessibilityRequestsStopAtTheLargestStandardSize() {
        let limit = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        for category in [UIContentSizeCategory.accessibilityMedium, .accessibilityExtraExtraExtraLarge] {
            let request = UITraitCollection(preferredContentSizeCategory: category)
            for style in [UIFont.TextStyle.body, .caption1, .largeTitle] {
                XCTAssertEqual(UIFont.appPreferredFont(forTextStyle: style, compatibleWith: request).pointSize,
                               UIFont.preferredFont(forTextStyle: style, compatibleWith: limit).pointSize)
            }
        }
    }

    func testCustomFontAndSpacingMetricsUseTheSameCap() {
        let limit = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        let request = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let metrics = UIFontMetrics(forTextStyle: .body)
        let base = UIFont.monospacedDigitSystemFont(ofSize: 17, weight: .bold)
        XCTAssertEqual(metrics.appScaledFont(for: base, compatibleWith: request).pointSize, metrics.scaledFont(for: base, compatibleWith: limit).pointSize)
        XCTAssertEqual(metrics.appScaledValue(for: 28, compatibleWith: request), metrics.scaledValue(for: 28, compatibleWith: limit))
        XCTAssertLessThanOrEqual(metrics.appScaledFont(for: base, maximumPointSize: 20, compatibleWith: request).pointSize, 20)
    }

    func testWeightedFontsScaleOnlyOnce() {
        let traits = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        traits.performAsCurrent {
            XCTAssertEqual(UIFont.preferredFont(.body, weight: .semibold).pointSize, UIFont.appPreferredFont(forTextStyle: .body).pointSize)
        }
    }

    func testCappingPreservesOtherTraits() {
        let source = UITraitCollection(traitsFrom: [UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge),
                                                  UITraitCollection(userInterfaceStyle: .dark), UITraitCollection(layoutDirection: .rightToLeft)])
        let capped = AppTypography.traits(source)
        XCTAssertEqual(capped.preferredContentSizeCategory, .extraExtraExtraLarge)
        XCTAssertEqual(capped.userInterfaceStyle, .dark)
        XCTAssertEqual(capped.layoutDirection, .rightToLeft)
    }

    func testRichChatTextUsesTheCapEvenWithUnclampedInputTraits() throws {
        let request = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let limit = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        let oversized = ChatText.markdown("A readable message", color: .label, traits: request)
        let capped = ChatText.markdown("A readable message", color: .label, traits: limit)
        let actual = try XCTUnwrap(oversized.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        let expected = try XCTUnwrap(capped.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(actual.pointSize, expected.pointSize)
    }

    func testSceneTracksLiveChangesAboveAndBelowTheCap() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = UIApplication.shared.preferredContentSizeCategory
        let policy = AppTypographyScene(scene)
        defer {
            NotificationCenter.default.post(name: UIContentSizeCategory.didChangeNotification, object: nil,
                                            userInfo: [UIContentSizeCategory.newValueUserInfoKey: original.rawValue])
            withExtendedLifetime(policy) {}
        }
        for (requested, expected) in [(UIContentSizeCategory.accessibilityExtraExtraExtraLarge, UIContentSizeCategory.extraExtraExtraLarge), (.small, .small)] {
            NotificationCenter.default.post(name: UIContentSizeCategory.didChangeNotification, object: nil,
                                            userInfo: [UIContentSizeCategory.newValueUserInfoKey: requested.rawValue])
            XCTAssertEqual(scene.traitCollection.preferredContentSizeCategory, expected)
        }
    }
}
