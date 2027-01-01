import Foundation
import CryptoKit

// Run from the directory containing the release artifacts. No Keychain access needed.
func require(_ condition: Bool, _ message: String) {
    if !condition { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1) }
}
func contents(_ path: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
}
let info = try PropertyListSerialization.propertyList(
    from: contents("HelmetWallpaper.app/Contents/Info.plist"), format: nil
) as! [String: Any]
let publicKey = try Curve25519.Signing.PublicKey(
    rawRepresentation: Data(base64Encoded: info["SUPublicEDKey"] as! String)!
)
let feed = try contents("appcast.xml")
let dmg = try contents("HelmetWallpaper.dmg")
let marker = Data("<!-- sparkle-signatures:".utf8)
guard let separator = feed.range(of: marker, options: .backwards) else { exit(1) }
let body = feed.prefix(upTo: separator.lowerBound)
let trailer = String(decoding: feed[separator.upperBound...], as: UTF8.self)
let lines = trailer.split(separator: "\n")
require(lines.count == 3 && lines[1] == "length: \(body.count)" && lines[2] == "-->", "Invalid feed length")
guard let sig = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))) else { exit(1) }
require(publicKey.isValidSignature(sig, for: body), "Invalid feed signature")
let xml = try XMLDocument(data: body, options: [.nodeLoadExternalEntitiesNever])
func value(_ path: String) throws -> String {
    let nodes = try xml.nodes(forXPath: "/rss/channel/" + path)
    guard nodes.count == 1, let text = nodes.first?.stringValue else { exit(1) }
    return text
}
let base = "https://github.com/ArtheaConsulting/helmet-wallpaper-macos/releases"
let version = info["CFBundleShortVersionString"] as! String
require(info["SUFeedURL"] as? String == base + "/latest/download/appcast.xml", "Wrong feed URL")
for flag in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"] {
    require(info[flag] as? Bool == true, "Missing " + flag)
}
for (element, key) in [("bundleIdentifier","CFBundleIdentifier"), ("item/version","CFBundleVersion"),
                       ("item/shortVersionString","CFBundleShortVersionString"), ("item/minimumSystemVersion","LSMinimumSystemVersion")] {
    let path = element.replacingOccurrences(of: "item/", with: "")
    let prefix = element.hasPrefix("item/") ? "item/" : ""
    require(try value(prefix + "sparkle:" + path) == info[key] as? String, "Mismatch for " + key)
}
require(try value("item/enclosure/@url") == base + "/download/v\(version)/HelmetWallpaper.dmg", "Wrong DMG URL")
require(try value("item/enclosure/@length") == String(dmg.count), "Invalid DMG length")
let signature = try value("item/enclosure/@sparkle:edSignature")
guard let dmgSignature = Data(base64Encoded: signature) else { exit(1) }
require(publicKey.isValidSignature(dmgSignature, for: dmg), "Invalid DMG signature")
print("Verified signed feed and disk image for Helmet Wallpaper \(version)")
