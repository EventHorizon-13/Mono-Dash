// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import DeveloperToolsSupport

/// Template images from LineIcons.xcassets. The same geometry is used in
/// normal, selected and disabled states, including native iOS tabs.
enum MonoIcon: String, CaseIterable {
    case app, archive, back, backCircle, bars, bell, book, box, cal, cancel, cards, check
    case checked, checklist, chevronDown, circle, clipboard, clock, cloud, code, copy, cpu
    case db, disk, doc, dot, down, downRight, download, downloadFile, downward, error, face
    case file, folder, forward, gear, globe, half, info, key, keyboard, layers, left
    case lineGraph, link, list, listBox, live, lock, mail, message, meter, more, newFile
    case node, pair, pause, pencil, people, person, photo, pie, play, plus, ram, redo
    case refresh, rename, right, save, seal, search, send, server, share, shield
    case shieldOutline, shieldWarning, shrink, snap, speaker, split, stack, star, starOff
    case starOn, stars, terminal, textSize, timer, tools, trash, tray, tune, undo, unlock
    case untrusted, up, upRight, upward, warn, warning, wave, zip

    var asset: String { "mono-" + rawValue }
    var resource: ImageResource { ImageResource(name: asset, bundle: .main) }
}

/// The 24-unit artwork is sized independently of the control's hit area.
struct MonoGlyph: View {
    let icon: MonoIcon
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    let size: CGFloat

    init(_ icon: MonoIcon, size: CGFloat) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        let side = size * min(1.2, max(0.90, scale))
        Image(icon.asset)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
    }
}

extension PanelFile {
    var symbol: MonoIcon {
        if directory { return .folder }
        if special { return .speaker }
        if symlink { return .link }
        if isImage { return .photo }
        return isText ? .doc : .file
    }
}
