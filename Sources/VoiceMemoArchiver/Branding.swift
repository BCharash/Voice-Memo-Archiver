import AppKit
import CoreText
import SwiftUI

/// Assets are copied from Memora; neither app depends on the other at runtime.
enum BrandAssets {
    static let bundle: Bundle = {
        // Packaged .app builds place SwiftPM resources inside Contents/Resources.
        if let url = Bundle.main.resourceURL?.appendingPathComponent("VoiceMemoArchiver_VoiceMemoArchiver.bundle"),
           let bundle = Bundle(url: url) { return bundle }
        return Bundle.module
    }()

    static func registerFont() {
        guard let url = bundle.url(forResource: "DancingScript", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
    static let scriptName: String = {
        registerFont()
        guard let url = bundle.url(forResource: "DancingScript", withExtension: "ttf"),
              let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider),
              let name = font.postScriptName else { return "DancingScript-Regular" }
        return name as String
    }()
    static let voiceArtwork: NSImage? = bundle.url(forResource: "VoiceMark", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    static let artwork: NSImage? = bundle.url(forResource: "Memora", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    static let gradient = LinearGradient(colors: [
        Color(red: 0, green: 143.0/255, blue: 201.0/255),
        Color(red: 56.0/255, green: 109.0/255, blue: 242.0/255),
        Color(red: 165.0/255, green: 37.0/255, blue: 230.0/255)
    ], startPoint: .leading, endPoint: .trailing)
}

struct ArchiverWordmark: View {
    // Keep the font, icon/text ratio and tight joining consistent with Memora.
    private let textSize: CGFloat = 40
    private let graphicSize: CGFloat = 50
    // Text-only vertical alignment: negative values raise the script to the
    // abstract E's lower bar. The graphic and header dimensions stay fixed.
    private let textVerticalOffset: CGFloat = -6
    var body: some View {
        HStack(alignment: .center, spacing: 1) {
            if let artwork = BrandAssets.voiceArtwork {
                Image(nsImage: artwork).resizable().scaledToFit()
                    .frame(width: graphicSize, height: graphicSize)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else { script("V") }
            script("oice ")
            if let artwork = BrandAssets.artwork {
                Image(nsImage: artwork).resizable().scaledToFit()
                    .frame(width: graphicSize, height: graphicSize)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else { script("Me") }
            script("mo Archiver")
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Voice Memo Archiver")
    }
    private func script(_ text: String) -> some View {
        Text(text).font(.custom(BrandAssets.scriptName, size: textSize).weight(.medium))
            .tracking(-0.8).foregroundStyle(BrandAssets.gradient)
            .offset(y: textVerticalOffset)
    }
}

/// Matching title bands for the two working areas.
struct ArchiveAreaHeading: View {
    let title: String
    let subtitle: String
    let symbol: String
    var folderPath = false
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.indigo)
                .frame(width: 36, height: 36)
                .background(Color.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 18, weight: .semibold, design: .rounded))
                Text(subtitle).font(folderPath ? .system(size: 14, weight: .medium) : .caption)
                    .foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled).help(subtitle)
            }
            Spacer(minLength: 0)
            if let actionTitle, let action { Button(actionTitle, action: action).controlSize(.small) }
        }
        .padding(.horizontal, 18).frame(height: 82)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.indigo.opacity(0.045))
        .overlay(alignment: .bottom) { Divider() }
    }
}
