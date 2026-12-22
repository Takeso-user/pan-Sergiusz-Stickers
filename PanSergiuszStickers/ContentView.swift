import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct StickerItem: Identifiable {
    let name: String
    let title: String
    var id: String { name }

    var fileURL: URL? {
        Bundle.main.url(forResource: name, withExtension: "png")
    }

    var pngData: Data? {
        guard let url = fileURL else { return nil }
        return try? Data(contentsOf: url)
    }

    var image: UIImage? {
        guard let url = fileURL else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

struct ContentView: View {
    private let stickers: [StickerItem] = [
        .init(name: "01-hello", title: "Привет"),
        .init(name: "02-heart", title: "Сердечко"),
        .init(name: "03-thumbs-up", title: "Класс"),
        .init(name: "04-wow", title: "Ого"),
        .init(name: "05-coffee", title: "Кофе"),
        .init(name: "06-laugh", title: "Смех"),
        .init(name: "07-kiss", title: "Поцелуй"),
        .init(name: "08-sleepy", title: "Спокойной ночи"),
        .init(name: "09-sad", title: "Грустно"),
        .init(name: "10-thanks", title: "Спасибо"),
        .init(name: "11-angry", title: "Злюсь"),
        .init(name: "12-thinking", title: "Думаю"),
        .init(name: "13-ok", title: "Окей"),
        .init(name: "14-hug", title: "Обнимашки"),
        .init(name: "15-party", title: "Ура!"),
        .init(name: "16-shrug", title: "Не знаю"),
    ]

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    @State private var selectedSticker: StickerItem?
    @State private var shareURL: ShareItem?
    @State private var toastMessage: String?
    @State private var isSavingAll = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 6) {
                        Text("pan Sergiusz")
                            .font(.largeTitle.bold())
                        Text("В Messages: «+» → Stickers → pan Sergiusz.\nНажми на стикер, чтобы скопировать, отправить в любой чат или сохранить в Фото (для iCloud-стикеров на Mac).")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task { await saveAllToPhotos() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSavingAll {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "square.and.arrow.down.on.square")
                            }
                            Text(isSavingAll ? "Сохраняем…" : "Сохранить все 16 в Фото")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(isSavingAll)

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(stickers) { sticker in
                            Button {
                                selectedSticker = sticker
                            } label: {
                                VStack(spacing: 6) {
                                    if let image = sticker.image {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFit()
                                            .padding(6)
                                    }
                                    Text(sticker.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color(.secondarySystemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    copySticker(sticker)
                                } label: {
                                    Label("Скопировать PNG", systemImage: "doc.on.doc")
                                }
                                Button {
                                    if let url = sticker.fileURL {
                                        shareURL = ShareItem(url: url)
                                    }
                                } label: {
                                    Label("Поделиться", systemImage: "square.and.arrow.up")
                                }
                                Button {
                                    Task { await saveStickerToPhotos(sticker) }
                                } label: {
                                    Label("Сохранить в Фото", systemImage: "square.and.arrow.down")
                                }
                            }
                        }
                    }
                }
                .padding()
                .padding(.bottom, 56)
            }

            if let toastMessage {
                Text(toastMessage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: $selectedSticker) { sticker in
            StickerDetailSheet(
                sticker: sticker,
                onCopy: {
                    copySticker(sticker)
                    selectedSticker = nil
                },
                onShare: {
                    let url = sticker.fileURL
                    selectedSticker = nil
                    if let url {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            shareURL = ShareItem(url: url)
                        }
                    }
                },
                onSave: {
                    selectedSticker = nil
                    Task { await saveStickerToPhotos(sticker) }
                }
            )
            .presentationDetents([.medium])
        }
        .sheet(item: $shareURL) { item in
            ActivityView(items: [item.url])
        }
    }

    private func copySticker(_ sticker: StickerItem) {
        guard let data = sticker.pngData else {
            showToast("Не удалось прочитать файл")
            return
        }
        UIPasteboard.general.setData(data, forPasteboardType: UTType.png.identifier)
        showToast("Скопировано! Вставь в любой чат")
    }

    private func saveStickerToPhotos(_ sticker: StickerItem) async {
        guard await ensurePhotoAddPermission() else {
            showToast("Разреши доступ к Фото в Настройках")
            return
        }
        guard let data = sticker.pngData else {
            showToast("Не удалось прочитать файл")
            return
        }
        do {
            try await savePNGDataToPhotos(data)
            showToast("«\(sticker.title)» сохранён в Фото")
        } catch {
            showToast("Ошибка сохранения: \(error.localizedDescription)")
        }
    }

    private func saveAllToPhotos() async {
        guard await ensurePhotoAddPermission() else {
            showToast("Разреши доступ к Фото в Настройках")
            return
        }
        isSavingAll = true
        defer { isSavingAll = false }
        var saved = 0
        for sticker in stickers {
            guard let data = sticker.pngData else { continue }
            if (try? await savePNGDataToPhotos(data)) != nil {
                saved += 1
            }
        }
        showToast("Сохранено в Фото: \(saved) из \(stickers.count)")
    }

    private func ensurePhotoAddPermission() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current == .authorized || current == .limited {
            return true
        }
        if current == .notDetermined {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return status == .authorized || status == .limited
        }
        return false
    }

    private func savePNGDataToPhotos(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = UTType.png.identifier
            request.addResource(with: .photo, data: data, options: options)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            await MainActor.run {
                if toastMessage == text {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        toastMessage = nil
                    }
                }
            }
        }
    }
}

private struct StickerDetailSheet: View {
    let sticker: StickerItem
    let onCopy: () -> Void
    let onShare: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let image = sticker.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 200)
                    .padding(.top, 16)
            }
            Text(sticker.title)
                .font(.title3.bold())

            VStack(spacing: 10) {
                Button(action: onCopy) {
                    Label("Скопировать PNG (в любой чат)", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                HStack(spacing: 10) {
                    Button(action: onShare) {
                        Label("Поделиться", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Button(action: onSave) {
                        Label("В Фото", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 16)
        }
    }
}

private struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
