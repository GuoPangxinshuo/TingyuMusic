import Foundation

extension Mix {
    // Old saves may contain these two IDs in historical listening minutes
    // or a personally named bookmark. They are never playable again.
    static let retiredIDs:Set<String> = ["Train","Moon"]
}

extension RoomState {
    // Versions 1–2 stored a numeric index into [Alone, Train, Moon] + imports.
    // Translate before merging a Library.json seed or a newer list of imports.
    @discardableResult mutating func migrateBuiltinTracks() -> Bool {
        guard version == 1 || version == 2 else {return false}
        shelf?.removeRetiredTracks()
        if track >= 3, let files=customMusic, files.indices.contains(track-3) {
            track = Mix.builtins.count + (track-3)
        } else if track != 0 {
            // Never seek into a different recording at the retired song's time.
            let hidden=Set(collection.hidden)
            track = library.firstIndex(where:{!hidden.contains($0.id)}) ?? 0
            savedSeconds=nil
        }
        version=3
        return true
    }
}

extension MusicShelf {
    mutating func removeRetiredTracks() {
        let retired=Mix.retiredIDs
        // Preserve cloud tokens, including ones that previously resolved to
        // a bundled file. Their remote catalog entries remain independent.
        links=links.filter{!retired.contains($0.value)}
        for entry in deleted where retired.contains(entry.id) {
            for link in entry.links {suppress.remove("wy-"+link)}
        }
        suppress.subtract(retired)
        hidden.removeAll(where:retired.contains)
        originalLikes.removeAll(where:retired.contains)
        recent.removeAll(where:retired.contains)
        queue.removeAll(where:retired.contains)
        shuffled.removeAll(where:retired.contains)
        if queue.isEmpty {queueSource=nil;shuffled=[]}
        for key in retired {delays?.removeValue(forKey:key)}

        // A deleted user song reserves its original position including
        // visible songs and earlier deletes. Close both kinds of retired
        // slots so restoring that song later keeps the original order.
        var slots=[String:[(index:Int,position:Int)]]()
        for (i,song) in deleted.enumerated() {
            for (name,position) in song.positions {
                slots[name,default:[]].append((i,max(0,position)))
            }
        }
        for (name,gaps) in slots {
            let ids = name == "likes" ? likes : lists.first(where:{$0.id == name})?.ids ?? []
            let visible = ids.map(resolve).unique
            let closed = visible.indices.filter{retired.contains(visible[$0])}
            var earlierDeletes=0
            for (before,gap) in gaps.sorted(by:{$0.position<$1.position}).enumerated() {
                if retired.contains(deleted[gap.index].id) {
                    earlierDeletes+=1
                } else {
                    let earlierVisible=closed.prefix(while:{$0<gap.position-before}).count
                    deleted[gap.index].positions[name]=max(0,gap.position-earlierDeletes-earlierVisible)
                }
            }
        }
        deleted.removeAll{retired.contains($0.id)}
        likes.removeAll(where:retired.contains)
        for i in lists.indices {lists[i].ids.removeAll(where:retired.contains)}
    }
}
