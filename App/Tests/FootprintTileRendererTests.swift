import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

final class FootprintTileRendererTests: XCTestCase {
    private func seconds(_ work: () -> Void) -> Double {
        let start = Date()
        work()
        return Date().timeIntervalSince(start)
    }

    func testACoastlineTileOverEuropeRendersQuickly() {
        let paris = Terrarium.tile(GeoPoint(latitude: 48.85, longitude: 2.35), zoom: 10)
        _ = FootprintTileRenderer.png(style: .coastline, zoom: 3, x: 4, y: 2, scale: 1, dark: false, terrain: nil)
        let elapsed = seconds {
            _ = FootprintTileRenderer.png(style: .coastline, zoom: 10, x: paris.x, y: paris.y, scale: 2, dark: false, terrain: nil)
        }
        XCTAssertLessThan(elapsed, 0.06)
    }

    func testAContourTileInTheMountainsRendersQuickly() {
        let terrain: [Double] = (0..<(256 * 256)).map { (index: Int) -> Double in
            let column = Double(index % 256), row = Double(index / 256)
            return column * 3.5 + row * 0.3
        }
        let kyoto = Terrarium.tile(GeoPoint(latitude: 35.0, longitude: 135.76), zoom: 13)
        let elapsed = seconds {
            _ = FootprintTileRenderer.png(style: .contours, zoom: 13, x: kyoto.x, y: kyoto.y, scale: 2, dark: false, terrain: terrain)
        }
        XCTAssertLessThan(elapsed, 0.5)
    }

    func testDarkSeaSitsClearlyBelowDarkLand() {
        let palette = FootprintTilePalette.make(dark: true)
        let luminance = { (color: UIColor) -> Double in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            let linear = { (value: CGFloat) -> Double in
                let v = Double(value)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        let land = luminance(palette.land), sea = luminance(palette.sea)
        XCTAssertGreaterThan((land + 0.05) / (sea + 0.05), 1.15)
    }

    func testContoursLetStreetsShowThroughAtCityZoom() {
        XCTAssertLessThan(FootprintTileMath.alpha(zoom: 13, stops: FootprintMapStyle.contours.alphaStops), 1)
    }

    func testATileMissingItsTerrainIsNotCached() {
        XCTAssertFalse(FootprintTileOverlay.cacheable(style: .contours, zoom: 12, terrainLoaded: false))
        XCTAssertTrue(FootprintTileOverlay.cacheable(style: .contours, zoom: 12, terrainLoaded: true))
        XCTAssertTrue(FootprintTileOverlay.cacheable(style: .contours, zoom: 5, terrainLoaded: false))
        XCTAssertTrue(FootprintTileOverlay.cacheable(style: .coastline, zoom: 12, terrainLoaded: false))
    }
}
