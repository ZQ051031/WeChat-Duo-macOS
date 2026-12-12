import AppKit
import Darwin
import Foundation

let usage = """
用法：swift duo.swift <命令> [--source 主微信路径] [--dir 安装目录]
  check              只读检查主微信、目标位置和已有副本
  install            创建灰色 WeChat2，已有同名应用时停止
  update             从主微信重建副本，保留旧版和原 Bundle ID
  rollback <备份路径> 交换当前副本与指定备份，不依赖主微信
默认主微信：/Applications/WeChat.app
默认安装目录：~/Applications
"""

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

let fm = FileManager.default
let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("assets")
let icon = assets.appendingPathComponent("WeChat2-Gray.icns")
let defaultID = "com.tencent.xinWeChat.dual.gray"
let originalID = "com.tencent.xinWeChat"
let mainDir = URL(fileURLWithPath: "/Applications", isDirectory: true)
let userDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)

func require(_ condition: Bool, _ message: String) throws {
    guard condition else { throw Failure(message) }
}

func run(_ exe: String, _ arguments: [String]) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: exe)
    task.arguments = arguments
    task.standardOutput = FileHandle.nullDevice
    try task.run()
    task.waitUntilExit()
    try require(task.terminationStatus == 0, "\(exe) 检查或操作失败（\(task.terminationStatus)）")
}

func exists(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0
}

// 只允许写入副本内的实际文件，不经由资源目录中的链接写到别处。
func checked(_ url: URL, directory: Bool = false) throws -> URL {
    var info = stat()
    let kind = directory ? S_IFDIR : S_IFREG
    try require(lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == kind,
                "路径缺失、类型错误或是符号链接：\(url.path)")
    return url
}

func readPlist(_ url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: checked(url))
    guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { throw Failure("无法读取 \(url.path)") }
    return dict
}

func writePlist(_ dict: [String: Any], _ url: URL) throws {
    let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    try data.write(to: url, options: .atomic)
}

func verify(_ app: URL) throws {
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
}

struct Client {
    let app: URL
    let id: String
    let version: String
    let build: String

    init(_ url: URL) throws {
        app = try checked(url, directory: true)
        let contents = try checked(url.appendingPathComponent("Contents"), directory: true)
        let info = try readPlist(contents.appendingPathComponent("Info.plist"))
        guard let identifier = info["CFBundleIdentifier"] as? String,
              identifier == originalID || identifier.hasPrefix(originalID + "."),
              info["CFBundleExecutable"] as? String == "WeChat",
              let number = info["CFBundleVersion"] as? String,
              let release = (info["WeChatBundleVersion"] ?? info["CFBundleShortVersionString"]) as? String,
              release.range(of: #"^[0-9]+(\.[0-9]+)+$"#, options: .regularExpression) != nil
        else { throw Failure("不是可识别的 Mac 微信：\(url.path)") }
        id = identifier
        version = release
        build = number
    }

    var isSecondary: Bool {
        id == defaultID || id.range(of: #"^com\.tencent\.xinWeChat\.dual\.[0-9]+$"#,
                                    options: .regularExpression) != nil
    }

    func describe() {
        print("\(app.path)\n  \(version) (\(build)) · \(id)")
    }

    func ensureClosed() throws {
        let running = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == id || $0.bundleURL?.standardizedFileURL.path == app.path
        }
        try require(!running, "请先正常退出 WeChat2，再重试。")
    }
}

func customize(_ app: URL, id: String) throws {
    let contents = try checked(app.appendingPathComponent("Contents"), directory: true)
    let resources = try checked(contents.appendingPathComponent("Resources"), directory: true)
    let plist = contents.appendingPathComponent("Info.plist")
    var info = try readPlist(plist)
    info["CFBundleIdentifier"] = id
    info["CFBundleName"] = "WeChat2"
    info["CFBundleDisplayName"] = "WeChat2"
    info["CFBundleIconFile"] = "AppIcon"
    info.removeValue(forKey: "CFBundleIconName")
    try writePlist(info, plist)

    for folder in try fm.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)
        where folder.pathExtension == "lproj" {
        let strings = try checked(folder, directory: true).appendingPathComponent("InfoPlist.strings")
        guard exists(strings) else { continue }
        var localized = try readPlist(strings)
        localized["CFBundleName"] = "WeChat2"
        localized["CFBundleDisplayName"] = "WeChat2"
        try writePlist(localized, strings)
    }
    let dest = resources.appendingPathComponent("AppIcon.icns")
    if exists(dest) { _ = try checked(dest) }
    try Data(contentsOf: checked(icon)).write(to: dest, options: .atomic)
}

func checkLoader(_ app: URL) throws {
    let tool = "/usr/bin/dyld_info"
    guard fm.isExecutableFile(atPath: tool) else {
        print("未找到 dyld_info，跳过动态链接信息检查。")
        return
    }
    for name in ["MacOS/WeChat", "Resources/wechat.dylib", "Frameworks/wechat.dylib"] {
        let item = app.appendingPathComponent("Contents/" + name)
        if exists(item) { try run(tool, ["-fixup_chains", item.path]) }
    }
}

func prepare(_ source: Client, at temp: URL, id: String) throws {
    print("正在复制 \(source.version)，设置灰色图标和本地化名称…")
    try run("/usr/bin/ditto", [source.app.path, temp.path])
    try run("/bin/chmod", ["-R", "u+w", temp.path])
    try customize(temp, id: id)
    try run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--timestamp=none", temp.path])
    try verify(temp)
    try checkLoader(temp)
    try require(try Client(temp).id == id, "签名后副本身份不匹配。")
}

// 同卷原子交换：新版本就位的同时，原副本成为备份。失败时原位置不变。
func move(_ item: URL, to target: URL, swap: Bool) throws {
    let flags = UInt32(swap ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(item.path, target.path, flags) == 0 else {
        throw Failure("无法\(swap ? "交换" : "安装")副本：\(String(cString: strerror(errno)))。请检查目录权限和磁盘格式。")
    }
}

func main() throws {
    var args = Array(CommandLine.arguments.dropFirst())
    guard let action = args.first, !["help", "--help", "-h"].contains(action) else {
        print(usage)
        return
    }
    args.removeFirst()
    try require(["check", "install", "update", "rollback"].contains(action), usage)
    let rollback = action == "rollback"
    var backup: URL?
    if rollback {
        try require(!args.isEmpty && !args[0].hasPrefix("-"), usage)
        backup = URL(fileURLWithPath: args.removeFirst()).standardizedFileURL
    }
    var sourceURL = mainDir.appendingPathComponent("WeChat.app")
    var dir = userDir
    while !args.isEmpty {
        try require(args.count >= 2, usage)
        let flag = args.removeFirst()
        let value = args.removeFirst()
        try require(!value.isEmpty && !value.hasPrefix("-"), usage)
        switch flag {
        case "--source" where !rollback: sourceURL = URL(fileURLWithPath: value)
        case "--dir": dir = URL(fileURLWithPath: value, isDirectory: true)
        default: throw Failure(usage)
        }
    }

    try require(geteuid() != 0, "请用普通账户运行，不要加 sudo。")
    dir = dir.standardizedFileURL.resolvingSymlinksInPath()
    sourceURL = sourceURL.standardizedFileURL.resolvingSymlinksInPath()
    let target = dir.appendingPathComponent("Wechat2.app")
    let storage = dir.appendingPathComponent(".wechat-duo", isDirectory: true)
    let inspecting = action == "check"
    if [mainDir.path, userDir.path].contains(dir.path) {
        let other = (dir.path == userDir.path ? mainDir : userDir).appendingPathComponent("Wechat2.app")
        if exists(other) {
            print("另一个应用目录中已有 \(other.path)")
            if !inspecting { throw Failure("为避免重复安装，请检查上面的路径，并用 --dir 选择已有副本所在目录。") }
        }
    }

    var source: Client?
    if !rollback {
        let client = try Client(sourceURL)
        client.describe()
        try require(client.id == originalID || client.id.hasPrefix(originalID + ".single."),
                    "来源不是主微信，不能从副本再制作副本。")
        try require(!dir.path.lowercased().hasPrefix(sourceURL.path.lowercased() + "/")
                    && dir.path.caseInsensitiveCompare(sourceURL.path) != .orderedSame
                    && !sourceURL.path.lowercased().hasPrefix(target.path.lowercased() + "/"),
                    "安装位置不能与来源应用嵌套。")
        try verify(sourceURL)
        if client.id != originalID { print("注意：来源使用非官方 Bundle ID，请确认来源可信。") }
        source = client
    }

    print("目标：\(target.path)")
    if inspecting {
        if exists(target) {
            let current = try Client(target)
            current.describe()
            try require(current.isSecondary, "目标不是受支持的副本，不能重建。")
            try verify(target)
        } else { print("目标位置尚未安装副本。") }
        print("检查结束，未做更改。")
        return
    }

    if action == "install" {
        try require(!exists(target), "已存在 \(target.path)，不会覆盖。")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    _ = try checked(dir, directory: true)
    if !exists(storage) {
        try fm.createDirectory(at: storage, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
    }
    _ = try checked(storage, directory: true)
    let lock = open(storage.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    try require(lock >= 0, "无法打开备份目录。")
    defer { close(lock) }
    try require(flock(lock, LOCK_EX | LOCK_NB) == 0, "另一个操作正在进行，请稍后再试。")
    let old = action == "install" ? nil : try Client(target)
    if let old = old {
        try require(old.isSecondary, "目标不是支持的 WeChat2 副本，拒绝覆盖。")
        try old.ensureClosed()
        try verify(target)
        if let source = source {
            let order = source.version.compare(old.version, options: .numeric)
            let olderBuild = order == .orderedSame && source.build.compare(old.build, options: .numeric) == .orderedAscending
            try require(order != .orderedAscending && !olderBuild,
                        "主微信比副本旧，拒绝降级。请先更新主微信或指定新版 --source。")
        }
    }

    if let saved = backup, let old = old {
        try require(saved.deletingLastPathComponent().resolvingSymlinksInPath().path ==
                    storage.resolvingSymlinksInPath().path &&
                    saved.pathExtension == "backup" && UUID(uuidString: saved.deletingPathExtension().lastPathComponent) != nil,
                    "只能回滚本目录下由工具保留的 .backup。")
        let previous = try Client(saved)
        try require(previous.id == old.id, "备份和副本 Bundle ID 不同。")
        try verify(saved)
        try old.ensureClosed()
        try move(saved, to: target, swap: true)
        print("已恢复 \(previous.version)，交换前的版本保留在 \(saved.path)")
        return
    }

    guard let source = source else { throw Failure(usage) }
    let temp = storage.appendingPathComponent(UUID().uuidString + ".backup")
    try fm.createDirectory(at: temp, withIntermediateDirectories: false)
    let id = old?.id ?? defaultID
    var committed = false
    defer { if !committed { try? fm.removeItem(at: temp) } }
    try prepare(source, at: temp, id: id)
    if let old = old {
        try old.ensureClosed()
        try require(try Client(target).id == old.id, "构建期间目标已变化。")
    }
    try move(temp, to: target, swap: old != nil)
    committed = true
    print("完成：\(target.path) · \(id)")
    if old != nil { print("旧版备份：\(temp.path)") }
}

do {
    try main()
} catch {
    fputs("错误：\(error.localizedDescription)\n", stderr)
    exit(1)
}
