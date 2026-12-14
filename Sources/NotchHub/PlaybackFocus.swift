/// CoreAudio returns an unordered list and can report several helpers for one app.
/// Keep the most recently started media source first until its output stops.
struct PlaybackFocus {
    private var order: [String] = []
    private var previous: Set<String> = []
    private(set) var selected: String?

    // WebKit can register a helper as the client on behalf of its host application.
    static func canSendSystemCommand(to target: String, client: String?, parent: String?) -> Bool {
        guard !target.isEmpty else { return false }
        if let parent, !parent.isEmpty { return parent == target }
        return client == target
    }

    mutating func update(_ active: Set<String>, current: String, frontmost: String?) -> String? {
        // Require two samples for a new stream. Tolerate a single gap between tracks.
        let stable = active.intersection(previous)
        order.removeAll { !active.contains($0) && !previous.contains($0) }
        let started = stable.subtracting(order)
        if !started.isEmpty {
            var additions = started.sorted()
            // Focused window only breaks ties when streams first appear together.
            let preferred = frontmost.flatMap { started.contains($0) ? $0 : nil } ?? current
            if started.contains(preferred) {
                additions.removeAll { $0 == preferred }
                additions.insert(preferred, at: 0)
            }
            order.insert(contentsOf: additions, at: 0)
        }
        previous = active
        selected = order.first
        return selected
    }
}

/// Only subscribe after two consecutive output samples. Keep subscriptions
/// through one buffer underrun and while the selected player is paused.
struct AudioClients {
    private var previous: Set<String> = []
    private var observed: Set<String> = []

    mutating func update(_ active: Set<String>, retaining current: String?) -> Set<String> {
        observed.formIntersection(previous.union(active))
        observed.formUnion(previous.intersection(active))
        if let current { observed.insert(current) }
        previous = active
        return observed
    }
}
