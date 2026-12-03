import SwiftUI

struct ArtworkMeshBackdrop: View {
    let colors: ArtworkColors

    var body: some View {
        ZStack {
            Color.black
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate * 0.25
                Canvas { context, size in
                    let p1 = CGPoint(x: size.width * (0.3 + 0.2 * sin(t)), y: size.height * (0.25 + 0.15 * cos(t)))
                    let p2 = CGPoint(x: size.width * (0.75 - 0.2 * cos(t * 0.8)), y: size.height * (0.65 + 0.15 * sin(t * 0.7)))
                    let p3 = CGPoint(x: size.width * 0.5, y: size.height * 0.85)

                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 90))
                        layer.fill(Path(ellipseIn: CGRect(x: p1.x - 180, y: p1.y - 180, width: 360, height: 360)), with: .color(colors.primary.opacity(0.72)))
                        layer.fill(Path(ellipseIn: CGRect(x: p2.x - 190, y: p2.y - 190, width: 380, height: 380)), with: .color(colors.secondary.opacity(0.60)))
                        layer.fill(Path(ellipseIn: CGRect(x: p3.x - 200, y: p3.y - 200, width: 400, height: 400)), with: .color(colors.tertiary.opacity(0.55)))
                    }
                }
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}
