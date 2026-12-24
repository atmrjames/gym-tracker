import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import GymCore
import GymStore

/// How he sets an exercise up, in his words and photos: a seated row on the mid pulley, the seat's pin, the handle
/// (James, 24 Dec). On the exercise's page, under a workout's ⓘ, and from an exercise's ⋯ menu.
struct SetupSection: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context

    var body: some View {
        Section {
            TextField("Pulley height, seat, pin, handle…", text: Binding(get: { exercise.setup ?? "" }, set: {
                exercise.setup = $0.isEmpty ? nil : $0
                try? context.save()
                Exporter.shared.schedule()
            }), axis: .vertical)
            .lineLimit(1...8)
            SetupPhotoStrip(exercise: exercise, height: 120)
            AddPhotos { images in
                var order = (exercise.orderedSetupPhotos.last?.order ?? -1) + 1
                for jpeg in images {
                    let p = ExerciseSetupPhoto(data: jpeg, order: order)
                    order += 1
                    context.insert(p)
                    p.exercise = exercise
                }
                try? context.save()
            }
        } header: { Text("Your setup") } footer: { Text("Shows under the exercise's name in a workout. Tap a photo to see it full size or delete it.") }
    }
}

/// The setup on its own, from an exercise's ⋯ menu mid-workout.
struct SetupSheet: View {
    let exercise: Exercise
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { SetupSection(exercise: exercise) }
                .navigationTitle(exercise.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        // Full height only: from half height it moved as the keyboard went, so Take a photo missed its first tap.
    }
}

/// An exercise's setup photos in a row; nothing when it has none.
struct SetupPhotoStrip: View {
    let exercise: Exercise
    var height: CGFloat = 70
    @State private var big: ExerciseSetupPhoto?

    var body: some View {
        let photos = exercise.orderedSetupPhotos
        if !photos.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(photos) { p in
                        if let image = SetupThumbs.image(p) {
                            Button { big = p } label: {
                                Image(uiImage: image).resizable().scaledToFill().frame(width: height * 4 / 3, height: height)
                                    .clipShape(.rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain).accessibilityLabel("Setup photo")
                        }
                    }
                }
            }
            .sheet(item: $big) { SetupPhotoView(photo: $0) }
        }
    }
}

/// Small copies kept in memory: a workout's exercise headers redraw often.
@MainActor private enum SetupThumbs {
    private static let cache = NSCache<NSUUID, UIImage>()

    static func image(_ p: ExerciseSetupPhoto) -> UIImage? {
        if let hit = cache.object(forKey: p.uid as NSUUID) { return hit }
        guard let full = p.data.flatMap(UIImage.init(data:)) else { return nil }
        let scale = 480 / max(full.size.width, full.size.height, 1)
        let small = full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale)) ?? full
        cache.setObject(small, forKey: p.uid as NSUUID)
        return small
    }
}

private struct SetupPhotoView: View {
    let photo: ExerciseSetupPhoto
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Group {
                if let image = photo.data.flatMap(UIImage.init(data:)) { Image(uiImage: image).resizable().scaledToFit() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(photo.exercise?.name ?? "Setup").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Delete", systemImage: "trash", role: .destructive) { confirming = true }
                        .confirmationDialog("Delete this photo?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Delete photo", role: .destructive) {
                                dismiss()
                                context.delete(photo)
                                try? context.save()
                            }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Take a photo, or pick some: handed over small, as JPEG.
struct AddPhotos: View {
    let add: ([Data]) -> Void
    @State private var picked: [PhotosPickerItem] = []
    @State private var camera = false

    var body: some View {
        Group {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take a photo", systemImage: "camera") { camera = true }
                    .fullScreenCover(isPresented: $camera) {
                        CameraPicker { data in
                            camera = false
                            if let jpeg = data.flatMap(EquipmentDetailView.shrink) { add([jpeg]) }
                        }
                        .ignoresSafeArea()
                    }
            }
            PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                Label("Add from Photos", systemImage: "photo.badge.plus")
            }
            .onChange(of: picked) { _, new in
                guard !new.isEmpty else { return }
                Task {
                    var out: [Data] = []
                    for p in new {
                        if let data = try? await p.loadTransferable(type: Data.self), let jpeg = EquipmentDetailView.shrink(data) { out.append(jpeg) }
                    }
                    picked = []
                    if !out.isEmpty { add(out) }
                }
            }
        }
    }
}

/// The system camera for one photo; nil when cancelled.
private struct CameraPicker: UIViewControllerRepresentable {
    let done: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
