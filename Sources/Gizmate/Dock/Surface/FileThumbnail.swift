import AppKit
import AVFoundation
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// What a path actually looks like: the picture itself for an image, a frame
/// for a video, the folder icon for a folder, the type icon for everything
/// else.
///
/// `NSWorkspace.icon(forFile:)` — what a card drew before this — only ever
/// answers the *type* question, so a folder of screenshots rendered forty
/// identical grey glyphs and the one thing a person picks a file out of a
/// shelf by was missing. QuickLook is the same source Finder's own icon view
/// reads, and `representationTypes: .all` is what makes it degrade to that
/// type icon rather than to nothing when a file has no preview to give.
struct FileThumbnail: View {
    let path: String
    /// Whether the pointer is on the card showing this. A movie then plays,
    /// muted and looping, in place of its still — a still says what a video
    /// is of, not what happens in it. Told rather than tracked: the card
    /// owns the answer (`SurfaceCard.hovered`), because the AppKit view that
    /// owns a selectable card's mouse sits over this and would swallow a
    /// `.onHover` here. Grid cells only, by way of who passes it: a card is
    /// big enough for a moving picture to mean something, a 24pt list glyph
    /// is not.
    var hovered = false

    /// Seeded from the cache in `init` rather than inside `.task`, the same
    /// reasoning `FolderHubView` seeds its rows with: `.task` runs after the
    /// first frame, so a preview already in memory would still flash the
    /// fallback glyph every single time the panel opens.
    @State private var thumbnail: NSImage?
    @State private var playing = false

    init(path: String, hovered: Bool = false) {
        self.path = path
        self.hovered = hovered
        _thumbnail = State(initialValue: FileThumbnails.cached(path))
    }

    private var isVideo: Bool {
        UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .movie) == true
    }

    var body: some View {
        // The generic icon stands in until QuickLook answers — never a spinner
        // or a blank box. A shelf that flickers empty on every open reads as
        // broken, and the fallback is exactly what the card used to show
        // anyway, so the worst case is what shipped before.
        Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .aspectRatio(contentMode: .fit)
            // Over the still rather than in place of it, so the frame the
            // still occupies is the frame the video plays in — the same
            // aspect, since the still is one of its frames.
            .overlay {
                if playing {
                    VideoLoop(url: URL(fileURLWithPath: path))
                }
            }
            // A beat before playing: the pointer crosses every card in the
            // first row on its way into the panel, and a shelf that spins up
            // a decoder for each one it passes over is a shelf that stutters.
            // `.task(id:)` cancels the wait the moment the pointer leaves.
            .task(id: hovered) {
                guard hovered, isVideo else {
                    playing = false
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                playing = true
            }
            .task(id: path) {
                guard thumbnail == nil else { return }
                thumbnail = await FileThumbnails.generate(for: path)
            }
    }
}

/// One movie, playing silently on repeat for as long as the view exists.
private struct VideoLoop: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> VideoLoopView { VideoLoopView(url: url) }
    func updateNSView(_ view: VideoLoopView, context: Context) {}
}

final class VideoLoopView: NSView {
    private let player = AVQueuePlayer()
    /// Held: the looper keeps the queue fed, and it stops the moment nothing
    /// holds it.
    private var looper: AVPlayerLooper?

    init(url: URL) {
        super.init(frame: .zero)
        wantsLayer = true
        player.isMuted = true
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.play()
    }

    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        return layer
    }

    /// Never takes a click: the card's own mouse view is what the pointer is
    /// talking to, and this is a picture that happens to move.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    deinit { player.pause() }
}

/// The QuickLook call and the memory it is worth keeping.
///
/// Split from the view so the cache survives the view: a dock panel's SwiftUI
/// tree is rebuilt from scratch every time the pointer nears the edge, and a
/// cache owned by a card would be thrown away with it — which is the whole
/// difference between a shelf that opens instantly and one that redraws
/// itself a hundred previews at a time.
@MainActor
enum FileThumbnails {
    /// One request size for every caller, not one per cell: a surface's column
    /// is at most twice its 96pt minimum before the grid adds a column
    /// instead, so 128pt covers the widest cell that can exist and a single
    /// cache entry then serves every panel that asks for the same path.
    private static let side: CGFloat = 128

    /// `NSCache` rather than a dictionary: a shelf pointed at a Downloads
    /// folder holds hundreds of previews, and eviction under memory pressure
    /// is the one thing a hand-rolled cache would have to reimplement.
    private static let cache = NSCache<NSString, NSImage>()

    static func cached(_ path: String) -> NSImage? {
        cache.object(forKey: path as NSString)
    }

    /// Paths QuickLook has no preview for, so a shelf of archives asks once
    /// each rather than on every redraw. Cleared with the cache it shadows.
    private static var withoutPreview: Set<String> = []

    // ponytail: keyed by path alone, so a file edited in place keeps its old
    // preview until the app restarts. Fold the modification date into the key
    // if that ever bites — the rows already read it for sorting.
    static func generate(for path: String) async -> NSImage? {
        guard !withoutPreview.contains(path) else { return nil }
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path),
            size: CGSize(width: side, height: side),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            // `.thumbnail` alone, not `.all`: asked for all of them, QuickLook
            // answers with whatever it can produce *now*, and for a file it has
            // not previewed before — a 3 GB screen recording — that is the type
            // icon. The cache then kept that icon for the rest of the session,
            // so a clipboard history showed the recording as a grey .MOV glyph
            // and never caught up (2026-09-17). The caller already draws the
            // type icon while this is in flight and if it comes back with
            // nothing, so the degrade `.all` was there for is not lost.
            representationTypes: .thumbnail
        )
        // A failure here is not worth surfacing: the caller already draws the
        // type icon, which is a correct answer to "what is this file", just a
        // less specific one.
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            withoutPreview.insert(path)
            return nil
        }
        cache.setObject(representation.nsImage, forKey: path as NSString)
        return representation.nsImage
    }
}
