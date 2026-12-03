// PSD para PNG — ilha lateral que aparece ao arrastar arquivos até a borda da tela.
// Exporta o PSD inteiro ou, se ele tiver pranchetas, um PNG por prancheta.
import SwiftUI
import AppKit
import ImageIO
import QuartzCore
import ServiceManagement
import UniformTypeIdentifiers

extension Color {
    static let brand = Color(red: 0.24, green: 0.48, blue: 1.0)
}

// MARK: - Leitor de pranchetas

/// Lê nome e retângulo de cada prancheta direto da seção de camadas do PSD/PSB.
enum ArtboardReader {
    struct Board { let name: String; let rect: CGRect }
    struct Info { let canvas: CGSize; let boards: [Board] }
    private struct Bad: Error {}

    private static let wideKeys: Set<String> = ["LMsk", "Lr16", "Lr32", "Layr", "Mt16", "Mt32", "Mtrn",
                                                "Alph", "FMsk", "lnk2", "FEid", "FXid", "PxSD"]

    static func read(_ url: URL) -> Info? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return data.withUnsafeBytes { raw in try? parse(raw) }
    }

    private static func parse(_ b: UnsafeRawBufferPointer) throws -> Info {
        func u8(_ p: Int) throws -> Int {
            guard p >= 0 && p < b.count else { throw Bad() }
            return Int(b[p])
        }
        func u16(_ p: Int) throws -> Int { try u8(p) << 8 | u8(p + 1) }
        func u32(_ p: Int) throws -> Int { try u16(p) << 16 | u16(p + 2) }
        func u64(_ p: Int) throws -> Int {
            let hi = try u32(p)
            let lo = try u32(p + 4)
            guard hi < 0x7fff_ffff else { throw Bad() }
            return hi << 32 | lo
        }
        func slice(_ p: Int, _ n: Int) throws -> [UInt8] {
            guard p >= 0, n >= 0, p + n <= b.count else { throw Bad() }
            return Array(b[p..<(p + n)])
        }
        func tag(_ p: Int) throws -> String { String(decoding: try slice(p, 4), as: UTF8.self) }

        guard try tag(0) == "8BPS" else { throw Bad() }
        let psb = try u16(4) == 2
        let height = try u32(14)
        let width = try u32(18)
        let canvas = CGSize(width: width, height: height)
        let lw = psb ? 8 : 4
        func len(_ p: Int) throws -> Int {
            if psb { return try u64(p) }
            return try u32(p)
        }

        var pos = 26
        pos += try u32(pos) + 4                       // dados de modo de cor
        pos += try u32(pos) + 4                       // recursos de imagem
        let layerMaskLen = try len(pos); pos += lw
        guard layerMaskLen > 0 else { return Info(canvas: canvas, boards: []) }
        let layerInfoLen = try len(pos); pos += lw
        guard layerInfoLen > 0 else { return Info(canvas: canvas, boards: []) }
        var count = try u16(pos); pos += 2
        if count >= 0x8000 { count = 0x10000 - count }

        var boards: [Board] = []
        for _ in 0..<count {
            pos += 16                                  // top, left, bottom, right
            let channels = try u16(pos); pos += 2
            pos += channels * (2 + lw)
            pos += 12                                  // assinatura, blend, opacidade, flags
            let extra = try u32(pos); pos += 4
            let end = pos + extra
            var p = pos
            p += try u32(p) + 4                        // máscara
            p += try u32(p) + 4                        // blending ranges
            let nameLen = try u8(p)
            var name = String(bytes: try slice(p + 1, nameLen), encoding: .macOSRoman) ?? ""
            p += ((1 + nameLen + 3) / 4) * 4

            var rect: CGRect?
            while p + 12 <= end {
                let sig = try tag(p)
                guard sig == "8BIM" || sig == "8B64" else { p += 1; continue }
                let key = try tag(p + 4)
                let blockLen: Int
                let start: Int
                if psb && wideKeys.contains(key) {
                    blockLen = try u64(p + 8); start = p + 16
                } else {
                    blockLen = try u32(p + 8); start = p + 12
                }
                if key == "luni", blockLen >= 4 {
                    let chars = try u32(start)
                    let raw = try slice(start + 4, min(chars * 2, blockLen - 4))
                    if let s = String(bytes: raw, encoding: .utf16BigEndian) {
                        name = s.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"))
                    }
                } else if key == "artb" || key == "artd" || key == "abdd" {
                    if let r = artboardRect(try slice(start, blockLen)) { rect = r }
                }
                p = start + blockLen
            }
            if let rect { boards.append(Board(name: name, rect: rect)) }
            pos = end
        }

        let w = CGFloat(width), h = CGFloat(height)
        let clamped = boards.compactMap { board -> Board? in
            let l = max(0, board.rect.minX.rounded()), t = max(0, board.rect.minY.rounded())
            let r = min(w, board.rect.maxX.rounded()), btm = min(h, board.rect.maxY.rounded())
            guard r > l, btm > t else { return nil }
            return Board(name: board.name, rect: CGRect(x: l, y: t, width: r - l, height: btm - t))
        }
        return Info(canvas: canvas, boards: clamped)
    }

    private static func artboardRect(_ block: [UInt8]) -> CGRect? {
        guard let i = find(block, Array("artboardRect".utf8), from: 0) else { return nil }
        var v: [Double] = []
        for key in ["Top ", "Left", "Btom", "Rght"] {
            guard let j = find(block, Array((key + "doub").utf8), from: i), j + 16 <= block.count else { return nil }
            var bits: UInt64 = 0
            for k in 0..<8 { bits = bits << 8 | UInt64(block[j + 8 + k]) }
            v.append(Double(bitPattern: bits))
        }
        return CGRect(x: v[1], y: v[0], width: v[3] - v[1], height: v[2] - v[0])
    }

    private static func find(_ hay: [UInt8], _ needle: [UInt8], from: Int) -> Int? {
        guard !needle.isEmpty, needle.count <= hay.count else { return nil }
        var i = from
        while i + needle.count <= hay.count {
            if hay[i..<(i + needle.count)].elementsEqual(needle) { return i }
            i += 1
        }
        return nil
    }
}

enum FileNames {
    static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var out = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while out.hasPrefix(".") { out.removeFirst() }
        return out.isEmpty ? "Prancheta" : String(out.prefix(120))
    }

    static func unique(_ base: String, _ used: inout Set<String>) -> String {
        var name = base
        var n = 2
        while used.contains(name.lowercased()) { name = "\(base) \(n)"; n += 1 }
        used.insert(name.lowercased())
        return name
    }
}

// MARK: - Conversão

enum Outcome {
    case file(URL)
    case folder(URL, Int)
    case failed(String)
}

struct ConversionItem: Identifiable {
    let id = UUID()
    let source: URL
    var outcome: Outcome?

    var title: String {
        switch outcome {
        case .file(let u)?: return u.lastPathComponent
        case .folder(let u, _)?: return u.lastPathComponent + "/"
        default: return source.lastPathComponent
        }
    }
    var subtitle: String? {
        switch outcome {
        case .folder(_, let n)?: return n == 1 ? "1 prancheta" : "\(n) pranchetas"
        case .failed(let m)?: return m
        default: return nil
        }
    }
    var revealURL: URL? {
        switch outcome {
        case .file(let u)?: return u
        case .folder(let u, _)?: return u
        default: return nil
        }
    }
}

@MainActor
final class Converter: ObservableObject {
    static let shared = Converter()

    @Published var items: [ConversionItem] = []
    @Published var pending = 0
    @Published var lastDone = 0
    var onBatchFinished: (() -> Void)?

    nonisolated static let extensions: Set<String> = ["psd", "psb"]

    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
        q.qualityOfService = .userInitiated
        return q
    }()

    @discardableResult
    func handle(_ urls: [URL]) -> Bool {
        let files = Converter.collectPSDs(urls)
        guard !files.isEmpty else { NSSound.beep(); return false }
        if pending == 0 { lastDone = 0 }
        for file in files {
            let item = ConversionItem(source: file)
            items.insert(item, at: 0)
            pending += 1
            let id = item.id
            queue.addOperation {
                let result = Converter.export(file)
                Task { @MainActor in self.finish(id, result) }
            }
        }
        if items.count > 40 { items.removeLast(items.count - 40) }
        return true
    }

    private func finish(_ id: UUID, _ outcome: Outcome) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].outcome = outcome }
        switch outcome {
        case .file: lastDone += 1
        case .folder(_, let n): lastDone += n
        case .failed: break
        }
        pending -= 1
        if pending == 0 {
            NSSound(named: "Glass")?.play()
            onBatchFinished?()
        }
    }

    nonisolated static func collectPSDs(_ urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var result: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let f as URL in walker where extensions.contains(f.pathExtension.lowercased()) {
                    result.append(f)
                }
            } else if extensions.contains(url.pathExtension.lowercased()) {
                result.append(url)
            }
        }
        return result
    }

    /// PSD sem pranchetas → arquivo.png ao lado. Com pranchetas → pasta "arquivo/" com um PNG por prancheta.
    nonisolated static func export(_ url: URL) -> Outcome {
        autoreleasepool { () -> Outcome in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) > 0,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return .failed("Não consegui ler. Salve o PSD com “Maximizar compatibilidade”.")
            }
            var props: [CFString: Any] = [:]
            if let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
                    if let v = original[key] { props[key] = v }
                }
            }

            guard let info = ArtboardReader.read(url), !info.boards.isEmpty else {
                let out = url.deletingPathExtension().appendingPathExtension("png")
                return write(image, to: out, props) ? .file(out) : .failed("Sem permissão para salvar nesta pasta.")
            }

            let folder = url.deletingPathExtension()
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                return .failed("Não consegui criar a pasta “\(folder.lastPathComponent)”.")
            }
            let sx = CGFloat(image.width) / max(info.canvas.width, 1)
            let sy = CGFloat(image.height) / max(info.canvas.height, 1)
            var used = Set<String>()
            var saved = 0
            for board in info.boards {
                let r = CGRect(x: (board.rect.minX * sx).rounded(), y: (board.rect.minY * sy).rounded(),
                               width: (board.rect.width * sx).rounded(), height: (board.rect.height * sy).rounded())
                guard let crop = image.cropping(to: r) else { continue }
                let name = FileNames.unique(FileNames.safe(board.name), &used)
                if write(crop, to: folder.appendingPathComponent(name + ".png"), props) { saved += 1 }
            }
            return saved > 0 ? .folder(folder, saved) : .failed("Não consegui salvar as pranchetas.")
        }
    }

    nonisolated static func write(_ image: CGImage, to url: URL, _ props: [CFString: Any]) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}

// MARK: - Visual compartilhado

struct ItemRow: View {
    let item: ConversionItem
    @State private var hover = false

    var body: some View {
        Button {
            if let url = item.revealURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } label: {
            HStack(spacing: 10) {
                icon.frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                    if let sub = item.subtitle {
                        Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(item.revealURL == nil ? "" : "Mostrar no Finder")
    }

    @ViewBuilder private var icon: some View {
        switch item.outcome {
        case nil: ProgressView().controlSize(.small)
        case .file?: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .folder?: Image(systemName: "rectangle.stack.fill").foregroundStyle(.green)
        case .failed?: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

struct DarkGlass: View {
    var radius: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color(red: 0.035, green: 0.045, blue: 0.08).opacity(0.84))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
        }
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class MovableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

// MARK: - Ilha lateral

final class IslandState: ObservableObject {
    @Published var targeted = false
}

struct IslandView: View {
    @ObservedObject var state: IslandState
    @ObservedObject private var converter = Converter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
                Text("PSD para PNG").font(.system(size: 13, weight: .semibold))
                Spacer()
                if converter.pending > 0 {
                    ProgressView().controlSize(.small)
                    Text("\(converter.pending)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(state.targeted ? Color.brand.opacity(0.18) : Color.white.opacity(0.035))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(state.targeted ? Color.brand : Color.white.opacity(0.16),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                VStack(spacing: 6) {
                    Image(systemName: state.targeted ? "arrow.down.circle.fill" : "square.and.arrow.down")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(state.targeted ? Color.brand : Color.secondary)
                    Text("Solte aqui").font(.system(size: 13, weight: .medium))
                    Text("PSDs, pastas e pranchetas").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(height: 128)
            .animation(.easeOut(duration: 0.15), value: state.targeted)

            if converter.items.isEmpty {
                Spacer()
                Text("Os PNGs ficam ao lado dos PSDs.\nPranchetas viram uma pasta.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 2) { ForEach(converter.items) { ItemRow(item: $0) } }
                }
            }
        }
        .padding(16)
        .frame(width: 300, height: 400)
        .background(DarkGlass(radius: 26))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .environment(\.colorScheme, .dark)
        .dropDestination(for: URL.self) { urls, _ in
            IslandController.shared.hold(2)
            return Converter.shared.handle(urls)
        } isTargeted: { state.targeted = $0 }
    }
}

@MainActor
final class IslandController {
    enum Edge { case left, right }
    static let shared = IslandController()

    let state = IslandState()
    private let size = CGSize(width: 300, height: 400)
    private var panel: KeyPanel!
    private var timer: Timer?
    private var visible = false
    private var holdUntil = Date.distantPast
    private var lastPressed = false
    private var changeAtPress = 0
    private var checkedChange = -1
    private var dragHasFiles = false

    func start() {
        panel = makePanel()
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func hold(_ seconds: TimeInterval) {
        holdUntil = max(holdUntil, Date().addingTimeInterval(seconds))
    }

    func showManually() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        show(edge: .right, screen: screen, y: screen.visibleFrame.midY)
        hold(4)
    }

    private func makePanel() -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.contentView = NSHostingView(rootView: IslandView(state: state))
        return p
    }

    // Verifica 20x por segundo se há arquivos sendo arrastados até a borda da tela.
    private func tick() {
        let pressed = NSEvent.pressedMouseButtons & 1 == 1
        let pasteboard = NSPasteboard(name: .drag)
        if pressed && !lastPressed { changeAtPress = pasteboard.changeCount }
        lastPressed = pressed

        let mouse = NSEvent.mouseLocation
        let dragging = pressed && pasteboard.changeCount != changeAtPress && hasFiles(pasteboard)

        if dragging, !visible, let hit = edgeHit(mouse) {
            show(edge: hit.edge, screen: hit.screen, y: mouse.y)
            hold(1.2)
        }
        guard visible else { return }

        let near = panel.frame.insetBy(dx: -28, dy: -28).contains(mouse)
        if near || state.targeted || Converter.shared.pending > 0 { hold(dragging ? 0.6 : 1.0) }
        if Date() > holdUntil { hide() }
    }

    private func hasFiles(_ pb: NSPasteboard) -> Bool {
        if pb.changeCount != checkedChange {
            checkedChange = pb.changeCount
            dragHasFiles = pb.types?.contains(.fileURL) ?? false
        }
        return dragHasFiles
    }

    private func edgeHit(_ p: NSPoint) -> (edge: Edge, screen: NSScreen)? {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else { return nil }
        let f = screen.frame
        let margin: CGFloat = 4
        func hasNeighbor(atX x: CGFloat) -> Bool {
            screens.contains { $0 != screen && $0.frame.contains(NSPoint(x: x, y: p.y)) }
        }
        if p.x <= f.minX + margin, !hasNeighbor(atX: f.minX - 3) { return (.left, screen) }
        if p.x >= f.maxX - 1 - margin, !hasNeighbor(atX: f.maxX + 3) { return (.right, screen) }
        return nil
    }

    private func show(edge: Edge, screen: NSScreen, y: CGFloat) {
        let vf = screen.visibleFrame
        let w = size.width, h = size.height
        let oy = min(max(y - h / 2, vf.minY + 12), vf.maxY - h - 12)
        let finalX = edge == .left ? screen.frame.minX + 12 : screen.frame.maxX - w - 12
        let startX = edge == .left ? finalX - 36 : finalX + 36
        if !visible {
            panel.setFrame(NSRect(x: startX, y: oy, width: w, height: h), display: false)
            panel.alphaValue = 0
        }
        panel.orderFrontRegardless()
        visible = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.panel.animator().setFrame(NSRect(x: finalX, y: oy, width: w, height: h), display: true)
            self.panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        visible = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            self.panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.visible else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}

// MARK: - Widget na área de trabalho

struct WidgetView: View {
    @ObservedObject private var converter = Converter.shared
    @State private var targeted = false

    var body: some View {
        ZStack {
            DarkGlass(radius: 30)
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(targeted ? Color.brand : Color.clear, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 54, height: 54)
                    .scaleEffect(targeted ? 1.08 : 1)
                Text(status).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                Text("PSD → PNG").font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(6)
        .animation(.spring(duration: 0.25), value: targeted)
        .environment(\.colorScheme, .dark)
        .dropDestination(for: URL.self) { urls, _ in
            Converter.shared.handle(urls)
        } isTargeted: { targeted = $0 }
        .contextMenu {
            Button("Mostrar ilha") { IslandController.shared.showManually() }
            Button("Remover widget") { WidgetController.shared.close() }
        }
    }

    private var status: String {
        if converter.pending > 0 { return "Convertendo \(converter.pending)…" }
        if converter.lastDone > 0 { return converter.lastDone == 1 ? "✓ 1 pronto" : "✓ \(converter.lastDone) prontos" }
        return "Solte PSDs aqui"
    }
}

@MainActor
final class WidgetController {
    static let shared = WidgetController()
    private var panel: KeyPanel?

    var isOn: Bool { UserDefaults.standard.bool(forKey: "widget") }

    func restore() { if isOn { open() } }
    func toggle() { isOn ? close() : open() }

    func open() {
        UserDefaults.standard.set(true, forKey: "widget")
        if panel == nil {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 168, height: 168),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.contentView = MovableHostingView(rootView: WidgetView())
            if !p.setFrameUsingName("PSDparaPNGWidget"), let screen = NSScreen.main {
                let vf = screen.visibleFrame
                p.setFrameOrigin(NSPoint(x: vf.maxX - 168 - 40, y: vf.maxY - 168 - 40))
            }
            p.setFrameAutosaveName("PSDparaPNGWidget")
            panel = p
        }
        panel?.orderFrontRegardless()
    }

    func close() {
        UserDefaults.standard.set(false, forKey: "widget")
        panel?.orderOut(nil)
    }
}

// MARK: - Barra de menus

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?
    private let widgetItem = NSMenuItem(title: "Widget na área de trabalho", action: #selector(StatusMenu.toggleWidget), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Abrir ao iniciar o Mac", action: #selector(StatusMenu.toggleLogin), keyEquivalent: "")

    func install() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(named: "MenuIcon")
            ?? NSImage(systemSymbolName: "arrow.right.square", accessibilityDescription: "PSD para PNG")
        image?.isTemplate = true
        status.button?.image = image

        let menu = NSMenu()
        let hint = NSMenuItem(title: "Arraste PSDs até a borda da tela", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        let show = NSMenuItem(title: "Mostrar ilha", action: #selector(StatusMenu.showIsland), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        widgetItem.target = self
        menu.addItem(widgetItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Sair", action: #selector(StatusMenu.quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        menu.delegate = self
        status.menu = menu
        item = status
    }

    func menuWillOpen(_ menu: NSMenu) {
        widgetItem.state = WidgetController.shared.isOn ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc func showIsland() { IslandController.shared.showManually() }
    @objc func toggleWidget() { WidgetController.shared.toggle() }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSSound.beep()
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusMenu = StatusMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        IslandController.shared.start()
        statusMenu.install()
        WidgetController.shared.restore()
        Converter.shared.onBatchFinished = { IslandController.shared.hold(3) }
        IslandController.shared.showManually()
    }

    // Arquivos abertos pelo Finder ("Abrir com") ou soltos no ícone do app.
    func application(_ application: NSApplication, open urls: [URL]) {
        if Converter.shared.handle(urls) { IslandController.shared.showManually() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        IslandController.shared.showManually()
        return false
    }
}

/// Modo de linha de comando (usado nos testes automáticos): PSDtoPNG --export arquivo.psd ...
enum CLI {
    static func run(_ paths: [String]) -> Int32 {
        let files = Converter.collectPSDs(paths.map { URL(fileURLWithPath: $0) })
        var failed = files.isEmpty
        for f in files {
            switch Converter.export(f) {
            case .file(let u): print("OK   \(f.lastPathComponent) -> \(u.lastPathComponent)")
            case .folder(let u, let n): print("OK   \(f.lastPathComponent) -> \(u.lastPathComponent)/ (\(n) prancheta\(n == 1 ? "" : "s"))")
            case .failed(let m): print("ERRO \(f.lastPathComponent): \(m)"); failed = true
            }
        }
        return failed ? 1 : 0
    }
}

@main
enum Main {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export") {
            exit(CLI.run(Array(args[(i + 1)...])))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
