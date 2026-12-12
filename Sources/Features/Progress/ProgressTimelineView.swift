import PhotosUI
import SwiftUI

/// Progress: one timeline, so cause and effect are read together.
///
/// Named `ProgressTimelineView` rather than `ProgressView` because SwiftUI
/// already owns that name and shadowing it would make every spinner in the
/// app ambiguous.
///
/// The ordering is the argument. Each card carries a photograph, the trend
/// weight on that day, and the change since the card below it — so scrolling
/// down is scrolling backwards through the journey, with the numbers attached
/// to the picture rather than on a separate screen.
struct ProgressTimelineView: View {
    @Bindable var progress: ProgressStore
    @Bindable var weight: WeightStore

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isAddingMeasurement = false
    @State private var isTakingPhoto = false
    @State private var zoomed: ProgressPhoto?
    /// How far through a batch of chosen photographs we are, or `nil`.
    @State private var importing: (done: Int, total: Int)?
    @State private var note: String?

    private var moments: [ProgressMoment] {
        progress.timeline(trend: weight.trend)
    }

    /// Every photograph on the timeline, in the order the grids read them:
    /// left to right across a day, then down through the days. The viewer
    /// swipes along this, so a swipe goes the same way as a scroll.
    private var allPhotos: [ProgressPhoto] {
        moments.flatMap(\.photos)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    actions
                    measurementSummary
                    timeline
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Progress")
            // Waist measurements recorded elsewhere arrive here rather than
            // having to be typed in twice.
            .task { await progress.syncWaistFromHealth() }
            .sheet(isPresented: $isAddingMeasurement) {
                MeasurementEntrySheet(progress: progress)
            }
            // Full screen rather than a card. A card leaves a strip of the
            // screen behind it showing through at the top, which is the one
            // thing you do not want when the whole point of a tap is to get
            // everything except the photograph out of the way.
            .fullScreenCover(item: $zoomed) { photo in
                // The whole timeline, not just the one tapped, so the viewer
                // can be swiped through. `allPhotos` is in the same order the
                // grid draws them in.
                PhotoDetailSheet(photos: allPhotos, start: photo, progress: progress)
            }
            .fullScreenCover(isPresented: $isTakingPhoto) {
                CameraCapture { image in
                    progress.addPhoto(image)
                }
                .ignoresSafeArea()
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await load(items) }
            }
        }
    }

    /// Reads the chosen photographs in, one at a time.
    ///
    /// One at a time rather than all at once on purpose: each one is
    /// downscaled and JPEG-encoded, and doing twenty of those in a single
    /// pass holds the main actor long enough to freeze the screen. Between
    /// each the count goes up, so a long import looks like it is working
    /// rather than like it has hung.
    private func load(_ items: [PhotosPickerItem]) async {
        defer {
            pickerItems = []
            importing = nil
        }
        var added = 0
        for (index, item) in items.enumerated() {
            importing = (done: index, total: items.count)
            await Task.yield()
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data)
            else { continue }
            // Dated now rather than from the photograph's own metadata: a
            // picture chosen from the library may be months old, and
            // silently backdating it would move a card down the timeline
            // for reasons the user cannot see.
            if progress.addPhoto(image) != nil { added += 1 }
        }
        if added < items.count {
            let missed = items.count - added
            note = missed == 1
                ? "One photo could not be read."
                : "\(missed) photos could not be read."
        } else {
            note = nil
        }
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                // Taking one now and choosing ones already taken are
                // different enough to be different buttons. Folding them
                // into a single menu would put the most common thing on
                // this screen two taps away.
                Button {
                    isTakingPhoto = true
                } label: {
                    ActionLabel(title: "Camera", symbol: "camera")
                }
                .buttonStyle(.plain)
                .disabled(!CameraCapture.isAvailable)
                .opacity(CameraCapture.isAvailable ? 1 : 0.4)
                .accessibilityHint("Takes a progress photo now")

                PhotosPicker(
                    selection: $pickerItems,
                    // No ceiling: somebody arriving with a year of photos
                    // already on their phone should be able to bring all of
                    // them in one go rather than twenty at a time.
                    maxSelectionCount: nil,
                    selectionBehavior: .ordered,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    ActionLabel(title: "Photos", symbol: "photo.on.rectangle")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Chooses one or more photos from your library")

                Button {
                    isAddingMeasurement = true
                } label: {
                    ActionLabel(title: "Measure", symbol: "ruler")
                }
                .buttonStyle(.plain)
            }

            if let importing {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Adding photo \(importing.done + 1) of \(importing.total)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !CameraCapture.isAvailable {
                Text("This device has no camera.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }


    // MARK: - Measurements

    @ViewBuilder
    private var measurementSummary: some View {
        let latest = progress.latestMeasurements
        if !latest.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Latest measurements").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(latest) { reading in
                            measurementTile(reading)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private func measurementTile(_ reading: BodyMeasurement) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(reading.site.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text("\(reading.inches, format: .number.precision(.fractionLength(1)))\"")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
            if let change = progress.change(for: reading.site) {
                let inches = change / 2.54
                Text("\(inches > 0 ? "+" : "")\(inches, format: .number.precision(.fractionLength(1)))\" overall")
                    .font(.system(size: 10))
                    .foregroundStyle(inches < 0 ? .green : .secondary)
            } else {
                Text("first reading")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minWidth: 92, alignment: .leading)
        .padding(.vertical, 11)
        .padding(.horizontal, 13)
        .background(Color.card, in: .rect(cornerRadius: 14))
    }

    // MARK: - Timeline

    @ViewBuilder
    private var timeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Timeline").font(.headline)

            if moments.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Nothing here yet.")
                        .font(.subheadline.weight(.medium))
                    Text("Add a photo or a measurement and it lands on this timeline beside your weight trend, so you can see what changed and what it looked like.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Photos stay on this phone. Verus uploads them nowhere, and they are encrypted while it is locked. Saving or sharing one is yours to do.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.card, in: .rect(cornerRadius: 16))
            } else {
                ForEach(moments) { moment in
                    momentCard(moment)
                }
            }
        }
    }

    private func momentCard(_ moment: ProgressMoment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(moment.day, format: .dateTime.weekday(.abbreviated).day().month(.wide))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let trend = moment.trendPounds {
                    Text("\(trend, format: .number.precision(.fractionLength(1))) lb")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 13)
            .padding(.bottom, moment.changeSincePreviousPounds == nil ? 11 : 2)

            if let change = moment.changeSincePreviousPounds {
                Text("\(change > 0 ? "+" : "")\(change, format: .number.precision(.fractionLength(1))) lb since the last entry")
                    .font(.caption)
                    .foregroundStyle(change < 0 ? .green : .secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 11)
            }

            if !moment.photos.isEmpty {
                // A grid rather than a row that scrolls sideways. A day's
                // photographs are meant to be compared with each other, and
                // two of three being off the edge of the card is the one
                // layout that stops you doing that. Scrolling is now all in
                // one direction: down, through the days.
                LazyVGrid(columns: Self.photoColumns, spacing: 8) {
                    ForEach(moment.photos) { photo in
                        Button { zoomed = photo } label: {
                            thumbnail(photo)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            if !moment.measurements.isEmpty {
                HStack(spacing: 14) {
                    ForEach(moment.measurements) { reading in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(reading.site.label)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text("\(reading.inches, format: .number.precision(.fractionLength(1)))\"")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 13)
            }
        }
        .background(Color.card, in: .rect(cornerRadius: 16))
    }

    /// Three across. Wider than that and a progress photo is too small to
    /// read; narrower and a week of them needs scrolling of its own.
    private static let photoColumns = [GridItem](
        repeating: GridItem(.flexible(), spacing: 8), count: 3
    )

    /// One photograph in the grid.
    ///
    /// Sized by the cell it lands in rather than by a fixed width, so three
    /// of them fit whatever the phone, and held to the same three-by-four
    /// shape whichever way the picture was taken — a grid of mixed portrait
    /// and landscape tiles is a jumble, and the point here is comparison.
    private func thumbnail(_ photo: ProgressPhoto) -> some View {
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image = progress.thumbnail(for: photo) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay {
                            Image(systemName: "photo").foregroundStyle(.tertiary)
                        }
                }
            }
            .clipShape(.rect(cornerRadius: 11))
    }
}

/// One of the three buttons above the timeline.
///
/// Icon over label rather than beside it, so three of them fit across a
/// phone without the words being shrunk to fit or cut off.
///
/// A view of its own rather than a method on `ProgressTimelineView`, because
/// `PhotosPicker` builds its label outside the main actor and a method on a
/// `View` cannot be called from there.
private struct ActionLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.card, in: .rect(cornerRadius: 14))
    }
}

// MARK: - Measurement entry

private struct MeasurementEntrySheet: View {
    @Bindable var progress: ProgressStore
    @Environment(\.dismiss) private var dismiss

    @State private var site: MeasurementSite = .waist
    @State private var value = ""

    private var parsed: Double? {
        guard let inches = Double(value.trimmingCharacters(in: .whitespaces)) else { return nil }
        // A tape around a human limb or torso does not read outside this.
        return (5...80).contains(inches) ? inches : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Where", selection: $site) {
                    ForEach(MeasurementSite.allCases.sorted { $0.sortOrder < $1.sortOrder }) { site in
                        Text(site.label).tag(site)
                    }
                }
                HStack {
                    TextField("0.0", text: $value)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                    Text("inches").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add measurement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let parsed else { return }
                        progress.record(parsed, site: site)
                        dismiss()
                    }
                    .disabled(parsed == nil)
                }
            }
        }
        .presentationDetents([.height(240)])
    }
}

// MARK: - Photo detail

/// One photograph, full size, with the rest of the timeline a swipe away.
///
/// It is given the whole timeline rather than the one photograph that was
/// tapped. Opening a picture and finding it is a dead end — Done, scroll,
/// tap, Done, scroll, tap — was the thing wrong with this screen; comparing
/// two photographs is most of why anybody takes them.
///
/// The order is the order the grid reads in: left to right, down the days.
/// So a swipe forwards goes down the timeline, which is backwards in time,
/// and matches the direction the screen behind it scrolls.
private struct PhotoDetailSheet: View {
    @Bindable var progress: ProgressStore
    @Environment(\.dismiss) private var dismiss

    /// Held in state rather than read from the store, so a deletion can take
    /// one out from under the pager without the pager losing its place.
    @State private var photos: [ProgressPhoto]
    @State private var currentID: ProgressPhoto.ID

    @State private var confirmingDelete = false
    @State private var sharing: ShareableFile?
    @State private var note: String?
    @State private var isSaving = false

    /// Whether the bar across the top is out of the way.
    ///
    /// A tap on the picture puts it away and a second tap brings it back,
    /// the way every photo viewer on the phone behaves. It is worth having
    /// here because a progress photo is a picture of a body, and the bar sits
    /// across the top of one.
    @State private var chromeHidden = false

    /// What each page draws. Never more than three entries — see
    /// `PhotoViewer.window`.
    @State private var shown: [ProgressPhoto.ID: UIImage] = [:]
    /// Which of `shown` are the stored photograph rather than its thumbnail,
    /// so shifting the window does not re-read a file it already has.
    @State private var fullSized: Set<ProgressPhoto.ID> = []

    init(photos: [ProgressPhoto], start: ProgressPhoto, progress: ProgressStore) {
        self.progress = progress
        _photos = State(initialValue: photos)
        _currentID = State(initialValue: start.id)
    }

    /// A file on its way to the share sheet. `URL` is not `Identifiable`, and
    /// `.sheet(item:)` wants something that is.
    private struct ShareableFile: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    private var current: ProgressPhoto? {
        photos.first { $0.id == currentID }
    }

    private var currentIndex: Int? {
        photos.firstIndex { $0.id == currentID }
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $currentID) {
                ForEach(photos) { photo in
                    page(photo).tag(photo.id)
                }
            }
            // Dots would sit under a hundred photographs and tell you
            // nothing; the count in the title bar says the same thing in
            // less space and stays readable at any length.
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            // Pull down to leave. A card sheet gave this for free; a
            // full-screen cover does not, and without it the only way out
            // with the bar hidden is to tap it back first.
            //
            // `simultaneousGesture` so it runs alongside the pager rather
            // than in place of it, and the guard on which way the finger
            // went so a swipe between photographs is never read as one.
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { drag in
                        let down = drag.translation.height
                        guard down > 110, down > abs(drag.translation.width) * 1.5
                        else { return }
                        dismiss()
                    }
            )
            // Keyed on the current photograph: every swipe cancels the load
            // in flight and starts the one for where you actually landed, so
            // flicking through ten pages reads one file, not ten.
            .task(id: currentID) { await loadWindow() }
            .overlay(alignment: .bottom) { noteBanner }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .statusBarHidden(chromeHidden)
            // Dark whatever the rest of the app is set to, because this
            // screen is black whatever the rest of the app is set to. In
            // light appearance the date was being drawn in the light theme's
            // near-black on top of that — there, legibly, and invisible. The
            // buttons were fine only because iOS gives those their own
            // treatment; a plain title gets none.
            .preferredColorScheme(.dark)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .principal) { title }
                // Share on its own rather than inside the menu: it is the one
                // of these somebody came here to do, and the sheet it opens
                // can save to Photos, AirDrop, message or mail the picture
                // without Verus needing a button for each.
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        share()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share this photo")
                    .disabled(fileURL == nil)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            Task { await saveToPhotos() }
                        } label: {
                            Label("Save to Photos", systemImage: "square.and.arrow.down")
                        }
                        .disabled(fileURL == nil || isSaving)

                        Divider()

                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Label("Delete photo", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
            .sheet(item: $sharing) { file in
                ShareSheet(items: [file.url])
            }
            // The readable copy exists only for as long as the sheet is open.
            .onChange(of: sharing) { previous, current in
                if current == nil, let previous {
                    PhotoExport.discard(previous.url)
                }
            }
            .confirmationDialog(
                "Delete this photo?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete photo", role: .destructive) { deleteCurrent() }
            } message: {
                Text("The image file is removed from this phone. This cannot be undone. A copy you have already saved or shared is not affected.")
            }
        }
    }

    // MARK: - Pages

    /// The date, and where you are if there is anywhere else to be.
    ///
    /// The count is the only thing on screen that says a swipe will do
    /// anything, now that the page dots are off.
    @ViewBuilder
    private var title: some View {
        VStack(spacing: 1) {
            Text((current ?? photos.first)?.date ?? .now,
                 format: .dateTime.day().month(.wide).year())
                .font(.subheadline.weight(.semibold))
            if photos.count > 1, let currentIndex {
                Text("\(currentIndex + 1) of \(photos.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    /// One page.
    ///
    /// Draws whatever `shown` has for this photograph: the stored image once
    /// it is read, its thumbnail in the meantime, and nothing at all for
    /// pages outside the window. A page outside the window is one you cannot
    /// see without first swiping to its neighbour, and swiping moves the
    /// window — so in practice the empty case shows up only on a hard flick.
    private func page(_ photo: ProgressPhoto) -> some View {
        ZStack {
            Color.black
            if let image = shown[photo.id] {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ProgressView().tint(.white)
            }
        }
        .ignoresSafeArea()
        // The whole page, not just the picture: a tap on the black beside a
        // portrait photograph is still a tap on the photograph as far as
        // anyone holding the phone is concerned.
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.22)) { chromeHidden.toggle() }
        }
        .accessibilityAddTraits(.isImage)
        .accessibilityHint(chromeHidden ? "Shows the controls" : "Hides the controls")
    }

    /// Reads the photographs around the current one, and lets the rest go.
    ///
    /// Thumbnails first, for all three, because they are already in memory
    /// and put a picture on the adjacent pages immediately. Then the stored
    /// files, current first, with a yield between each so a swipe animates
    /// while they are being read.
    private func loadWindow() async {
        guard let currentIndex else { return }
        let window = PhotoViewer
            .window(around: currentIndex, count: photos.count)
            .map { photos[$0] }
        let keep = Set(window.map(\.id))

        // Prune first, so three images is the ceiling however far you swipe.
        shown = shown.filter { keep.contains($0.key) }
        fullSized.formIntersection(keep)

        for photo in window where shown[photo.id] == nil {
            shown[photo.id] = progress.thumbnail(for: photo)
        }

        for photo in window where !fullSized.contains(photo.id) {
            await Task.yield()
            if Task.isCancelled { return }
            guard let image = progress.image(for: photo) else { continue }
            shown[photo.id] = image
            fullSized.insert(photo.id)
        }
    }

    private var fileURL: URL? {
        guard let current,
              let url = progress.url(for: current),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    // MARK: - Deleting

    /// Takes the photograph out of the store and out of the pager, and lands
    /// on whatever is now in its place.
    private func deleteCurrent() {
        guard let current, let currentIndex else { return }
        progress.delete(current)
        shown[current.id] = nil
        fullSized.remove(current.id)
        let next = PhotoViewer.indexAfterDeleting(currentIndex, count: photos.count)
        photos.remove(at: currentIndex)
        guard let next else {
            dismiss()
            return
        }
        currentID = photos[next].id
    }

    // MARK: - Leaving the app

    private func share() {
        guard let current, let source = fileURL else { return }
        let name = PhotoExport.name(for: current.date, calendar: progress.calendar)
        guard let copy = try? PhotoExport.temporaryCopy(of: source, named: name) else {
            show("Could not prepare that photo to share.")
            return
        }
        sharing = ShareableFile(url: copy)
    }

    private func saveToPhotos() async {
        guard let current, let source = fileURL, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        switch await PhotoExport.saveToLibrary(fileAt: source, date: current.date) {
        case .saved:
            show("Saved to Photos")
        case .denied:
            show("Verus needs permission to add photos. Settings › Verus › Photos.")
        case .failed(let reason):
            show(reason)
        }
    }

    /// A line at the bottom that takes itself away again.
    ///
    /// An alert for a save that worked is a dialog somebody has to dismiss to
    /// carry on looking at their own photograph.
    private func show(_ message: String) {
        note = message
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if note == message { note = nil }
        }
    }

    @ViewBuilder
    private var noteBanner: some View {
        if let note {
            Text(note)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(.ultraThinMaterial, in: .capsule)
                .padding(.horizontal, 30)
                .padding(.bottom, 44)
                .transition(.opacity)
        }
    }
}

#Preview {
    ProgressTimelineView(
        progress: ProgressStore(root: nil),
        weight: WeightStore(fileURL: nil, health: nil, seedWhenEmpty: true)
    )
}
