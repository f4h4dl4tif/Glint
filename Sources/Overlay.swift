import AppKit
import SwiftUI

enum Glow {
    static let cyan = Color(red: 0.35, green: 0.85, blue: 1.0)
    static let violet = Color(red: 0.62, green: 0.45, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.45, blue: 0.8)
    static let gradient = LinearGradient(colors: [cyan, violet, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let angular = AngularGradient(colors: [cyan, violet, pink, violet, cyan], center: .center)
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - Liquid Glass (macOS 26+)

enum GlassSupport {
    static var available: Bool { if #available(macOS 26, *) { return true } else { return false } }
}

/// A Liquid Glass surface filling the given shape. Only used when the glass theme is on.
struct GlassSurface<S: Shape>: View {
    let shape: S
    var body: some View {
        if #available(macOS 26, *) {
            // A faint violet tint keeps Glint's glow palette on the glass.
            Color.clear.glassEffect(.regular.tint(Glow.violet.opacity(0.14)), in: shape)
        } else {
            Color.clear
        }
    }
}

// MARK: - Panel (full-screen, transparent, click-through; mouse is handled by the event tap)

final class OverlayPanel: NSPanel {
    init(engine: Engine) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        let host = NSHostingView(rootView: OverlayView(e: engine))
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        contentView = host
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct OverlayView: View {
    @ObservedObject var e: Engine
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            switch e.mode {
            case .fan: FanView(e: e)
            case .palette: PaletteView(e: e)
            case .list: ListModeView(e: e)
            }
        }
        .frame(width: e.canvas.width, height: e.canvas.height, alignment: .topLeading)
    }
}

// MARK: - Icon tile

struct IconTile: View {
    let entry: AppEntry
    let size: CGFloat
    let selected: Bool
    var showBadge = true

    var body: some View {
        ZStack {
            if selected {
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .fill(.white.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.32, style: .continuous).strokeBorder(Glow.gradient, lineWidth: 1.4))
                    .shadow(color: Glow.violet.opacity(0.7), radius: 14)
                    .frame(width: size * 1.24, height: size * 1.24)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Image(nsImage: Catalog.shared.icon(for: entry))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(selected ? 0.4 : 0.22), radius: selected ? 8 : 4, y: selected ? 4 : 2)
            if showBadge {
                Text(Catalog.shared.badge(for: entry))
                    .font(.system(size: max(9, size * 0.19), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: max(15, size * 0.3), minHeight: max(15, size * 0.3))
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .overlay(Capsule().strokeBorder(selected ? AnyShapeStyle(Glow.gradient) : AnyShapeStyle(.white.opacity(0.3)), lineWidth: selected ? 1 : 0.5))
                    .offset(x: size * 0.42, y: size * 0.4)
            }
            if entry.isRunning {
                Circle().fill(.white.opacity(0.85)).frame(width: 4, height: 4)
                    .shadow(color: Glow.cyan, radius: 3)
                    .offset(y: size * 0.6)
            }
        }
        .scaleEffect(selected ? 1.12 : 1)
        .animation(.spring(response: 0.22, dampingFraction: 0.68), value: selected)
    }
}

// MARK: - Fan (radial, around the pointer)

struct FanView: View {
    @ObservedObject var e: Engine

    var body: some View {
        let L = e.layout
        let c = L.center
        ZStack(alignment: .topLeading) {
            // Glass disc
            Group {
                if e.glass {
                    ZStack {
                        GlassSurface(shape: Circle())
                        Circle().strokeBorder(.white.opacity(0.08), lineWidth: 1).padding(L.discRadius * 0.28)
                    }
                    .overlay(Circle().strokeBorder(Glow.angular.opacity(0.35), lineWidth: 1))
                } else {
                    ZStack {
                        VisualEffect()
                        RadialGradient(colors: [Glow.violet.opacity(0.10), .clear], center: .center, startRadius: 0, endRadius: L.discRadius)
                        Circle().strokeBorder(.white.opacity(0.05), lineWidth: 1).padding(L.discRadius * 0.28)
                    }
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Glow.angular.opacity(0.55), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 26, y: 10)
                }
            }
            .frame(width: L.discRadius * 2, height: L.discRadius * 2)
            .scaleEffect(e.shown ? 1 : 0.35)
            .opacity(e.shown ? 1 : 0)
            .animation(e.anim(0.34), value: e.shown)
            .animation(e.anim(0.3, damping: 0.85), value: L.discRadius)
            .position(c)

            // Beam from the hub to the selected app
            if let s = e.selected, L.frames.indices.contains(s) {
                let f = L.frames[s]
                Path { p in p.move(to: c); p.addLine(to: CGPoint(x: f.midX, y: f.midY)) }
                    .stroke(LinearGradient(colors: [Glow.cyan.opacity(0.0), Glow.violet.opacity(0.8)],
                                           startPoint: UnitPoint(x: c.x / max(e.canvas.width, 1), y: c.y / max(e.canvas.height, 1)),
                                           endPoint: UnitPoint(x: f.midX / max(e.canvas.width, 1), y: f.midY / max(e.canvas.height, 1))),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .shadow(color: Glow.violet, radius: 6)
                    .allowsHitTesting(false)
                    .animation(.spring(response: 0.2, dampingFraction: 0.8), value: s)
            }

            // Icons flying out from the pointer
            ForEach(Array(e.items.enumerated()), id: \.element.id) { i, item in
                let f = L.frames.indices.contains(i) ? L.frames[i] : CGRect(origin: c, size: .zero)
                IconTile(entry: item, size: e.iconSize, selected: e.selected == i)
                    .scaleEffect(e.shown ? 1 : 0.2)
                    .opacity(e.shown ? 1 : 0)
                    .position(e.shown ? CGPoint(x: f.midX, y: f.midY) : c)
                    .animation(e.anim(0.38, damping: 0.74, delay: Double(i) * 0.016), value: e.shown)
            }

            HubView(e: e)
                .frame(width: L.hubRadius * 2, height: L.hubRadius * 2)
                .scaleEffect(e.shown ? 1 : 0.3)
                .opacity(e.shown ? 1 : 0)
                .animation(e.anim(0.3), value: e.shown)
                .position(c)
        }
    }
}

struct HubView: View {
    @ObservedObject var e: Engine
    var body: some View {
        let name = e.selected.flatMap { e.items.indices.contains($0) ? e.items[$0].name : nil }
        ZStack {
            Circle().fill(.black.opacity(0.4))
            Circle().strokeBorder(Glow.angular, lineWidth: 1.3).opacity(0.85)
                .shadow(color: Glow.cyan.opacity(0.6), radius: 6)
            VStack(spacing: 1) {
                if !e.query.isEmpty {
                    Text(e.query.uppercased())
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(Glow.gradient)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                if let name {
                    Text(name)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                        .multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.6)
                } else if e.query.isEmpty {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Glow.gradient)
                    Text("type")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(8)
            .animation(.easeOut(duration: 0.1), value: name)
        }
    }
}

// MARK: - Palette (grid at the pointer)

struct PaletteView: View {
    @ObservedObject var e: Engine
    var body: some View {
        let L = e.layout
        let label = e.selected.flatMap { e.items.indices.contains($0) ? e.items[$0].name : nil }
        ZStack(alignment: .topLeading) {
            GlassCard(radius: 24, glass: e.glass)
                .frame(width: L.card.width, height: L.card.height)
                .scaleEffect(e.shown ? 1 : 0.9)
                .opacity(e.shown ? 1 : 0)
                .animation(e.anim(0.3), value: e.shown)
                .animation(e.anim(0.28, damping: 0.85), value: L.card)
                .position(x: L.card.midX, y: L.card.midY)

            ForEach(Array(e.items.enumerated()), id: \.element.id) { i, item in
                let f = L.frames.indices.contains(i) ? L.frames[i] : .zero
                IconTile(entry: item, size: e.iconSize, selected: e.selected == i)
                    .scaleEffect(e.shown ? 1 : 0.5)
                    .opacity(e.shown ? 1 : 0)
                    .position(x: f.midX, y: f.midY)
                    .animation(e.anim(0.32, damping: 0.75, delay: Double(i) * 0.012), value: e.shown)
            }

            HStack(spacing: 6) {
                if !e.query.isEmpty {
                    Text(e.query.uppercased()).font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(Glow.gradient)
                }
                Text(label ?? (e.query.isEmpty ? "Type to switch or launch" : ""))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(label == nil ? 0.5 : 0.92))
                    .lineLimit(1)
            }
            .opacity(e.shown ? 1 : 0)
            .animation(e.anim(0.3), value: e.shown)
            .position(L.center)
        }
    }
}

// MARK: - List (centered)

struct ListModeView: View {
    @ObservedObject var e: Engine
    var body: some View {
        let L = e.layout
        let iconS = max(22, e.iconSize * 0.58)
        ZStack(alignment: .topLeading) {
            GlassCard(radius: 20, glass: e.glass)
                .frame(width: L.card.width, height: L.card.height)
                .scaleEffect(e.shown ? 1 : 0.94)
                .opacity(e.shown ? 1 : 0)
                .animation(e.anim(0.3), value: e.shown)
                .animation(e.anim(0.26, damping: 0.88), value: L.card)
                .position(x: L.card.midX, y: L.card.midY)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Glow.gradient).font(.system(size: 16, weight: .semibold))
                Text(e.query.isEmpty ? "Type an app name…" : e.query)
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(e.query.isEmpty ? 0.45 : 0.95))
                Spacer()
            }
            .padding(.horizontal, 22)
            .frame(width: L.card.width)
            .opacity(e.shown ? 1 : 0)
            .position(L.center)

            Rectangle().fill(Glow.gradient).opacity(0.35)
                .frame(width: max(0, L.card.width - 28), height: 1)
                .position(x: L.card.midX, y: L.card.minY + 54)
                .opacity(e.shown ? 1 : 0)

            ForEach(Array(e.items.prefix(L.frames.count).enumerated()), id: \.element.id) { i, item in
                let f = L.frames[i]
                let sel = e.selected == i
                HStack(spacing: 12) {
                    Image(nsImage: Catalog.shared.icon(for: item)).resizable().interpolation(.high).frame(width: iconS, height: iconS)
                    Text(item.name).font(.system(size: 14, weight: sel ? .semibold : .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95)).lineLimit(1)
                    Spacer()
                    if item.isRunning { Circle().fill(Glow.cyan).frame(width: 5, height: 5) }
                    Text(Catalog.shared.badge(for: item))
                        .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 22, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.1)))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                }
                .padding(.horizontal, 12)
                .frame(width: f.width, height: f.height)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(sel ? AnyShapeStyle(Glow.gradient.opacity(0.28)) : AnyShapeStyle(.clear))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(sel ? AnyShapeStyle(Glow.gradient) : AnyShapeStyle(.clear), lineWidth: 1))
                )
                .animation(.spring(response: 0.2, dampingFraction: 0.85), value: sel)
                .opacity(e.shown ? 1 : 0)
                .offset(y: e.shown ? 0 : 8)
                .position(x: f.midX, y: f.midY)
                .animation(e.anim(0.3, damping: 0.85, delay: Double(i) * 0.015), value: e.shown)
            }
        }
    }
}

struct GlassCard: View {
    let radius: CGFloat
    var glass = false
    var body: some View {
        if glass {
            GlassSurface(shape: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Glow.gradient.opacity(0.35), lineWidth: 1))
        } else {
            plain
        }
    }
    private var plain: some View {
        ZStack {
            VisualEffect()
            LinearGradient(colors: [.white.opacity(0.08), .clear], startPoint: .top, endPoint: .bottom)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Glow.gradient.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}
