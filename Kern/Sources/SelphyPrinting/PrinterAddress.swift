import CPrintQueue
import Foundation

/// Where the SELPHY is on the network, from the address of its queue (CUPS device-uri).
/// Adapted from selphyC1500print, MIT, (c) 2026 Michele Spinolo, see LICENSES/.
enum PrinterAddress: Equatable, Sendable {
    /// By its Bonjour name, as macOS adds an AirPrint printer.
    case service(name: String, type: String, domain: String)
    case direct(host: String, port: Int, isEncrypted: Bool)

    /// Nil for a printer on a cable: there is no network to ask over.
    init?(_ address: String) {
        guard let mark = address.range(of: "://") else { return nil }
        let scheme = address[..<mark.lowerBound].lowercased()
        guard !scheme.contains("usb"), let place = String(address[mark.upperBound...].prefix { $0 != "/" && $0 != "?" }).removingPercentEncoding, !place.isEmpty else { return nil }
        // "Canon SELPHY CP1500._ipps._tcp.local.": the name itself may hold dots.
        if let transport = place.range(of: "._tcp", options: .backwards),
           let service = place.range(of: "._", options: .backwards, range: place.startIndex..<transport.lowerBound) {
            let domain = place[transport.upperBound...].prefix { $0 != ":" }.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            self = .service(name: String(place[..<service.lowerBound]), type: String(place[place.index(after: service.lowerBound)..<transport.upperBound]), domain: domain.isEmpty ? "local" : domain)
            return
        }
        guard let parts = URLComponents(string: address), let host = parts.host, !host.isEmpty else { return nil }
        self = .direct(host: host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), port: parts.port ?? 631, isEncrypted: scheme == "ipps")
    }

    func host() -> String? { endpoint()?.host }

    /// Looks a Bonjour name up, at most two seconds.
    func endpoint() -> (host: String, port: Int, isEncrypted: Bool)? {
        switch self {
        case .direct(let host, let port, let isEncrypted): return (host, port, isEncrypted)
        case .service(let name, let type, let domain):
            var host = [CChar](repeating: 0, count: 1024), port: Int32 = 0
            guard selphy_resolve_service(name, type, domain, 2000, &host, host.count, &port) == 1 else { return nil }
            return (String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self), port > 0 ? Int(port) : 631, type == "_ipps._tcp")
        }
    }
}
