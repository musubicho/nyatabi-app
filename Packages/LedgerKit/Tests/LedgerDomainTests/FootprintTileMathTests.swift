import CoreGraphics
import Foundation
import LedgerDomain
import Testing

@Test func aPointLandsInsideItsOwnTile() {
    let kyoto = GeoPoint(latitude: 35.0, longitude: 135.76)
    let tile = Terrarium.tile(kyoto, zoom: 12)
    let pixel = FootprintTileMath.pixel(kyoto, zoom: 12, x: tile.x, y: tile.y, size: 256)
    #expect((0..<256).contains(pixel.x))
    #expect((0..<256).contains(pixel.y))
    let east = FootprintTileMath.pixel(kyoto, zoom: 12, x: tile.x + 1, y: tile.y, size: 256)
    #expect(abs(east.x - (pixel.x - 256)) < 0.001)
}

@Test func tileBoundsRoundTripThroughThePixelMath() {
    let bounds = FootprintTileMath.bounds(zoom: 5, x: 28, y: 12)
    let northWest = FootprintTileMath.pixel(GeoPoint(latitude: bounds.maxLatitude, longitude: bounds.minLongitude), zoom: 5, x: 28, y: 12, size: 256)
    let southEast = FootprintTileMath.pixel(GeoPoint(latitude: bounds.minLatitude, longitude: bounds.maxLongitude), zoom: 5, x: 28, y: 12, size: 256)
    #expect(abs(northWest.x) < 0.01 && abs(northWest.y) < 0.01)
    #expect(abs(southEast.x - 256) < 0.01 && abs(southEast.y - 256) < 0.01)
}

@Test func theZoomFollowsTheVisibleSpan() {
    #expect(abs(FootprintTileMath.zoom(longitudeDelta: 360, width: 256) - 0) < 0.001)
    #expect(abs(FootprintTileMath.zoom(longitudeDelta: 360.0 / 1024, width: 402) - log2(1024 * 402 / 256)) < 0.001)
}

@Test func contourIntervalsTightenAsYouZoomIn() {
    #expect(FootprintTileMath.contourInterval(zoom: 8) == 200)
    #expect(FootprintTileMath.contourInterval(zoom: 10) == 100)
    #expect(FootprintTileMath.contourInterval(zoom: 12) == 50)
    #expect(FootprintTileMath.contourInterval(zoom: 14) == 20)
}

@Test func dotGridLinesUpAcrossNeighbouringTiles() {
    let left = FootprintTileMath.dots(zoom: 6, x: 10, y: 20, size: 256, spacing: 10)
    let right = FootprintTileMath.dots(zoom: 6, x: 11, y: 20, size: 256, spacing: 10)
    let leftRows = Set(left.map(\.y)), rightRows = Set(right.map(\.y))
    #expect(leftRows == rightRows)
    let lastLeft = left.filter { $0.y == left[0].y }.map(\.x).max() ?? 0
    let firstRight = right.filter { $0.y == left[0].y }.map(\.x).min() ?? 0
    #expect(abs((firstRight + 256) - lastLeft - 10) < 0.001)
}

@Test func paperStaysHalfVisibleThroughCityZoom() {
    let stops: [(zoom: Double, alpha: Double)] = [(10, 1), (12, 0.6), (14, 0.6), (16, 0)]
    #expect(FootprintTileMath.alpha(zoom: 6, stops: stops) == 1)
    #expect(abs(FootprintTileMath.alpha(zoom: 11, stops: stops) - 0.8) < 0.0001)
    #expect(FootprintTileMath.alpha(zoom: 13, stops: stops) == 0.6)
    #expect(abs(FootprintTileMath.alpha(zoom: 15, stops: stops) - 0.3) < 0.0001)
    #expect(FootprintTileMath.alpha(zoom: 17, stops: stops) == 0)
}

@Test func theDeepestZoomThatStillShowsAnAlpha() {
    let stops: [(zoom: Double, alpha: Double)] = [(10, 1), (12, 0.6), (14, 0.6), (16, 0)]
    #expect(FootprintTileMath.deepestZoom(showing: 0.6, stops: stops) == 14)
    #expect(FootprintTileMath.deepestZoom(showing: 1, stops: [(13, 1), (16, 0)]) == 13)
}
