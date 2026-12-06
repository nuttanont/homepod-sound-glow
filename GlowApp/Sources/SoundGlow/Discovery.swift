import Foundation

/// Finds AirPlay speakers with Bonjour from inside the app, so macOS asks for
/// Local Network access for Sound Glow (a Python child process never triggers the prompt).
final class Discovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var pending: [NetService] = []
    private var found: [String: HomePodDevice] = [:]
    private var completion: (([HomePodDevice]) -> Void)?

    func scan(timeout: TimeInterval = 5, completion: @escaping ([HomePodDevice]) -> Void) {
        self.completion = completion
        found = [:]
        pending = []
        browser.delegate = self
        browser.searchForServices(ofType: "_raop._tcp.", inDomain: "local.")
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish() }
    }

    private func finish() {
        browser.stop()
        pending.forEach { $0.stop() }
        pending = []
        let done = completion
        completion = nil
        done?(found.values.sorted { $0.name < $1.name })
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        pending.append(service)
        service.delegate = self
        service.resolve(withTimeout: 4)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        NSLog("SoundGlow Bonjour search failed: \(errorDict)")
        finish()
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let ip = Self.ipv4(sender.addresses ?? []) else { return }
        var txt: [String: String] = [:]
        if let data = sender.txtRecordData() {
            for (k, v) in NetService.dictionary(fromTXTRecord: data) {
                txt[k] = String(decoding: v, as: UTF8.self)
            }
        }
        // RAOP names look like "AABBCCDDEEFF@Living Room".
        let parts = sender.name.split(separator: "@", maxSplits: 1).map(String.init)
        let id = parts.count == 2 ? parts[0] : sender.name
        let name = parts.count == 2 ? parts[1] : sender.name
        found[id] = HomePodDevice(id: id, name: name, address: ip, model: txt["am"] ?? txt["model"] ?? "")
    }

    private static func ipv4(_ addresses: [Data]) -> String? {
        for data in addresses {
            let ip: String? = data.withUnsafeBytes { raw in
                guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
                      sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                var addr = raw.baseAddress!.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN))
                return String(cString: buf)
            }
            if let ip, !ip.hasPrefix("127.") { return ip }
        }
        return nil
    }
}
