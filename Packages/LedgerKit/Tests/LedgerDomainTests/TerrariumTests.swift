import LedgerDomain
import Testing

@Test func terrariumPixelsDecodeToMetres() {
    #expect(Terrarium.elevation(red: 128, green: 0, blue: 0) == 0)
    #expect(Terrarium.elevation(red: 128, green: 100, blue: 128) == 100.5)
    #expect(Terrarium.elevation(red: 127, green: 255, blue: 0) == -1)
}

@Test func kyotoFallsInTheKnownZoomTwelveTile() {
    let tile = Terrarium.tile(GeoPoint(latitude: 35.0, longitude: 135.76), zoom: 12)
    #expect(tile == Terrarium.Tile(zoom: 12, x: 3592, y: 1622))
}

@Test func aBoundingBoxListsEveryTileItTouches() {
    let tiles = Terrarium.tiles(minLatitude: 34.92, minLongitude: 135.64, maxLatitude: 35.08, maxLongitude: 135.84, zoom: 12)
    #expect(tiles.count == 9)
    #expect(Set(tiles.map(\.x)) == [3591, 3592, 3593])
    #expect(Set(tiles.map(\.y)) == [1621, 1622, 1623])
}

@Test func theZoomKeepsTheTileCountSmall() {
    #expect(Terrarium.zoom(minLatitude: 34.92, minLongitude: 135.64, maxLatitude: 35.08, maxLongitude: 135.84, maxTiles: 16) == 12)
    #expect(Terrarium.zoom(minLatitude: 30, minLongitude: 128, maxLatitude: 46, maxLongitude: 146, maxTiles: 16) <= 6)
}

@Test func theTileURLFollowsTheTerrariumLayout() {
    #expect(Terrarium.Tile(zoom: 12, x: 3592, y: 1622).url.absoluteString == "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/3592/1622.png")
}

@Test func tileCountIsComputedWithoutListingTiles() {
    #expect(Terrarium.tileCount(minLatitude: 34.92, minLongitude: 135.64, maxLatitude: 35.08, maxLongitude: 135.84, zoom: 12) == 9)
    #expect(Terrarium.tileCount(minLatitude: 20, minLongitude: -10, maxLatitude: 60, maxLongitude: 150, zoom: 13) > 1_000_000)
}

@Test func tilesPastTheAntimeridianStayInsideTheWorld() {
    let tiles = Terrarium.tiles(minLatitude: 20, minLongitude: 140, maxLatitude: 40, maxLongitude: 205, zoom: 3)
    #expect(tiles.allSatisfy { (0..<8).contains($0.x) && (0..<8).contains($0.y) })
    #expect(Terrarium.tileCount(minLatitude: -89, minLongitude: -400, maxLatitude: 89, maxLongitude: 400, zoom: 2) == 16)
}
