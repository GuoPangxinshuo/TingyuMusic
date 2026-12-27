import Foundation
import Darwin

// Receipts are ephemeral. Only explicitly verified pairs from this click can
// be recycled. Never re-scan the download directory to decide what to delete.
struct OrganizerCleanup {
    struct Stamp:Equatable {
        let device:dev_t
        let inode:ino_t
        let size:off_t
        let modified,modifiedNS,changed,changedNS:Int
        init?(_ url:URL) {
            var s=stat()
            guard lstat(url.path,&s)==0, (s.st_mode & S_IFMT)==S_IFREG,
                  s.st_size>0, s.st_nlink==1 else {return nil}
            device=s.st_dev
            inode=s.st_ino
            size=s.st_size
            modified=s.st_mtimespec.tv_sec
            modifiedNS=s.st_mtimespec.tv_nsec
            changed=s.st_ctimespec.tv_sec
            changedNS=s.st_ctimespec.tv_nsec
        }
    }
    struct Pair {
        let source,target:URL
        let original,copy:Stamp
        var unchanged:Bool {
            source.resolvingSymlinksInPath().standardizedFileURL.path==source.standardizedFileURL.path &&
            target.resolvingSymlinksInPath().standardizedFileURL.path==target.standardizedFileURL.path &&
            Stamp(source)==original && Stamp(target)==copy
        }
    }
    struct Outcome {
        var moved=0,kept=0
        var stopped=false
    }
    let home:URL
    private(set) var pairs=[Pair]()
    private(set) var kept=0
    init(home:URL) {self.home=home.standardizedFileURL}

    mutating func record(_ source:URL,_ target:URL,original:Stamp?) {
        let root=home.appendingPathComponent("Music/网易云音乐",isDirectory:true)
        let ncm=source.pathExtension.lowercased()=="ncm"
        let dest=home.appendingPathComponent(ncm ? "Desktop/1":"Desktop/2",isDirectory:true)
        guard source.standardizedFileURL.path.hasPrefix(root.path+"/"),
              target.standardizedFileURL.path.hasPrefix(dest.path+"/"),
              let original=original, let copy=Stamp(target), original.size==copy.size,
              original.device != copy.device || original.inode != copy.inode else {
            kept+=1
            return
        }
        let pair=Pair(source:source,target:target,original:original,copy:copy)
        guard pair.unchanged else {kept+=1;return}
        pairs.append(pair)
    }

    func recycle() -> Outcome {
        let compare=OrganizerComparison()
        let fm=FileManager.default
        var outcome=Outcome(moved:0,kept:kept)
        for (index,pair) in pairs.enumerated() {
            do {
                try Task.checkCancellation()
                // A source or target may have been edited, replaced or removed
                // while the library was importing. Fail closed on any mismatch.
                guard pair.unchanged, try compare.equal(pair.source,pair.target),
                      pair.unchanged else {
                    outcome.kept+=1
                    continue
                }
                try Task.checkCancellation()
                #if TEST_ROOM
                // QA cannot send anything to the user's real Trash.
                guard let dest=ProcessInfo.processInfo.environment["ROOM_QA"],
                      home.path==URL(fileURLWithPath:dest).appendingPathComponent("home").path else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let trash=home.appendingPathComponent(".Trash",isDirectory:true)
                try fm.createDirectory(at:trash,withIntermediateDirectories:true)
                try fm.moveItem(at:pair.source,to:trash.appendingPathComponent(pair.source.lastPathComponent))
                #else
                try fm.trashItem(at:pair.source,resultingItemURL:nil)
                #endif
                outcome.moved+=1
            } catch is CancellationError {
                outcome.kept+=pairs.count-index
                outcome.stopped=true
                break
            } catch {
                // Missing permissions, disappearing files or Trash unavailable:
                // preserve the original. Never fall back to unlinking it.
                outcome.kept+=1
            }
        }
        return outcome
    }
}
