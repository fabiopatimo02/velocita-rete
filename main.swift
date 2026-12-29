// Velocità Rete: due righe nella barra dei menu, ↑ upload sopra e ↓ download sotto. Legge i contatori del sistema, non genera traffico.
import IOKit.ps
import Cocoa
import ServiceManagement
import SystemConfiguration
import IOKit

// MARK: - Hotspot dell'iPhone

/// Internet passa dall'iPhone? (gli iPhone danno sempre 172.20.10.1 come indirizzo del router)
func viaHotspot() -> Bool {
    guard let d = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else { return false }
    return d["Router"] as? String == "172.20.10.1"
}
/// Il Mac è collegato a una rete qualsiasi (Wi-Fi, cavo, iPhone)?
func connesso() -> Bool {
    ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"].contains { SCDynamicStoreCopyValue(nil, $0 as CFString) != nil }
}
/// Il mio indirizzo sull'hotspot, anche se intanto è attaccato il cavo. nil = non sono collegato a un iPhone.
func indirizzoHotspot() -> String? {
    var p: UnsafeMutablePointer<ifaddrs>?; guard getifaddrs(&p) == 0 else { return nil }; defer { freeifaddrs(p) }
    var i = p
    while let x = i {
        i = x.pointee.ifa_next
        guard let a = x.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), String(cString: x.pointee.ifa_name).hasPrefix("en") else { continue }
        var h = [CChar](repeating: 0, count: 64)
        if getnameinfo(a, socklen_t(a.pointee.sa_len), &h, 64, nil, 0, NI_NUMERICHOST) == 0 { let s = String(cString: h); if s.hasPrefix("172.20.10.") { return s } }
    }
    return nil
}
/// Codici del sistema (dalla descrizione di SFRemoteHotspotDevice).
let tipiRete = [1: "2G", 2: "GPRS", 3: "EDGE", 4: "3G", 5: "3G", 6: "4G", 7: "LTE", 8: "5G"]

/// Ascolta via Bluetooth il segnale e il tipo di rete che l'iPhone annuncia, come fa il menu Wi-Fi. Non accende né collega niente.
final class AscoltoIPhone: NSObject {
    var sessione: NSObject?, novita: ((_ tipo: String, _ tacche: Int, _ batteria: Int) -> Void)?
    func parti() {
        guard sessione == nil, dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_NOW) != nil,
              let c = NSClassFromString("SFRemoteHotspotSession") as? NSObject.Type else { return }
        let s = c.init(); guard s.responds(to: Selector(("startBrowsing"))), s.responds(to: Selector(("setDelegate:"))) else { return }
        s.perform(Selector(("setDelegate:")), with: self); s.perform(Selector(("startBrowsing"))); sessione = s
    }
    func ferma() { sessione?.perform(Selector(("stopBrowsing"))); sessione = nil }
    @objc(session:updatedFoundDevices:) func trovati(_ s: AnyObject, _ d: AnyObject) {
        let l = (d as? [NSObject]) ?? (d as? NSSet)?.allObjects as? [NSObject] ?? []
        func n(_ o: NSObject, _ k: String) -> Int { o.responds(to: Selector((k))) ? (o.value(forKey: k) as? NSNumber)?.intValue ?? 0 : 0 }
        // di solito ce n'è uno solo; se sono di più prendo quello che ha rete
        guard let i = l.max(by: { (n($0, "networkType") > 0 ? 10 : 0) + n($0, "signalStrength") < (n($1, "networkType") > 0 ? 10 : 0) + n($1, "signalStrength") }) else { return }
        let t = tipiRete[n(i, "networkType")] ?? "", k = n(i, "signalStrength"), b = n(i, "batteryLife")
        DispatchQueue.main.async { self.novita?(t, k, b) }
    }
}
/// iPhone attaccato al Mac col cavo USB: allora è in carica.
func iPhoneColCavo() -> Bool {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return false }
    defer { IOObjectRelease(it) }
    while case let d = IOIteratorNext(it), d != 0 {
        defer { IOObjectRelease(d) }
        if let n = IORegistryEntryCreateCFProperty(d, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String, n.contains("iPhone") { return true }
    }
    return false
}
/// L'iPhone comunica al Mac solo la percentuale, non se è in carica: lo deduco se la percentuale sale (vale 20 minuti, o finché scende).
struct Carica {
    var ultima = 0, salitaAlle: Double?
    mutating func leggi(_ b: Int, _ t: Double) { if ultima > 0, b > ultima { salitaAlle = t } else if b < ultima { salitaAlle = nil }; if b > 0 { ultima = b } }
    func inCarica(_ t: Double, cavo: Bool) -> Bool { cavo || (salitaAlle.map { t - $0 < 1200 } ?? false) }
}
func dig(_ a: [String]) -> String {
    let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
    p.arguments = ["+short", "+time=3", "+tries=2"] + a; p.standardOutput = o; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
let noti = ["3269": "TIM", "16232": "TIM", "30722": "Vodafone", "1267": "W3", "24608": "W3", "29447": "iliad", "12874": "Fastweb"]
func nomeOperatore(_ asn: String, _ esteso: String) -> String {
    if let n = noti[asn] { return n }
    let e = esteso.lowercased()
    for (k, v) in [("iliad", "iliad"), ("telecom italia", "TIM"), ("vodafone", "Vodafone"), ("wind", "W3"), ("fastweb", "Fastweb")] where e.contains(k) { return v }
    let nome = esteso.components(separatedBy: " - ").last?.components(separatedBy: ",").first ?? ""
    return String(nome.prefix(9)).trimmingCharacters(in: .whitespaces)
}
/// L'operatore si ricava da chi possiede l'indirizzo Internet: due domande DNS, al collegamento, ogni 5 minuti e quando cambia il tipo di rete.
func cercaOperatore() -> (nome: String, paese: String) {
    // la domanda deve uscire dall'hotspot, non dal cavo
    let ip = dig((indirizzoHotspot().map { ["-b", $0] } ?? []) + ["myip.opendns.com", "@resolver1.opendns.com"]).split(separator: ".").map(String.init)
    guard ip.count == 4, ip.allSatisfy({ Int($0) != nil }) else { return ("", "") }
    let a = dig(["TXT", ip.reversed().joined(separator: ".") + ".origin.asn.cymru.com"]).replacingOccurrences(of: "\"", with: "")
    guard let asn = a.split(whereSeparator: { $0 == " " || $0 == "|" }).first.map(String.init), Int(asn) != nil else { return ("", "") }
    let d = dig(["TXT", "AS\(asn).asn.cymru.com"]).replacingOccurrences(of: "\"", with: "")
    let c = a.components(separatedBy: " | "), paese = noti[asn] != nil ? "IT" : c.count > 2 ? c[2] : ""
    return (nomeOperatore(asn, d.components(separatedBy: " | ").last ?? ""), paese)
}

/// Paese in cui si trova il Mac, dal fuso orario (che macOS imposta da solo in base alla posizione). nil = non si sa.
func paeseDalFuso(_ fuso: String) -> String? {
    guard let t = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return nil }
    return t.components(separatedBy: "\n").first { !$0.hasPrefix("#") && $0.components(separatedBy: "\t").dropFirst(2).first == fuso }.map { String($0.prefix(2)) }
}
/// L'iPhone non dice al Mac se è in roaming: lo deduco. Le SIM sono italiane, quindi è roaming se sono all'estero,
/// o se l'indirizzo Internet è di una rete straniera.
func inRoaming(paeseMac: String?, paeseRete: String) -> Bool {
    if let m = paeseMac, !["IT", "SM", "VA"].contains(m) { return true }
    return !paeseRete.isEmpty && !["IT", "SM", "VA"].contains(paeseRete)
}

/// Byte ricevuti e inviati dalle schede di rete vere (Wi-Fi, cavo, telefono). Niente VPN o rete interna: conterebbero doppio.
var nomiSchede: [UInt16: String] = [:]
func contatori() -> [String: (giu: UInt64, su: UInt64)] {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], n = 0
    guard sysctl(&mib, 6, nil, &n, nil, 0) == 0, n > 0 else { return [:] }
    var buf = [UInt8](repeating: 0, count: n + 2048); n = buf.count
    guard sysctl(&mib, 6, &buf, &n, nil, 0) == 0 else { return [:] }
    var out: [String: (UInt64, UInt64)] = [:], i = 0
    buf.withUnsafeBytes { p in
        while i + MemoryLayout<if_msghdr>.size <= n {
            let h = p.loadUnaligned(fromByteOffset: i, as: if_msghdr.self)
            if h.ifm_msglen == 0 { break }
            if Int32(h.ifm_type) == RTM_IFINFO2, i + MemoryLayout<if_msghdr2>.size <= n {
                let m = p.loadUnaligned(fromByteOffset: i, as: if_msghdr2.self)
                // il nome di una scheda non cambia: chiederlo ogni volta era la parte più pesante
                if nomiSchede[m.ifm_index] == nil {
                    var nome = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(m.ifm_index), &nome) != nil { nomiSchede[m.ifm_index] = String(cString: nome) }
                }
                if let s = nomiSchede[m.ifm_index] {
                    if s.hasPrefix("en") { out[s] = (m.ifm_data.ifi_ibytes, m.ifm_data.ifi_obytes) }
                }
            }
            i += Int(h.ifm_msglen)
        }
    }
    return out
}
func numero(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f", v).replacingOccurrences(of: ".", with: ",") }
func velocita(_ b: Double) -> String {
    if b < 1000 { return "0 KB/s" }
    if b < 999_500 { return "\(Int((b / 1000).rounded())) KB/s" }
    let m = b / 1_000_000
    return numero(m, m < 99.95 ? 1 : 0) + " MB/s"
}
/// Nella barra, per occupare meno: "12,4 M", "840 K".
func corta(_ b: Double) -> String { velocita(b).replacingOccurrences(of: "B/s", with: "") }
func quanti(_ b: Double) -> String {
    b < 1e6 ? "\(Int(b / 1000)) KB" : b < 1e9 ? numero(b / 1e6, 0) + " MB" : numero(b / 1e9, 2) + " GB"
}
let font: NSFont = {
    let f = NSFont.systemFont(ofSize: 9.5, weight: .medium, width: .condensed)
    let d = f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                                                                  NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]])
    return NSFont(descriptor: d, size: 9.5) ?? f
}()
/// Larghezza fissa (spazio per "88,8 M"): la barra non si muove quando cambiano i numeri.
let largo = ceil(NSAttributedString(string: "88,8 M", attributes: [.font: font]).size().width)
/// Linea sottile sotto le tacche o il satellite: batteria dell'iPhone, verde in carica, rossa dal 20% in giù.
let largaLinea: CGFloat = 18.1, spessa: CGFloat = 1.7
/// Tacche + linea (15,7 punti) centrate in altezza rispetto a rete + operatore.
var fondoLinea: CGFloat { (filo.alto + filo.basso - 15.7) / 2 }
func lineaBatteria(_ batteria: Int, _ inCarica: Bool, _ colore: NSColor) {
    func linea(_ w: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: NSRect(x: 0, y: fondoLinea, width: w, height: spessa), xRadius: spessa / 2, yRadius: spessa / 2).fill() }
    linea(largaLinea, colore.withAlphaComponent(0.3))
    if batteria > 0 { linea(max(spessa, largaLinea * CGFloat(min(100, batteria)) / 100), inCarica ? .systemGreen : batteria <= 20 ? .systemRed : colore) }
}
/// Satellite come su iPhone quando manca il campo: corpo, due pannelli, e le onde verso terra. Sotto, la batteria.
func disegnaSatellite(_ colore: NSColor, batteria: Int, inCarica: Bool) {
    lineaBatteria(batteria, inCarica, colore)
    let cg = NSGraphicsContext.current!.cgContext
    cg.saveGState(); cg.translateBy(x: largaLinea / 2, y: fondoLinea + spessa + 7.6); cg.scaleBy(x: 0.88, y: 0.88); cg.rotate(by: -.pi / 4)
    colore.setFill(); colore.setStroke()
    NSBezierPath(roundedRect: NSRect(x: -1.9, y: -2.6, width: 3.8, height: 5.2), xRadius: 1, yRadius: 1).fill()
    for v in [CGFloat(-1), 1] {
        NSRect(x: v > 0 ? 1.9 : -2.9, y: -0.5, width: 1, height: 1).fill()
        for k in 0..<2 { NSBezierPath(roundedRect: NSRect(x: v * (4.15 + CGFloat(k) * 2.8) - 1.2, y: -2.1, width: 2.4, height: 4.2), xRadius: 0.5, yRadius: 0.5).fill() }
    }
    // antenna e onde, dalla parte che guarda in basso a sinistra
    for (raggio, a) in [(CGFloat(2.2), CGFloat(1)), (4.3, 1)] {
        let o = NSBezierPath(); o.lineWidth = 1.1; o.lineCapStyle = .round
        o.appendArc(withCenter: NSPoint(x: 0, y: -2.8), radius: raggio, startAngle: 225, endAngle: 315)
        colore.withAlphaComponent(a).setStroke(); o.stroke()
    }
    cg.restoreGState()
}
/// Bordo alto dei numeri dell'upload (riga sopra) e bordo basso di quelli del download (riga sotto): "4G" e tacche stanno a filo con questi.
let filo: (alto: CGFloat, basso: CGFloat) = {
    let h = NSAttributedString(string: "0", attributes: [.font: font]).size().height
    return (16.5 - h / 2 - font.descender + font.capHeight + 0.9, 5.5 - h / 2 - font.descender + 0.65)      // ritocchi misurati sui pixel
}()
/// Campo dell'iPhone: tacche con le proporzioni di iOS, accanto la rete in grassetto ben leggibile e sotto l'operatore.
/// Con disegna = false dà solo la larghezza.
@discardableResult func campo(_ tipo: String, _ operatore: String, _ tacche: Int, _ colore: NSColor, roaming: Bool, batteria: Int = 0, inCarica: Bool = false, disegna: Bool) -> CGFloat {
    let segnale = roaming ? NSColor.systemYellow : colore, x: CGFloat = 22.5
    let breve = ["EDGE": "E", "GPRS": "G"][tipo] ?? tipo      // come su iPhone
    let fr = NSFont.systemFont(ofSize: 11, weight: .bold)
    let rete = NSAttributedString(string: breve, attributes: [.font: fr, .foregroundColor: segnale])
    let nome = NSAttributedString(string: operatore, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .regular), .foregroundColor: colore])
    let testo = max(rete.length == 0 ? 0 : rete.size().width, nome.length == 0 ? 0 : nome.size().width)
    if disegna {
        lineaBatteria(batteria, inCarica, colore)
        let y = fondoLinea + spessa + 2.2
        for n in 0..<4 {
            (n < tacche ? segnale : segnale.withAlphaComponent(0.3)).setFill()
            NSBezierPath(roundedRect: NSRect(x: CGFloat(n) * 5, y: y, width: 3.1, height: [4, 6.3, 9, 11.8][n]), xRadius: 1.25, yRadius: 1.25).fill()
        }
        rete.draw(with: NSRect(x: x, y: filo.alto - fr.capHeight, width: 0, height: 0), options: [])
        nome.draw(with: NSRect(x: x, y: filo.basso, width: 0, height: 0), options: [])
    }
    return testo > 0 ? ceil(x + testo) : 19
}
func disegna(_ giu: String, _ su: String, _ colore: NSColor, tipo: String = "", operatore: String = "", tacche: Int = 0, senzaCampo: Bool = false, soloSatellite: Bool = false, roaming: Bool = false, batteria: Int = 0, inCarica: Bool = false, numeri: Bool = true) -> NSImage {
    if soloSatellite { return NSImage(size: NSSize(width: 19, height: 22), flipped: false) { _ in disegnaSatellite(colore, batteria: batteria, inCarica: inCarica); return true } }
    // con l'hotspot, a destra delle velocità: il campo dell'iPhone, o il satellite
    let mostra = senzaCampo || !tipo.isEmpty || !operatore.isEmpty
    let w = !mostra ? 0 : senzaCampo ? 19 : campo(tipo, operatore, tacche, colore, roaming: roaming, disegna: false), dx = w > 0 ? w + 10 : 0
    // senza velocità restano le due frecce, che si accendono quando passa qualcosa, sempre affiancate: con il campo stanno sopra le tacche basse
    let largo = numeri ? largo : 0, sulCampo = !numeri && mostra && !senzaCampo
    let blocco: CGFloat = numeri ? 10 + largo : 12.5      // numeri e frecce, o solo le due frecce
    return NSImage(size: NSSize(width: sulCampo ? w : dx + blocco, height: 22), flipped: false) { _ in
        if mostra {
            let cg = NSGraphicsContext.current!.cgContext
            cg.saveGState(); cg.translateBy(x: sulCampo ? 0 : blocco + 10, y: 0)
            if senzaCampo { disegnaSatellite(colore, batteria: batteria, inCarica: inCarica) } else { campo(tipo, operatore, tacche, colore, roaming: roaming, batteria: batteria, inCarica: inCarica, disegna: true) }
            cg.restoreGState()
        }
        for (t, y, verso, tinta) in [(su, CGFloat(11), CGFloat(1), NSColor.systemGreen), (giu, 0, -1, NSColor.systemOrange)] {
            let fermo = t == "0 K"
            let c = sulCampo ? fondoLinea + spessa + 13.05 : numeri ? y + 5.5 : 11, a = NSBezierPath()
            a.lineWidth = 1.3; a.lineCapStyle = .round; a.lineJoinStyle = .round
            let fx = sulCampo ? (verso > 0 ? 2.2 : 6.7) : !numeri ? (verso > 0 ? 3.1 : 9.4) : largo + 6.4      // numeri a sinistra, freccia a destra
            let m: CGFloat = sulCampo ? 3 : numeri ? 3 : 4.4, l: CGFloat = sulCampo ? 1.5 : 2.4      // mezza altezza e punta
            a.move(to: NSPoint(x: fx, y: c - m * verso)); a.line(to: NSPoint(x: fx, y: c + m * verso))
            a.move(to: NSPoint(x: fx - l, y: c + (m - l) * verso)); a.line(to: NSPoint(x: fx, y: c + m * verso)); a.line(to: NSPoint(x: fx + l, y: c + (m - l) * verso))
            (fermo ? colore.withAlphaComponent(0.4) : tinta).setStroke(); a.stroke()
            if !numeri { continue }
            let s = NSAttributedString(string: t, attributes: [.font: font, .foregroundColor: fermo ? colore.withAlphaComponent(0.5) : colore])
            s.draw(at: NSPoint(x: largo - s.size().width, y: c - 0.37 - s.size().height / 2))      // centrato sulla freccia
        }
        return true
    }
}
/// Nessuna rete: le stesse due frecce, spente e con la sbarra rossa, larghe come sempre. L'icona resta, così il menu si apre comunque.
func disegnaSenzaRete(_ colore: NSColor, sbarra: NSColor = .systemRed) -> NSImage {
    NSImage(size: NSSize(width: 12.5, height: 22), flipped: false) { _ in
        let cg = NSGraphicsContext.current!.cgContext
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        let f = disegna("0 K", "0 K", colore, numeri: false); f.draw(in: NSRect(origin: .zero, size: f.size))
        let l = NSBezierPath(); l.lineCapStyle = .round; l.move(to: NSPoint(x: 0.9, y: 6.2)); l.line(to: NSPoint(x: 11.6, y: 15.8))
        cg.setBlendMode(.destinationOut); NSColor.black.setStroke(); l.lineWidth = 3.4; l.stroke()      // un po' di vuoto attorno alla sbarra
        cg.setBlendMode(.normal); sbarra.setStroke(); l.lineWidth = 1.4; l.stroke()
        cg.endTransparencyLayer()
        return true
    }
}
/// La velocità è alta? Si accende dopo circa 4 secondi (due letture, o una a batteria), si spegne dopo 10 secondi sotto la metà: i numeri non vanno e vengono.
struct Forte {
    static let giu = 2e6, su = 0.8e6      // 2 MB/s in download, 800 KB/s in upload: circa un terzo e metà di una linea da 50/12 Mbit
    var acceso = false, alta = 0.0, altoAlle = 0.0, prima = 0.0
    mutating func leggi(_ g: Double, _ s: Double, _ t: Double) {
        alta = g >= Self.giu || s >= Self.su ? alta + min(5, t - prima) : 0; prima = t
        if g >= Self.giu / 2 || s >= Self.su / 2 { altoAlle = t }
        if alta >= 3.5 { acceso = true } else if acceso, t - altoAlle >= 10 { acceso = false }
    }
}
// Da macOS 27 le icone nei menu sono nascoste, se l'app non chiede di mostrarle (preferredImageVisibility = visibile).
// Chiesto per nome, così si compila anche con gli strumenti dei macOS precedenti, dove non serve.
func mostraIcona(_ v: NSMenuItem) {
    if v.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) { v.setValue(1, forKey: "preferredImageVisibility") }
}

// Icona del menu: un riquadro di 20 punti, uguale per tutte, col simbolo al centro.
// La grandezza segue l'area del simbolo: così quelli larghi e quelli alti sembrano grandi uguali.
// Il simbolo si misura sul disegno vero, perché i margini di Apple cambiano da uno all'altro.
var simboliPronti: [String: NSImage] = [:]
func simboloMenu(_ nome: String) -> NSImage? {
    if let i = simboliPronti[nome] { return i }
    guard let i = NSImage(systemSymbolName: nome, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 40, weight: .medium)) else { return nil }
    let L = 120
    guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: L, pixelsHigh: L, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: L * 4, bitsPerPixel: 32), let d = r.bitmapData else { return nil }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    i.draw(in: NSRect(origin: .zero, size: i.size)); NSGraphicsContext.restoreGraphicsState()
    var sx = L, dx = 0, giu = L, su = 0
    for y in 0..<L { for x in 0..<L where d[(y * L + x) * 4 + 3] > 25 { sx = min(sx, x); dx = max(dx, x + 1); giu = min(giu, L - y - 1); su = max(su, L - y) } }
    guard dx > sx else { return nil }
    let e = NSRect(x: sx, y: giu, width: dx - sx, height: su - giu), z = min(14 / (e.width * e.height).squareRoot(), 19 / e.width, 16 / e.height), w = e.width * z, h = e.height * z
    let img = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
        i.draw(in: NSRect(x: 10 - w / 2, y: 10 - h / 2, width: w, height: h), from: e, operation: .sourceOver, fraction: 1); return true
    }
    img.isTemplate = true      // prende da solo il colore del testo, col tema chiaro e scuro
    simboliPronti[nome] = img; return img
}

func voce(_ simbolo: String, _ titolo: String, azione: Selector? = nil, _ chi: AnyObject? = nil) -> NSMenuItem {
    let m = NSMenuItem(title: titolo, action: azione, keyEquivalent: ""); m.target = chi; m.isEnabled = azione != nil
    let t = NSMutableAttributedString()
    m.image = simboloMenu(simbolo); mostraIcona(m)
    t.append(NSAttributedString(string: titolo, attributes: [.font: NSFont.menuFont(ofSize: 13)])); m.attributedTitle = t
    return m
}

/// Il Mac va a batteria? Allora le icone si aggiornano con metà della frequenza. Lo controllo ogni 10 secondi.
/// Prova: defaults write <app> provaBatteria -bool true
var aBatteriaLetto = (alle: -999.0, v: false)
var aBatteria: Bool {
    let t = ProcessInfo.processInfo.systemUptime
    if t - aBatteriaLetto.alle >= 10 {
        let s = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let tipo = s.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        aBatteriaLetto = (t, tipo == "Battery Power" || ProcessInfo.processInfo.isLowPowerModeEnabled || UserDefaults.standard.bool(forKey: "provaBatteria"))
    }
    return aBatteriaLetto.v
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength), menu = NSMenu()
    var prima = contatori(), alle = ProcessInfo.processInfo.systemUptime, chiave = "", timer: Timer?
    var giu = 0.0, su = 0.0, totGiu = 0.0, totSu = 0.0, maxGiu = 0.0, maxSu = 0.0, dal = Date()
    let ascolto = AscoltoIPhone()
    var daDestra = -1.0
    var scritto = -999.0, numeriScritti = false, reteScritta = true
    var carica = Carica(), inCarica = false
    var persoAlle: Double?, paeseRete = "", paeseMac: String?, fusoVisto = "", roaming = false
    /// Senza campo le velocità non servono; se però Internet sta passando dal cavo restano, perché sono vere.
    var soloSatellite: Bool { senzaCampo && inUso }
    var senzaCampo: Bool { persoAlle.map { ProcessInfo.processInfo.systemUptime - $0 >= 5 } ?? false }
    var inRete = connesso(), inUso = false, hotspot = false, tipo = "", tacche = 0, batteria = 0, operatore = "", ultimoControllo = 0.0, ultimoAscolto = -999.0, cercaAlle = -999.0
    /// Ogni 6 s guarda se sono sull'hotspot; solo in quel caso ascolta l'iPhone per 12 s al minuto.
    func controllaHotspot(_ t: Double) {
        guard t - ultimoControllo >= 6 else { return }
        ultimoControllo = t
        let h = indirizzoHotspot() != nil
        inUso = viaHotspot(); inRete = connesso()
        let fuso = TimeZone.autoupdatingCurrent.identifier
        if fuso != fusoVisto { fusoVisto = fuso; paeseMac = paeseDalFuso(fuso) }
        roaming = inRoaming(paeseMac: paeseMac, paeseRete: paeseRete)
        if h != hotspot { hotspot = h; tipo = ""; persoAlle = nil; paeseRete = ""; carica = Carica(); inCarica = false; operatore = ""; tacche = 0; batteria = 0; ultimoAscolto = -999; cercaAlle = -999; if !h { ascolto.ferma() } }
        guard h else { return }
        if t - ultimoAscolto >= 60 { ultimoAscolto = t; ascolto.parti() } else if t - ultimoAscolto >= 12 { ascolto.ferma() }
        // di nuovo ogni 5 minuti, o subito se cambia il tipo di rete: con due SIM l'operatore può cambiare
        if t - cercaAlle >= (operatore.isEmpty ? 30 : 300) {
            cercaAlle = t
            DispatchQueue.global(qos: .utility).async { let o = cercaOperatore(); DispatchQueue.main.async { if self.hotspot, !o.nome.isEmpty { self.operatore = o.nome; self.paeseRete = o.paese; self.mostra() } } }
        }
    }
    /// ho. usa la rete Vodafone e da fuori non si distingue: lo dici tu dal menu.
    var nomeInBarra: String { operatore != "Vodafone" ? operatore : UserDefaults.standard.bool(forKey: "ho") ? "ho." : "VodaIT" }
    /// Numeri nella barra: sempre, solo quando la velocità è alta, o mai (solo le frecce).
    var sempre: Bool { UserDefaults.standard.bool(forKey: "velocita") }
    var quandoForte: Bool { !sempre && UserDefaults.standard.bool(forKey: "velocitaForte") }
    var forte = Forte(prima: ProcessInfo.processInfo.systemUptime)
    var numeri: Bool { sempre || quandoForte && forte.acceso }
    @objc func cambiaVelocita() { UserDefaults.standard.set(!sempre, forKey: "velocita"); mostra() }
    @objc func cambiaForte() { let v = !quandoForte; UserDefaults.standard.set(v, forKey: "velocitaForte"); if v { UserDefaults.standard.set(false, forKey: "velocita") }; mostra() }
    @objc func cambiaHo() { UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "ho"), forKey: "ho"); mostra() }
    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains("--demo") { item.button?.imagePosition = .imageOnly; demo(0); return }
        menu.delegate = self; menu.autoenablesItems = false; item.menu = menu; item.button?.imagePosition = .imageOnly
        UserDefaults.standard.register(defaults: ["login": true, "ho": false, "velocita": true])
        if UserDefaults.standard.bool(forKey: "login"), SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.timer?.invalidate(); self?.timer = nil }
        nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.avvia() }
        ascolto.novita = { [weak self] t, k, b in guard let s = self, s.hotspot else { return }; 
            // nessuna rete e zero tacche, con l'iPhone che risponde = niente campo (confermato dopo 5 s: la prima lettura può essere vuota)
            if t.isEmpty, k == 0, b > 0 { if s.persoAlle == nil { s.persoAlle = ProcessInfo.processInfo.systemUptime } } else { s.persoAlle = nil; if !t.isEmpty { if t != s.tipo, !s.tipo.isEmpty { s.cercaAlle = -999 }; s.tipo = t } }
            let ora = ProcessInfo.processInfo.systemUptime; s.carica.leggi(b, ora); s.inCarica = s.carica.inCarica(ora, cavo: iPhoneColCavo())
            s.tacche = k; s.batteria = b; s.mostra() }
        avvia(); mostra()
    }
    /// Due giri di tutti i casi, 4 secondi l'uno, poi si chiude.
    func demo(_ n: Int) {
        guard n < casiDemo.count * 2 else { NSApp.terminate(nil); return }
        let c = casiDemo[n % casiDemo.count]
        inRete = true; inUso = true; hotspot = true; tipo = c.tipo; tacche = c.tacche; operatore = c.op; roaming = c.nome == "Roaming"; batteria = batterieDemo[n % casiDemo.count]; inCarica = n % casiDemo.count == 2; giu = c.giu; su = c.su; persoAlle = c.tipo.isEmpty ? -10 : nil
        mostra(); DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.demo(n + 1) }
    }
    func avvia() {
        timer?.invalidate()
        let ogni: Double = aBatteria ? 4 : 2
        let t = Timer(timeInterval: ogni, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            s.misura(); if (aBatteria ? 4 : 2) != ogni { s.avvia() }      // attaccato o staccato il caricatore
        }
        t.tolerance = 0.3; RunLoop.main.add(t, forMode: .common); timer = t
    }
    func misura() {
        let ora = contatori(), t = ProcessInfo.processInfo.systemUptime, dt = max(0.1, t - alle)
        var g = 0.0, s = 0.0
        for (k, v) in ora { 
            // macOS dà alle app contatori che ripartono da zero ogni 4 GB: la differenza va presa "a giro"
            guard let p = prima[k] else { continue }
            let a = Double((v.giu &- p.giu) & 0xFFFF_FFFF), b = Double((v.su &- p.su) & 0xFFFF_FFFF)
            if a / dt < 1.3e9, b / dt < 1.3e9 { g += a; s += b }      // oltre = scheda riavviata, non traffico
        }
        prima = ora; alle = t; giu = g / dt; su = s / dt; totGiu += g; totSu += s
        if dt < 5 { maxGiu = max(maxGiu, giu); maxSu = max(maxSu, su) }
        forte.leggi(giu, su, t); controllaHotspot(t); mostra()
    }
    func mostra() {
        // distanza dal bordo destro, utile ad altre icone che vogliono mettersi accanto
        if let f = item.button?.window?.frame, let l = NSScreen.screens.first?.frame.width, f.maxX > 0 {
            let d = Double(l - f.maxX); if d != daDestra { daDestra = d; UserDefaults.standard.set(d, forKey: "daDestra") }
        }
        guard let b = item.button else { return }
        let a = velocita(giu), c = velocita(su), k = (inRete ? "" : "senza rete ") + (numeri ? a + c : "solo\(corta(giu) == "0 K")\(corta(su) == "0 K")") + tipo + nomeInBarra + (senzaCampo ? "sat" : "") + (soloSatellite ? "solo" : "") + (roaming ? "roam" : "") + "b\(batteria)\(inCarica)" + "\(tacche)" + b.effectiveAppearance.name.rawValue
        if k == chiave { return }
        chiave = k
        if alle - scritto >= 30 || numeri != numeriScritti || inRete != reteScritta { scritto = alle; numeriScritti = numeri; reteScritta = inRete; try? ("\(a) \(c) | hotspot \(hotspot) in uso \(inUso) | \(tipo) \(nomeInBarra) batteria \(batteria) carica \(inCarica) | numeri \(numeri) | rete \(inRete)\n").write(toFile: NSTemporaryDirectory() + "velocita-rete.txt", atomically: true, encoding: .utf8) }
        var colore = NSColor.labelColor
        b.effectiveAppearance.performAsCurrentDrawingAppearance { colore = NSColor(cgColor: NSColor.labelColor.cgColor) ?? .labelColor }
        if !inRete { b.image = disegnaSenzaRete(colore); b.toolTip = "Nessuna connessione"; return }
        b.image = disegna(corta(giu), corta(su), colore, tipo: tipo, operatore: nomeInBarra, tacche: tacche, senzaCampo: senzaCampo, soloSatellite: soloSatellite, roaming: roaming, batteria: batteria, inCarica: inCarica, numeri: numeri); b.toolTip = "Rete: download \(a), upload \(c)"
    }
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let f = DateFormatter(); f.locale = Locale(identifier: "it_IT"); f.dateFormat = Calendar.current.isDateInToday(dal) ? "HH:mm" : "d MMM, HH:mm"
        if !inRete { m.addItem(voce("wifi.slash", "Nessuna connessione: il Mac non è collegato a una rete")); m.addItem(.separator()) }
        if hotspot {
            m.addItem(voce("personalhotspot", "Hotspot iPhone: " + [nomeInBarra, tipo].filter { !$0.isEmpty }.joined(separator: " · ") + (tipo.isEmpty && operatore.isEmpty ? "leggo la rete…" : "")))
            if senzaCampo { m.addItem(voce("exclamationmark.circle", "L'iPhone non ha campo")) } else if tacche > 0 || batteria > 0 { m.addItem(voce("cellularbars", "Segnale \(tacche) su 4 · batteria iPhone \(batteria)%" + (inCarica ? ", in carica" : ""))) }
            if roaming { m.addItem(voce("globe.europe.africa", "Roaming: sei su una rete estera")) }
            if operatore == "Vodafone" { let v = voce("simcard", "Il mio operatore è ho. (rete Vodafone)", azione: #selector(cambiaHo), self); v.state = UserDefaults.standard.bool(forKey: "ho") ? .on : .off; m.addItem(v) }
            if !inUso { m.addItem(voce("cable.connector", "Adesso Internet passa dal cavo, non dall'iPhone")) }
            m.addItem(.separator())
        }
        m.addItem(voce("arrow.up", "Upload: \(velocita(su)) · massimo \(velocita(maxSu))"))
        m.addItem(voce("arrow.down", "Download: \(velocita(giu)) · massimo \(velocita(maxGiu))"))
        m.addItem(voce("sum", "Dalle \(f.string(from: dal)): scaricati \(quanti(totGiu)), inviati \(quanti(totSu))"))
        m.addItem(.separator())
        let vel = voce("speedometer", "Mostra la velocità nella barra", azione: #selector(cambiaVelocita), self); vel.state = sempre ? .on : .off; m.addItem(vel)
        let vf = voce("gauge.with.dots.needle.67percent", "Mostra solo con traffico intenso", azione: #selector(cambiaForte), self); vf.state = quandoForte ? .on : .off
        vf.toolTip = "Compare oltre 2 MB/s in download o 800 KB/s in upload, sparisce dopo 10 secondi di calma"; m.addItem(vf)
        m.addItem(voce("arrow.counterclockwise", "Azzera i conteggi", azione: #selector(azzera), self))
        let l = voce("power", "Apri all'accensione del Mac", azione: #selector(login), self); l.state = SMAppService.mainApp.status == .enabled ? .on : .off; m.addItem(l)
        m.addItem(voce("xmark.circle", "Chiudi", azione: #selector(esci), self))
    }
    @objc func azzera() { totGiu = 0; totSu = 0; maxGiu = 0; maxSu = 0; dal = Date() }
    @objc func login() {
        let on = SMAppService.mainApp.status == .enabled
        if on { try? SMAppService.mainApp.unregister() } else { try? SMAppService.mainApp.register() }
        UserDefaults.standard.set(!on, forKey: "login")
    }
    @objc func esci() { NSApp.terminate(nil) }
}
let args = CommandLine.arguments
/// Dati finti per vedere tutti i casi: --demo nella barra vera, --tutte <png> in un'immagine.
let batterieDemo = [100, 75, 60, 45, 30, 15, 50, 65]
let casiDemo: [(nome: String, tipo: String, tacche: Int, op: String, giu: Double, su: Double)] = [
    ("5G", "5G", 4, "W3", 38_600_000, 6_200_000), ("4G", "4G", 4, "ho.", 12_400_000, 2_100_000), ("LTE", "LTE", 3, "TIM", 8_300_000, 1_400_000),
    ("3G", "3G", 3, "ho.", 640_000, 120_000), ("EDGE", "EDGE", 2, "TIM", 22_000, 9_000), ("GPRS", "GPRS", 1, "TIM", 5_000, 2_000), ("Roaming", "5G", 3, "ho.", 9_700_000, 1_900_000), ("Senza campo", "", 0, "", 0, 0)]
if args.count >= 3, args[1] == "--tutte" {
    let g = NSImage(size: NSSize(width: 620, height: CGFloat(casiDemo.count) * 104), flipped: false) { _ in
        NSColor(white: 0.16, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 620, height: CGFloat(casiDemo.count) * 104).fill()
        for (n, c) in casiDemo.enumerated() {
            let y = CGFloat(casiDemo.count - 1 - n) * 104
            NSAttributedString(string: c.nome + (batterieDemo[n] > 0 ? " · \(batterieDemo[n])%" + (n == 2 ? " in carica" : "") : ""), attributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.lightGray]).draw(at: NSPoint(x: 24, y: y + 38))
            let cg = NSGraphicsContext.current!.cgContext; cg.saveGState(); cg.translateBy(x: c.tipo.isEmpty ? 398 : 210, y: y + 8); cg.scaleBy(x: 4, y: 4)
            let i = disegna(corta(c.giu), corta(c.su), .white, tipo: c.tipo, operatore: c.op, tacche: c.tacche, senzaCampo: c.tipo.isEmpty, soloSatellite: c.tipo.isEmpty, roaming: c.nome == "Roaming", batteria: batterieDemo[n], inCarica: n == 2)
            i.draw(in: NSRect(origin: .zero, size: i.size)); cg.restoreGState()
        }
        return true
    }
    if let t = g.tiffRepresentation, let r = NSBitmapImageRep(data: t), let p = r.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: args[2])) }
    exit(0)
}
if args.count >= 3, args[1] == "--prova", let sec = Double(args[2]) {      // media su N secondi, per confronto
    let a = contatori(); Thread.sleep(forTimeInterval: sec); let b = contatori()
    for (k, v) in b { if let p = a[k] { print(k, (v.giu &- p.giu) & 0xFFFF_FFFF, (v.su &- p.su) & 0xFFFF_FFFF) } }
    exit(0)
}
if args.count >= 2, args[1] == "--leggi" { for (k, v) in contatori().sorted(by: { $0.key < $1.key }) where v.giu > 0 { print(k, v.giu, v.su) }; exit(0) }
if args.count >= 2, args[1] == "--hotspot" {      // prova: legge l'iPhone vicino anche senza essere sull'hotspot
    let a = AscoltoIPhone(); a.novita = { print("iPhone:", $0, "segnale", $1, "batteria", $2) }; a.parti()
    print("collegato all'hotspot:", indirizzoHotspot() != nil, "· in uso:", viaHotspot(), "· operatore di questa connessione:", cercaOperatore(), "· paese del Mac:", paeseDalFuso(TimeZone.current.identifier) ?? "?")
    var k = Carica(); k.leggi(75, 0); let k1 = k.inCarica(1, cavo: false); k.leggi(76, 60); let k2 = k.inCarica(61, cavo: false), k3 = k.inCarica(1400, cavo: false); k.leggi(75, 120)
    print(!k1 && k2 && !k3 && !k.inCarica(121, cavo: false) && k.inCarica(121, cavo: true) ? "OK  carica" : "ERR carica", "· iPhone col cavo adesso:", iPhoneColCavo())
    for (f, r, atteso) in [("Europe/Rome", "IT", false), ("Europe/Paris", "IT", true), ("Europe/Rome", "FR", true), ("America/New_York", "IT", true), ("Europe/Rome", "", false), ("GMT", "IT", false)] {
        let v = inRoaming(paeseMac: paeseDalFuso(f), paeseRete: r); print(v == atteso ? "OK " : "ERR", f, r, "roaming", v)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(12)); a.ferma(); exit(0)
}
if args.count >= 2, args[1] == "--forte" {
    func ok(_ n: String, _ b: Bool) { print(b ? "OK " : "ERR", n) }
    func giro(_ v: [(Double, Double)], ogni: Double = 2) -> [Bool] { var f = Forte(), t = 0.0; return v.map { t += ogni; f.leggi($0.0 * 1e6, $0.1 * 1e6, t); return f.acceso } }
    ok("uso normale: niente numeri", giro(Array(repeating: (1.5, 0.5), count: 10)).allSatisfy { !$0 })
    ok("un picco solo: niente", giro([(30, 0), (0, 0), (30, 0), (0, 0)]).allSatisfy { !$0 })
    ok("download forte: dalla seconda lettura", giro([(12, 0), (12, 0), (12, 0)]) == [false, true, true])
    ok("upload forte da solo", giro([(0, 1.2), (0, 1.2)]) == [false, true])
    ok("cala un attimo e riprende: restano", giro([(12, 0), (12, 0), (0.5, 0), (0.5, 0), (12, 0), (0.5, 0), (0.5, 0)]).dropFirst().allSatisfy { $0 })
    ok("va e viene sulla soglia: restano", giro([(2.2, 0), (2.2, 0), (1.6, 0), (2.2, 0), (1.6, 0), (1.2, 0), (1.6, 0), (1.6, 0), (1.6, 0)]).dropFirst().allSatisfy { $0 })
    ok("finito: via dopo 10 secondi", giro([(12, 0), (12, 0)] + Array(repeating: (0, 0), count: 6)) == [false, true, true, true, true, true, false, false])
    ok("a batteria (ogni 4 s): via dopo 12", giro([(12, 0), (12, 0)] + Array(repeating: (0, 0), count: 4), ogni: 4) == [true, true, true, true, false, false])
    exit(0)
}
if args.count >= 3, args[1] == "--opzione" {      // con e senza velocità: hotspot, Wi-Fi, fermo, senza campo
    let g = NSImage(size: NSSize(width: 1040, height: 420), flipped: false) { _ in
        for (z, (sf, c)) in [(NSColor(white: 0.16, alpha: 1), NSColor.white), (NSColor(white: 0.93, alpha: 1), NSColor.black)].enumerated() {
            sf.setFill(); NSRect(x: 0, y: z == 0 ? 210 : 0, width: 1040, height: 210).fill()
            for q in 0..<2 { for (n, i) in [disegna("12,4 M", "840 K", c, tipo: "5G", operatore: "ho.", tacche: 3, batteria: 60, numeri: q == 0), disegna("12,4 M", "840 K", c, numeri: q == 0), disegna("0 K", "0 K", c, numeri: q == 0),
                disegna("12,4 M", "840 K", c, senzaCampo: true, batteria: 60, numeri: q == 0)].enumerated() {
                let cg = NSGraphicsContext.current!.cgContext; cg.saveGState(); cg.translateBy(x: [20, 400, 590, 780][n], y: (z == 0 ? 210 : 0) + (q == 0 ? 112 : 10)); cg.scaleBy(x: 3.8, y: 3.8)
                i.draw(in: NSRect(origin: .zero, size: i.size)); cg.restoreGState(); if z == 0 { print(q == 0 ? "con" : "senza", n, i.size.width) }
            } }
        }
        return true
    }
    if let t = g.tiffRepresentation, let r = NSBitmapImageRep(data: t), let p = r.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: args[2])) }
    exit(0)
}
if args.count >= 3, args[1] == "--senzarete" {      // confronto: ferme, al lavoro, senza rete; grandi e a misura vera
    let g = NSImage(size: NSSize(width: 530, height: 380), flipped: false) { _ in
        for (z, (sf, c)) in [(NSColor(white: 0.16, alpha: 1), NSColor.white), (NSColor(white: 0.93, alpha: 1), NSColor.black)].enumerated() {
            let y0: CGFloat = z == 0 ? 190 : 0; sf.setFill(); NSRect(x: 0, y: y0, width: 530, height: 190).fill()
            for (n, (t, i)) in [("Rete ferma", disegna("0 K", "0 K", c, numeri: false)), ("Al lavoro", disegna("1 M", "1 M", c, numeri: false)), ("Senza rete", disegnaSenzaRete(c))].enumerated() {
                let x = 20 + CGFloat(n) * 170
                NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: c]).draw(at: NSPoint(x: x, y: y0 + 155))
                let cg = NSGraphicsContext.current!.cgContext; cg.saveGState(); cg.translateBy(x: x, y: y0 + 20); cg.scaleBy(x: 5.6, y: 5.6); i.draw(in: NSRect(origin: .zero, size: i.size)); cg.restoreGState()
                i.draw(in: NSRect(x: x + 112, y: y0 + 70, width: i.size.width, height: i.size.height))
            }
        }
        return true
    }
    if let t = g.tiffRepresentation, let r = NSBitmapImageRep(data: t), let p = r.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: args[2])) }
    exit(0)
}
if args.count >= 3, args[1] == "--anteprima" {
    let g = NSImage(size: NSSize(width: 800, height: 210), flipped: false) { _ in
        for (z, (sf, c)) in [(NSColor(white: 0.16, alpha: 1), NSColor.white), (NSColor(white: 0.93, alpha: 1), NSColor.black)].enumerated() {
            sf.setFill(); NSRect(x: 0, y: z == 0 ? 105 : 0, width: 800, height: 105).fill()
            for (n, x) in [(12_400_000.0, 840_000.0), (0, 36_000)].enumerated() {
                let cg = NSGraphicsContext.current!.cgContext; cg.saveGState()
                cg.translateBy(x: 20 + CGFloat(n) * 360, y: (z == 0 ? 105 : 0) + 9); cg.scaleBy(x: 4, y: 4)
                let i = disegna(corta(x.0), corta(x.1), c, tipo: n == 0 ? "4G" : "LTE", operatore: n == 0 ? "ho." : "TIM", tacche: n == 0 ? 4 : 2, senzaCampo: n == 1, soloSatellite: n == 1); i.draw(in: NSRect(origin: .zero, size: i.size)); cg.restoreGState()
            }
        }
        return true
    }
    if let t = g.tiffRepresentation, let r = NSBitmapImageRep(data: t), let p = r.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: args[2])) }
    exit(0)
}
let app = NSApplication.shared, delegato = App()
app.delegate = delegato; app.setActivationPolicy(.accessory); app.run()
