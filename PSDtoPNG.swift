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

// MARK: - Leitor de fatias

/// Lê as fatias (ferramenta Fatia do Photoshop) do recurso 1050. Só as criadas pelo usuário ou por camada.
enum SliceReader {
    private struct Bad: Error {}
    private struct Raw { let id: Int; let origin: Int; let name: String; let rect: CGRect }

    static func read(_ url: URL) -> ArtboardReader.Info? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        let doc = url.deletingPathExtension().lastPathComponent
        return data.withUnsafeBytes { raw in try? parse(raw, doc: doc) }
    }

    private static func parse(_ b: UnsafeRawBufferPointer, doc: String) throws -> ArtboardReader.Info {
        func u8(_ p: Int) throws -> Int {
            guard p >= 0 && p < b.count else { throw Bad() }
            return Int(b[p])
        }
        func u16(_ p: Int) throws -> Int { try u8(p) << 8 | u8(p + 1) }
        func u32(_ p: Int) throws -> Int { try u16(p) << 16 | u16(p + 2) }
        func i32(_ p: Int) throws -> Int { Int(Int32(bitPattern: UInt32(try u32(p)))) }
        func bytes(_ p: Int, _ n: Int) throws -> [UInt8] {
            guard p >= 0, n >= 0, p + n <= b.count else { throw Bad() }
            return Array(b[p..<(p + n)])
        }
        func ustr(_ p: Int) throws -> (String, Int) {
            let n = try u32(p)
            guard n < 1_000_000 else { throw Bad() }
            let s = String(bytes: try bytes(p + 4, n * 2), encoding: .utf16BigEndian) ?? ""
            return (s.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}")), p + 4 + 2 * n)
        }

        guard String(decoding: try bytes(0, 4), as: UTF8.self) == "8BPS" else { throw Bad() }
        let height = try u32(14), width = try u32(18)
        let canvas = CGSize(width: width, height: height)

        // Fatias no formato 6: campos em sequência.
        func v6(_ start: Int) throws -> [Raw] {
            var p = start + 16                              // bounds do grupo
            p = try ustr(p).1                               // nome do grupo
            let count = try u32(p); p += 4
            var out: [Raw] = []
            for _ in 0..<min(count, 10_000) {
                let id = try u32(p), origin = try u32(p + 8); p += 12
                if origin == 1 { p += 4 }                   // camada associada
                let (name, afterName) = try ustr(p); p = afterName
                p += 4                                      // tipo
                let l = try i32(p), t = try i32(p + 4), r = try i32(p + 8), btm = try i32(p + 12); p += 16
                for _ in 0..<4 { p = try ustr(p).1 }        // url, target, mensagem, alt
                p += 1                                      // célula é HTML
                p = try ustr(p).1                           // texto da célula
                p += 12                                     // alinhamentos + cor
                out.append(Raw(id: id, origin: origin, name: name,
                               rect: CGRect(x: l, y: t, width: r - l, height: btm - t)))
            }
            return out
        }

        // Fatias nos formatos 7/8: descriptor; lê cada fatia pelas chaves.
        func descriptor(_ start: Int, _ end: Int) throws -> [Raw] {
            let d = try bytes(start, end - start)
            func find(_ needle: [UInt8], _ from: Int, _ to: Int) -> Int? {
                guard needle.count <= to - from else { return nil }
                var i = from
                while i + needle.count <= to {
                    if d[i..<(i + needle.count)].elementsEqual(needle) { return i }
                    i += 1
                }
                return nil
            }
            func be32(_ p: Int) -> UInt32 { d[p..<(p + 4)].reduce(0) { $0 << 8 | UInt32($1) } }
            func be64(_ p: Int) -> UInt64 { d[p..<(p + 8)].reduce(0) { $0 << 8 | UInt64($1) } }
            func number(_ p: Int) -> Double? {
                guard p + 16 <= d.count else { return nil }
                switch String(decoding: d[p..<(p + 4)], as: UTF8.self) {
                case "long": return Double(Int32(bitPattern: be32(p + 4)))
                case "doub": return Double(bitPattern: be64(p + 4))
                case "UntF": return Double(bitPattern: be64(p + 8))
                default: return nil
                }
            }
            let key: [UInt8] = [0, 0, 0, 7] + Array("sliceID".utf8)
            var marks: [Int] = []
            var i = find(key, 0, d.count)
            while let m = i { marks.append(m); i = find(key, m + 1, d.count) }

            var out: [Raw] = []
            for (k, m) in marks.enumerated() {
                let segEnd = k + 1 < marks.count ? marks[k + 1] : d.count
                guard m + 19 <= d.count else { continue }
                let id = String(decoding: d[(m + 11)..<(m + 15)], as: UTF8.self) == "long" ? Int(Int32(bitPattern: be32(m + 15))) : -1
                let origin = find(Array("userGenerated".utf8), m, segEnd) != nil ? 2
                           : find(Array("layerGenerated".utf8), m, segEnd) != nil ? 1 : 0
                var name = ""
                if let j = find(Array("Nm  TEXT".utf8), m, segEnd) {
                    let n = Int(be32(j + 8))
                    if j + 12 + 2 * n <= d.count, let s = String(bytes: d[(j + 12)..<(j + 12 + 2 * n)], encoding: .utf16BigEndian) {
                        name = s.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"))
                    }
                }
                guard let bpos = find([0, 0, 0, 6] + Array("bounds".utf8), m, segEnd) else { continue }
                var vals: [Double] = []
                for kk in ["Top ", "Left", "Btom", "Rght"] {
                    guard let q = find([0, 0, 0, 0] + Array(kk.utf8), bpos, segEnd), let v = number(q + 8) else { break }
                    vals.append(v)
                }
                guard vals.count == 4 else { continue }
                out.append(Raw(id: id, origin: origin, name: name,
                               rect: CGRect(x: vals[1], y: vals[0], width: vals[3] - vals[1], height: vals[2] - vals[0])))
            }
            return out
        }

        var pos = 26
        pos += try u32(pos) + 4                             // dados de modo de cor
        let resLen = try u32(pos); pos += 4
        let end = pos + resLen
        var raw: [Raw] = []
        while pos + 12 <= end {
            let rid = try u16(pos + 4)
            let nameLen = try u8(pos + 6)
            let p = pos + 6 + ((1 + nameLen + 1) / 2) * 2
            let size = try u32(p)
            let body = p + 4
            if rid == 1050 {
                let version = try u32(body)
                if version == 6 { raw = try v6(body + 4) }
                else if version == 7 || version == 8 { raw = try descriptor(body + 4, body + size) }
                break
            }
            pos = body + size + (size & 1)
        }

        // Numeração igual à do Photoshop: de cima para baixo, da esquerda para a direita (sem a fatia 0).
        let ordered = raw.indices.filter { raw[$0].id != 0 }
            .sorted { (raw[$0].rect.minY, raw[$0].rect.minX) < (raw[$1].rect.minY, raw[$1].rect.minX) }
        var number: [Int: Int] = [:]
        for (n, idx) in ordered.enumerated() { number[idx] = n + 1 }

        let w = CGFloat(width), h = CGFloat(height)
        var boards: [ArtboardReader.Board] = []
        for (idx, s) in raw.enumerated() where s.origin != 0 {
            var name = s.name
            if name.isEmpty {
                let n = number[idx] ?? 0
                name = "\(doc)_\(n < 10 ? "0" : "")\(n)"
            }
            let l = max(0, s.rect.minX.rounded()), t = max(0, s.rect.minY.rounded())
            let r = min(w, s.rect.maxX.rounded()), btm = min(h, s.rect.maxY.rounded())
            guard r > l, btm > t else { continue }
            boards.append(ArtboardReader.Board(name: name, rect: CGRect(x: l, y: t, width: r - l, height: btm - t)))
        }
        return ArtboardReader.Info(canvas: canvas, boards: boards)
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
    case folder(URL, Int, String)      // pasta, quantidade, "prancheta" ou "fatia"
    case failed(String)
}

func countLabel(_ n: Int, _ noun: String) -> String { n == 1 ? "1 \(noun)" : "\(n) \(noun)s" }

struct ConversionItem: Identifiable {
    let id = UUID()
    let source: URL
    var outcome: Outcome?

    var title: String {
        switch outcome {
        case .file(let u)?: return u.lastPathComponent
        case .folder(let u, _, _)?: return u.lastPathComponent + "/"
        default: return source.lastPathComponent
        }
    }
    var subtitle: String? {
        switch outcome {
        case .folder(_, let n, let noun)?: return countLabel(n, noun)
        case .failed(let m)?: return m
        default: return nil
        }
    }
    var revealURL: URL? {
        switch outcome {
        case .file(let u)?: return u
        case .folder(let u, _, _)?: return u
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
        case .folder(_, let n, _): lastDone += n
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

            // Prioridade: fatias do usuário → pranchetas → documento inteiro.
            var noun = "fatia"
            var found = SliceReader.read(url)
            if found?.boards.isEmpty ?? true { found = ArtboardReader.read(url); noun = "prancheta" }
            guard let info = found, !info.boards.isEmpty else {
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
            return saved > 0 ? .folder(folder, saved, noun) : .failed("Não consegui salvar as \(noun)s.")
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
    @Published var notice: String?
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

            if let notice = state.notice {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.brand)
                    Text(notice).font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.brand.opacity(0.14)))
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
                    Text("PSDs, pastas, pranchetas e fatias").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(height: 128)
            .animation(.easeOut(duration: 0.15), value: state.targeted)

            if converter.items.isEmpty {
                Spacer()
                Text("Os PNGs ficam ao lado dos PSDs.\nPranchetas e fatias viram uma pasta.")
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

    func notify(_ text: String) {
        state.notice = text
        showManually()
        hold(6)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if self?.state.notice == text { self?.state.notice = nil }
        }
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

// MARK: - Atualização automática

/// Consulta a última versão no GitHub, baixa o DMG, troca o app e reabre.
@MainActor
final class Updater {
    static let shared = Updater()

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let assets: [Asset]
    }

    private let api = URL(string: "https://api.github.com/repos/YamamotoDesigner/psd-para-png/releases/latest")!
    private let page = URL(string: "https://yamamotodesigner.github.io/psd-para-png/")!
    private var timer: Timer?
    private var busy = false

    var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    var autoUpdate: Bool {
        get { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoUpdate") }
    }

    func start() {
        // Acabou de atualizar? Avisa na ilha.
        if let updated = UserDefaults.standard.string(forKey: "updatedTo") {
            UserDefaults.standard.removeObject(forKey: "updatedTo")
            if updated == current { IslandController.shared.notify("Atualizado para a versão \(current)") }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            self?.check(manual: false)
        }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func check(manual: Bool) {
        guard !busy else { return }
        if !manual && !autoUpdate { return }
        busy = true
        Task { @MainActor in
            defer { self.busy = false }
            do {
                var request = URLRequest(url: api)
                request.setValue("PSD-para-PNG", forHTTPHeaderField: "User-Agent")
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, _) = try await URLSession.shared.data(for: request)
                let release = try JSONDecoder().decode(Release.self, from: data)
                let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                guard Updater.isNewer(latest, than: current),
                      let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) else {
                    if manual { alert("Você já tem a versão mais recente (\(current)).") }
                    return
                }
                if manual { IslandController.shared.notify("Baixando a versão \(latest)…") }
                try await install(asset.browser_download_url, version: latest)
            } catch {
                if manual { alert("Não consegui procurar atualizações agora. Verifique a internet e tente de novo.") }
            }
        }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private func install(_ url: URL, version: String) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("psdparapng-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let (downloaded, _) = try await URLSession.shared.download(from: url)
        let dmg = work.appendingPathComponent("update.dmg")
        try fm.moveItem(at: downloaded, to: dmg)

        // Espera terminar qualquer conversão em andamento.
        while Converter.shared.pending > 0 { try await Task.sleep(nanoseconds: 2_000_000_000) }

        let target = Bundle.main.bundleURL
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            NSWorkspace.shared.open(page)   // sem permissão para trocar o app: abre o site
            return
        }

        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let app = q(target.path), old = q(target.path + ".old")
        let script = """
        #!/bin/bash
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.3; done
        MNT=$(mktemp -d)
        if hdiutil attach -nobrowse -noautoopen -mountpoint "$MNT" \(q(dmg.path)) >/dev/null; then
          NEW=$(find "$MNT" -maxdepth 1 -name "*.app" | head -1)
          if [ -n "$NEW" ]; then
            rm -rf \(old)
            if mv \(app) \(old) && ditto "$NEW" \(app); then rm -rf \(old); else rm -rf \(app); mv \(old) \(app); fi
            xattr -dr com.apple.quarantine \(app) 2>/dev/null
          fi
          hdiutil detach "$MNT" -quiet
        fi
        open \(app)
        rm -rf \(q(work.path))
        """
        let scriptURL = work.appendingPathComponent("update.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        UserDefaults.standard.set(version, forKey: "updatedTo")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "nohup /bin/bash \(q(scriptURL.path)) >/dev/null 2>&1 &"]
        try p.run()
        p.waitUntilExit()
        NSApp.terminate(nil)
    }

    private func alert(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "PSD para PNG"
        a.informativeText = text
        a.runModal()
    }
}

// MARK: - Barra de menus

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?
    private let widgetItem = NSMenuItem(title: "Widget na área de trabalho", action: #selector(StatusMenu.toggleWidget), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Abrir ao iniciar o Mac", action: #selector(StatusMenu.toggleLogin), keyEquivalent: "")
    private let autoUpdateItem = NSMenuItem(title: "Atualizar automaticamente", action: #selector(StatusMenu.toggleAutoUpdate), keyEquivalent: "")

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
        let check = NSMenuItem(title: "Procurar atualizações…", action: #selector(StatusMenu.checkUpdates), keyEquivalent: "")
        check.target = self
        menu.addItem(check)
        autoUpdateItem.target = self
        menu.addItem(autoUpdateItem)
        let version = NSMenuItem(title: "Versão \(Updater.shared.current)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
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
        autoUpdateItem.state = Updater.shared.autoUpdate ? .on : .off
    }

    @objc func checkUpdates() { Updater.shared.check(manual: true) }
    @objc func toggleAutoUpdate() { Updater.shared.autoUpdate.toggle() }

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
        if UserDefaults.standard.string(forKey: "updatedTo") == nil { IslandController.shared.showManually() }
        Updater.shared.start()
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
            case .folder(let u, let n, let noun): print("OK   \(f.lastPathComponent) -> \(u.lastPathComponent)/ (\(countLabel(n, noun)))")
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
