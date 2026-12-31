import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light))
        })
    }
    static let jade = adaptive(0x067967, 0x63D6B8)
    static let ocean = adaptive(0x2878B3, 0x73C9F2)
    static let ochre = adaptive(0xBD7115, 0xF5BF63)
    static let iris = adaptive(0x7761B9, 0xB5A4ED)
    static let ink = adaptive(0x1C3030, 0xECF7F6)
    static let muted = adaptive(0x617373, 0xACC0C1)
    static let paper = adaptive(0xF6F8F7, 0x171D1E)
    static let rail = adaptive(0xEDF2F0, 0x202829)
    static let tile = adaptive(0xFFFFFF, 0x273031)
    static let line = adaptive(0xDDE6E3, 0x3B484A)
}

// Two hinged leaves. The same mark is used by the app icon and sidebar.
struct Mark: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 100
            ctx.scaleBy(x: s, y: s)
            let block = Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100), cornerRadius: 24)
            ctx.fill(block, with: .linearGradient(Gradient(colors: [Color(hex: 0x25AC91), Color(hex: 0x006052)]),
                                                  startPoint: .zero, endPoint: CGPoint(x: 72,y: 103)))
            for left in [true, false] {
                let side: CGFloat = left ? 1 : -1
                func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: 50 + side * (x-50), y: y) }
                let panel = Path { path in
                    path.move(to: p(46, 23)); path.addLine(to: p(23, 34))
                    path.addQuadCurve(to: p(18, 43), control: p(18, 36))
                    path.addLine(to: p(18, 76)); path.addQuadCurve(to: p(25, 80), control: p(18, 83))
                    path.addLine(to: p(46, 70)); path.closeSubpath()
                }
                ctx.fill(panel, with: .color(Color(hex: left ? 0xFAFFF6 : 0xAFEED6)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: 61, y: 47, width: 9, height: 9)), with: .color(Color(hex: 0x047C69)))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct Landscape: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { ctx, size in
            let dark = scheme == .dark
            let w = size.width, h = size.height
            let s = min(w / 620, h / 200)
            let base = dark ? Color(hex: 0x193F40) : Color(hex: 0xD9EEE6)
            let sky = dark ? Color(hex: 0x325561) : Color(hex: 0xFFEAC8)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [base, base, sky]),
                                           startPoint: .zero, endPoint: CGPoint(x: w, y: h * 0.5)))
            ctx.translateBy(x: w-620*s, y: h-200*s)
            ctx.scaleBy(x: s, y: s)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x, y: y) }
            let sun = dark ? Color(hex: 0xD0E1E7) : Color(hex: 0xFFC071)
            for (r,a) in [(55.0,0.10),(42.0,0.16),(30.0,0.95)] {
                ctx.fill(Path(ellipseIn: .init(x: 507-r,y: 62-r,width: r*2,height: r*2)), with: .color(sun.opacity(a)))
            }
            let ridges: [[CGFloat]] = [
                [126,119,106,85,92,72,85,82,94,71,57,72,60,56],
                [133,128,124,107,100,108,97,77,87,95,90,78,83,76],
                [152,145,141,136,128,125,118,127,120,114,110,94,106,95]
            ]
            let tones: [UInt32] = dark ? [0x496374,0x334E5F,0x213E4D] : [0xB5CEC0,0x90B7AD,0x548F85]
            for (n, ys) in ridges.enumerated() {
                let ridge = Path { path in
                    path.move(to: p(200,200))
                    for (i,y) in ys.enumerated() { path.addLine(to: p(200+CGFloat(i)*35,y)) }
                    path.addLine(to: p(660,205)); path.closeSubpath()
                }
                ctx.fill(ridge, with: .color(Color(hex: tones[n])))
            }
            for (x, height) in [(283.0,32.0),(300,48),(315,30),(565,31),(580,51),(593,45),(611,65),(620,36)] {
                let tree = Path { path in
                    path.move(to: p(x,131-height))
                    for k in 1...3 {
                        let f = CGFloat(k)
                        path.addLine(to: p(x+height*(0.075+f*0.036),131-height*(0.7-0.23*f)))
                        path.addLine(to: p(x+height*0.04,131-height*(0.75-0.23*f)))
                    }
                    path.addLine(to: p(x,135))
                    for k in (1...3).reversed() {
                        let f = CGFloat(k)
                        path.addLine(to: p(x-height*0.04,131-height*(0.75-0.23*f)))
                        path.addLine(to: p(x-height*(0.075+f*0.036),131-height*(0.7-0.23*f)))
                    }
                    path.closeSubpath()
                }
                ctx.fill(tree, with: .color(Color(hex: dark ? 0x162F3A : 0x427E78)))
            }
            ctx.fill(Path(CGRect(x: 190,y: 131,width: 430,height: 76)),
                     with: .linearGradient(Gradient(colors: dark ? [Color(hex: 0x3A565D),Color(hex: 0x172F37)] :
                                                        [Color(hex: 0xB9D5CB),Color(hex: 0x83AEA5)]),
                                           startPoint: p(0,131), endPoint: p(0,200)))
            ctx.fill(Path(CGRect(x: 160, y: 0, width: 325, height: 201)),
                     with: .linearGradient(Gradient(stops: [.init(color: base, location: 0),
                                                              .init(color: base.opacity(0.93), location: 0.26),
                                                              .init(color: base.opacity(0), location: 1)]),
                                           startPoint: p(164,0), endPoint: p(460,0)))
            ctx.translateBy(x: 282, y: 62)
            drawCar(in: &ctx)
        }
        .accessibilityHidden(true)
    }
}

private func drawCar(in ctx: inout GraphicsContext) {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x, y: y) }
    func fill(_ path: Path, _ color: UInt32) { ctx.fill(path, with: .color(Color(hex: color))) }
    func line(_ path: Path, _ color: UInt32, _ weight: CGFloat) {
        ctx.stroke(path, with: .color(Color(hex: color)), style: StrokeStyle(lineWidth: weight, lineCap: .round))
    }
    func polygon(_ points: [(CGFloat,CGFloat)]) -> Path {
        Path { path in
            for (i,pt) in points.enumerated() {
                if i == 0 { path.move(to:p(pt.0,pt.1)) } else { path.addLine(to:p(pt.0,pt.1)) }
            }
        }
    }
    ctx.drawLayer { layer in
        layer.addFilter(.blur(radius: 4))
        layer.fill(Path(ellipseIn: CGRect(x: 5,y: 101,width: 304,height: 11)), with: .color(.black.opacity(0.42)))
    }
    let body = Path { b in
        b.move(to: p(8,84)); b.addQuadCurve(to:p(13,65),control:p(6,70))
        b.addCurve(to:p(84,40),control1:p(26,52),control2:p(59,48))
        b.addCurve(to:p(161,9),control1:p(118,17),control2:p(135,10))
        b.addCurve(to:p(283,42),control1:p(213,5),control2:p(245,26))
        b.addLine(to:p(298,43)); b.addLine(to:p(295,49)); b.addLine(to:p(300,62)); b.addLine(to:p(299,74))
        b.addQuadCurve(to:p(302,86),control:p(307,79))
        b.addLine(to:p(277,96)); b.addLine(to:p(44,97)); b.addLine(to:p(12,93)); b.closeSubpath()
    }
    ctx.fill(body, with: .linearGradient(Gradient(stops: [
        .init(color: Color(hex: 0xE8F0F0), location: 0), .init(color: .white, location: 0.39),
        .init(color: Color(hex: 0xB3C3C7), location: 0.48), .init(color: Color(hex: 0xE2E9E9), location: 0.67),
        .init(color: Color(hex: 0x8DA3AA), location: 0.91), .init(color: Color(hex: 0x6A8289), location: 1)
    ]),startPoint:p(128,8),endPoint:p(135,99)))
    line(body,0x647A7F,0.8)
    let canopy = Path { b in
        b.move(to:p(86,40)); b.addCurve(to:p(163,9),control1:p(122,15),control2:p(139,10))
        b.addCurve(to:p(276,39),control1:p(208,6),control2:p(237,21))
        b.addCurve(to:p(107,44),control1:p(241,40),control2:p(151,47))
        b.closeSubpath()
    }
    ctx.fill(canopy, with: .linearGradient(Gradient(colors: [Color(hex:0x7893A0),Color(hex:0x192C38),Color(hex:0x425964)]),
                                          startPoint:p(130,8),endPoint:p(146,49)))
    line(canopy,0x182731,2.1)
    fill(polygon([(88,40),(118,23),(145,14),(104,41)]),0x91A6A9)
    fill(polygon([(155,12),(162,11),(169,44),(159,44)]),0x132734)
    fill(polygon([(212,16),(217,18),(238,41),(232,42)]),0x182834)
    fill(polygon([(241,27),(281,40),(258,39)]),0x263B43)
    line(polygon([(99,44),(94,58),(97,85),(160,85),(161,45)]),0x899DA2,0.85)
    line(polygon([(161,85),(216,84),(226,63),(230,43)]),0x82969B,0.8)
    line(polygon([(97,80),(185,79),(217,73)]),0xEDF2F2,1.15)
    for x: CGFloat in [144,211] { line(polygon([(x,51),(x+9,50.6)]),0x2E4147,2) }
    fill(polygon([(108,45),(101,38),(109,35),(118,38),(120,44)]),0x192D38)
    line(polygon([(104,38),(112,37),(117,40)]),0xEAF0F1,2.6)
    fill(polygon([(15,65),(24,58),(46,55),(37,62),(25,66)]),0x2C454F)
    line(polygon([(18,64),(28,60),(41,57)]),0xF6FFFC,1.8)
    fill(polygon([(13,79),(23,79),(27,88),(15,86)]),0x263942)
    fill(polygon([(271,50),(296,50),(300,59),(282,57)]),0x7E3036)
    line(polygon([(278,52),(296,53)]),0xFF6354,2.1)
    fill(polygon([(9,88),(33,91),(274,90),(303,81),(301,90),(274,99),(35,99),(12,94)]),0x233338)
    for x: CGFloat in [62,248] {
        for (radius,c) in [(26.5,UInt32(0x213138)),(23.0,0x101B21),(17.0,0x778A92),(15.8,0x24343F)] {
            fill(Path(ellipseIn: CGRect(x:x-radius,y:84-radius,width:radius*2,height:radius*2)),c)
        }
        for k in 0..<10 {
            let a = Double(k) * Double.pi / 5
            func point(_ r: CGFloat, _ delta: CGFloat) -> CGPoint { p(x + r*cos(a+delta),84+r*sin(a+delta)) }
            let spoke = Path { b in
                b.move(to:point(3,0)); b.addLine(to:point(15.5,0.13)); b.addLine(to:point(15.5,0.4))
                b.addLine(to:point(7,0.23)); b.closeSubpath()
            }
            fill(spoke,0x95A8AD)
        }
        fill(Path(ellipseIn: CGRect(x:x-4,y:80,width:8,height:8)),0xBECACE)
        fill(Path(ellipseIn: CGRect(x:x-2.5,y:81.5,width:5,height:5)),0x394B56)
    }
}
