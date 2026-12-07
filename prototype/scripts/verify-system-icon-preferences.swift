import Foundation
import AppKit

@main struct SystemIconPreferenceCheck {
    @MainActor static func main() throws {
        let suite = "ApolloCostSystemIconCheck-\(UUID().uuidString)"
        let otherSuite = suite + "-other"
        let defaults = UserDefaults(suiteName: suite)!
        let other = UserDefaults(suiteName: otherSuite)!
        defer { defaults.removePersistentDomain(forName: suite); other.removePersistentDomain(forName: otherSuite) }
        var count = 0
        func expect(_ condition: Bool, _ label: String) {
            guard condition else { fputs("FAIL: \(label)\n", stderr); exit(1) }
            count += 1
        }
        defaults.set("sentinel", forKey: "ApolloCost.recordPreferences.v1")
        let preferences = SystemIconPreferences(defaults: defaults)
        expect(preferences.colors.isEmpty, "new appearance defaults have no overrides")
        expect(preferences.color(for: "报销入账") == "#FFC224", "source yellow default")
        expect(preferences.setColor("#aabbcc", for: "报销入账"), "valid override accepted")
        expect(preferences.color(for: "报销入账") == "#AABBCC", "hex normalized")
        expect(SystemIconPreferences(defaults: defaults).hasOverride("报销入账"), "override survives a fresh instance")
        expect(!SystemIconPreferences(defaults: other).hasOverride("报销入账"), "different runtime domain stays isolated")
        expect(preferences.setColor("#123456", for: "报销收入"), "same source artwork supports distinct semantic roles")
        preferences.reset("报销入账")
        expect(!preferences.hasOverride("报销入账") && preferences.color(for: "报销入账") == "#FFC224", "item-only reset restores default")
        expect(preferences.color(for: "报销收入") == "#123456", "reset preserves a different system icon")
        let before = defaults.dictionary(forKey: SystemIconPreferences.key) as? [String: String]
        for bad in ["#12345", "#1234567", "#GG0000", "123456", "#１２３４５６"] {
            expect(!preferences.setColor(bad, for: "报销收入"), "invalid color rejected: \(bad)")
        }
        expect(!preferences.setColor("#123456", for: "虚构未知图标"), "unknown identity cannot be persisted")
        expect(before == defaults.dictionary(forKey: SystemIconPreferences.key) as? [String: String], "rejected changes are atomic")
        expect(defaults.string(forKey: "ApolloCost.recordPreferences.v1") == "sentinel", "unrelated settings unchanged")
        preferences.reset("报销收入")
        expect(defaults.object(forKey: SystemIconPreferences.key) == nil, "last reset removes only owned appearance key")
        defaults.set(["转账": "#123456", "未知": "#123456", "报销入账": "#BAD"], forKey: SystemIconPreferences.key)
        expect(SystemIconPreferences(defaults: defaults).colors == ["转账": "#123456"], "malformed stored appearance is filtered")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:144,pixelsHigh:96,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:144*4,bitsPerPixel:32)!
        for y in 0..<96 { for x in 0..<144 {
            let p=bitmap.bitmapData!.advanced(by:y*bitmap.bytesPerRow+x*4)
            let gold=(x/12+y/12)%2 == 0;p[0]=gold ? 255 : 30;p[1]=gold ? 190 : 100;p[2]=gold ? 30 : 240;p[3]=255
        } }
        let png = bitmap.representation(using:.png,properties:[:])!
        let appearance = SystemIconPreferences(defaults:defaults)
        expect(appearance.setColor("#112233",for:"报销入账") && appearance.setImage(png,for:"报销入账"), "CZ static local bitmap replaces only chosen color")
        expect(appearance.images["报销入账"] != nil && appearance.colors["报销入账"] == nil && appearance.image(for:"报销入账") != nil, "CZ image and color are mutually exclusive and decodable")
        expect(appearance.colors["转账"] == "#123456", "CZ another semantic icon remains unchanged")
        let stored = appearance.images["报销入账"]!
        let savedBitmap = NSBitmapImageRep(data:stored)!
        expect(savedBitmap.pixelsWide == 144 && savedBitmap.pixelsHigh == 96, "CZ non-square bitmap retains aspect for circular fill")
        expect(SystemIconPreferences(defaults:defaults).images["报销入账"] == stored, "CZ fresh preference instance retains exact stored PNG")
        expect(SystemIconPreferences(defaults:other).images.isEmpty, "CZ different application domain remains image-free")
        let beforeImages=defaults.dictionary(forKey:SystemIconPreferences.imageKey) as? [String:Data]
        let beforeColors=defaults.dictionary(forKey:SystemIconPreferences.key) as? [String:String]
        for bad in [Data(),Data("broken fictional image".utf8),Data(repeating:0,count:SystemIconPreferences.maximumImageBytes+1)] {
            expect(!appearance.setImage(bad,for:"报销入账"), "CZ malformed/oversize image rejected")
        }
        expect(!appearance.setImage(png,for:"未知"), "CZ unknown semantic identity rejected")
        expect(beforeImages == defaults.dictionary(forKey:SystemIconPreferences.imageKey) as? [String:Data] && beforeColors == defaults.dictionary(forKey:SystemIconPreferences.key) as? [String:String], "CZ rejected image leaves all appearance keys exact")
        expect(appearance.setImage(png,for:"报销收入"), "CZ second icon can have independent image")
        appearance.reset("报销入账")
        expect(!appearance.hasOverride("报销入账") && appearance.image(for:"报销入账") == nil && appearance.color(for:"报销入账") == "#FFC224", "CZ item-only reset restores source yellow glyph")
        expect(appearance.images["报销收入"] != nil && appearance.colors["转账"] == "#123456", "CZ reset preserves another image and another color")
        expect(appearance.setColor("#ABCDEF",for:"报销收入") && appearance.images["报销收入"] == nil && defaults.object(forKey:SystemIconPreferences.imageKey) == nil, "CZ replacing final image with color removes only image key")
        expect(defaults.string(forKey:"ApolloCost.recordPreferences.v1") == "sentinel", "CZ no financial/record settings write")
        defaults.set(["报销入账":Data("bad".utf8),"未知":png],forKey:SystemIconPreferences.imageKey)
        expect(SystemIconPreferences(defaults:defaults).images.isEmpty, "CZ malformed stored image and unknown identity filtered without rewriting")
        print("PASS: \(count) isolated system icon preference checks")
    }
}
