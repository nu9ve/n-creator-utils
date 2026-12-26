import AppKit
import NuMacShell
import SwiftUI
import AVFoundation
import ImageIO
import QuickLook
import QuickLookThumbnailing
import NuunCore

func durationLabel(_ value: Double) -> String? {
    guard value.isFinite, value > 0 else { return nil }
    let seconds = Int(value.rounded())
    let hours = seconds / 3600, minutes = (seconds % 3600) / 60, remainder = seconds % 60
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, remainder) : String(format: "%d:%02d", minutes, remainder)
}

/// Decoded once; the cache keeps the bitmap instead of re-encoding PNG data.
final class ThumbnailImage: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
    var cost: Int { image.bytesPerRow * image.height }
}

actor ThumbnailLoader {
    static let shared = ThumbnailLoader()
    private let cache = NSCache<NSString, ThumbnailImage>()
    private var active = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init() { cache.totalCostLimit = 64 * 1024 * 1024; cache.countLimit = 240 }
    func load(_ url: URL, videoPosition: Double = 0.5) async -> ThumbnailImage? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let revision = "\(attributes?[.size] ?? 0)-\(attributes?[.modificationDate] ?? Date.distantPast)"
        let isVideo = Self.isVideo(url)
        let frame = isVideo ? (videoPosition == 0.5 ? 6 : Int(min(max(videoPosition, 0), 0.999) * 6)) : -1
        let key = (url.absoluteString + "#" + revision + "#" + String(frame)) as NSString
        if let image = cache.object(forKey: key) { return image }
        if active >= 4 { await withCheckedContinuation { waiting.append($0) } }
        else { active += 1 }
        defer {
            if waiting.isEmpty { active -= 1 } else { waiting.removeFirst().resume() }
        }
        guard !Task.isCancelled else { return nil }
        // Another visible cell may have populated this frame while we waited for a slot.
        if let image = cache.object(forKey: key) { return image }
        let image: CGImage?
        if isVideo {
            if let frame = await loadVideoFrame(url, position: videoPosition) { image = frame }
            else { image = await loadQuickLook(url) }
        } else if let thumbnail = Self.loadImageThumbnail(url) {
            image = thumbnail
        } else {
            image = await loadQuickLook(url)
        }
        guard let image else { return nil }
        let value = ThumbnailImage(image)
        cache.setObject(value, forKey: key, cost: value.cost)
        return value
    }

    static func isVideo(_ url: URL) -> Bool {
        ["mov", "mp4", "m4v", "mts", "m2ts", "avi", "mkv", "webm", "insv", "lrv"].contains(url.pathExtension.lowercased())
    }

    private static func loadImageThumbnail(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    private func loadVideoFrame(_ url: URL, position: Double) async -> CGImage? {
        // Insta360 proxies contain MP4 video under an extension AVFoundation would otherwise refuse.
        let options = url.pathExtension.lowercased() == "lrv" ? [AVURLAssetOverrideMIMETypeKey: "video/mp4"] : nil
        let asset = AVURLAsset(url: url, options: options)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else { return nil }
        let fraction = min(max(position, 0), 1)
        let target = CMTime(seconds: min(seconds, seconds * fraction), preferredTimescale: 600)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 320)
        return try? await generator.image(at: target).image
    }

    private func loadQuickLook(_ url: URL) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 320, height: 200), scale: 2, representationTypes: .thumbnail)
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
                continuation.resume(returning: result?.cgImage)
            }
        }
    }
}

struct AssetThumbnail: View {
    let url: URL
    var height: CGFloat = 110
    var canLoad = true
    @State private var image: CGImage?
    @State private var loading = true
    @State private var displayedURL: URL?
    @State private var hoverBucket: Int?
    @Environment(\.creatorPalette) private var palette
    private var isVideo: Bool { canLoad && ThumbnailLoader.isVideo(url) }
    private var thumbnailTaskID: String { url.absoluteString + "#" + String(hoverBucket ?? -1) }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(palette.raised.opacity(0.35))
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
                else if canLoad && loading { ProgressView().controlSize(.small) }
                else { Image(systemName: isVideo ? "film" : canLoad ? "photo" : "doc").font(.title2).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if isVideo, image != nil, let hoverBucket {
                    HStack(spacing: 3) {
                        ForEach(0..<6, id: \.self) { index in
                            Capsule().fill(index == hoverBucket ? .white : .white.opacity(0.4)).frame(height: 3)
                        }
                    }.padding(7).background(.black.opacity(0.65))
                }
            }
            .clipped()
            .onContinuousHover { phase in
                guard isVideo, geometry.size.width > 0 else { return }
                switch phase {
                case .active(let location):
                    let fraction = min(max(location.x / geometry.size.width, 0), 0.999)
                    let next = Int(fraction * 6)
                    if hoverBucket != next { hoverBucket = next }
                case .ended:
                    if hoverBucket != nil { hoverBucket = nil }
                }
            }
        }
        .frame(height: height)
        .task(id: thumbnailTaskID) {
            guard canLoad else { return }
            if displayedURL != url { image = nil; loading = true; displayedURL = url }
            if image == nil { loading = true }
            if hoverBucket != nil { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let fraction = hoverBucket.map { (Double($0) + 0.5) / 6 } ?? 0.5
            if let value = await ThumbnailLoader.shared.load(url, videoPosition: fraction), !Task.isCancelled { image = value.image }
            if !Task.isCancelled { loading = false }
        }
    }
}

struct EditingChoice: View {
    @Bindable var model: Model
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let choices: [(String, LocalizedStringKey, String)] = [("none", "Ninguno · sólo respaldo", "externaldrive"), ("all", "Todo el lote", "square.stack"), ("some", "Elegir archivos", "checkmark.square")]
            if compact {
                VStack(spacing: 6) {
                    ForEach(choices, id: \.0) { key, label, symbol in
                        Button { select(key) } label: {
                            HStack { Image(systemName: symbol).accessibilityHidden(true); Text(label); Spacer(); Image(systemName: model.copyChoice == key ? "checkmark.circle.fill" : "circle").accessibilityHidden(true) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(Nu9veButtonStyle(prominent: model.copyChoice == key))
                            .accessibilityLabel(Text(label)).accessibilityAddTraits(model.copyChoice == key ? .isSelected : [])
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(choices, id: \.0) { key, label, symbol in
                        Button { select(key) } label: { Label(label, systemImage: symbol).frame(maxWidth: .infinity) }
                            .buttonStyle(Nu9veButtonStyle(prominent: model.copyChoice == key))
                    }
                }
            }
            if let filter = model.ingestFilter {
                Label("El flujo sólo copia para editar: \(Model.filterLabel(filter))", systemImage: "line.3.horizontal.decrease.circle").font(.callout)
            }
            Text(model.copyChoice == "none" ? "Todo se respalda. No se crean copias para editar ni pendientes." : model.ingestFilter != nil ? "Todo se respalda. Al SSD van \(model.filteredUnits.passing) de \(model.filteredUnits.all), los que deja pasar el flujo." : model.copyChoice == "all" ? "Todo se respalda y los archivos editables se copian también al SSD." : "Todo se respalda. Sólo los marcados en Contenido se copian al SSD para editar.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func select(_ key: String) {
        model.copyChoice = key
        if key == "some" { model.goToStep(.content) }
    }
}

struct ImportGrid: View {
    @Bindable var model: Model
    var dense = false
    @FocusState private var focused: Bool
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var scrollLimit: CGFloat = 0
    var body: some View {
        GeometryReader { geometry in
            let minimum: CGFloat = dense ? 150 : 180
            let visible = model.visibleUnits
            let count = min(max(1, visible.count), max(1, Int((geometry.size.width + 14) / (minimum + 14))))
            let singleBeside = visible.count == 1 && geometry.size.width >= 440
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: count), alignment: .leading, spacing: 14) {
                    ForEach(visible) { unit in
                        if let index = model.units.firstIndex(where: { $0.id == unit.id }) {
                            UnitPreview(model: model, unit: $model.units[index], dense: dense,
                                        singlePreviewHeight: visible.count == 1 ? max(56, geometry.size.height - (singleBeside ? 12 : 112)) : nil,
                                        singleBeside: singleBeside)
                        }
                    }
                }.padding(4)
                // The overlay scroller sits on the trailing edge: keep the last column's controls (the project pencil) clear.
                .padding(.trailing, 10)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                let offset = geometry.contentOffset.y + geometry.contentInsets.top
                let limit = geometry.contentSize.height + geometry.contentInsets.top
                    + geometry.contentInsets.bottom - geometry.containerSize.height
                return [offset, max(0, limit)]
            } action: { _, values in
                guard dense else { return }
                offset = values[0]; scrollLimit = values[1]
                var edges: Set<Int> = []
                if offset > 2 { edges.insert(-1) }
                if offset < scrollLimit - 2 { edges.insert(1) }
                if model.previewScrollEdges != edges { model.previewScrollEdges = edges }
            }
            .onChange(of: model.previewScrollRequest) { _, _ in
                guard dense else { return }
                let next = min(scrollLimit, max(0, offset + CGFloat(model.previewScrollDirection) * geometry.size.height * 0.8))
                withAnimation(.easeInOut(duration: 0.18)) { position.scrollTo(y: next) }
            }
            .onChange(of: model.sourceKey) { _, _ in position.scrollTo(edge: .top) }
            .onDisappear { if dense { model.previewScrollEdges = [] } }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.space) {
                guard let id = model.selectionAnchor ?? model.gridSelection.first, let unit = model.units.first(where: { $0.id == id }) else { return .ignored }
                model.quickLookURL = model.quickLookURL == nil ? model.previewURL(unit) : nil
                return .handled
            }
            .onKeyPress(.escape) { model.gridSelection = []; return .handled }
            .quickLookPreview($model.quickLookURL, in: visible.map { model.previewURL($0) })
        }
        .overlay {
            if model.visibleUnits.isEmpty && !model.discoveryLoading {
                Nu9veEmptyState(model.source.isEmpty ? "Elige una fuente para comenzar."
                               : !model.contentLoaded ? "Pulsa «Inspeccionar» para ver sus archivos."
                               : "No hay archivos de este tipo o capturas terminadas nuevas.", systemImage: "photo.stack")
            }
        }
        .onTapGesture { focused = true }
    }
}

struct UnitPreview: View {
    @Bindable var model: Model
    @Binding var unit: DraftUnit
    let dense: Bool
    let singlePreviewHeight: CGFloat?
    let singleBeside: Bool
    @Environment(\.creatorPalette) private var palette
    @State private var editingProject = false
    @FocusState private var projectFieldFocused: Bool
    @State private var hovering = false
    private var effectiveProject: String { unit.project.isEmpty ? model.project : unit.project }
    private var effectiveProfile: String { unit.profile.isEmpty ? model.profile : unit.profile }
    private var selected: Bool { model.gridSelection.contains(unit.id) }

    var body: some View {
        if singleBeside {
            HStack(alignment: .top, spacing: 12) {
                thumbnail.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 4) { details }
                    .frame(width: 180, alignment: .leading)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if singlePreviewHeight != nil { details }
                thumbnail
                if singlePreviewHeight == nil { details }
            }
        }
    }

    private var thumbnail: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { geometry in
                AssetThumbnail(url: model.previewURL(unit), height: geometry.size.height, canLoad: unit.previewPath != nil)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(height: singlePreviewHeight)
            .overlay(palette.control.stroke(selected ? palette.accentText : .clear, lineWidth: 3))
            .overlay(alignment: .bottomLeading) {
                if unit.category == "stalker" {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stalker · " + String(unit.createdAt.prefix(16)).replacingOccurrences(of: "T", with: " "))
                            .font(.caption2.weight(.semibold)).lineLimit(1)
                        Text(([String(localized: "\(unit.tracks) pistas")] + (durationLabel(unit.duration).map { [$0] } ?? []) + [String(localized: "\(unit.paths.count) archivos")]).joined(separator: " · "))
                            .font(.caption2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 5))
                    .padding(5).padding(.bottom, 10).allowsHitTesting(false)
                } else if (unit.isInsta360 || unit.detectedFamily == "h6") && unit.paths.count > 1 {
                    Text("\(unit.paths.count) archivos juntos")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 5))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(TapGesture(count: 2).onEnded { model.quickLookURL = model.previewURL(unit) })
            .simultaneousGesture(TapGesture().onEnded {
                let flags = NSEvent.modifierFlags
                model.select(unit.id, extend: flags.contains(.command), range: flags.contains(.shift))
            })
            .opacity(unit.discard ? 0.35 : 1)
            .overlay(alignment: .bottomTrailing) {
                if !unit.isSupport && !unit.isOther && unit.category != "stalker" {
                    Button { unit.discard.toggle() } label: {
                        Image(systemName: unit.discard ? "trash.fill" : "trash")
                            .font(.caption).foregroundStyle(unit.discard ? palette.warning : palette.ink)
                            .padding(5).background(palette.canvas.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain).padding(5)
                    .help(unit.discard ? "Conservar: vuelve al respaldo" : "Descartar: no se respalda; si limpias la SD, se borra sin copia")
                    .accessibilityLabel(unit.discard ? "Conservar" : "Descartar")
                }
            }
            .overlay(alignment: .topLeading) {
                // One mark per unit: backed up as always and also copied to the editing disk. A badge, not a star, so it
                // does not read as a favourite; shown on hover until marked (docs/features/ingest-work-choice.md).
                let marked = model.copyChoice == "some" && unit.copyForEditing
                if model.marksEditingPerUnit && unit.canCopyForEditing && (marked || hovering || model.copyChoice == "some") {
                    Button { model.toggleEditingCopy(unit.id) } label: {
                        Label(marked ? "Edición" : "+ Edición", systemImage: marked ? "checkmark" : "scissors")
                            .font(.caption2.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(marked ? palette.canvas : palette.ink)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(marked ? palette.accentText : palette.canvas.opacity(0.9), in: Capsule())
                    }
                    .buttonStyle(.plain).padding(5)
                    .help(marked ? "Va al respaldo y también al SSD para editar. Toca para dejarla sólo en el respaldo."
                                 : "Copiar también al SSD para editar; el respaldo no cambia")
                    .accessibilityLabel(marked ? "Quitar de la copia para editar" : "Copiar también para editar")
                }
            }
            .onHover { hovering = $0 }
            Text(model.profileName(effectiveProfile))
                .font(.caption2.weight(.medium)).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .foregroundStyle(.white)
                .background(.black.opacity(0.72), in: Capsule())
                .padding(5).allowsHitTesting(false)
        }
    }

    @ViewBuilder private var details: some View {
        if unit.category != "stalker" {
            Text(URL(fileURLWithPath: unit.paths.first ?? "").lastPathComponent)
                .font(.caption.weight(.medium)).lineLimit(1).truncationMode(.middle)
            Text(bytesLabel(unit.bytes) + (unit.detectedCamera.isEmpty ? "" : " · " + unit.detectedCamera))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if unit.convertsHandycamMovie {
                Label("Video · Convertir a MP4", systemImage: "film").font(.caption2).foregroundStyle(.secondary)
            }
            if unit.discard {
                Label("Descartada · no se respalda", systemImage: "trash").font(.caption2).foregroundStyle(palette.warning).lineLimit(1)
            } else if unit.missionState == "matched" {
                Label(unit.missionPlan, systemImage: "map").font(.caption2).lineLimit(1).truncationMode(.middle).help("Foto de misión")
            } else if unit.missionState == "none" && unit.missionLikely {
                Label("Sin registro · parece de misión", systemImage: "scope").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else if unit.missionState == "pending_export" {
                Label(unit.missionLikely ? "Falta el export · parece de misión" : "Falta el export", systemImage: "clock.badge.questionmark")
                    .font(.caption2).foregroundStyle(palette.warning).lineLimit(1)
            }
        }
        if unit.isOther {
            Button { unit.includeOther.toggle() } label: {
                Label(unit.includeOther ? "Incluir en el respaldo" : "Se queda en la SD",
                      systemImage: unit.includeOther ? "checkmark.circle.fill" : "circle")
            }.buttonStyle(.link).font(.caption)
            .help("Incluye este archivo para respaldarlo y aplicarle la limpieza del plan")
        } else if unit.isSupport {
            Text("Datos de cámara incluidos · sin proyecto propio").font(.caption).foregroundStyle(.secondary)
        } else if editingProject {
            HStack(spacing: 4) {
                TextField(unit.category == "stalker" ? "Proyecto de esta sesión" : "Proyecto de este archivo", text: $unit.project)
                    .textFieldStyle(.plain).font(.caption).onSubmit { editingProject = false }
                    .focused($projectFieldFocused)
                    // The pencil puts the cursor in the field: type and Enter saves, no second click.
                    .onAppear { DispatchQueue.main.async { projectFieldFocused = true } }
                Button { editingProject = false } label: { Image(systemName: "checkmark") }.buttonStyle(.plain).help("Listo")
            }
            ProjectNamePreview(model: model, name: unit.project)
            if unit.project.isEmpty && !unit.suggestedProject.isEmpty {
                Button("Sugerido: \(unit.suggestedProject)") { unit.project = unit.suggestedProject; unit.country = unit.suggestedCountry; editingProject = false }
                    .buttonStyle(.link).font(.caption2).lineLimit(1).help(Text(verbatim: unit.suggestedNote))
            }
        } else {
            HStack(spacing: 4) {
                if effectiveProject.isEmpty {
                    Text(unit.suggestedProject.isEmpty ? "Sin proyecto" : "Sugerido: \(unit.suggestedProject)").font(.caption2).foregroundStyle(palette.warning).lineLimit(1)
                        .help(Text(verbatim: unit.suggestedNote))
                } else {
                    Text(effectiveProject).font(.caption2.weight(.medium)).lineLimit(1).help(effectiveProject)
                    if unit.project.isEmpty { Text("lote").font(.system(size: 9)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                Button { editingProject = true } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).font(.caption2).help("Cambiar proyecto de esta unidad")
            }.frame(height: 16)
        }
        if unit.detectedCamera.lowercased().hasPrefix("dji") || unit.camera != "auto" {
            Menu {
                ForEach(["auto", "dji-drone", "dji-360", "dji-action", "sony", "canon", "insta360", "generic"], id: \.self) { value in
                    Button(value == "auto" ? String(localized: "Detectada") : value) { unit.camera = value }
                }
            } label: { Label(unit.camera == "auto" ? unit.detectedCamera : unit.camera, systemImage: unit.needsCameraReview ? "questionmark.circle" : "camera") }
                .menuStyle(.borderlessButton).font(.caption2).fixedSize()
                .foregroundStyle(unit.needsCameraReview ? palette.warning : palette.ink)
                .help("Clasificar cámara")
        }
    }
}
