//
//  PaywallContent.swift
//  Pinline
//
//  What Pinline's paywall shows. Buying stays in the app's own store.
//

import SwiftUI
import MillerSuite
import PinlineCore

extension SuiteShowcaseStyle {
    static let pinline = SuiteShowcaseStyle(always: .dark, SuiteTheme(background: ["#0D1030", "#20174F"], surface: "#242060", surfaceStroke: "#433F76", accent: ["#C7431A", "#B0246E"],
                                  textPrimary: "#ffffff", textSecondary: "#C8C6EC", titleDesign: .rounded))
}

extension SuiteShowcaseContent {
    /// - Parameters:
    ///   - thanks: takes the place of the "free for everyone" line, for example for someone who bought the app before it went free.
    ///   - ranges: the range packs this player may be shown.
    ///   - freePick: only for an app that gives one pack away, and only until it is used.
    @MainActor static func pinline(thanks: String? = nil, freePick: FreePick? = nil, ranges: [PackID]) -> SuiteShowcaseContent {
        func picture(_ name: String, from: CGFloat = 520) -> AnyViewBox { AnyViewBox(PaywallPicture(narrow: "Paywall-\(name)", wide: "Paywall-\(name)-wide", from: from)) }
        func pack(_ id: String, _ title: String, _ picture: String) -> Pack { Pack(productID: id, title: title, art: AnyViewBox(SuiteFill(Image("Paywall-\(picture)")))) }
        return SuiteShowcaseContent(
            appName: "Pinline",
            headline: String(localized: "New ranges,\nnew colors"),
            subheadline: String(localized: "Harder shots and better looking gear. Nothing changes how you aim."),
            hero: picture("hero"),
            sections: [
                .grid(title: String(localized: "Four new ranges"), detail: String(localized: "Each one asks for a different kind of shot."), packs: [
                    pack("com.blainemiller.pinline.pack.trail", String(localized: "3D Trail"), "pack-trail"),
                    pack("com.blainemiller.pinline.pack.nightfall", String(localized: "Nightfall"), "pack-nightfall"),
                    pack("com.blainemiller.pinline.pack.crosswind", String(localized: "Crosswind Course"), "pack-crosswind"),
                    pack("com.blainemiller.pinline.pack.ladder", String(localized: "Distance Ladder"), "pack-ladder")
                ].filter { p in ranges.contains { $0.productID == p.productID } }),
                .grid(title: String(localized: "Dress up your bow"), detail: String(localized: "Looks only, so every match stays fair."), packs: [
                    pack("com.blainemiller.pinline.pack.finishes", String(localized: "Bow Finishes"), "pack-finishes"),
                    pack("com.blainemiller.pinline.pack.vanes", String(localized: "Vanes"), "pack-vanes")
                ]),
            ],
            featured: ["com.blainemiller.pinline.pack.trail", "com.blainemiller.pinline.pack.nightfall", "com.blainemiller.pinline.pack.finishes"],
            preselected: "com.blainemiller.pinline.pack.trail",
            bundlesTitle: String(localized: "Or unlock every game I make"),
            bundles: [
                .init(tier: .playerWon, title: String(localized: "Player Won"), detail: String(localized: "Pinline and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.playerWon, own: "com.blainemiller.pinline", colors: [Color(red: 1.000, green: 0.357, blue: 0.553), Color(red: 0.478, green: 0.169, blue: 0.878)]))),
                .init(tier: .ultimate, title: String(localized: "Ultimate"), detail: String(localized: "Every app and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.ultimate, own: "com.blainemiller.pinline", colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.627, green: 0.169, blue: 0.878)]))),
            ],
            freeNote: thanks ?? String(localized: "Free for everyone: every mode, scene and target, and one pack you choose."),
            freePick: freePick,
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            privacyURL: URL(string: "https://wemiller.com/privacy/")!)
    }
}
