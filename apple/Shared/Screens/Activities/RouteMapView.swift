import DomestiqueCore
import DomestiqueDesign
import MapKit
import SwiftUI

/// The route on a map (RouteMap.svelte), with a marker that follows the
/// charts' cursor. Real places go on Apple Maps. A made-up Zwift world sits
/// over open ocean or unrelated land, so a real map under it would mislead:
/// the route goes on Zwift's own map of the world instead, which the server
/// fetches from Zwift and keeps, or on the world's sea colour when there's no
/// image that lines up. Worlds that sit on the place they copy (London, New
/// York…) keep the real map.
struct RouteMapView: View {
    let route: [LatLng]
    let cursor: LatLng?
    let world: ZwiftWorld?
    let kind: SportKind
    let api: APIClient

    var body: some View {
        Group {
            if let world, !world.real {
                ZwiftWorldMap(route: route, cursor: cursor, world: world, kind: kind, api: api)
            } else {
                RealMap(route: route, cursor: cursor, kind: kind)
            }
        }
        .overlay(alignment: .topLeading) {
            if let world {
                HStack(spacing: Space.s1) {
                    Text("Zwift").dataLabel()
                    Text(world.name).font(.smallText).foregroundStyle(.ink)
                }
                .padding(.horizontal, Space.s2)
                .padding(.vertical, Space.s1)
                .background(.surfaceRaised, in: .rect(cornerRadius: Radius.s))
                .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(.line, lineWidth: RuleWidth.hairline))
                .padding(Space.s2)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(world.map { "Map of the route in Zwift's \($0.name)" } ?? "Map of the route")
    }
}

// MARK: - Apple Maps

private struct RealMap: View {
    let route: [LatLng]
    let cursor: LatLng?
    let kind: SportKind

    @State private var position: MapCameraPosition

    init(route: [LatLng], cursor: LatLng?, kind: SportKind) {
        self.route = route
        self.cursor = cursor
        self.kind = kind
        _position = State(initialValue: .rect(Self.fit(route)))
    }

    private var coords: [CLLocationCoordinate2D] { route.map(\.coordinate) }

    var body: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            // A casing in the page colour keeps the line readable on any tile.
            MapPolyline(coordinates: coords)
                .stroke(Color.bg.opacity(0.8), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: coords)
                .stroke(kind.color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if let first = coords.first {
                Annotation("Start", coordinate: first, anchor: .center) { RouteEnd(kind: kind, start: true) }
                    .annotationTitles(.hidden)
            }
            if let last = coords.last {
                Annotation("Finish", coordinate: last, anchor: .center) { RouteEnd(kind: kind, start: false) }
                    .annotationTitles(.hidden)
            }
            if let cursor {
                Annotation("Cursor", coordinate: cursor.coordinate, anchor: .center) { CursorDot() }
                    .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {
            MapScaleView()
            #if os(macOS)
            MapZoomStepper()
            #endif
        }
    }

    /// The route's bounds with a margin, so its ends sit inside the frame.
    static func fit(_ route: [LatLng]) -> MKMapRect {
        var rect = MKMapRect.null
        for p in route {
            let mp = MKMapPoint(p.coordinate)
            rect = rect.union(MKMapRect(origin: mp, size: MKMapSize(width: 0, height: 0)))
        }
        let pad = max(rect.width, rect.height) * 0.12
        return rect.insetBy(dx: -pad, dy: -pad)
    }
}

private extension LatLng {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lng) }
}

/// The start filled in the route's colour, the finish hollow.
private struct RouteEnd: View {
    let kind: SportKind
    let start: Bool

    var body: some View {
        Circle()
            .fill(start ? kind.color : Color.bg)
            .strokeBorder(kind.color, lineWidth: 2)
            .frame(width: 12, height: 12)
            .accessibilityLabel(start ? "Start" : "Finish")
    }
}

/// Where the charts' cursor is along the route.
private struct CursorDot: View {
    var body: some View {
        Circle()
            .fill(.signalMark)
            .strokeBorder(.bg, lineWidth: 2)
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }
}

// MARK: - Zwift's worlds

/// Zwift's map image of the world with the route drawn over it, framed on
/// the route. The image's corners (`map_corners`) place it: points map into
/// the image through its top-left, top-right and bottom-left corners, which
/// also covers the images drawn turned from north.
private struct ZwiftWorldMap: View {
    let route: [LatLng]
    let cursor: LatLng?
    let world: ZwiftWorld
    let kind: SportKind
    let api: APIClient

    var body: some View {
        if let corners = world.mapCorners, corners.count == 4 {
            AuthedImage(
                Endpoints.worldMapPath(slug: world.slug), api: api,
                failure: "Zwift's map of \(world.name) didn't load. The route is still in the charts below."
            ) { image, size in
                RouteCanvas(
                    route: route, cursor: cursor, kind: kind, background: Color(hex: world.background) ?? .surface,
                    image: (image, size), project: ImageProjection(corners: corners, size: size).point
                )
                .overlay(alignment: .bottomTrailing) {
                    Text("© Zwift")
                        .font(.monoSmall)
                        .foregroundStyle(.inkMuted)
                        .padding(.horizontal, Space.s1)
                        .background(.surfaceRaised.opacity(0.8))
                        .padding(Space.s1)
                }
            }
        } else {
            // No image lines up with this world: the route alone, on its sea.
            let midLat = route.isEmpty ? 0 : route.map(\.lat).reduce(0, +) / Double(route.count)
            let k = cos(midLat * .pi / 180)
            RouteCanvas(
                route: route, cursor: cursor, kind: kind, background: Color(hex: world.background) ?? .surface,
                image: nil, project: { CGPoint(x: $0.lng * k, y: -$0.lat) }
            )
        }
    }
}

/// Lat/lng to the image's pixels, from three of its placed corners.
private struct ImageProjection {
    let origin: CGPoint
    let e1: CGVector
    let e2: CGVector
    let size: CGSize

    init(corners: [LatLng], size: CGSize) {
        // x is longitude, y latitude; the corners run TL, TR, BR, BL.
        let tl = corners[0], tr = corners[1], bl = corners[3]
        origin = CGPoint(x: tl.lng, y: tl.lat)
        e1 = CGVector(dx: tr.lng - tl.lng, dy: tr.lat - tl.lat)
        e2 = CGVector(dx: bl.lng - tl.lng, dy: bl.lat - tl.lat)
        self.size = size
    }

    func point(_ p: LatLng) -> CGPoint {
        let dx = p.lng - origin.x, dy = p.lat - origin.y
        let det = e1.dx * e2.dy - e2.dx * e1.dy
        guard det != 0 else { return .zero }
        let u = (dx * e2.dy - e2.dx * dy) / det
        let v = (e1.dx * dy - dx * e1.dy) / det
        return CGPoint(x: u * size.width, y: v * size.height)
    }
}

/// Draws the route, and the image under it if there is one, scaled so the
/// route fills the frame with a margin.
private struct RouteCanvas: View {
    let route: [LatLng]
    let cursor: LatLng?
    let kind: SportKind
    let background: Color
    let image: (Image, CGSize)?
    /// Into the plane the image (if any) is drawn in, y down.
    let project: (LatLng) -> CGPoint

    var body: some View {
        let points = route.map(project)
        let cursorPoint = cursor.map(project)
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(background))
            guard let fit = Fit(points, in: size, margin: 28) else { return }
            if let (image, imageSize) = image {
                let r = CGRect(origin: fit.apply(.zero), size: CGSize(width: imageSize.width * fit.scale, height: imageSize.height * fit.scale))
                ctx.draw(image, in: r)
            }
            var line = Path()
            line.addLines(points.map(fit.apply))
            let round = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
            ctx.stroke(line, with: .color(Color.bg.opacity(0.8)), style: round)
            ctx.stroke(line, with: .color(kind.color), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if let first = points.first, let last = points.last {
                dot(ctx, fit.apply(last), r: 5, fill: .bg, stroke: kind.color)
                dot(ctx, fit.apply(first), r: 5, fill: kind.color, stroke: kind.color)
            }
            if let cursorPoint {
                dot(ctx, fit.apply(cursorPoint), r: 6, fill: .signalMark, stroke: .bg)
            }
        }
    }

    private func dot(_ ctx: GraphicsContext, _ p: CGPoint, r: CGFloat, fill: Color, stroke: Color) {
        let c = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(c, with: .color(fill))
        ctx.stroke(c, with: .color(stroke), lineWidth: 2)
    }

    /// Scale and offset from the plane into the view.
    private struct Fit {
        let scale: CGFloat
        let offset: CGPoint

        init?(_ points: [CGPoint], in size: CGSize, margin: CGFloat) {
            guard let first = points.first else { return nil }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let w = max(maxX - minX, 1e-9), h = max(maxY - minY, 1e-9)
            let s = min((size.width - 2 * margin) / w, (size.height - 2 * margin) / h)
            guard s.isFinite, s > 0 else { return nil }
            scale = s
            offset = CGPoint(x: size.width / 2 - (minX + w / 2) * s, y: size.height / 2 - (minY + h / 2) * s)
        }

        func apply(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * scale + offset.x, y: p.y * scale + offset.y)
        }
    }
}

private extension Color {
    /// "#0886e4", the server's colour for a world's sea.
    init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
