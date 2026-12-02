// PSD para PNG — arraste PSDs (ou pastas) e o PNG é salvo ao lado de cada arquivo.
import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Modelo

struct ConversionItem: Identifiable {
    enum Status {
        case working
        case done(URL)
        case failed(String)
    }
    let id = UUID()
    let name: String
    var status: Status
}

@MainActor
final class Converter: ObservableObject {
    static let shared = Converter()

    @Published var items: [ConversionItem] = []
    @Published var pending = 0

    nonisolated static let extensions: Set<String> = ["psd", "psb"]

    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
        q.qualityOfService = .userInitiated
        return q
    }()

    func handle(_ urls: [URL]) {
        let files = Converter.collectPSDs(urls)
        guard !files.isEmpty else { NSSound.beep(); return }

        for file in files {
            let item = ConversionItem(name: file.lastPathComponent, status: .working)
            items.insert(item, at: 0)
            pending += 1
            let id = item.id
            queue.addOperation {
                let result = Converter.convert(file)
                Task { @MainActor in self.finish(id, result) }
            }
        }
    }

    private func finish(_ id: UUID, _ status: ConversionItem.Status) {
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].status = status
        }
        pending -= 1
        if pending == 0 { NSSound(named: "Glass")?.play() }
    }

    func clear() {
        items.removeAll { if case .working = $0.status { return false } else { return true } }
    }

    // Aceita arquivos soltos e pastas (busca PSDs dentro delas, incluindo subpastas).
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

    // Lê a imagem composta do PSD (o mesmo que o Photoshop mostra) e grava PNG ao lado.
    nonisolated static func convert(_ url: URL) -> ConversionItem.Status {
        autoreleasepool {
            let output = url.deletingPathExtension().appendingPathExtension("png")

            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) > 0,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return .failed("Não consegui ler. Salve o PSD com “Maximizar compatibilidade”.")
            }

            guard let dest = CGImageDestinationCreateWithURL(output as CFURL,
                                                             UTType.png.identifier as CFString, 1, nil) else {
                return .failed("Sem permissão para salvar nesta pasta.")
            }

            // Mantém DPI e perfil de cor do original.
            var props: [CFString: Any] = [:]
            if let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight, kCGImagePropertyOrientation] {
                    if let v = original[key] { props[key] = v }
                }
            }
            CGImageDestinationAddImage(dest, image, props as CFDictionary)

            guard CGImageDestinationFinalize(dest) else {
                return .failed("Erro ao gravar o PNG.")
            }
            return .done(output)
        }
    }
}

// MARK: - Interface

struct ContentView: View {
    @ObservedObject private var converter = Converter.shared
    @State private var hovering = false
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        VStack(spacing: 0) {
            dropZone
                .padding(16)

            if converter.items.isEmpty {
                Spacer()
                Text("Os PNGs aparecem na mesma pasta dos PSDs.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(converter.items) { item in
                    row(item)
                }
                .listStyle(.inset)
            }

            HStack {
                Toggle("Manter na frente", isOn: $alwaysOnTop)
                    .toggleStyle(.checkbox)
                Spacer()
                if converter.pending > 0 {
                    ProgressView().controlSize(.small)
                    Text("\(converter.pending) restante(s)").font(.caption).foregroundStyle(.secondary)
                }
                Button("Limpar lista") { converter.clear() }
                    .disabled(converter.items.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .onAppear { applyFloating() }
        .onChange(of: alwaysOnTop) { _ in applyFloating() }
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(hovering ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(hovering ? Color.accentColor : Color.secondary.opacity(0.5),
                              style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            VStack(spacing: 10) {
                Image(systemName: hovering ? "arrow.down.doc.fill" : "photo.on.rectangle.angled")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(hovering ? Color.accentColor : .secondary)
                Text("Arraste PSDs ou pastas aqui")
                    .font(.headline)
                Text("Converte na hora para PNG")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 190)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .dropDestination(for: URL.self) { urls, _ in
            converter.handle(urls)
            return true
        } isTargeted: { hovering = $0 }
    }

    @ViewBuilder
    private func row(_ item: ConversionItem) -> some View {
        HStack(spacing: 10) {
            switch item.status {
            case .working:
                ProgressView().controlSize(.small).frame(width: 18)
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer()
            case .done(let url):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).frame(width: 18)
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("Mostrar no Finder")
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(.vertical, 2)
    }

    private func applyFloating() {
        DispatchQueue.main.async {
            for window in NSApp.windows where window.isVisible {
                window.level = alwaysOnTop ? .floating : .normal
            }
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Também funciona soltando arquivos em cima do ícone do app no Dock ou no Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in Converter.shared.handle(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PSDtoPNGApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("PSD para PNG", id: "main") {
            ContentView()
                .frame(minWidth: 380, idealWidth: 420, minHeight: 440, idealHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }
}
