import Darwin
import Foundation

// scanbench: a benchmark of ways to walk a folder tree. See README.md.
forbidMaterialization()
raiseFileLimit()

var args = Array(CommandLine.arguments.dropFirst())
func take(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...i + 1); return v
}
func has(_ flag: String) -> Bool {
    guard let i = args.firstIndex(of: flag) else { return false }
    args.remove(at: i); return true
}

guard let cmd = args.first else {
    fatal("usage: scanbench walk <fm|fts|nftw|readdir|readdir-par|bulk|bulk-par> [--threads N] [--honest] [--keep dirs|files] (--roots-file F | ROOT...)\n       scanbench synth DIR FILES | volcaps PATH | searchfs VOLUME | incr-save ROOT STATE | incr-update STATE | exec CMD ARGS...")
}
args.removeFirst()

switch cmd {
case "walk":
    let threads = Int(take("--threads") ?? "") ?? ProcessInfo.processInfo.activeProcessorCount
    let honest = has("--honest")
    let keepMode = take("--keep")
    var roots: [String]
    if let f = take("--roots-file") {
        roots = try! String(contentsOfFile: f, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    } else {
        roots = Array(args.dropFirst())
    }
    guard let walker = args.first else { fatal("walk needs a walker") }
    let t0 = now()
    var t = Totals(), d: Dedupe? = nil
    var extra: [String: Any] = [:]
    switch walker {
    case "fm": t = walkFileManager(roots)
    case "fts": t = walkFts(roots)
    case "nftw": t = walkNftw(roots)
    case "readdir": t = walkSerial(ReaddirScanner.self, roots, honest: false).0
    case "readdir-par": t = walkParallel(ReaddirScanner.self, roots, threads: threads, honest: false).0; extra["threads"] = threads
    case "bulk":
        let k = keepMode.map { Keeper($0 == "files" ? .files : .dirs) }
        let r = walkSerial(BulkScanner.self, roots, honest: honest, keeper: k); t = r.0; d = r.1
        if let k = k { extra["kept"] = k.count; extra["keep"] = keepMode! }
    case "bulk-par":
        let r = walkParallel(BulkScanner.self, roots, threads: threads, honest: honest); t = r.0; d = r.1; extra["threads"] = threads
    default: fatal("unknown walker \(walker)")
    }
    let secs = now() - t0
    extra["honest"] = honest
    print(totalsJSON(walker, t, d, seconds: secs, extra: extra))
case "synth":
    makeSynthetic(args[0], files: Int(args[1])!, depth: args.count > 2 ? Int(args[2])! : 4)
case "volcaps":
    let c = volumeCaps(args[0])
    print("{\"path\":\"\(args[0])\",\"searchfs\":\(c.searchfs),\"cloneMapping\":\(c.cloneMapping)}")
case "searchfs":
    print(searchWholeVolume(args[0]))
case "incr-save":
    incrSave(args[0], args[1])
case "incr-update":
    incrUpdate(args[0])
case "exec":
    // Runs a reference tool with the same no-download policy (children inherit it, setiopolicy_np(3)).
    var cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
    execvp(args[0], &cargs)
    fatal("execvp \(args[0]): \(String(cString: strerror(errno)))")
default:
    fatal("unknown command \(cmd)")
}
