// island-picker — the native popup behind island-portal (⌘Space): apps, Chrome
// tabs and saved tab groups in one search.
//
// Used by bin/island-portal; built by bin/island-picker-build into
// ~/.local/state/island-mac/bin/island-picker.
//
// ⌘4 Files is the picker's own file browser, modelled on yazi: folders first in
// natural order, a preview column (text, Quick Look thumbnails, folder contents),
// h / l up and in, x y p cut / copy / paste, dd to the Trash (u undoes), r rename,
// a create (name/ makes a folder), . hidden files. Typing searches the folder, the
// folders zoxide knows, fd below the folder and Spotlight in the home folder.
// Enter opens a file in its app. It reopens in the folder it was left in.
//
// Apps are found by the picker itself (/Applications, /System/Applications,
// ~/Applications and their Utilities): they match as soon as something is typed,
// ranked first, and Enter opens the app (or brings it forward when it runs).
//
// stdin : one row per line, 13 TAB-separated fields:
//           <ref1> <ref2> <kind> <title> <url> <detail> <search extra>
//           <category key> <category label> <workspace key> <workspace label> <group> <flags>
//         kind "tab"   an open tab        ref1/ref2 = Chrome window id / tab id
//              "group" a saved group      ref2 = its file; title = its name
//              "link"  a tab in a group   ref1 = its line in the file, ref2 = the file
//         group: the group id of a group and of its links. flags: "open" when a
//         link is open in Chrome. The views: tabs by category and by workspace
//         (stable-sorted by that view's key, one header per key) and the saved
//         groups with their tabs (in input order). Groups and links also show in
//         the tab views while a search is typed.
// stdout: then exit 0 —
//           open <window id> <tab id>       Enter on a tab
//           open-group <file>               Enter or ⌘O on a group
//           open-link <url>                 Enter on a tab in a group
//           save|stash <name>               ⌘S, named; followed by one line per tab:
//             <window id> <tab id> <title> <url>
//         Exit 1 when cancelled.
//
// Live actions (the popup stays open) run `/bin/bash <--action script> --do
// <verb> <args…>` — its stdout is shown as a short confirmation — and then
// `<script> --rows` for the fresh rows:
//   close <window id> <tab id>                        ⌘⌫ (or dd) on a tab
//   add <title> <url> <group file|-> <new name> [<from file> <from line>]
//                                                     ⌘G on a tab (or a link: a move)
//   rename <file> <line|-> <url> <name>               ⌘N (or r) on a group (line -) or a link
//   delete-group <file>  /  remove-link <file> <line> <url>    ⌘⌫ (or dd)
//   paste <group file|-> <new name> <end|top|after|before> <line|-> <url|->
//         then per tab: <cut|copy> <tab|link> <title> <url> <a> <b>
//                                                     p / P after x (cut) or y (copy)
//
// The window opens immediately; rows are read from stdin in the background and
// favicons are filled in after that, so a slow producer never delays the popup.
// Favicons come from Chrome's local "Favicons" SQLite databases (opened
// read-only/immutable, so a running Chrome is not disturbed) — no network.
//
// Options: --themes-dir <dir> --theme <name>     the island theme (themes/<name>/colors.sh) for every
//                                                 colour; "<name>:dark" is its pure-black variant.
//                                                 ⌘6 Themes lists the folder and applies one
//                                                 (prints "theme <name>")
//          --bg --fg --dim --sel --accent <hex>   single colours instead (default: system look)
//          --palette <hex,hex,…>                  the theme's other colours (iris, foam, gold, love, rose)
//          --style solid|glass                    the flat theme colour with an accent border, like
//                                                 Omarchy (default), or frosted glass with glows
//          --tint <0-1>                           how much of --bg lies over the glass (0.85)
//          --capture <file.png>                   show, then screenshot the real window (for development)
//          --prompt <text>                        placeholder of the search field
//          --query <text>                         initial filter
//          --view <0-5>                           initial view (categories, workspaces, saved, files,
//                                                 Claude usage, themes)
//          --view-state <file>                    remember the view here when it changes
//          --action <script>                      runs the live actions (see above)
//          --files-dir <dir>                      where Files starts
//          --files-state <file>                   remember the Files folder here when it changes
//          --snapshot <file.png>                  render to a PNG and exit (for development)

import AppKit
import QuickLookThumbnailing
import SQLite3

// MARK: - Options

/// ISLAND_PICKER_TRACE=1 prints millisecond timestamps of the startup milestones to stderr.
let traceStart = Date()
let tracing = ProcessInfo.processInfo.environment["ISLAND_PICKER_TRACE"] != nil
func trace(_ label: String) {
  guard tracing else { return }
  FileHandle.standardError.write(
    String(format: "%6.0f ms  %@\n", Date().timeIntervalSince(traceStart) * 1000, label).data(using: .utf8)!)
}

func color(hex: String) -> NSColor? {
  var s = hex
  if s.hasPrefix("#") { s.removeFirst() }
  guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
  return NSColor(
    srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
    blue: CGFloat(v & 0xff) / 255, alpha: 1)
}

struct Options {
  var bg: NSColor?
  var fg = NSColor.labelColor
  var dim = NSColor.secondaryLabelColor
  var sel = NSColor.labelColor.withAlphaComponent(0.12)
  var accent = NSColor.controlAccentColor
  var prompt = "Search tabs"
  var query = ""
  var view = 0
  var viewState: String?
  var action: String?
  var snapshot: String?
  var filesDir: String?
  var filesState: String?
  var palette: [NSColor] = []  // the theme's other colours (iris, foam, gold, love, rose): glows, group colours
  var alt: NSColor?  // panels: the footer (THEME_BG_ALT)
  var green: NSColor?  // "open" dots (THEME_GREEN)
  var themesDir: String?
  var themeName = ""  // the active island theme, e.g. "tokyo-night" or "tokyo-night:dark"
  var glass = false  // frosted, with gradient glows; false: the flat theme colour, Omarchy-style
  var tint: CGFloat = 0.85  // how much of the theme colour lies over the frosted glass
  var capture: String?
}

/// The theme's n-th extra colour (iris first), else the accent.
func hue(_ n: Int) -> NSColor { options.palette.isEmpty ? options.accent : options.palette[n % options.palette.count] }

/// A stable colour per saved group, from the accent and the theme's other colours.
func groupHue(_ id: String) -> NSColor {
  let all = [options.accent] + options.palette
  let hash = id.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7fff_ffff }
  return all[hash % all.count]
}

/// A hairline that fades out at both ends.
final class FadeLine: NSView {
  let vertical: Bool
  init(vertical: Bool = false) {
    self.vertical = vertical
    super.init(frame: .zero)
    wantsLayer = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func makeBackingLayer() -> CALayer {
    let layer = CAGradientLayer()
    let line = options.glass ? options.fg.withAlphaComponent(0.16) : options.sel
    layer.colors = options.glass ? [line.withAlphaComponent(0).cgColor, line.cgColor, line.withAlphaComponent(0).cgColor] : [line.cgColor, line.cgColor]
    layer.locations = options.glass ? [0, 0.5, 1] : [0, 1]
    layer.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
    layer.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
    return layer
  }
}

/// An island theme, read from themes/<name>/colors.sh.
struct Theme {
  let name: String  // folder name, e.g. "tokyo-night"
  let title: String  // from the file's first comment, e.g. "Tokyo Night (Storm)"
  let vars: [String: String]  // THEME_* -> value, $THEME_* references resolved

  func paint(_ key: String) -> NSColor? { vars["THEME_" + key].flatMap { color(hex: $0) } }
  var ghostty: String { vars["THEME_GHOSTTY"] ?? "" }
}

func loadTheme(_ dir: String, _ name: String) -> Theme? {
  guard let text = try? String(contentsOfFile: "\(dir)/\(name)/colors.sh", encoding: .utf8) else { return nil }
  var vars: [String: String] = [:]
  var title = name
  for raw in text.split(separator: "\n") {
    let line = raw.trimmingCharacters(in: .whitespaces)
    if line.hasPrefix("#") {
      if title == name { title = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
      continue
    }
    guard line.hasPrefix("THEME_"), let eq = line.firstIndex(of: "=") else { continue }
    var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    if value.hasPrefix("$") { value = vars[String(value.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "{}"))] ?? "" }
    vars[String(line[..<eq])] = value
  }
  // "(palette from Omarchy's …)" and the like stay out of the title.
  if let paren = title.range(of: " (palette") { title = String(title[..<paren.lowerBound]) }
  return Theme(name: name, title: title, vars: vars)
}

func listThemes(_ dir: String) -> [Theme] {
  ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted().compactMap { loadTheme(dir, $0) }
}

/// JetBrains Mono (the Nerd Font build island-mac installs) everywhere, like the terminal.
var monoFonts: [String: NSFont] = [:]
func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
  let w = weight.rawValue >= NSFont.Weight.bold.rawValue ? 9
    : weight.rawValue >= NSFont.Weight.semibold.rawValue ? 8
    : weight.rawValue >= NSFont.Weight.medium.rawValue ? 6 : 5
  let key = "\(size)/\(w)"
  if let font = monoFonts[key] { return font }
  let font =
    NSFontManager.shared.font(withFamily: "JetBrainsMono Nerd Font", traits: [], weight: w, size: size)
    ?? .monospacedSystemFont(ofSize: size, weight: weight)
  monoFonts[key] = font
  return font
}

var options = Options()
do {
  var args = Array(CommandLine.arguments.dropFirst())
  while args.count >= 2 {
    let key = args.removeFirst()
    let value = args.removeFirst()
    switch key {
    case "--bg": options.bg = color(hex: value)
    case "--fg": options.fg = color(hex: value) ?? options.fg
    case "--dim": options.dim = color(hex: value) ?? options.dim
    case "--sel": options.sel = color(hex: value) ?? options.sel
    case "--accent": options.accent = color(hex: value) ?? options.accent
    case "--prompt": options.prompt = value
    case "--query": options.query = value
    case "--view": options.view = min(max(Int(value) ?? 0, 0), 5)
    case "--view-state": options.viewState = value
    case "--action": options.action = value
    case "--snapshot": options.snapshot = value
    case "--files-dir": options.filesDir = value
    case "--files-state": options.filesState = value
    case "--palette": options.palette = value.split(separator: ",").compactMap { color(hex: String($0)) }
    case "--style": options.glass = value == "glass"
    case "--themes-dir": options.themesDir = value
    case "--theme": options.themeName = value
    case "--tint": options.tint = CGFloat(Double(value) ?? 0.85)
    case "--capture": options.capture = value
    default: break
    }
  }
  // The island theme sets every colour at once.
  let parts = options.themeName.split(separator: ":").map(String.init)
  if let dir = options.themesDir, let name = parts.first, let theme = loadTheme(dir, name) {
    options.bg = theme.paint("BG") ?? options.bg
    options.fg = theme.paint("FG") ?? options.fg
    options.dim = theme.paint("FG_DIM") ?? options.dim
    options.sel = theme.paint("BG_HIGHLIGHT") ?? options.sel
    options.accent = theme.paint("ACCENT") ?? options.accent
    options.alt = theme.paint("BG_ALT")
    options.green = theme.paint("GREEN")
    options.palette = ["IRIS", "FOAM", "GOLD", "LOVE", "ROSE"].compactMap { theme.paint($0) }
    if parts.count > 1, parts[1] == "dark" {  // island-theme-set --dark
      options.bg = color(hex: "#000000")
      options.alt = color(hex: "#0a0a0a")
      options.sel = color(hex: "#141414") ?? options.sel
    }
  }
}

// MARK: - Favicons (Chrome's local database)

final class FaviconStore {
  private var dbs: [OpaquePointer] = []
  private var prepared: [String: OpaquePointer] = [:]  // "<db index>:<sql>" -> statement
  private var cache: [String: NSImage?] = [:]
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  private let pick =
    "SELECT b.image_data FROM icon_mapping m JOIN favicon_bitmaps b ON b.icon_id = m.icon_id "
    + "WHERE length(b.image_data) > 0 AND "

  init() {
    let base = NSHomeDirectory() + "/Library/Application Support/Google/Chrome"
    let profiles = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).sorted()
    for profile in profiles {
      let path = "\(base)/\(profile)/Favicons"
      guard FileManager.default.fileExists(atPath: path),
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
      else { continue }
      var db: OpaquePointer?
      // immutable=1: read without taking locks while Chrome has the file open.
      if sqlite3_open_v2("file:\(escaped)?immutable=1&mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        == SQLITE_OK, let db
      {
        dbs.append(db)
      } else {
        sqlite3_close(db)
      }
    }
  }

  private func blob(_ sql: String, _ args: [String]) -> Data? {
    for (n, db) in dbs.enumerated() {
      let key = "\(n):\(sql)"
      if prepared[key] == nil {
        var fresh: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &fresh, nil) == SQLITE_OK, let fresh else { continue }
        prepared[key] = fresh
      }
      guard let statement = prepared[key] else { continue }
      sqlite3_reset(statement)
      for (i, arg) in args.enumerated() {
        sqlite3_bind_text(statement, Int32(i + 1), arg, -1, transient)
      }
      if sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) {
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
      }
    }
    return nil
  }

  private func lookup(_ key: String, _ find: () -> Data?) -> NSImage? {
    if let hit = cache[key] { return hit }
    let image = find().flatMap { NSImage(data: $0) }
    image?.size = NSSize(width: 18, height: 18)
    cache[key] = image
    return image
  }

  /// The page's own icon, else the newest icon of any page on the same origin
  /// (single-page apps change URL without Chrome recording an icon for each).
  func icon(for url: String) -> NSImage? {
    let sized = "ORDER BY (b.width > 64), b.width DESC LIMIT 1"
    if let exact = lookup(url, { blob(pick + "m.page_url = ?1 " + sized, [url]) }) { return exact }
    guard let parts = URLComponents(string: url), let scheme = parts.scheme, let host = parts.host,
      scheme == "http" || scheme == "https"
    else { return nil }
    let origin = "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    return lookup(origin) {
      // '/' (0x2F) .. '0' (0x30) is an index range scan over every URL under the origin.
      blob(
        pick + "m.page_url >= ?1 AND m.page_url < ?2 ORDER BY b.last_updated DESC, b.width DESC LIMIT 1",
        [origin + "/", origin + "0"])
    }
  }
}

// MARK: - Rows

enum Kind { case tab, group, link }

struct Row {
  let ref1: String
  let ref2: String
  let kind: Kind
  let title: String
  let url: String
  let shortURL: String
  let detail: String  // shown on the right instead of the URL when not empty
  let keys: [String]  // section key per tab view: [category, workspace]
  let labels: [String]
  let group: String  // group id (groups and links)
  let isOpen: Bool  // a link whose page is open in Chrome
  let lastUsed: Double  // a tab: when it was last used (epoch seconds), 0 when unknown
  let haystack: String
  var icon: NSImage?

  /// Identifies the row across reloads (to keep the selection).
  var identity: String {
    switch kind {
    case .tab: return "t|\(ref1)|\(ref2)"
    case .group: return "g|\(group)"
    case .link: return "l|\(group)|\(url)"
    }
  }
}

extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

func folded(_ s: String) -> String {
  s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}

func parseRows(_ input: String) -> [Row] {
  var parsed: [Row] = []
  for line in input.split(separator: "\n") {
    let f = line.split(separator: "\t", maxSplits: 12, omittingEmptySubsequences: false).map(String.init)
    guard f.count == 13 else { continue }
    var short = f[4]
    if let scheme = short.range(of: "://") { short = String(short[scheme.upperBound...]) }
    if short.hasSuffix("/") { short.removeLast() }
    let kind: Kind = f[2] == "group" ? .group : f[2] == "link" ? .link : .tab
    parsed.append(
      Row(
        ref1: f[0], ref2: f[1], kind: kind, title: f[3].isEmpty ? short : f[3], url: f[4], shortURL: short,
        detail: f[5], keys: [f[7], f[9]], labels: [f[8], f[10]], group: f[11], isOpen: f[12] == "open",
        lastUsed: kind == .tab ? Double(f[12]) ?? 0 : 0,
        haystack: folded(f[3] + " " + short + " " + f[6]), icon: nil))  // no "https://", "chrome://"
  }
  return parsed
}

/// Main thread only.
var rows: [Row] = []
var iconCache: [String: NSImage] = [:]  // url -> favicon
let faviconQueue = DispatchQueue(label: "favicons")
var faviconStore: FaviconStore?  // faviconQueue only

/// Looks up the favicons `rows` lack (in the background), then calls `done`.
func loadIcons(_ done: @escaping () -> Void) {
  let wanted = Array(Set(rows.filter { $0.kind != .group && iconCache[$0.url] == nil }.map(\.url)))
  faviconQueue.async {
    if faviconStore == nil {
      faviconStore = FaviconStore()
      trace("favicon databases opened")
    }
    var found: [String: NSImage] = [:]
    for url in wanted { if let icon = faviconStore?.icon(for: url) { found[url] = icon } }
    DispatchQueue.main.async {
      iconCache.merge(found) { a, _ in a }
      for n in rows.indices where rows[n].icon == nil { rows[n].icon = iconCache[rows[n].url] }
      done()
    }
  }
}

/// Runs the action script with `args`; returns its stdout. Call off the main thread.
func runScript(_ args: [String]) -> String {
  guard let script = options.action else { return "" }
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/bin/bash")
  process.arguments = [script] + args
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = FileHandle.nullDevice
  guard (try? process.run()) != nil else { return "" }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  return String(data: data, encoding: .utf8) ?? ""
}

/// Live actions one at a time, in order.
let actionQueue = DispatchQueue(label: "actions")

let stopWords: Set<String> = [
  "google", "docs", "sheets", "slides", "drive", "mail", "inbox", "area9", "studio", "office", "group",
  "calendar", "with", "from", "this", "that", "your", "page", "home",
]

func words(_ s: String) -> Set<String> {
  Set(
    folded(s).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
      .filter { $0.count >= 4 && !stopWords.contains($0) })
}

func host(_ url: String) -> String {
  var h = URLComponents(string: url)?.host ?? ""
  if h.hasPrefix("www.") { h.removeFirst(4) }
  return h
}

// MARK: - Apps

struct App {
  let name: String
  let path: String
  let folded: String
  let initials: String  // "visual studio code" -> "vsc"
}

/// Installed apps, by display name (first one found wins on duplicates). Looks
/// one folder deep too ("/Applications/Microsoft Office/…", "~/Applications/Chrome
/// Apps/…"). Finder lives among system helpers, so it is added by name.
func scanApps() -> [App] {
  let home = NSHomeDirectory()
  let dirs = [
    "/Applications", "/System/Applications", home + "/Applications", "/System/Library/CoreServices/Applications",
  ]
  let extras = ["/System/Library/CoreServices/Finder.app"]
  let fm = FileManager.default
  var paths: [String] = []
  for dir in dirs {
    for entry in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() where !entry.hasPrefix(".") {
      let path = dir + "/" + entry
      if entry.hasSuffix(".app") {
        paths.append(path)
      } else {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
        for inner in ((try? fm.contentsOfDirectory(atPath: path)) ?? []).sorted() where inner.hasSuffix(".app") {
          paths.append(path + "/" + inner)
        }
      }
    }
  }
  paths += extras.filter { fm.fileExists(atPath: $0) }
  var seen = Set<String>()
  var out: [App] = []
  for path in paths {
    var name = fm.displayName(atPath: path)
    if name.hasSuffix(".app") { name.removeLast(4) }
    guard seen.insert(name.lowercased()).inserted else { continue }
    let f = folded(name)
    let initials = String(f.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).compactMap(\.first))
    out.append(App(name: name, path: path, folded: f, initials: initials))
  }
  return out
}

var apps: [App] = []  // main thread
var appIcons: [String: NSImage] = [:]

/// The app's icon, drawn once into a plain bitmap (the system hands out
/// lazily drawn icons, which can come out blank when drawn off-screen).
func appIcon(_ path: String) -> NSImage {
  if let icon = appIcons[path] { return icon }
  let source = NSWorkspace.shared.icon(forFile: path)
  let side = 64
  let icon = NSImage(size: NSSize(width: 20, height: 20))
  if let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
  {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    source.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    rep.size = NSSize(width: 20, height: 20)
    icon.addRepresentation(rep)
  } else {
    source.size = NSSize(width: 20, height: 20)
    return source
  }
  appIcons[path] = icon
  return icon
}

func runningApps() -> Set<String> {
  Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
}

/// How well `app` fits the query (lower is better), nil when it does not.
func appScore(_ app: App, query: String, tokens: [String]) -> Int? {
  if app.folded.hasPrefix(query) { return 0 }
  let words = app.folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
  if words.contains(where: { $0.hasPrefix(query) }) { return 1 }
  let squeezed = query.replacingOccurrences(of: " ", with: "")
  if squeezed.count >= 2, app.initials.hasPrefix(squeezed) { return 2 }
  if tokens.allSatisfy({ app.folded.contains($0) }) { return 3 }
  return nil
}

// MARK: - Views

final class KeyPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

final class RowView: NSTableRowView {
  /// The mouse is over the row: a faint highlight, and its action buttons replace its detail.
  var hovered = false {
    didSet {
      guard hovered != oldValue else { return }
      needsDisplay = true
      guard let cell = subviews.first else { return }
      for view in cell.subviews {
        if view.identifier?.rawValue == "actions" { view.isHidden = !hovered }
        if view.identifier?.rawValue == "detail" { view.alphaValue = hovered ? 0 : 1 }
      }
    }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }
  override func drawBackground(in dirtyRect: NSRect) {
    guard hovered, !isSelected else { return }
    options.fg.withAlphaComponent(0.06).setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 8.5, dy: 1.5), xRadius: 8, yRadius: 8).fill()
  }
  override func drawSelection(in dirtyRect: NSRect) {
    // Accent-tinted: a theme's own highlight colour is too close to its background.
    guard options.glass else {
      // The theme's highlight, warmed with the accent (some themes' highlight is close
      // to their background), and a thin accent edge.
      let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 8.5, dy: 1.5), xRadius: 8, yRadius: 8)
      options.sel.setFill()
      pill.fill()
      options.accent.withAlphaComponent(0.16).setFill()
      pill.fill()
      options.accent.withAlphaComponent(0.45).setStroke()
      pill.lineWidth = 1
      pill.stroke()
      return
    }
    // Glass: a gradient pill, accent into iris, with a bright rim.
    let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 8.5, dy: 1.5), xRadius: 10, yRadius: 10)
    NSGradient(colors: [options.accent.withAlphaComponent(0.34), hue(0).withAlphaComponent(0.14)])?.draw(in: pill, angle: 0)
    options.accent.withAlphaComponent(0.42).setStroke()
    pill.lineWidth = 1
    pill.stroke()
  }
  override var isEmphasized: Bool {
    get { true }
    set {}
  }
  override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

// MARK: - Files (⌘4)

struct FileEntry {
  let url: URL
  let name: String
  let isDir: Bool  // a folder, or a link to one; packages such as .app count as files
  let size: Int64
  let modified: Date?
  let hidden: Bool
  let note: String  // a search hit: the folder it is in (empty in the folder list)
}

let fileKeys: [URLResourceKey] = [
  .isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey, .isSymbolicLinkKey,
]

func tildePath(_ path: String) -> String {
  let home = NSHomeDirectory()
  if path == home { return "~" }
  if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
  return path
}

func fileEntry(_ url: URL, note: String = "") -> FileEntry? {
  guard let v = try? url.resourceValues(forKeys: Set(fileKeys)) else { return nil }
  var isDir = (v.isDirectory ?? false) && !(v.isPackage ?? false)
  if v.isSymbolicLink == true, let t = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
    isDir = (t.isDirectory ?? false) && !(t.isPackage ?? false)
  }
  return FileEntry(
    url: url, name: url.lastPathComponent, isDir: isDir, size: Int64(v.fileSize ?? 0),
    modified: v.contentModificationDate, hidden: v.isHidden ?? url.lastPathComponent.hasPrefix("."), note: note)
}

/// yazi's default order: folders first, then natural order ("file2" before "file10").
func fileOrder(_ a: FileEntry, _ b: FileEntry) -> Bool {
  a.isDir != b.isDir ? a.isDir : a.name.localizedStandardCompare(b.name) == .orderedAscending
}

/// A folder's entries, or nil when it can't be read.
func listFolder(_ dir: URL) -> [FileEntry]? {
  guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: fileKeys)
  else { return nil }
  return urls.compactMap { fileEntry($0) }.sorted(by: fileOrder)
}

/// A free name next to `url`, yazi-style: "notes_1.md", "notes_2.md", …
func freeURL(_ url: URL) -> URL {
  let fm = FileManager.default
  guard fm.fileExists(atPath: url.path) else { return url }
  let dir = url.deletingLastPathComponent()
  let ext = url.pathExtension
  let base = url.deletingPathExtension().lastPathComponent
  var n = 1
  while true {
    let candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base)_\(n)" : "\(base)_\(n).\(ext)")
    if !fm.fileExists(atPath: candidate.path) { return candidate }
    n += 1
  }
}

/// Runs a command-line tool (found on PATH) and returns its output lines, at most
/// `limit`. Stopped after `timeout` seconds, keeping what it printed. Off the main thread.
func runTool(_ args: [String], timeout: Double = 2, limit: Int = 400) -> [String] {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = args
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = FileHandle.nullDevice
  guard (try? process.run()) != nil else { return [] }
  DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
  var lines: [String] = []
  var buffer = Data()
  let handle = pipe.fileHandleForReading
  while lines.count < limit {
    let chunk = handle.availableData
    if chunk.isEmpty { break }
    buffer.append(chunk)
    while let nl = buffer.firstIndex(of: 10) {
      lines.append(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
      buffer.removeSubrange(buffer.startIndex...nl)
    }
  }
  if process.isRunning { process.terminate() }
  return Array(lines.prefix(limit))
}

let dayFormat: DateFormatter = {
  let f = DateFormatter()
  f.setLocalizedDateFormatFromTemplate("d MMM")
  return f
}()
let yearFormat: DateFormatter = {
  let f = DateFormatter()
  f.setLocalizedDateFormatFromTemplate("d MMM yyyy")
  return f
}()
let timeFormat: DateFormatter = {
  let f = DateFormatter()
  f.setLocalizedDateFormatFromTemplate("HH:mm")
  return f
}()

/// "14:05" today, "3 Dec" this year, else "3 Dec 2024".
func shortDate(_ date: Date?) -> String {
  guard let date else { return "" }
  let calendar = Calendar.current
  if calendar.isDateInToday(date) { return timeFormat.string(from: date) }
  if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) { return dayFormat.string(from: date) }
  return yearFormat.string(from: date)
}

enum Item {
  case header(String)
  case message(String)
  case gap
  case row(Int, indent: Bool)  // index into `rows`
  case newGroup(String)
  case app(Int)  // index into `apps`
  case recent(Int, slot: Int)  // a tab in "Recent", reached with ⌘Q / ⌘W / ⌘E / ⌘R
  case file(Int)  // index into `fileRows` (⌘4)
  case crumb(String, path: String)  // a header with a folder path, e.g. "In", "~/Projects"
  case theme(Int)  // index into `themes` (⌘6)
}

let recentKeys = ["Q", "W", "E", "R"]

let viewNames = ["Categories", "Workspaces", "Saved groups", "Files", "Claude usage", "Themes"]
let filesView = 3
let usageView = 4
/// The rail's icons (SF Symbols), one per view.
let viewSymbols = ["square.grid.2x2", "rectangle.3.group", "bookmark", "folder", "sparkles", "paintpalette"]
/// Nerd Font icons (JetBrains Mono Nerd Font) for the meta on the right of a row.
let tabGlyph = "\u{F04E9}"
let workspaceGlyph = "\u{F0379}"

/// A button a row shows on hover: what it does, its icon, its tooltip.
struct RowAction {
  let id: String
  let symbol: String
  let tip: String
}
let themesView = 5

/// The island themes (⌘6), read once.
let themes: [Theme] = options.themesDir.map(listThemes) ?? []
var currentThemeName: String { options.themeName.split(separator: ":").first.map(String.init) ?? "" }

/// What the search field is for right now.
enum Mode {
  case browse
  case naming([Int])  // ⌘S: these tabs (indexes into `rows`) become a group
  case choosing(Int)  // ⌘G: pick the group for this tab or link
  case renaming(Int)  // ⌘N: a new name for this group or link
  case pasting  // p on an open tab: pick the group for what was cut / copied
  case renamingFile(URL)  // r / ⌘N in Files
  case creatingFile  // a in Files: a new file, or a folder when the name ends in /
}

/// A tab or link cut (x) or copied (y) in navigation mode, waiting for p.
struct Clip {
  let cut: Bool
  let kind: Kind
  let title: String
  let url: String
  let refA: String  // a tab: its window id; a link: its group file
  let refB: String  // a tab: its tab id; a link: its line
  let identity: String
}

final class Controller: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
  NSWindowDelegate
{
  let window: KeyPanel
  let field = NSTextField()
  let count = NSTextField(labelWithString: "")
  /// The field's placeholder, as a label on the field's baseline: AppKit draws its own
  /// placeholder in JetBrains Mono about 5 pt higher than the text you type.
  let placeholder = NSTextField(labelWithString: "")
  let table = NSTableView()
  let scroll = NSScrollView()
  let viewButtons: [NSButton]
  let hints = NSStackView()  // the footer's keys, as key caps with an icon (their meaning on hover)
  let modePill = NSTextField(labelWithString: "")
  let modeBox = NSView()  // the pill behind modePill
  let viewLabel = NSTextField(labelWithString: "")
  let viewIcon = NSImageView()
  let emptyState = NSStackView()
  // Files: a preview of the selection on the right, like yazi's third column.
  let previewPane = NSView()
  let previewTitle = NSTextField(labelWithString: "")
  let previewMeta = NSTextField(labelWithString: "")
  let previewImage = NSImageView()
  let previewText = NSTextView()
  var previewGeneration = 0
  var listFull: NSLayoutConstraint!  // the list reaches the right edge (tab views)
  var listBeside: NSLayoutConstraint!  // the list stops at the preview (Files)
  var items: [Item] = []
  var tokens: [String] = []
  var view = options.view
  var mode = Mode.browse
  var browseQuery = ""  // the search to return to when a mode ends
  var countText = ""
  var toastUntil = Date.distantPast
  var running = runningApps()
  /// Navigation mode (after esc): plain keys are commands (j k h l x …) instead of search text.
  var normal = false
  /// Saved groups shown with their tabs (⌘3, empty search). All start collapsed.
  var expanded = Set(
    (ProcessInfo.processInfo.environment["ISLAND_PICKER_EXPAND"] ?? "").split(separator: ",").map(String.init))
  var leaving = false  // an app is being opened: losing focus is expected
  /// x / y collect tabs and links here; p pastes them into a group.
  var clip: [Clip] = []
  var pendingD = false  // d was pressed once: a second d deletes
  var resumeNormal = false  // a mode (add, rename, paste) started in navigation mode returns to it

  // Files (⌘4)
  var cwd: URL = {
    var isDir: ObjCBool = false
    if let dir = options.filesDir, FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue {
      return URL(fileURLWithPath: dir)
    }
    return URL(fileURLWithPath: NSHomeDirectory())
  }()
  var folder: [FileEntry] = []  // cwd's entries
  var folderLoaded = false
  var folderError = false
  var fileRows: [FileEntry] = []  // what the .file items point at
  var showHidden = false
  var cursor: [String: String] = [:]  // folder path -> the name last selected in it
  var found: [FileEntry] = []  // deeper search hits for `foundQuery` (fd, Spotlight)
  var foundQuery = ""
  var searchGeneration = 0
  var jumps: [String] = []  // zoxide's folders, most used first
  var jumpsLoaded = false
  var fileClip: [(url: URL, cut: Bool)] = []  // x / y in Files
  // Claude usage (⌘5)
  let usagePane = NSView()
  var usageEvents: [UsageEvent]?
  var usageLoading = false
  var usageProjectsShown: [String] = []  // the project folders listed, in order (↵ opens the first)
  var lastTrash: (from: URL, to: URL)?  // u puts it back

  var browsing: Bool {
    if case .browse = mode { return true }
    return false
  }

  override init() {
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let visible = screen.visibleFrame
    // Most of the screen (62% × 72%), at least the old 880 × 600, at most 1600 × 1050.
    let size = NSSize(
      width: min(max(visible.width * 0.62, 880), 1600, visible.width - 80),
      height: min(max(visible.height * 0.72, 600), 1050, visible.height - 80))
    let origin = NSPoint(
      x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.02)
    window = KeyPanel(
      contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .fullSizeContentView],
      backing: .buffered, defer: false)
    viewButtons = viewNames.indices.map { _ in NSButton() }
    super.init()

    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.level = .floating
    window.hidesOnDeactivate = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.delegate = self

    // Background. Glass: frosted (what is behind the panel, blurred), tinted with the
    // theme colour, lit by soft glows in the theme's colours. Solid: the theme colour.
    let root: NSView
    if let bg = options.bg {
      // Dark themes need the dark appearance for the caret, scrollers and the glass.
      let luminance = 0.2126 * bg.redComponent + 0.7152 * bg.greenComponent + 0.0722 * bg.blueComponent
      window.appearance = NSAppearance(named: luminance < 0.5 ? .darkAqua : .aqua)
    }
    if options.glass || options.bg == nil {
      let effect = NSVisualEffectView()
      effect.material = options.bg == nil ? .popover : .hudWindow
      effect.blendingMode = .behindWindow
      effect.state = .active
      effect.wantsLayer = true
      root = effect
    } else {
      root = NSView()
      root.wantsLayer = true
      root.layer?.backgroundColor = options.bg!.cgColor
      // Omarchy's active-window look: the accent as a 2 pt border.
      root.layer?.borderWidth = 2
      root.layer?.borderColor = options.accent.cgColor
    }
    root.layer?.cornerRadius = options.glass ? 18 : 12
    root.layer?.masksToBounds = true
    window.contentView = root
    if options.glass { addBackdrop(to: root, size: size) }

    let glass = NSImageView()
    glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
    glass.contentTintColor = options.dim
    glass.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)

    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = mono(18)
    placeholder.font = mono(18)
    placeholder.textColor = options.dim
    placeholder.lineBreakMode = .byTruncatingTail
    placeholder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.textColor = options.fg
    field.cell?.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.delegate = self
    field.stringValue = options.query
    setPlaceholder(prompt)

    count.font = mono(12)
    count.textColor = options.dim
    count.setContentHuggingPriority(.required, for: .horizontal)
    count.setContentCompressionResistancePriority(.required, for: .horizontal)

    let rule = FadeLine()
    let footRule = FadeLine()
    // Glass: the search field sits in a pill of its own.
    let searchPill = NSView()
    searchPill.wantsLayer = true
    if options.glass {
      searchPill.layer?.cornerRadius = 12
      searchPill.layer?.backgroundColor = options.fg.withAlphaComponent(0.045).cgColor
      searchPill.layer?.borderWidth = 1
      searchPill.layer?.borderColor = options.fg.withAlphaComponent(0.09).cgColor
      glass.contentTintColor = options.accent
    }

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.headerView = nil
    table.style = .fullWidth
    table.backgroundColor = .clear
    table.intercellSpacing = .zero
    table.focusRingType = .none
    table.refusesFirstResponder = true
    table.allowsEmptySelection = true
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.action = #selector(clicked)
    table.doubleAction = #selector(doubleClicked)

    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = table
    scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 6, right: 0)
    scroll.automaticallyAdjustsContentInsets = false

    // The rail on the left: one icon per view (⌘1-6, or click), Themes at the bottom.
    let rail = NSStackView()
    rail.orientation = .vertical
    rail.alignment = .centerX
    rail.spacing = 6
    rail.edgeInsets = NSEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
    for (n, button) in viewButtons.enumerated() {
      button.isBordered = false
      button.wantsLayer = true
      button.layer?.cornerRadius = 10
      button.tag = n
      button.target = self
      button.action = #selector(viewClicked(_:))
      button.image = NSImage(systemSymbolName: viewSymbols[n], accessibilityDescription: viewNames[n])
      button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
      button.imagePosition = .imageOnly
      button.toolTip = "\(viewNames[n])   ⌘\(n + 1)"
      button.setAccessibilityLabel(viewNames[n])
      button.widthAnchor.constraint(equalToConstant: 40).isActive = true
      button.heightAnchor.constraint(equalToConstant: 40).isActive = true
      button.isHidden = n == themesView && themes.isEmpty
      rail.addView(button, in: n == themesView ? .bottom : .top)
    }
    // Solid: the rail and the footer sit on the theme's panel colour, like a status line.
    let panel = options.alt ?? options.sel.withAlphaComponent(0.4)
    let railBg = NSView()
    railBg.wantsLayer = true
    railBg.layer?.backgroundColor = options.glass ? options.fg.withAlphaComponent(0.03).cgColor : panel.cgColor
    let railRule = FadeLine(vertical: true)
    let footBg = NSView()
    footBg.wantsLayer = true
    footBg.layer?.backgroundColor = panel.cgColor
    footBg.isHidden = options.glass || options.bg == nil
    // Footer, left: the mode (like vim's status line) and the view; right: the keys.
    modePill.font = mono(11, .bold)
    modePill.alignment = .center
    modeBox.wantsLayer = true
    modeBox.layer?.cornerRadius = 5
    viewLabel.font = mono(12)
    viewLabel.textColor = options.dim
    viewLabel.lineBreakMode = .byTruncatingHead
    viewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    viewIcon.contentTintColor = options.dim
    viewIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
    hints.orientation = .horizontal
    hints.spacing = 14
    hints.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    buildEmptyState()
    buildPreview()
    for view in [searchPill, glass, field, count, rule, railBg, railRule, rail, scroll, footBg, footRule, placeholder, modeBox, modePill, viewIcon, viewLabel, hints, emptyState, previewPane, usagePane] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    NSLayoutConstraint.activate([
      searchPill.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
      searchPill.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
      searchPill.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
      searchPill.bottomAnchor.constraint(equalTo: rule.topAnchor, constant: -8),
      // One grid: the magnifier over the rail's icons, the text over the rows' icons and headers.
      glass.centerXAnchor.constraint(equalTo: railBg.centerXAnchor),
      glass.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 28),
      glass.widthAnchor.constraint(equalToConstant: 20),
      field.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 26),
      field.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
      placeholder.leadingAnchor.constraint(equalTo: field.leadingAnchor),
      placeholder.trailingAnchor.constraint(lessThanOrEqualTo: field.trailingAnchor),
      placeholder.firstBaselineAnchor.constraint(equalTo: field.firstBaselineAnchor),
      field.trailingAnchor.constraint(equalTo: count.leadingAnchor, constant: -12),
      count.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
      count.firstBaselineAnchor.constraint(equalTo: glass.centerYAnchor, constant: (count.font?.capHeight ?? 9) / 2),
      rule.topAnchor.constraint(equalTo: root.topAnchor, constant: 56),
      rule.heightAnchor.constraint(equalToConstant: 1),
      rule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      rule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      railBg.topAnchor.constraint(equalTo: rule.bottomAnchor),
      railBg.bottomAnchor.constraint(equalTo: footRule.topAnchor),
      railBg.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      railBg.widthAnchor.constraint(equalToConstant: 60),
      railRule.topAnchor.constraint(equalTo: railBg.topAnchor),
      railRule.bottomAnchor.constraint(equalTo: railBg.bottomAnchor),
      railRule.trailingAnchor.constraint(equalTo: railBg.trailingAnchor),
      railRule.widthAnchor.constraint(equalToConstant: 1),
      rail.topAnchor.constraint(equalTo: railBg.topAnchor),
      rail.bottomAnchor.constraint(equalTo: railBg.bottomAnchor),
      rail.centerXAnchor.constraint(equalTo: railBg.centerXAnchor),
      scroll.topAnchor.constraint(equalTo: rule.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: railBg.trailingAnchor, constant: 4),
      usagePane.topAnchor.constraint(equalTo: rule.bottomAnchor),
      usagePane.bottomAnchor.constraint(equalTo: footRule.topAnchor),
      usagePane.leadingAnchor.constraint(equalTo: railBg.trailingAnchor),
      usagePane.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      previewPane.topAnchor.constraint(equalTo: rule.bottomAnchor),
      previewPane.bottomAnchor.constraint(equalTo: footRule.topAnchor),
      previewPane.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      previewPane.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.4),
      scroll.bottomAnchor.constraint(equalTo: footRule.topAnchor),
      footRule.heightAnchor.constraint(equalToConstant: 1),
      footRule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      footRule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      footRule.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -40),
      footBg.topAnchor.constraint(equalTo: footRule.bottomAnchor),
      footBg.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      footBg.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      footBg.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      modeBox.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
      modeBox.centerYAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
      modeBox.widthAnchor.constraint(equalToConstant: 72),
      modeBox.heightAnchor.constraint(equalToConstant: 22),
      modePill.centerXAnchor.constraint(equalTo: modeBox.centerXAnchor),
      modePill.centerYAnchor.constraint(equalTo: modeBox.centerYAnchor),
      viewIcon.leadingAnchor.constraint(equalTo: modeBox.trailingAnchor, constant: 12),
      viewIcon.centerYAnchor.constraint(equalTo: modePill.centerYAnchor),
      viewLabel.leadingAnchor.constraint(equalTo: viewIcon.trailingAnchor, constant: 7),
      viewLabel.centerYAnchor.constraint(equalTo: modePill.centerYAnchor),
      hints.leadingAnchor.constraint(greaterThanOrEqualTo: viewLabel.trailingAnchor, constant: 20),
      hints.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      hints.centerYAnchor.constraint(equalTo: modePill.centerYAnchor),
      // On the whole panel, not the list: Files narrows the list, and this (hidden)
      // message would then widen the window.
      emptyState.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      emptyState.centerYAnchor.constraint(equalTo: scroll.centerYAnchor, constant: -10),
      emptyState.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -80),
    ])
    listFull = scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor)
    listBeside = scroll.trailingAnchor.constraint(equalTo: previewPane.leadingAnchor)
    styleViewButtons()
    layoutForView()
    filter()
  }

  /// Section titles: the theme's iris.
  var headerColor: NSColor { hue(0).withAlphaComponent(options.glass ? 0.9 : 1) }

  /// Under the glass: the theme colour as a tint, glows in the theme's colours
  /// (iris top right, accent bottom left, foam behind the search), a sheen along
  /// the top and a bright rim.
  func addBackdrop(to root: NSView, size: NSSize) {
    let backdrop = NSView(frame: NSRect(origin: .zero, size: size))
    backdrop.autoresizingMask = [.width, .height]
    backdrop.wantsLayer = true
    root.addSubview(backdrop)
    guard let base = backdrop.layer else { return }
    let w = size.width
    let h = size.height
    if let bg = options.bg {
      let tint = CALayer()
      tint.frame = base.bounds
      tint.backgroundColor = bg.withAlphaComponent(options.tint).cgColor
      base.addSublayer(tint)
    }
    func glow(_ color: NSColor, _ alpha: CGFloat, _ rect: CGRect) {
      let layer = CAGradientLayer()
      layer.type = .radial
      layer.colors = [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor]
      layer.startPoint = CGPoint(x: 0.5, y: 0.5)
      layer.endPoint = CGPoint(x: 1, y: 1)
      layer.frame = rect
      base.addSublayer(layer)
    }
    // Layer y runs up from the bottom.
    glow(hue(0), 0.20, CGRect(x: w * 0.40, y: h * 0.20, width: w * 0.95, height: h * 1.25))
    glow(options.accent, 0.16, CGRect(x: -w * 0.40, y: -h * 0.55, width: w * 0.95, height: h * 1.1))
    glow(hue(1), 0.07, CGRect(x: -w * 0.25, y: h * 0.55, width: w * 0.70, height: h * 0.75))
    glow(hue(3), 0.05, CGRect(x: w * 0.55, y: -h * 0.45, width: w * 0.70, height: h * 0.80))
    let sheen = CAGradientLayer()
    sheen.colors = [NSColor.white.withAlphaComponent(0.03).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
    sheen.startPoint = CGPoint(x: 0.5, y: 1)
    sheen.endPoint = CGPoint(x: 0.5, y: 0)
    sheen.frame = CGRect(x: 0, y: h - 140, width: w, height: 140)
    base.addSublayer(sheen)
    let rim = CALayer()
    rim.frame = base.bounds
    rim.cornerRadius = 18
    rim.borderWidth = 1
    rim.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
    base.addSublayer(rim)
  }

  /// Development: a screenshot of the window as it is on screen (glass included).
  func capture(to path: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-o", "-l\(window.windowNumber)", path]
    try? process.run()
    process.waitUntilExit()
    exit(0)
  }

  /// Files shows the preview beside the list; the other views use the full width.
  func layoutForView() {
    let files = view == filesView
    usagePane.isHidden = view != usageView
    scroll.isHidden = view == usageView
    previewPane.isHidden = !files
    listFull.isActive = !files
    listBeside.isActive = files
  }

  /// The search field's placeholder while browsing.
  var prompt: String {
    view == filesView ? "Find a file or folder — here, below, or one you often visit"
      : view == themesView ? "Search themes"
      : view == usageView ? "Filter projects and models — ↵ opens the first project in Files" : options.prompt
  }

  func setPlaceholder(_ text: String) {
    placeholder.stringValue = text
    placeholder.isHidden = !field.stringValue.isEmpty
  }

  // MARK: Empty state (Saved groups view, no groups yet)

  /// A key drawn as a small keycap.
  func keycap(_ key: String) -> NSView {
    let label = NSTextField(labelWithString: key)
    label.font = mono(12, .semibold)
    label.textColor = options.fg
    let cap = NSView()
    cap.wantsLayer = true
    cap.layer?.cornerRadius = 5
    cap.layer?.borderWidth = 1
    cap.layer?.borderColor = options.dim.withAlphaComponent(0.35).cgColor
    cap.layer?.backgroundColor = options.dim.withAlphaComponent(0.10).cgColor
    label.translatesAutoresizingMaskIntoConstraints = false
    cap.addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 7),
      label.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -7),
      label.topAnchor.constraint(equalTo: cap.topAnchor, constant: 2),
      label.bottomAnchor.constraint(equalTo: cap.bottomAnchor, constant: -2),
    ])
    return cap
  }

  func text(_ string: String, size: CGFloat = 13, color: NSColor? = nil, weight: NSFont.Weight = .regular)
    -> NSTextField
  {
    let label = NSTextField(wrappingLabelWithString: string)
    label.font = mono(size, weight)
    label.textColor = color ?? options.dim
    label.isSelectable = false
    return label
  }

  /// One numbered step: words and keys, e.g. ["Press", "⌘1", "to see your tabs"] (keys start with ⌘ or ↵).
  func step(_ number: Int, _ parts: [String]) -> NSView {
    let badge = NSTextField(labelWithString: "\(number)")
    badge.font = mono(11, .bold)
    badge.textColor = options.accent
    badge.alignment = .center
    let circle = NSView()
    circle.wantsLayer = true
    circle.layer?.cornerRadius = 10
    circle.layer?.backgroundColor = options.accent.withAlphaComponent(0.16).cgColor
    badge.translatesAutoresizingMaskIntoConstraints = false
    circle.addSubview(badge)
    NSLayoutConstraint.activate([
      circle.widthAnchor.constraint(equalToConstant: 20), circle.heightAnchor.constraint(equalToConstant: 20),
      badge.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
      badge.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
    ])
    let row = NSStackView()
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 5
    row.addArrangedSubview(circle)
    row.setCustomSpacing(12, after: circle)
    for part in parts {
      if part.hasPrefix("⌘") || part.hasPrefix("↵") {
        row.addArrangedSubview(keycap(part))
      } else {
        let label = NSTextField(labelWithString: part)
        label.font = mono(13)
        label.textColor = options.fg
        row.addArrangedSubview(label)
      }
    }
    return row
  }

  func buildEmptyState() {
    emptyState.orientation = .vertical
    emptyState.alignment = .leading
    emptyState.spacing = 10
    emptyState.isHidden = true

    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: "rectangle.stack.badge.plus", accessibilityDescription: nil)
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 30, weight: .regular)
    icon.contentTintColor = options.accent

    let title = text("No saved tab groups yet", size: 18, color: options.fg, weight: .semibold)
    let body = text(
      "A saved group is a named set of tabs you can put away and bring back in one go — "
        + "everything for one client, project, meeting or audit. You can keep adding tabs to it "
        + "as you come across them.")
    body.preferredMaxLayoutWidth = 540

    let how = text("TWO WAYS TO START", size: 11, weight: .semibold)
    let steps = [
      step(1, ["Add one tab: in", "⌘1", "select it and press", "⌘G", "— then pick a group or name a new one"]),
      step(2, ["Save a whole section: select any tab in it and press", "⌘S"]),
      step(3, ["Narrow it down first by typing, e.g. “geberit” — only the matching tabs are saved"]),
    ]
    let after = text(
      "Groups then appear here with their tabs. ↵ on a group reopens all of its tabs; "
        + "⌘N renames, ⌘⌫ removes, ⌘G moves a tab to another group.")
    after.preferredMaxLayoutWidth = 540

    for view in [icon, title, body] as [NSView] { emptyState.addArrangedSubview(view) }
    emptyState.setCustomSpacing(16, after: body)
    emptyState.addArrangedSubview(how)
    for view in steps { emptyState.addArrangedSubview(view) }
    emptyState.setCustomSpacing(16, after: steps.last!)
    emptyState.addArrangedSubview(after)
  }

  // MARK: Views

  func styleViewButtons() {
    for (n, button) in viewButtons.enumerated() {
      let active = n == view
      button.contentTintColor = active ? options.accent : options.dim
      button.layer?.backgroundColor = active ? options.accent.withAlphaComponent(options.glass ? 0.22 : 0.16).cgColor : nil
      button.layer?.borderWidth = active ? 1 : 0
      button.layer?.borderColor = options.accent.withAlphaComponent(0.4).cgColor
      button.alphaValue = browsing || active ? 1 : 0.45
    }
  }

  func setView(_ n: Int) {
    guard n != view, browsing else { return }
    view = n
    if let path = options.viewState { try? "\(n)\n".write(toFile: path, atomically: true, encoding: .utf8) }
    styleViewButtons()
    layoutForView()
    if normal { setNormal(true) } else { setPlaceholder(prompt) }
    filter()
    scrollToTop()
    if n == filesView { reselectCursor() }
  }

  @objc func viewClicked(_ sender: NSButton) {
    setView(sender.tag)
    window.makeFirstResponder(field)
  }

  // MARK: Filtering

  func matches(_ row: Row) -> Bool { tokens.allSatisfy { row.haystack.contains($0) } }

  /// Indexes into `rows` of the groups, in input order, each with its links.
  func groupsWithLinks() -> [(group: Int, links: [Int])] {
    var out: [(group: Int, links: [Int])] = []
    var at: [String: Int] = [:]
    for (i, row) in rows.enumerated() {
      if row.kind == .group {
        at[row.group] = out.count
        out.append((i, []))
      } else if row.kind == .link, let n = at[row.group] {
        out[n].links.append(i)
      }
    }
    return out
  }

  /// Rebuilds the list. `keep`: the table row to stay near (after a row was removed).
  func filter(keep: Int? = nil) {
    placeholder.isHidden = !field.stringValue.isEmpty
    items = []
    emptyState.isHidden = true
    switch mode {
    case .naming(let tabs):
      items.append(
        .message("Type a name for this group above.   ↵ saves it.   ⌘↵ saves it and closes these tabs.   esc goes back."))
      items.append(.header("These \(tabs.count) \(tabs.count == 1 ? "tab" : "tabs") will be saved"))
      items += tabs.map { .row($0, indent: false) }
      let name = field.stringValue.trimmingCharacters(in: .whitespaces)
      let existing = rows.contains { $0.kind == .group && folded($0.title) == folded(name) && !name.isEmpty }
      setCount(existing ? "adds to “\(name)”" : "new group")
      table.reloadData()
      table.deselectAll(nil)

    case .choosing, .pasting:
      var source: Row?
      if case .choosing(let i) = mode { source = rows[i] }
      if let row = source {
        items.append(
          .message(
            row.kind == .link
              ? "Move “\(row.title)” to another group, or type a name for a new one."
              : "Add “\(row.title)” to a group, or type a name for a new one."))
      } else {
        items.append(.message("\(clipSummary.capitalizedFirst): pick a group, or type a name for a new one."))
      }
      let name = field.stringValue.trimmingCharacters(in: .whitespaces)
      tokens = folded(name).split(separator: " ").map(String.init)
      let groups = rows.indices.filter {
        rows[$0].kind == .group && folded(rows[$0].title).contains(folded(name)) || rows[$0].kind == .group && name.isEmpty
      }
      if !name.isEmpty, !rows.contains(where: { $0.kind == .group && folded($0.title) == folded(name) }) {
        items.append(.newGroup(name))
      }
      if !groups.isEmpty {
        items.append(.header("Your groups"))
        items += groups.map { .row($0, indent: false) }
      } else if name.isEmpty {
        items.append(.message("No groups yet — type a name to create the first one."))
      }
      setCount(source == nil ? "paste into…" : source?.kind == .link ? "move to…" : "add to…")
      table.reloadData()
      // Pre-select the likeliest group while nothing is typed.
      let like = source.map { ($0.title, $0.url, $0.group) } ?? clip.first.map { ($0.title, $0.url, "") }
      if name.isEmpty, let like, let guess = bestGroup(title: like.0, url: like.1, not: like.2),
        let r = items.firstIndex(where: { if case .row(let i, _) = $0 { return rows[i].group == guess }; return false })
      {
        select(r)
        table.scrollRowToVisible(r)
      } else {
        move(from: -1, by: 1)
      }

    case .renamingFile(let url):
      items.append(.message("Type a new name for “\(url.lastPathComponent)” above.   ↵ renames it.   esc goes back."))
      setCount("rename")
      table.reloadData()
      table.deselectAll(nil)

    case .creatingFile:
      items.append(.message("Type a name for a new file in \(tildePath(cwd.path)) — end it with / for a folder.   ↵ creates it."))
      setCount("new")
      table.reloadData()
      table.deselectAll(nil)

    case .renaming(let target):
      let row = rows[target]
      items.append(
        .message("Type a new name for this \(row.kind == .group ? "group" : "tab") above.   ↵ renames it.   esc goes back."))
      items.append(.row(target, indent: false))
      setCount("rename")
      table.reloadData()
      table.deselectAll(nil)

    case .browse:
      tokens = folded(field.stringValue).split(separator: " ").map(String.init)
      if view == filesView {
        browseFiles()
      } else if view == themesView {
        browseThemes()
      } else if view == usageView {
        renderUsage()
      } else {
        browseRecent()
        if view == 2 {
          browseGroups()
          browseApps()
        } else {
          browseTabs()  // open tabs, then apps, then the saved groups
        }
      }
      table.reloadData()
      if let keep, !items.isEmpty {
        let r = min(keep, items.count - 1)
        if selectable(r) { select(r) } else { move(from: r, by: 1) }
        if table.selectedRow < 0 { move(from: items.count, by: -1) }
      } else if view == themesView, tokens.isEmpty, let r = activeThemeRow {  // Themes lands on the active one
        select(r)
        table.scrollRowToVisible(r)
      } else {
        move(from: -1, by: 1)
      }
    }
    if view == filesView { updatePreview() }
    updateHints()
  }

  /// The tabs used last (most recent first), for "Recent" and ⌘Q / ⌘W / ⌘E / ⌘R.
  var recentTabs: [Int] {
    Array(
      rows.indices.filter { rows[$0].kind == .tab && rows[$0].lastUsed > 0 }
        .sorted { rows[$0].lastUsed > rows[$1].lastUsed }.prefix(recentKeys.count))
  }

  /// With nothing typed, every view starts with the recently used tabs.
  func browseRecent() {
    let recent = recentTabs
    guard tokens.isEmpty, !recent.isEmpty else { return }
    items.append(.header("Recent"))
    items += recent.enumerated().map { .recent($0.element, slot: $0.offset) }
  }

  /// ⌘Q / ⌘W / ⌘E / ⌘R: straight to a recent tab.
  func openRecent(_ slot: Int) {
    let recent = recentTabs
    guard slot < recent.count else { NSSound.beep(); return }
    finish("open\t\(rows[recent[slot]].ref1)\t\(rows[recent[slot]].ref2)")
  }

  /// While searching, the best-matching apps: after the open tabs (or the groups in ⌘3).
  func browseApps() {
    guard !tokens.isEmpty else { return }
    let query = tokens.joined(separator: " ")
    let hits = apps.indices.compactMap { i in appScore(apps[i], query: query, tokens: tokens).map { (i, $0) } }
      .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : apps[$0.0].name.count < apps[$1.0].name.count }
      .prefix(6)
    guard !hits.isEmpty else { return }
    items.append(.header("Apps"))
    items += hits.map { .app($0.0) }
  }

  func browseTabs() {
    var tabs: [Int] = []
    for (i, row) in rows.enumerated() where row.kind == .tab && matches(row) { tabs.append(i) }
    // Stable sort by this view's section key (ties keep the producer's order).
    let ordered = tabs.enumerated().sorted {
      let a = rows[$0.element].keys[view]
      let b = rows[$1.element].keys[view]
      return a == b ? $0.offset < $1.offset : a < b
    }.map(\.element)
    var start = 0
    while start < ordered.count {
      let key = rows[ordered[start]].keys[view]
      var end = start
      while end < ordered.count, rows[ordered[end]].keys[view] == key { end += 1 }
      let n = end - start
      items.append(.header("\(rows[ordered[start]].labels[view])  ·  \(n) \(n == 1 ? "tab" : "tabs")"))
      items += ordered[start..<end].map { .row($0, indent: false) }
      start = end
    }
    // While searching: the matching apps second, then the saved groups and their tabs.
    browseApps()
    if !tokens.isEmpty {
      var found: [Item] = []
      for (group, links) in groupsWithLinks() {
        let hits = links.filter { matches(rows[$0]) }
        if matches(rows[group]) || !hits.isEmpty {
          found.append(.row(group, indent: false))
          found += hits.map { .row($0, indent: true) }
        }
      }
      if !found.isEmpty {
        items.append(.header("In your saved groups"))
        items += found
      }
    }
    let total = rows.filter { $0.kind == .tab }.count
    if total == 0, tokens.isEmpty {
      items.append(.message("No Chrome tabs open. Type to find an app or a saved group."))
    }
    if !tokens.isEmpty, items.isEmpty {
      items.append(.message("Nothing matches “\(field.stringValue)” — no app, open tab or saved group."))
    }
    setCount(total == 0 ? "" : tabs.count == total ? "\(total) tabs" : "\(tabs.count) of \(total) tabs")
  }

  func browseGroups() {
    let all = groupsWithLinks()
    var shownGroups = 0
    var lastShowedTabs = false
    if !items.isEmpty, !all.isEmpty { items.append(.header("Saved groups")) }  // below Recent or Apps
    for (group, links) in all {
      let show: [Int]
      if tokens.isEmpty {
        // Collapsed into one row each, unless opened with →.
        show = expanded.contains(rows[group].group) ? links : []
      } else {
        // While searching, every group with a hit opens to show it.
        show = matches(rows[group]) ? links : links.filter { matches(rows[$0]) }
        guard matches(rows[group]) || !show.isEmpty else { continue }
      }
      if shownGroups > 0, lastShowedTabs || !show.isEmpty { items.append(.gap) }
      items.append(.row(group, indent: false))
      items += show.map { .row($0, indent: true) }
      lastShowedTabs = !show.isEmpty
      shownGroups += 1
    }
    if all.isEmpty {
      emptyState.isHidden = false
      setCount("")
    } else {
      if shownGroups == 0 { items.append(.message("No saved group or tab matches “\(field.stringValue)”.")) }
      let links = all.reduce(0) { $0 + $1.links.count }
      setCount(
        "\(all.count) \(all.count == 1 ? "group" : "groups")  ·  \(links) \(links == 1 ? "tab" : "tabs")")
    }
  }

  /// The group a tab most likely belongs to: shared words with the group's
  /// name and tab titles, then the same site. Nil when nothing fits.
  func bestGroup(title: String, url: String, not current: String) -> String? {
    let mine = words(title)
    let site = host(url)
    var best: (group: String, score: Int)?
    for (group, links) in groupsWithLinks() where rows[group].group != current {
      var score = 6 * mine.intersection(words(rows[group].title)).count
      for l in links {
        score += 2 * mine.intersection(words(rows[l].title)).count
        if !site.isEmpty, host(rows[l].url) == site, !site.hasSuffix("google.com") { score += 1 }
      }
      if score > (best?.score ?? 0) { best = (rows[group].group, score) }
    }
    return best?.group
  }

  // MARK: Count label and confirmations

  func setCount(_ text: String) {
    countText = text
    if Date() >= toastUntil {
      count.stringValue = text
      count.textColor = options.dim
    }
  }

  /// A short confirmation in place of the count, e.g. "Added to Geberit".
  func toast(_ text: String) {
    guard !text.isEmpty else { return }
    toastUntil = Date().addingTimeInterval(2.5)
    count.stringValue = "✓ " + text
    count.textColor = options.accent
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
      if Date() >= self.toastUntil {
        self.count.stringValue = self.countText
        self.count.textColor = options.dim
      }
    }
  }

  // MARK: Selection

  /// Favicons arrive after the rows are on screen: patch the image views of the
  /// rows that already exist (rows built later pick the icon up themselves).
  func iconsLoaded() {
    table.enumerateAvailableRowViews { rowView, row in
      guard row < self.items.count else { return }
      let i: Int
      switch self.items[row] {
      case .row(let n, _), .recent(let n, _): i = n
      default: return
      }
      guard rows[i].kind != .group, let image = rows[i].icon, let cell = rowView.view(atColumn: 0) as? NSView,
        let icon = cell.subviews.first as? NSImageView
      else { return }
      icon.image = image
      icon.contentTintColor = nil
    }
  }

  func scrollToTop() {
    scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  func selectable(_ r: Int) -> Bool {
    switch (mode, items[r]) {
    case (.browse, .row), (.browse, .app), (.browse, .recent), (.browse, .file), (.browse, .theme): return true
    case (.choosing, .newGroup), (.pasting, .newGroup): return true
    case (.choosing, .row(let i, _)), (.pasting, .row(let i, _)): return rows[i].kind == .group
    default: return false
    }
  }

  func select(_ r: Int) {
    table.selectRowIndexes([r], byExtendingSelection: false)
    updateHints()
  }

  func move(from start: Int, by step: Int) {
    var r = start + step
    while r >= 0, r < items.count {
      if selectable(r) {
        select(r)
        // Keep the header above the first row in view.
        if r <= 2 {
          scrollToTop()
        } else {
          table.scrollRowToVisible(step < 0 ? r - 1 : r)
        }
        return
      }
      r += step
    }
  }

  /// ⌘↓ / ⌘↑: the first row of the next / previous section (a header or a group).
  func jumpSection(by step: Int) {
    let r = table.selectedRow
    var starts: [Int] = []
    for (n, item) in items.enumerated() {
      switch item {
      case .header, .crumb: starts.append(n)
      case .row(let i, _) where rows[i].kind == .group && view == 2: starts.append(n - 1)
      default: break
      }
    }
    guard !starts.isEmpty else { return }
    let current = starts.last { $0 < max(r, 0) } ?? starts[0]
    let target: Int
    if step > 0 {
      target = starts.first { $0 > current } ?? current
    } else {
      // From inside a section, ⌘↑ first goes to its own top.
      target = r > current + 1 ? current : (starts.last { $0 < current } ?? current)
    }
    move(from: target, by: 1)
  }

  var selectedIndex: Int? {
    let r = table.selectedRow
    guard r >= 0, r < items.count else { return nil }
    switch items[r] {
    case .row(let i, _), .recent(let i, _): return i
    default: return nil
    }
  }

  var selectedRow: Row? { selectedIndex.map { rows[$0] } }

  /// The open tabs in the selected tab's section, as currently filtered.
  func selectedSection() -> (label: String, rows: [Int])? {
    let r = table.selectedRow
    guard r >= 0, r < items.count, case .row(let i, _) = items[r], rows[i].kind == .tab else { return nil }
    var top = r
    while top > 0 {
      if case .header = items[top - 1] { break }
      top -= 1
    }
    var section: [Int] = []
    var n = top
    while n < items.count, case .row(let j, _) = items[n] {
      if rows[j].kind == .tab { section.append(j) }
      n += 1
    }
    return (rows[i].labels[view], section)
  }

  // MARK: Modes

  func enter(_ next: Mode, text: String, placeholder: String) {
    if browsing { resumeNormal = normal }
    if normal { setNormal(false) }
    if browsing { browseQuery = field.stringValue }
    mode = next
    field.stringValue = text
    setPlaceholder(placeholder)
    styleViewButtons()
    filter()
    scrollToTop()
    if case .choosing = next, text.isEmpty {} else { field.currentEditor()?.selectAll(nil) }
  }

  /// Back to browsing; `select`: the row to land on.
  func leaveMode(select identity: String? = nil) {
    guard !browsing else { return }
    mode = .browse
    field.stringValue = browseQuery
    setPlaceholder(prompt)
    styleViewButtons()
    filter()
    if let identity { selectRow(identity) }
    field.currentEditor()?.moveToEndOfDocument(nil)
    if resumeNormal {
      resumeNormal = false
      setNormal(true)
    }
  }

  func selectRow(_ identity: String) {
    guard
      let r = items.firstIndex(where: { if case .row(let i, _) = $0 { return rows[i].identity == identity }; return false })
    else { return }
    select(r)
    table.scrollRowToVisible(r)
  }

  // MARK: Actions

  func finish(_ text: String) {
    print(text)
    exit(0)
  }

  func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
  }

  func accept() {
    switch mode {
    case .naming(let tabs): save(tabs, close: false)
    case .renaming(let target): rename(target)
    case .choosing(let source): addToGroup(source)
    case .pasting: pasteChosen()
    case .renamingFile(let url): renameFile(url)
    case .creatingFile: createFile()
    case .browse:
      if view == filesView {
        openSelectedFile()
        return
      }
      if view == usageView {
        if let path = usageProjectsShown.first, !path.isEmpty { openInFiles(path) }
        return
      }
      if view == themesView {
        let r = table.selectedRow
        if r >= 0, r < items.count, case .theme(let i) = items[r] { finish("theme\t\(themes[i].name)") }
        return
      }
      let r = table.selectedRow
      if r >= 0, r < items.count, case .app(let i) = items[r] {
        openApp(apps[i])
        return
      }
      guard let row = selectedRow else {
        if !emptyState.isHidden { setView(0) }
        return
      }
      switch row.kind {
      case .tab: finish("open\t\(row.ref1)\t\(row.ref2)")
      case .group: finish("open-group\t\(row.ref2)")
      case .link: finish("open-link\t\(row.url)")
      }
    }
  }

  /// Opens the app, or brings it forward when it runs (AeroSpace follows to its workspace).
  func openApp(_ app: App) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    leaving = true
    window.orderOut(nil)
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: configuration) { _, _ in
      exit(0)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }
  }

  func save(_ tabs: [Int], close: Bool) {
    let name = clean(field.stringValue.trimmingCharacters(in: .whitespaces))
    guard !name.isEmpty else { NSSound.beep(); return }
    var out = "\(close ? "stash" : "save")\t\(name)"
    for i in tabs { out += "\n\(rows[i].ref1)\t\(rows[i].ref2)\t\(clean(rows[i].title))\t\(rows[i].url)" }
    finish(out)
  }

  /// Runs a live action, then reloads the rows and selects `identity` (else stays near `near`).
  func live(_ args: [String], select identity: String? = nil, near: Int? = nil) {
    actionQueue.async {
      let message = runScript(["--do"] + args).trimmingCharacters(in: .whitespacesAndNewlines)
      let fresh = parseRows(runScript(["--rows"]))
      DispatchQueue.main.async {
        if !fresh.isEmpty || rows.isEmpty {
          rows = fresh
          for n in rows.indices { rows[n].icon = iconCache[rows[n].url] }
        }
        self.filter(keep: near)
        if let identity { self.selectRow(identity) }
        self.toast(message)
        loadIcons { self.iconsLoaded() }
      }
    }
  }

  func startNaming() {
    guard browsing, view != 2, let section = selectedSection(), !section.rows.isEmpty else {
      NSSound.beep()
      return
    }
    enter(.naming(section.rows), text: view == 0 ? section.label : "", placeholder: "Name this group, e.g. Geberit")
  }

  func startChoosing() {
    guard browsing, let i = selectedIndex, rows[i].kind != .group else {
      NSSound.beep()
      return
    }
    enter(.choosing(i), text: "", placeholder: "Pick a group below, or type a new group name")
  }

  func startRenaming() {
    guard browsing, let i = selectedIndex, rows[i].kind != .tab else {
      NSSound.beep()
      return
    }
    enter(.renaming(i), text: rows[i].title, placeholder: "New name")
  }

  func addToGroup(_ source: Int) {
    let row = rows[source]
    var target = "-"
    var name = clean(field.stringValue.trimmingCharacters(in: .whitespaces))
    let r = table.selectedRow
    if r >= 0, r < items.count {
      switch items[r] {
      case .row(let g, _):
        target = rows[g].ref2
        name = rows[g].title
      case .newGroup(let typed):
        name = clean(typed)
      default: break
      }
    }
    guard target != "-" || !name.isEmpty else { NSSound.beep(); return }
    var args = ["add", clean(row.title), row.url, target, name]
    if row.kind == .link { args += [row.ref2, row.ref1] }
    let back = row.kind == .tab ? row.identity : nil
    leaveMode(select: back)
    live(args, select: back)
  }

  func rename(_ target: Int) {
    let row = rows[target]
    let name = clean(field.stringValue.trimmingCharacters(in: .whitespaces))
    guard !name.isEmpty else { NSSound.beep(); return }
    leaveMode(select: row.identity)
    if name == row.title { return }
    live(
      ["rename", row.ref2, row.kind == .group ? "-" : row.ref1, row.url, name],
      select: row.kind == .link ? row.identity : nil, near: table.selectedRow)
  }

  /// ⌘W on a tab closes it; ⌘⌫ removes a link or deletes a group. The popup stays open.
  func remove() {
    let r = table.selectedRow
    guard let i = selectedIndex else { return }
    let row = rows[i]
    switch row.kind {
    case .tab:
      // Gone from the list at once; Chrome catches up in the background.
      rows.remove(at: i)
      filter(keep: r)
      live(["close", row.ref1, row.ref2], near: r)
    case .group:
      live(["delete-group", row.ref2], near: r)
    case .link:
      live(["remove-link", row.ref2, row.ref1, row.url], near: r)
    }
  }

  /// A click selects (a group also opens or closes); a double-click opens. While
  /// picking a group (⌘G, p, …) a click chooses.
  @objc func clicked() {
    let r = table.clickedRow
    guard r >= 0, r < items.count, selectable(r) else { return }
    select(r)
    if !browsing {
      accept()
    } else if collapsible, case .row(let i, _) = items[r], rows[i].kind == .group {
      toggle(rows[i].group, open: !expanded.contains(rows[i].group))
    }
  }

  @objc func doubleClicked() {
    let r = table.clickedRow
    guard browsing, r >= 0, r < items.count, selectable(r) else { return }
    select(r)
    accept()
  }

  /// A row's hover button: select its row, then do what the key would.
  @objc func rowAction(_ sender: NSButton) {
    let r = sender.tag
    guard browsing, r >= 0, r < items.count, selectable(r) else { return }
    select(r)
    switch sender.identifier?.rawValue ?? "" {
    case "open": accept()
    case "add": startChoosing()
    case "rename": view == filesView ? startFileRename() : startRenaming()
    case "remove": remove()
    case "reveal": revealInFinder()
    case "trash": trashSelected()
    default: break
    }
  }

  /// The Files toolbar and breadcrumbs.
  @objc func crumbClicked(_ sender: NSButton) {
    guard browsing, let path = sender.identifier?.rawValue else { return }
    switch path {
    case "#up": goUp()
    case "#new": enter(.creatingFile, text: "", placeholder: "new-file.md, or folder/")
    case "#hidden": _ = filesKey(".", deleting: false)
    case "#finder": NSWorkspace.shared.activateFileViewerSelecting([cwd])
    default: cd(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
    }
  }

  func controlTextDidChange(_ note: Notification) {
    placeholder.isHidden = !field.stringValue.isEmpty
    filter()
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
      move(from: table.selectedRow, by: 1)
    case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
      move(from: table.selectedRow, by: -1)
    case #selector(NSResponder.moveRight(_:)):
      if view == filesView, browsing, field.stringValue.isEmpty {
        if selectedFile?.isDir == true { openSelectedFile() }
        return true
      }
      return disclose(true)
    case #selector(NSResponder.moveLeft(_:)):
      if view == filesView, browsing, field.stringValue.isEmpty {
        goUp()
        return true
      }
      return disclose(false)
    case #selector(NSResponder.insertNewline(_:)):
      accept()
    case #selector(NSResponder.cancelOperation(_:)):
      if browsing { setNormal(true) } else { leaveMode(select: modeRowIdentity) }
    default:
      return false
    }
    return true
  }

  // MARK: Navigation mode (vim-style keys)

  /// esc switches from typing to navigating; / (or i) switches back. The search
  /// text stays, so you can search, press esc, then work through the results.
  func setNormal(_ on: Bool) {
    normal = on
    if on {
      window.makeFirstResponder(table)
      field.textColor = options.dim
      setPlaceholder(
        view == filesView ? "j k move · h l up / in · x cut · p paste · / search" : "j k move · h l fold · x cut · p paste · / search")
      if table.selectedRow < 0 { move(from: -1, by: 1) }
    } else {
      field.textColor = options.fg
      setPlaceholder(prompt)
      window.makeFirstResponder(field)
      field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }
    updateHints()
  }

  /// A key in navigation mode. Swallows every plain key, so nothing is typed by accident.
  func normalKey(_ event: NSEvent) -> Bool {
    guard normal, browsing else { return false }
    if window.firstResponder is NSText {  // clicked into the search field: typing again
      setNormal(false)
      return false
    }
    guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
    let r = table.selectedRow
    let deleting = pendingD
    if pendingD {
      pendingD = false
      updateHints()
    }
    switch event.keyCode {
    case 53:  // esc: drop the cut / copied tabs first, then close
      if view == filesView, !fileClip.isEmpty {
        fileClip = []
      } else if view != filesView, !clip.isEmpty {
        clip = []
      } else {
        exit(1)
      }
      refreshMarks()
      toast("Cleared")
      return true
    case 51, 117:  // ⌫ ⌦
      if view == filesView { trashSelected() } else { remove() }
      return true
    case 36, 76: accept(); return true
    case 125, 48: move(from: r, by: 1); return true  // ↓ tab
    case 126: move(from: r, by: -1); return true  // ↑
    case 123: sideways(false); return true  // ←
    case 124: sideways(true); return true  // →
    default: break
    }
    if view == filesView, filesKey(event.characters ?? "", deleting: deleting) { return true }
    switch event.characters ?? "" {
    case "j": move(from: r, by: 1)
    case "k": move(from: r, by: -1)
    case "J": jumpSection(by: 1)
    case "K": jumpSection(by: -1)
    case "g": move(from: -1, by: 1)
    case "G": move(from: items.count, by: -1)
    case "h": sideways(false)
    case "l": sideways(true)
    case " ":
      if collapsible, let row = selectedRow, row.kind != .tab { toggle(row.group, open: !expanded.contains(row.group)) }
    case "o": accept()
    case "O":
      if let row = selectedRow, row.kind != .tab { finish("open-group\t\(row.ref2)") } else { NSSound.beep() }
    case "x": clipSelected(cut: true)
    case "y": clipSelected(cut: false)
    case "p": paste(before: false)
    case "P": paste(before: true)
    case "d":
      if deleting {
        remove()
      } else if selectedRow != nil {
        pendingD = true
        updateHints()
      } else {
        NSSound.beep()
      }
    case "D": remove()
    case "r": startRenaming()
    case "a", "m": startChoosing()
    case "s": startNaming()
    case "/", "i": setNormal(false)
    case "q": exit(1)
    case "1", "2", "3", "4": setView(Int(event.characters!)! - 1)
    case "5": setView(usageView)
    case "6": if !themes.isEmpty { setView(themesView) }
    default: break
    }
    return true
  }

  /// h / l: fold and unfold saved groups; in the tab views, the previous / next section.
  func sideways(_ forward: Bool) {
    if view == filesView {
      if forward { openSelectedFile() } else { goUp() }
    } else if view == 2 {
      if !disclose(forward) { NSSound.beep() }
    } else {
      jumpSection(by: forward ? 1 : -1)
    }
  }

  // MARK: Cut, copy, paste (x y p)

  /// "3 tabs", for messages.
  var clipSummary: String { "\(clip.count) \(clip.count == 1 ? "tab" : "tabs")" }

  /// x (cut) / y (copy): add the selected tab or link to what p will paste — or,
  /// pressed again, take it off. Then on to the next row, so x x x collects a run.
  /// y also puts the address on the clipboard.
  func clipSelected(cut: Bool) {
    let r = table.selectedRow
    guard let row = selectedRow, row.kind != .group else {
      toast("x and y take tabs, not groups")
      NSSound.beep()
      return
    }
    let entry = Clip(
      cut: cut, kind: row.kind, title: row.title, url: row.url, refA: row.kind == .tab ? row.ref1 : row.ref2,
      refB: row.kind == .tab ? row.ref2 : row.ref1, identity: row.identity)
    if let n = clip.firstIndex(where: { $0.identity == row.identity }) {
      if clip[n].cut == cut { clip.remove(at: n) } else { clip[n] = entry }
    } else {
      clip.append(entry)
    }
    if !cut {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(row.url, forType: .string)
    }
    refreshMarks()
    move(from: r, by: 1)
    if clip.isEmpty {
      toast("Nothing cut")
    } else {
      let cuts = clip.filter(\.cut).count
      toast(cuts == clip.count ? "\(clipSummary) cut — p pastes" : cuts == 0 ? "\(clipSummary) copied — p pastes" : "\(clipSummary) — p pastes")
    }
  }

  /// Redraws the rows (to show or clear the cut / copied marks), keeping the selection.
  func refreshMarks() {
    let r = table.selectedRow
    table.reloadData()
    if r >= 0, r < items.count { table.selectRowIndexes([r], byExtendingSelection: false) }
    updateHints()
  }

  /// p / P: into the group at the cursor — below / above the selected tab of a
  /// group, at the end / top of a selected group. On an open tab: pick a group.
  func paste(before: Bool) {
    guard !clip.isEmpty else {
      toast("Nothing to paste — x cuts, y copies")
      NSSound.beep()
      return
    }
    guard let row = selectedRow, row.kind != .tab else {
      enter(.pasting, text: "", placeholder: "Pick a group below, or type a new group name")
      return
    }
    if row.kind == .group {
      runPaste([row.ref2, "-", before ? "top" : "end", "-", "-"], group: row.group)
    } else {
      runPaste([row.ref2, "-", before ? "before" : "after", row.ref1, row.url], group: row.group)
    }
  }

  /// ↵ in the group chooser that p opened.
  func pasteChosen() {
    var target = "-"
    var name = clean(field.stringValue.trimmingCharacters(in: .whitespaces))
    var group: String?
    let r = table.selectedRow
    if r >= 0, r < items.count {
      switch items[r] {
      case .row(let g, _):
        target = rows[g].ref2
        group = rows[g].group
      case .newGroup(let typed): name = clean(typed)
      default: break
      }
    }
    guard target != "-" || !name.isEmpty else { NSSound.beep(); return }
    leaveMode()
    runPaste([target, target == "-" ? name : "-", "end", "-", "-"], group: group)
  }

  /// `place`: <group file|-> <new name> <where> <line|-> <url|-> (see paste_items in island-portal).
  func runPaste(_ place: [String], group: String?) {
    var args = ["paste"] + place
    for c in clip {
      args += [c.cut ? "cut" : "copy", c.kind == .tab ? "tab" : "link", clean(c.title), c.url, c.refA, c.refB]
    }
    let first = clip[0].url
    let closing = Set(clip.filter { $0.cut && $0.kind == .tab }.map(\.identity))
    clip = []
    if let group { expanded.insert(group) }  // show where they landed
    let r = table.selectedRow
    if !closing.isEmpty {  // cut tabs leave the list at once; Chrome catches up
      rows.removeAll { closing.contains($0.identity) }
      filter(keep: r)
    }
    live(args, select: group.map { "l|\($0)|\(first)" }, near: table.selectedRow)
  }

  /// The mark on a cut or copied row ("✂ cut" / "copied"), and whether it is cut.
  func clipMark(_ identity: String) -> (text: NSAttributedString, cut: Bool)? {
    guard let c = clip.first(where: { $0.identity == identity }) else { return nil }
    return (
      NSAttributedString(
        string: c.cut ? "✂ cut   " : "⧉ copied   ",
        attributes: [.font: mono(11, .semibold), .foregroundColor: options.accent]),
      c.cut
    )
  }

  /// Whether group rows can be opened and closed right now: saved groups, nothing typed.
  var collapsible: Bool { browsing && view == 2 && field.stringValue.isEmpty }

  /// → shows a group's tabs (or steps into them when shown), ← hides them —
  /// from the group or any of its tabs. Returns false to leave the key to the
  /// search field.
  func disclose(_ open: Bool) -> Bool {
    guard collapsible, let row = selectedRow, row.kind != .tab else { return false }
    if row.kind == .group, open, expanded.contains(row.group) {
      move(from: table.selectedRow, by: 1)
      return true
    }
    if row.kind == .link, open { return true }
    toggle(row.group, open: open)
    return true
  }

  func toggle(_ group: String, open: Bool) {
    if open { expanded.insert(group) } else { expanded.remove(group) }
    filter()
    if let header = rows.first(where: { $0.kind == .group && $0.group == group }) { selectRow(header.identity) }
    updateHints()
  }

  /// The row a mode was started from, to land on again when it ends.
  var modeRowIdentity: String? {
    switch mode {
    case .choosing(let i), .renaming(let i): return rows[i].identity
    default: return nil
    }
  }

  /// ⌘-shortcuts, seen before the search field and the Edit menu get them.
  /// Returns false to let the key through.
  func handleCommand(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return false }
    if view == filesView, browsing, filesCommand(event.keyCode) { return true }
    switch event.keyCode {
    case 18, 19, 20, 21:  // 1 2 3 4
      setView(Int(event.keyCode) - 18)
    case 22:  // 6
      if !themes.isEmpty { setView(themesView) }
    case 23:  // 5: Claude usage (again: read the logs anew)
      if view == usageView { reloadUsage() } else { setView(usageView) }
    case 12, 13, 14, 15:  // Q W E R: the recent tabs
      guard browsing else { return false }
      openRecent([12: 0, 13: 1, 14: 2, 15: 3][Int(event.keyCode)]!)
    case 45:  // N: (re)name
      startRenaming()
    case 1:  // S
      startNaming()
    case 5:  // G
      startChoosing()
    case 31:  // O: a whole group, from the group or any of its tabs
      guard browsing, let row = selectedRow, row.kind != .tab else { NSSound.beep(); return true }
      finish("open-group\t\(row.ref2)")
    case 51:  // ⌫: close / remove / delete — only takes over an empty search field (x does it any time)
      guard browsing, normal || field.stringValue.isEmpty, selectedRow != nil else { return false }
      remove()
    case 36, 76:  // Return
      if case .naming(let tabs) = mode { save(tabs, close: true) } else { accept() }
    case 125:  // ↓
      if browsing { jumpSection(by: 1) }
    case 126:  // ↑
      if browsing { jumpSection(by: -1) }
    default:
      return false
    }
    return true
  }

  func updateHints() {
    var keys: [(String, String)]
    switch mode {
    case .naming: keys = [("↵", "save"), ("⌘↵", "save & close tabs"), ("esc", "back")]
    case .renaming, .renamingFile: keys = [("↵", "rename"), ("esc", "back")]
    case .creatingFile: keys = [("↵", "create"), ("esc", "back")]
    case .choosing:
      let r = table.selectedRow
      var isNew = false
      if r >= 0, r < items.count, case .newGroup = items[r] { isNew = true }
      keys = [("↵", isNew ? "create group & add" : "add to this group"), ("esc", "back")]
    case .pasting:
      let r = table.selectedRow
      var isNew = false
      if r >= 0, r < items.count, case .newGroup = items[r] { isNew = true }
      keys = [("↵", isNew ? "create group & paste" : "paste into this group"), ("esc", "back")]
    case .browse where view == filesView:
      keys = fileHints()
    case .browse where view == usageView:
      keys = [("⌘5", "refresh"), ("↵", "open the first project in Files"), (normal ? "/" : "esc", normal ? "search" : "navigate")]
    case .browse where view == themesView:
      keys = [("↵", "apply everywhere: Ghostty, Neovim, wallpaper, portal"), (normal ? "/" : "esc", normal ? "search" : "navigate")]
    case .browse:
      let r = table.selectedRow
      if r >= 0, r < items.count, case .app(let i) = items[r] {
        keys = [("↵", running.contains(apps[i].path) ? "switch to app" : "open app")]
        keys.append(normal ? ("/", "search") : ("esc", "navigate"))
      } else if let row = selectedRow, normal, pendingD {
        keys = [("d", row.kind == .tab ? "again: close the tab" : row.kind == .group ? "again: delete the group" : "again: remove it")]
      } else if let row = selectedRow, normal {
        let marked = clip.contains { $0.identity == row.identity }
        switch row.kind {
        case .tab:
          keys = [("↵", "open"), ("x", marked ? "uncut" : "cut"), ("y", "copy")]
          keys.append(clip.isEmpty ? ("dd", "close") : ("p", "paste in a group"))
        case .group:
          keys = [("↵", "open all")]
          if !clip.isEmpty { keys.append(("p", "paste \(clipSummary)")) }
          if collapsible { keys.append(expanded.contains(row.group) ? ("h", "hide") : ("l", "show")) }
          keys += [("r", "rename"), ("dd", "delete")]
        case .link:
          keys = [("↵", row.isOpen ? "go to tab" : "open")]
          keys += clip.isEmpty ? [("x", "cut"), ("y", "copy")] : [("p", "paste \(clipSummary) below")]
          keys += [("r", "rename"), ("dd", "remove")]
        }
        keys.append(clip.isEmpty ? ("/", "search") : ("esc", "clear"))
      } else if let row = selectedRow {
        switch row.kind {
        case .tab:
          keys = [("↵", "open"), ("⌘G", "add to group")]
          if field.stringValue.isEmpty { keys.append(("⌘⌫", "close")) }
        case .group:
          keys = [("↵", "open all")]
          if collapsible { keys.append(expanded.contains(row.group) ? ("←", "hide tabs") : ("→", "show tabs")) }
          keys.append(("⌘N", "rename"))
        case .link:
          keys = [("↵", row.isOpen ? "go to tab" : "open"), ("⌘G", "move"), ("⌘N", "rename")]
          if collapsible { keys.insert(("←", "hide"), at: 1) }
        }
        keys.append(("esc", "navigate"))
      } else if !emptyState.isHidden {
        keys = [("↵", "show my tabs"), ("esc", "close")]
      } else {
        keys = [("esc", "close")]
      }
    }
    hints.setViews(keys.map { hintView($0.0, $0.1) }, in: .trailing)
    updateStatus()
  }

  /// One footer key: a key cap and the action's icon; the words in the tooltip.
  /// Keys whose action has no icon show the words instead.
  func hintView(_ key: String, _ text: String) -> NSView {
    let row = NSStackView()
    row.orientation = .horizontal
    row.spacing = 6
    row.addArrangedSubview(keycap(key))
    if let symbol = hintSymbol(text) {
      let icon = NSImageView()
      icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
      icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
      icon.contentTintColor = options.dim
      row.addArrangedSubview(icon)
    } else {
      row.addArrangedSubview(label(text, size: 12, color: options.dim))
    }
    row.toolTip = "\(key)   \(text.capitalizedFirst)"
    return row
  }

  /// The icon for a footer action, from its words.
  func hintSymbol(_ text: String) -> String? {
    let t = text.lowercased()
    let table: [(String, String)] = [
      ("again", "exclamationmark.triangle"), ("refresh", "arrow.clockwise"), ("apply", "paintbrush"), ("paste", "doc.on.clipboard"),
      ("uncut", "arrow.uturn.backward"), ("cut", "scissors"), ("copy", "doc.on.doc"),
      ("add", "plus.rectangle.on.rectangle"), ("create", "plus"), ("new", "plus"), ("move", "arrow.right.square"),
      ("rename", "pencil"), ("delete", "trash"), ("trash", "trash"), ("remove", "minus.circle"),
      ("close", "xmark"), ("save", "square.and.arrow.down"), ("search", "magnifyingglass"),
      ("navigate", "keyboard"), ("finder", "macwindow"), ("hide", "chevron.up"), ("show", "chevron.down"),
      ("back", "arrow.uturn.backward"), ("clear", "arrow.uturn.backward"), ("up", "arrow.up"), ("in", "arrow.down"),
      ("go to", "arrow.up.right.square"), ("switch", "arrow.up.right.square"), ("open", "arrow.up.right.square"),
    ]
    return table.first { t.hasPrefix($0.0) || t.contains(" " + $0.0) }?.1
  }

  /// The footer's left side: the mode, then the view (and the folder in Files).
  func updateStatus() {
    let mode: String
    switch self.mode {
    case .browse: mode = normal ? "NORMAL" : "SEARCH"
    case .naming: mode = "SAVE"
    case .choosing: mode = "ADD"
    case .pasting: mode = "PASTE"
    case .renaming, .renamingFile: mode = "RENAME"
    case .creatingFile: mode = "NEW"
    }
    modePill.stringValue = mode
    let strong = normal || !browsing
    modePill.textColor = strong ? (options.bg ?? .black) : options.accent
    modeBox.layer?.backgroundColor = strong ? options.accent.cgColor : options.accent.withAlphaComponent(0.16).cgColor
    viewIcon.image = NSImage(systemSymbolName: viewSymbols[view], accessibilityDescription: nil)
    viewLabel.stringValue = view == filesView ? tildePath(cwd.path) : viewNames[view]
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    updateHints()
    if view == filesView { updatePreview() }
  }

  func windowDidResignKey(_ note: Notification) {
    if options.snapshot == nil, options.capture == nil, !leaving { exit(1) }
  }

  // MARK: Table

  func numberOfRows(in tableView: NSTableView) -> Int { items.count }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    switch items[row] {
    case .header: return 30
    case .message: return 40
    case .gap: return 8
    case .newGroup: return 36
    case .app, .recent: return 36
    case .file: return 34
    case .crumb: return 32
    case .theme: return 64
    case .row(let i, _): return rows[i].kind == .group ? 40 : 36
    }
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { selectable(row) }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }

  /// `text` with every occurrence of a search token drawn in the accent colour.
  func highlighted(_ text: String, font: NSFont, color: NSColor, lineBreak: NSLineBreakMode)
    -> NSMutableAttributedString
  {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = lineBreak
    let out = NSMutableAttributedString(
      string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    let ns = text as NSString
    var marked: [String] = []
    switch mode {
    case .browse, .choosing, .pasting: marked = tokens
    default: break
    }
    for token in marked {
      var search = NSRange(location: 0, length: ns.length)
      while search.length > 0 {
        let hit = ns.range(of: token, options: [.caseInsensitive, .diacriticInsensitive], range: search)
        if hit.location == NSNotFound { break }
        out.addAttribute(.foregroundColor, value: options.accent, range: hit)
        search = NSRange(location: hit.upperBound, length: ns.length - hit.upperBound)
      }
    }
    return out
  }

  func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSTextField {
    NSTextField(
      labelWithAttributedString: NSAttributedString(
        string: text, attributes: [.font: mono(size, weight), .foregroundColor: color]))
  }

  /// An icon, a title and a right-aligned detail, the shape of every selectable row.
  /// One list row. `disclosure` adds a ▸ / ▾ before the icon (collapsed / expanded).
  func line(
    icon: NSImageView, title: NSAttributedString, detail: NSAttributedString, indent: CGFloat, disclosure: Bool? = nil,
    actions: [RowAction] = [], row: Int = -1, tip: String? = nil
  ) -> NSView {
    let cell = NSView()
    cell.toolTip = tip
    var lead = 20 + indent
    if let shown = disclosure {
      let arrow = symbol(shown ? "chevron.down" : "chevron.right", tint: options.dim)
      arrow.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(arrow)
      NSLayoutConstraint.activate([
        arrow.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: lead),
        arrow.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        arrow.widthAnchor.constraint(equalToConstant: 11),
        arrow.heightAnchor.constraint(equalToConstant: 11),
      ])
      lead += 20
    }
    let titleView = NSTextField(labelWithAttributedString: title)
    let detailView = NSTextField(labelWithAttributedString: detail)
    for view in [titleView, detailView] {
      view.maximumNumberOfLines = 1
      view.cell?.wraps = false
      view.cell?.truncatesLastVisibleLine = true
      view.lineBreakMode = .byTruncatingTail
    }
    titleView.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(490), for: .horizontal)
    titleView.setContentHuggingPriority(NSLayoutConstraint.Priority(240), for: .horizontal)
    detailView.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(500), for: .horizontal)
    detailView.setContentHuggingPriority(NSLayoutConstraint.Priority(260), for: .horizontal)
    detailView.identifier = NSUserInterfaceItemIdentifier("detail")
    for view in [icon, titleView, detailView] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(view)
    }
    // Shown on hover, in place of the detail.
    if !actions.isEmpty, browsing, row >= 0 {
      let bar = NSStackView()
      bar.orientation = .horizontal
      bar.spacing = 2
      bar.identifier = NSUserInterfaceItemIdentifier("actions")
      bar.isHidden = true
      for action in actions {
        let button = NSButton()
        button.isBordered = false
        button.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: action.tip)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        button.imagePosition = .imageOnly
        button.contentTintColor = options.fg.withAlphaComponent(0.8)
        button.toolTip = action.tip
        button.setAccessibilityLabel(action.tip)
        button.identifier = NSUserInterfaceItemIdentifier(action.id)
        button.tag = row
        button.target = self
        button.action = #selector(rowAction(_:))
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        bar.addArrangedSubview(button)
      }
      bar.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(bar)
      NSLayoutConstraint.activate([
        bar.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
        bar.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      ])
    }
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: lead),
      icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      icon.widthAnchor.constraint(equalToConstant: 18),
      icon.heightAnchor.constraint(equalToConstant: 18),
      titleView.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
      titleView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      detailView.leadingAnchor.constraint(greaterThanOrEqualTo: titleView.trailingAnchor, constant: 16),
      detailView.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -20),
      detailView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      detailView.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, multiplier: 0.36),
    ])
    return cell
  }

  let tabActions = [
    RowAction(id: "open", symbol: "arrow.up.right.square", tip: "Go to the tab   ↵"),
    RowAction(id: "add", symbol: "plus.rectangle.on.rectangle", tip: "Add to a group   ⌘G"),
    RowAction(id: "remove", symbol: "xmark", tip: "Close the tab   ⌘⌫"),
  ]
  let groupActions = [
    RowAction(id: "open", symbol: "arrow.up.right.square", tip: "Open all its tabs   ↵"),
    RowAction(id: "rename", symbol: "pencil", tip: "Rename   ⌘N"),
    RowAction(id: "remove", symbol: "trash", tip: "Delete the group   ⌘⌫"),
  ]
  func linkActions(_ open: Bool) -> [RowAction] {
    [
      RowAction(id: "open", symbol: "arrow.up.right.square", tip: open ? "Go to the tab   ↵" : "Open   ↵"),
      RowAction(id: "add", symbol: "arrow.right.square", tip: "Move to another group   ⌘G"),
      RowAction(id: "rename", symbol: "pencil", tip: "Rename   ⌘N"),
      RowAction(id: "remove", symbol: "minus.circle", tip: "Remove from the group   ⌘⌫"),
    ]
  }
  let fileActions = [
    RowAction(id: "open", symbol: "arrow.up.right.square", tip: "Open   ↵"),
    RowAction(id: "reveal", symbol: "macwindow", tip: "Show in Finder   ⌘O"),
    RowAction(id: "rename", symbol: "pencil", tip: "Rename   r"),
    RowAction(id: "trash", symbol: "trash", tip: "Move to the Trash   dd"),
  ]

  /// Files, nothing typed: the folder as clickable parts, and a small toolbar.
  func crumbBar(_ path: String) -> NSView {
    let cell = NSView()
    let parts = NSStackView()
    parts.orientation = .horizontal
    parts.spacing = 2
    var built = ""
    let pieces = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    for (n, piece) in pieces.enumerated() {
      built = n == 0 ? (piece == "~" ? "~" : "/" + piece) : built + "/" + piece
      if n > 0 { parts.addArrangedSubview(label("/", size: 13, color: options.dim.withAlphaComponent(0.6))) }
      let last = n == pieces.count - 1
      let button = NSButton()
      button.isBordered = false
      button.attributedTitle = NSAttributedString(
        string: piece, attributes: [.font: mono(13, last ? .semibold : .regular), .foregroundColor: last ? options.fg : options.dim])
      button.identifier = NSUserInterfaceItemIdentifier(built)
      button.toolTip = built
      button.target = self
      button.action = #selector(crumbClicked(_:))
      parts.addArrangedSubview(button)
    }
    if pieces.isEmpty { parts.addArrangedSubview(label("/", size: 13, color: options.fg)) }
    let tools = NSStackView()
    tools.orientation = .horizontal
    tools.spacing = 4
    for (id, icon, tip) in [
      ("#up", "arrow.up", "Up a folder   h"), ("#new", "plus", "New file, or folder/   a"),
      ("#hidden", showHidden ? "eye.slash" : "eye", showHidden ? "Hide hidden files   ." : "Show hidden files   ."),
      ("#finder", "macwindow", "Open this folder in Finder"),
    ] {
      let button = NSButton()
      button.isBordered = false
      button.image = NSImage(systemSymbolName: icon, accessibilityDescription: tip)
      button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
      button.imagePosition = .imageOnly
      button.contentTintColor = options.dim
      button.toolTip = tip
      button.identifier = NSUserInterfaceItemIdentifier(id)
      button.target = self
      button.action = #selector(crumbClicked(_:))
      button.wantsLayer = true
      button.layer?.cornerRadius = 6
      button.layer?.backgroundColor = options.fg.withAlphaComponent(0.05).cgColor
      button.widthAnchor.constraint(equalToConstant: 26).isActive = true
      button.heightAnchor.constraint(equalToConstant: 22).isActive = true
      tools.addArrangedSubview(button)
    }
    for view in [parts, tools] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(view)
    }
    NSLayoutConstraint.activate([
      parts.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
      parts.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: 2),
      parts.trailingAnchor.constraint(lessThanOrEqualTo: tools.leadingAnchor, constant: -12),
      tools.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
      tools.centerYAnchor.constraint(equalTo: parts.centerYAnchor),
    ])
    return cell
  }

  /// "Workspace 4" -> "󰍹 4" (the words stay in the tooltip).
  func workspaceMeta(_ label: String) -> String {
    label.hasPrefix("Workspace ") ? workspaceGlyph + " " + label.dropFirst(10) : label
  }

  func symbol(_ name: String, tint: NSColor) -> NSImageView {
    let icon = NSImageView()
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
    icon.contentTintColor = tint
    return icon
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    switch items[row] {
    case .gap:
      return NSView()

    case .theme(let i):
      return themeCard(themes[i])

    case .crumb(let prefix, let path) where prefix.isEmpty && browsing:
      return crumbBar(path)

    case .crumb(let prefix, let path):
      let cell = NSView()
      let text = NSMutableAttributedString(
        string: prefix.isEmpty ? "" : prefix.uppercased() + "  ",
        attributes: [.font: mono(11, .semibold), .foregroundColor: headerColor, .kern: 0.6])
      let cut = path.range(of: "/", options: .backwards).map { path.index(after: $0.lowerBound) } ?? path.startIndex
      text.append(
        NSAttributedString(
          string: String(path[..<cut]), attributes: [.font: mono(13), .foregroundColor: options.dim]))
      text.append(
        NSAttributedString(
          string: String(path[cut...]),
          attributes: [.font: mono(13, .semibold), .foregroundColor: options.fg]))
      let title = NSTextField(labelWithAttributedString: text)
      title.lineBreakMode = .byTruncatingHead
      title.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(title)
      NSLayoutConstraint.activate([
        title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
        title.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -20),
        title.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -6),
      ])
      return cell

    case .file(let i):
      let entry = fileRows[i]
      let icon = NSImageView()
      icon.imageScaling = .scaleProportionallyUpOrDown
      icon.image = appIcon(entry.url.path)
      let mark = fileClip.first { $0.url == entry.url }
      let detail = NSMutableAttributedString()
      if let mark {
        detail.append(
          NSAttributedString(
            string: mark.cut ? "✂ cut   " : "⧉ copied   ",
            attributes: [.font: mono(11, .semibold), .foregroundColor: options.accent]))
        if mark.cut { icon.alphaValue = 0.4 }
      }
      var info = entry.note
      if info.isEmpty {
        let size = entry.isDir ? "" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file) + "   "
        info = size + shortDate(entry.modified)
      }
      detail.append(
        highlighted(info, font: mono(12), color: options.dim, lineBreak: .byTruncatingHead))
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = entry.note.isEmpty ? .byTruncatingTail : .byTruncatingHead
      detail.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: detail.length))
      let faded = mark?.cut == true || entry.hidden
      let title = highlighted(
        entry.name, font: mono(14, entry.isDir ? .medium : .regular),
        color: faded ? options.dim : options.fg, lineBreak: .byTruncatingMiddle)
      if entry.isDir {
        title.append(
          NSAttributedString(string: "/", attributes: [.font: mono(14), .foregroundColor: options.dim]))
      }
      return line(
        icon: icon, title: title, detail: detail, indent: 0, actions: fileActions, row: row,
        tip: entry.note.isEmpty ? "\(entry.name)   ·   modified \(shortDate(entry.modified))" : entry.note)

    case .header(let text):
      let cell = NSView()
      let title = NSTextField(
        labelWithAttributedString: NSAttributedString(
          string: text.uppercased(),
          attributes: [
            .font: mono(11, .semibold), .foregroundColor: headerColor, .kern: 0.8,
          ]))
      title.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(title)
      NSLayoutConstraint.activate([
        title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
        title.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -5),
      ])
      return cell

    case .message(let text):
      let cell = NSView()
      let title = label(text, size: 13, color: options.dim)
      title.lineBreakMode = .byTruncatingTail
      title.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(title)
      NSLayoutConstraint.activate([
        title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
        title.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -20),
        title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      ])
      return cell

    case .recent(let i, let slot):
      let tab = rows[i]
      let icon: NSImageView
      if let image = tab.icon {
        icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.image = image
      } else {
        icon = symbol("globe", tint: options.dim)
      }
      let detail = NSMutableAttributedString(
        string: workspaceMeta(tab.labels[1]) + "    ", attributes: [.font: mono(12), .foregroundColor: options.dim])
      if let mark = clipMark(tab.identity) { detail.insert(mark.text, at: 0) }
      detail.append(
        NSAttributedString(
          string: "⌘" + recentKeys[slot],
          attributes: [.font: mono(12, .semibold), .foregroundColor: options.accent]))
      return line(
        icon: icon,
        title: highlighted(tab.title, font: mono(14), color: options.fg, lineBreak: .byTruncatingTail),
        detail: detail, indent: 0, actions: tabActions, row: row,
        tip: "\(tab.labels[1])   ·   \(tab.shortURL)   ·   ⌘\(recentKeys[slot])")

    case .app(let i):
      let app = apps[i]
      let icon = NSImageView()
      icon.imageScaling = .scaleProportionallyUpOrDown
      icon.image = appIcon(app.path)
      let detail =
        running.contains(app.path)
        ? NSAttributedString(
          string: "● running",
          attributes: [.font: mono(11, .semibold), .foregroundColor: options.accent])
        : NSAttributedString(
          string: "Application", attributes: [.font: mono(12), .foregroundColor: options.dim])
      return line(
        icon: icon,
        title: highlighted(app.name, font: mono(14), color: options.fg, lineBreak: .byTruncatingTail),
        detail: detail, indent: 0,
        actions: [RowAction(id: "open", symbol: "arrow.up.right.square", tip: running.contains(app.path) ? "Switch to it   ↵" : "Open   ↵")],
        row: row, tip: app.path)

    case .newGroup(let name):
      let title = NSMutableAttributedString(
        string: "New group ", attributes: [.font: mono(14), .foregroundColor: options.dim])
      title.append(
        NSAttributedString(
          string: "“\(name)”", attributes: [.font: mono(14, .semibold), .foregroundColor: options.fg]))
      return line(
        icon: symbol("plus.circle.fill", tint: options.accent), title: title,
        detail: NSAttributedString(
          string: browsing ? "" : { if case .pasting = mode { return "create it and paste" }; return "create it and add the tab" }(),
          attributes: [.font: mono(12), .foregroundColor: options.dim]),
        indent: 0)

    case .row(let i, let indent):
      let tab = rows[i]
      let pad: CGFloat = indent ? (collapsible ? 42 : 22) : 0
      switch tab.kind {
      case .group:
        // Icons and numbers: "● 6   󰓩 10"; the words ("6 of 10 tabs open · saved …") on hover.
        let links = rows.filter { $0.kind == .link && $0.group == tab.group }
        let open = links.filter(\.isOpen).count
        let detail = NSMutableAttributedString()
        if open > 0 {
          detail.append(
            NSAttributedString(
              string: "● \(open)     ", attributes: [.font: mono(12, .semibold), .foregroundColor: options.green ?? options.accent]))
        }
        detail.append(
          NSAttributedString(string: "\(tabGlyph) \(links.count)", attributes: [.font: mono(12), .foregroundColor: options.dim]))
        var tip = "\(links.count) \(links.count == 1 ? "tab" : "tabs")"
        if open > 0 { tip = "\(open) of \(tip) open" }
        if let saved = tab.detail.range(of: "saved ") { tip += "   ·   " + tab.detail[saved.lowerBound...] }
        return line(
          icon: symbol("rectangle.stack.fill", tint: groupHue(tab.group)),
          title: highlighted(tab.title, font: mono(14, .semibold), color: options.fg, lineBreak: .byTruncatingTail),
          detail: detail, indent: pad,
          disclosure: collapsible ? expanded.contains(tab.group) : nil, actions: groupActions, row: row, tip: tip)
      case .tab, .link:
        let icon: NSImageView
        if let image = tab.icon {
          icon = NSImageView()
          icon.imageScaling = .scaleProportionallyUpOrDown
          icon.image = image
        } else {
          icon = symbol("globe", tint: options.dim)
        }
        let detail = highlighted(
          tab.detail.isEmpty ? tab.shortURL : tab.detail, font: mono(12), color: options.dim,
          lineBreak: .byTruncatingTail)
        if tab.isOpen {
          detail.insert(
            NSAttributedString(
              string: "●   ", attributes: [.font: mono(12, .semibold), .foregroundColor: options.green ?? options.accent]),
            at: 0)
          let style = NSMutableParagraphStyle()
          style.lineBreakMode = .byTruncatingTail
          detail.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: detail.length))
        }
        let mark = clipMark(tab.identity)
        if let mark { detail.insert(mark.text, at: 0) }
        if mark?.cut == true { icon.alphaValue = 0.4 }
        var tip = tab.shortURL
        if tab.kind == .tab { tip = "\(tab.labels[1])   ·   \(tab.labels[0])   ·   \(tab.shortURL)" }
        if tab.kind == .link { tip = (tab.isOpen ? "Open in Chrome   ·   " : "Saved, not open   ·   ") + tab.shortURL }
        return line(
          icon: icon,
          title: highlighted(
            tab.title, font: mono(14), color: mark?.cut == true ? options.dim : options.fg,
            lineBreak: .byTruncatingTail),
          detail: detail, indent: pad, actions: tab.kind == .tab ? tabActions : linkActions(tab.isOpen), row: row, tip: tip)
      }
    }
  }

  // MARK: Showing

  func show() {
    window.layoutIfNeeded()
    scrollToTop()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(field)
    NSApp.activate(ignoringOtherApps: true)
  }

  /// Development, with --snapshot: ISLAND_PICKER_KEYS="esc j x 3 p" presses those keys
  /// first (letters, or esc ret bs space up down left right), as if typed in the popup.
  func press(_ keys: String) {
    let named: [String: (UInt16, String)] = [
      "esc": (53, "\u{1b}"), "ret": (36, "\r"), "bs": (51, "\u{7f}"), "space": (49, " "),
      "up": (126, ""), "down": (125, ""), "left": (123, ""), "right": (124, ""),
    ]
    for key in keys.split(separator: " ").map(String.init) {
      let (code, chars) = named[key] ?? (0, key)
      guard
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
          context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
      else { continue }
      if handleCommand(event) || normalKey(event) { continue }
      // The search field is not focused in a snapshot: do what it would.
      switch key {
      case "esc": if browsing { setNormal(true) } else { leaveMode(select: modeRowIdentity) }
      case "ret": accept()
      case "down": move(from: table.selectedRow, by: 1)
      case "up": move(from: table.selectedRow, by: -1)
      default:
        field.stringValue += chars
        filter()
      }
    }
  }

  func snapshot(to path: String) {
    guard let view = window.contentView else { exit(1) }
    window.layoutIfNeeded()
    scrollToTop()
    window.displayIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    exit(0)
  }
}


// MARK: - Files view (⌘4), after yazi

extension Controller {
  var selectedFile: FileEntry? {
    let r = table.selectedRow
    guard r >= 0, r < items.count, case .file(let i) = items[r] else { return nil }
    return fileRows[i]
  }

  func loadFolder() {
    if let list = listFolder(cwd) {
      folder = list
      folderError = false
    } else {
      folder = []
      folderError = true
    }
    folderLoaded = true
  }

  func fileMatches(_ text: String) -> Bool {
    let f = folded(text)
    return tokens.allSatisfy { f.contains($0) }
  }

  func addFiles(_ entries: [FileEntry]) {
    for e in entries {
      items.append(.file(fileRows.count))
      fileRows.append(e)
    }
  }

  /// Nothing typed: the folder, like yazi's middle column. Typing: matches in the
  /// folder, folders you often visit (zoxide), then deeper hits (fd below this
  /// folder, Spotlight in your home), which arrive a moment later.
  func browseFiles() {
    if !folderLoaded { loadFolder() }
    if !jumpsLoaded { loadJumps() }
    fileRows = []
    let here = tildePath(cwd.path)
    let visible = folder.filter { showHidden || !$0.hidden }
    let hiddenCount = folder.count - visible.count
    if tokens.isEmpty {
      items.append(.crumb("", path: here))
      if folderError {
        items.append(.message("Can’t read this folder — macOS may need to allow it (Privacy & Security → Files and Folders)."))
      } else if visible.isEmpty {
        items.append(
          .message(folder.isEmpty ? "Empty folder.   a creates a file (end the name with / for a folder)." : "Only hidden files here.   . shows them."))
      }
      addFiles(visible)
      setCount("\(visible.count) \(visible.count == 1 ? "item" : "items")" + (hiddenCount > 0 ? "  ·  \(hiddenCount) hidden" : ""))
      return
    }
    let query = tokens.joined(separator: " ")
    var shown = Set<String>()
    let hits = visible.filter { fileMatches($0.name) }
    if !hits.isEmpty {
      items.append(.crumb("In", path: here))
      addFiles(hits)
      hits.forEach { shown.insert($0.url.path) }
    }
    let places = jumps.filter { $0 != cwd.path && !shown.contains($0) && fileMatches(tildePath($0)) }.prefix(5)
      .compactMap { fileEntry(URL(fileURLWithPath: $0), note: tildePath((($0 as NSString).deletingLastPathComponent))) }
    if !places.isEmpty {
      items.append(.header("Folders you visit"))
      addFiles(places)
      places.forEach { shown.insert($0.url.path) }
    }
    if foundQuery == query + "|" + cwd.path {
      let below = found.filter { $0.url.path.hasPrefix(cwd.path + "/") && !shown.contains($0.url.path) }
      let elsewhere = found.filter { !$0.url.path.hasPrefix(cwd.path + "/") && !shown.contains($0.url.path) }
      if !below.isEmpty {
        items.append(.crumb("Below", path: here))
        addFiles(Array(below.prefix(40)))
      }
      if !elsewhere.isEmpty {
        items.append(.header("Elsewhere (Spotlight)"))
        addFiles(Array(elsewhere.prefix(15)))
      }
      if items.isEmpty { items.append(.message("Nothing matches “\(field.stringValue)” here, below \(here), or in Spotlight.")) }
    } else {
      items.append(.message("Searching below \(here)…"))
      searchDeeper(query)
    }
    setCount("\(fileRows.count) found")
  }

  /// fd below the folder (skipping Library, node_modules, .git) and Spotlight
  /// across the home folder, for the longest search word; the other words then
  /// filter the paths. Debounced; a newer search wins.
  func searchDeeper(_ query: String) {
    searchGeneration += 1
    let generation = searchGeneration
    let dir = cwd
    let words = tokens
    let hidden = showHidden
    let home = NSHomeDirectory()
    let key = query + "|" + dir.path
    guard let longest = words.max(by: { $0.count < $1.count }), longest.count >= 2 else {
      found = []
      foundQuery = key
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      guard generation == self.searchGeneration else { return }
      DispatchQueue.global(qos: .userInitiated).async {
        var paths = runTool([
          "fd", "--fixed-strings", "--ignore-case", "--absolute-path", "--max-depth", "8", "--max-results", "400",
          "--exclude", "Library", "--exclude", "node_modules", "--exclude", ".git", "--", longest, dir.path,
        ])
        if longest.count >= 3 {
          paths += runTool(["mdfind", "-onlyin", NSHomeDirectory(), "-name", longest], limit: 300)
        }
        var seen = Set<String>()
        var hits: [(entry: FileEntry, score: (Int, Int, Int))] = []
        for raw in paths {
          var path = raw
          while path.count > 1, path.hasSuffix("/") { path.removeLast() }
          let parent = (path as NSString).deletingLastPathComponent
          guard !path.isEmpty, parent != dir.path, seen.insert(path).inserted else { continue }
          // Skip app internals and dependencies (unless browsing there, or hidden files are shown).
          let inside = path.dropFirst(dir.path.count)
          if !hidden, path.hasPrefix(home + "/Library/") && !dir.path.hasPrefix(home + "/Library")
            || inside.contains("/node_modules/") || inside.contains("/.")
          {
            continue
          }
          let name = folded((path as NSString).lastPathComponent)
          let shortPath = folded(tildePath(path))
          guard words.allSatisfy({ shortPath.contains($0) }) else { continue }
          guard let entry = fileEntry(URL(fileURLWithPath: path), note: tildePath(parent)) else { continue }
          // Name hits first, then shallower, then shorter names.
          let inName = words.allSatisfy { name.contains($0) } ? 0 : 1
          hits.append((entry, (inName, path.split(separator: "/").count, name.count)))
        }
        hits.sort { $0.score < $1.score }
        DispatchQueue.main.async {
          guard generation == self.searchGeneration else { return }
          self.found = hits.map(\.entry)
          self.foundQuery = key
          let keep = self.selectedFile?.url
          self.filter()
          if let keep { self.selectFile(keep.lastPathComponent, path: keep.path) }
        }
      }
    }
  }

  /// zoxide's folders (most used first) for the search; empty without zoxide.
  func loadJumps() {
    jumpsLoaded = true
    DispatchQueue.global(qos: .userInitiated).async {
      let list = runTool(["zoxide", "query", "--list"], limit: 500)
      DispatchQueue.main.async {
        self.jumps = list
        if self.view == filesView, !self.tokens.isEmpty, self.browsing { self.filter() }
      }
    }
  }

  func selectFile(_ name: String, path: String? = nil) {
    guard
      let r = items.firstIndex(where: {
        if case .file(let i) = $0 { return path.map { fileRows[i].url.path == $0 } ?? (fileRows[i].name == name) }
        return false
      })
    else { return }
    select(r)
    table.scrollRowToVisible(r)
  }

  /// Back on the row last selected in this folder.
  func reselectCursor() {
    if tokens.isEmpty, let name = cursor[cwd.path] { selectFile(name) }
  }

  /// Into `dir`, on `name` (else where you were last time). Ends a search.
  func cd(_ dir: URL, select name: String? = nil) {
    if let here = selectedFile, field.stringValue.isEmpty { cursor[cwd.path] = here.name }
    cwd = dir.standardizedFileURL
    loadFolder()
    field.stringValue = ""
    filter()
    scrollToTop()
    if let want = name ?? cursor[cwd.path] { selectFile(want) }
    if let path = options.filesState { try? (cwd.path + "\n").write(toFile: path, atomically: true, encoding: .utf8) }
    let visited = cwd.path
    DispatchQueue.global().async { _ = runTool(["zoxide", "add", "--", visited], limit: 1) }  // yazi does the same
  }

  func goUp() {
    guard cwd.path != "/" else { NSSound.beep(); return }
    cd(cwd.deletingLastPathComponent(), select: cwd.lastPathComponent)
  }

  /// l / → / ↵: into a folder, or open the file in its app.
  func openSelectedFile() {
    guard let entry = selectedFile else { NSSound.beep(); return }
    if entry.isDir {
      cd(entry.url)
    } else {
      leaving = true
      window.orderOut(nil)
      if let path = options.filesState { try? (cwd.path + "\n").write(toFile: path, atomically: true, encoding: .utf8) }
      NSWorkspace.shared.open(entry.url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in exit(0) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }
    }
  }

  func revealInFinder() {
    let url = selectedFile?.url ?? cwd
    leaving = true
    window.orderOut(nil)
    NSWorkspace.shared.activateFileViewerSelecting([url])
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
  }

  // MARK: File operations

  /// x / y: mark for p (again: unmark), then on to the next row. y also puts the
  /// copied files on the clipboard, so ⌘V pastes them in Finder, Mail or Slack.
  func clipFile(cut: Bool) {
    let r = table.selectedRow
    guard let entry = selectedFile else { NSSound.beep(); return }
    if let n = fileClip.firstIndex(where: { $0.url == entry.url }) {
      if fileClip[n].cut == cut { fileClip.remove(at: n) } else { fileClip[n].cut = cut }
    } else {
      fileClip.append((entry.url, cut))
    }
    let copies = fileClip.filter { !$0.cut }.map { $0.url as NSURL }
    if !cut, !copies.isEmpty {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.writeObjects(copies)
    }
    refreshMarks()
    move(from: r, by: 1)
    let n = fileClip.count
    toast(n == 0 ? "Nothing marked" : "\(n) \(n == 1 ? "item" : "items") \(fileClip.allSatisfy(\.cut) ? "cut" : fileClip.allSatisfy { !$0.cut } ? "copied" : "marked") — p pastes here or in any folder")
  }

  /// p: the marked files into this folder (cut ones move, copied ones are copied;
  /// a taken name gets _1, _2 …).
  func pasteFiles() {
    guard !fileClip.isEmpty else {
      toast("Nothing to paste — x cuts, y copies")
      NSSound.beep()
      return
    }
    let target = cwd
    let marked = fileClip
    fileClip = []
    actionQueue.async {
      let fm = FileManager.default
      var done = 0
      var first: String?
      var problem: String?
      for (url, cut) in marked {
        if target.path == url.path || target.path.hasPrefix(url.path + "/") {
          problem = "Can’t paste a folder into itself"
          continue
        }
        if cut, url.deletingLastPathComponent().path == target.path {
          done += 1
          continue
        }
        let dest = freeURL(target.appendingPathComponent(url.lastPathComponent))
        do {
          if cut { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
          done += 1
          first = first ?? dest.lastPathComponent
        } catch {
          problem = error.localizedDescription
        }
      }
      let moved = marked.allSatisfy(\.cut)
      DispatchQueue.main.async {
        self.loadFolder()
        self.filter()
        if let first { self.selectFile(first) }
        self.toast(problem ?? "\(moved ? "Moved" : "Pasted") \(done) \(done == 1 ? "item" : "items")")
      }
    }
  }

  /// dd / ⌫ / ⌘⌫: to the Trash (u brings it back).
  func trashSelected() {
    guard let entry = selectedFile else { NSSound.beep(); return }
    let r = table.selectedRow
    do {
      var landed: NSURL?
      try FileManager.default.trashItem(at: entry.url, resultingItemURL: &landed)
      if let landed = landed as URL? { lastTrash = (entry.url, landed) }
      fileClip.removeAll { $0.url == entry.url }
      loadFolder()
      found.removeAll { $0.url == entry.url }
      filter(keep: r)
      toast("Moved to Trash — u undoes")
    } catch {
      toast(error.localizedDescription)
    }
  }

  func undoTrash() {
    guard let (from, to) = lastTrash else { toast("Nothing to undo"); NSSound.beep(); return }
    do {
      try FileManager.default.moveItem(at: to, to: freeURL(from))
      lastTrash = nil
      if from.deletingLastPathComponent().path == cwd.path {
        loadFolder()
        filter()
        selectFile(from.lastPathComponent)
      }
      toast("Restored \(from.lastPathComponent)")
    } catch {
      toast(error.localizedDescription)
    }
  }

  func startFileRename() {
    guard let entry = selectedFile else { NSSound.beep(); return }
    enter(.renamingFile(entry.url), text: entry.name, placeholder: "New name")
    // Select the name without its extension, like Finder.
    if !entry.isDir, let editor = field.currentEditor() {
      let base = (entry.name as NSString).deletingPathExtension
      if !base.isEmpty { editor.selectedRange = NSRange(location: 0, length: (base as NSString).length) }
    }
  }

  func renameFile(_ url: URL) {
    let name = field.stringValue.trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty, !name.contains("/") else { NSSound.beep(); return }
    let dest = url.deletingLastPathComponent().appendingPathComponent(name)
    if dest.path != url.path {
      if FileManager.default.fileExists(atPath: dest.path), dest.path.lowercased() != url.path.lowercased() {
        toast("“\(name)” already exists")
        NSSound.beep()
        return
      }
      do { try FileManager.default.moveItem(at: url, to: dest) } catch {
        toast(error.localizedDescription)
        return
      }
    }
    fileClip.removeAll { $0.url == url }
    leaveMode()
    loadFolder()
    filter()
    selectFile(name)
  }

  func createFile() {
    let name = field.stringValue.trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty, !name.hasPrefix("/") else { NSSound.beep(); return }
    let fm = FileManager.default
    let url = cwd.appendingPathComponent(name)
    if fm.fileExists(atPath: url.path) {
      toast("“\(name)” already exists")
      NSSound.beep()
      return
    }
    do {
      if name.hasSuffix("/") {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
      } else {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
      }
    } catch {
      toast(error.localizedDescription)
      return
    }
    leaveMode()
    loadFolder()
    filter()
    selectFile(String(name.split(separator: "/").first ?? ""))
    toast("Created \(name)")
  }

  func copyPath() {
    let path = selectedFile?.url.path ?? cwd.path
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(path, forType: .string)
    toast("Path copied")
  }

  // MARK: Keys

  /// Navigation-mode keys in Files (yazi's, mostly). False: not a Files key.
  func filesKey(_ key: String, deleting: Bool) -> Bool {
    switch key {
    case "h", "-": goUp()
    case "l", "o": openSelectedFile()
    case "x": clipFile(cut: true)
    case "y": clipFile(cut: false)
    case "p", "P": pasteFiles()
    case "d":
      if deleting {
        trashSelected()
      } else if selectedFile != nil {
        pendingD = true
        updateHints()
      } else {
        NSSound.beep()
      }
    case "D": trashSelected()
    case "u": undoTrash()
    case "r": startFileRename()
    case "a": enter(.creatingFile, text: "", placeholder: "new-file.md, or folder/")
    case ".":
      showHidden.toggle()
      let keep = selectedFile?.name
      filter()
      if let keep { selectFile(keep) }
      toast(showHidden ? "Showing hidden files" : "Hiding hidden files")
    case "~": cd(URL(fileURLWithPath: NSHomeDirectory()))
    case "c": copyPath()
    case "O": revealInFinder()
    case "z": setNormal(false)  // the search covers zoxide's folders
    case "s": NSSound.beep()  // save section: tabs only
    default: return false
    }
    return true
  }

  /// ⌘-keys in Files. False: not a Files key.
  func filesCommand(_ keyCode: UInt16) -> Bool {
    switch keyCode {
    case 126: goUp()  // ⌘↑, as in Finder
    case 125: openSelectedFile()  // ⌘↓
    case 31: revealInFinder()  // ⌘O
    case 45: startFileRename()  // ⌘N
    case 51:  // ⌘⌫
      guard normal || field.stringValue.isEmpty else { return false }
      trashSelected()
    case 1, 5: NSSound.beep()  // ⌘S ⌘G: tabs only
    default: return false
    }
    return true
  }

  func fileHints() -> [(String, String)] {
    let entry = selectedFile
    var keys: [(String, String)] = []
    if normal, pendingD { return [("d", "again: move to Trash")] }
    if normal {
      if let entry {
        keys = [("l", entry.isDir ? "open folder" : "open"), ("h", "up")]
        keys += fileClip.isEmpty ? [("x", "cut"), ("y", "copy")] : [("p", "paste \(fileClip.count) here")]
        keys += [("dd", "trash"), ("r", "rename"), ("a", "new")]
      } else {
        keys = [("h", "up"), ("a", "new file")]
        if !fileClip.isEmpty { keys.append(("p", "paste \(fileClip.count) here")) }
      }
      keys.append(fileClip.isEmpty ? ("/", "search") : ("esc", "clear"))
    } else {
      if let entry {
        keys = [("↵", entry.isDir ? "open folder" : "open")]
        if field.stringValue.isEmpty { keys += [("←", "up")] + (entry.isDir ? [("→", "in")] : []) }
      } else {
        keys = [("⌘↑", "up")]
      }
      keys += [("⌘O", "show in Finder"), ("esc", "navigate")]
    }
    return keys
  }
}

// MARK: - Files preview (yazi's right column)

extension Controller {
  func buildPreview() {
    let divider = FadeLine(vertical: true)
    previewTitle.font = mono(14, .semibold)
    previewTitle.textColor = options.fg
    previewTitle.lineBreakMode = .byTruncatingMiddle
    previewMeta.font = mono(11)
    previewMeta.textColor = options.dim
    previewMeta.lineBreakMode = .byTruncatingTail
    previewImage.imageScaling = .scaleProportionallyDown
    previewImage.imageAlignment = .alignTop
    previewText.isEditable = false
    previewText.isSelectable = false
    previewText.drawsBackground = false
    previewText.textContainerInset = .zero
    previewText.textContainer?.lineFragmentPadding = 0
    // No wrapping: long lines are cut at the edge, like a terminal preview.
    previewText.textContainer?.widthTracksTextView = false
    previewText.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
    previewText.isHorizontallyResizable = false
    let clip = NSView()  // keeps the text inside the pane
    clip.wantsLayer = true
    clip.layer?.masksToBounds = true
    for view in [divider, previewTitle, previewMeta, clip] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      previewPane.addSubview(view)
    }
    for view in [previewImage, previewText] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      clip.addSubview(view)
    }
    NSLayoutConstraint.activate([
      divider.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor),
      divider.topAnchor.constraint(equalTo: previewPane.topAnchor),
      divider.bottomAnchor.constraint(equalTo: previewPane.bottomAnchor),
      divider.widthAnchor.constraint(equalToConstant: 1),
      previewTitle.topAnchor.constraint(equalTo: previewPane.topAnchor, constant: 16),
      previewTitle.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor, constant: 18),
      previewTitle.trailingAnchor.constraint(lessThanOrEqualTo: previewPane.trailingAnchor, constant: -18),
      previewMeta.topAnchor.constraint(equalTo: previewTitle.bottomAnchor, constant: 3),
      previewMeta.leadingAnchor.constraint(equalTo: previewTitle.leadingAnchor),
      previewMeta.trailingAnchor.constraint(lessThanOrEqualTo: previewPane.trailingAnchor, constant: -18),
      clip.topAnchor.constraint(equalTo: previewMeta.bottomAnchor, constant: 12),
      clip.leadingAnchor.constraint(equalTo: previewTitle.leadingAnchor),
      clip.trailingAnchor.constraint(equalTo: previewPane.trailingAnchor, constant: -18),
      clip.bottomAnchor.constraint(equalTo: previewPane.bottomAnchor, constant: -12),
      previewImage.topAnchor.constraint(equalTo: clip.topAnchor),
      previewImage.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      previewImage.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
      previewImage.heightAnchor.constraint(lessThanOrEqualTo: clip.heightAnchor),
      previewText.topAnchor.constraint(equalTo: clip.topAnchor),
      previewText.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      previewText.widthAnchor.constraint(equalToConstant: 2000),
      previewText.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
    ])
  }

  func showPreviewText(_ text: String, mono code: Bool) {
    previewImage.isHidden = true
    previewImage.image = nil
    previewText.isHidden = false
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byClipping
    style.lineSpacing = code ? 2 : 4
    previewText.textStorage?.setAttributedString(
      NSAttributedString(
        string: text,
        attributes: [
          .font: mono(12),
          .foregroundColor: code ? options.fg.withAlphaComponent(0.85) : options.dim, .paragraphStyle: style,
        ]))
  }

  func showPreviewImage(_ image: NSImage?) {
    previewText.isHidden = true
    previewImage.isHidden = image == nil
    previewImage.image = image
  }

  /// The first lines of a text file; nil for anything that isn't text.
  func textHead(_ url: URL, size: Int64) -> String? {
    guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else { return size == 0 ? "" : nil }
    defer { try? handle.close() }
    let data = handle.readData(ofLength: 12_000)
    if data.contains(0) { return nil }
    // UTF-8 (the read may end inside a character: allow up to 3 bytes off the end).
    guard var text = (0...3).lazy.compactMap({ String(data: data.dropLast($0), encoding: .utf8) }).first
    else { return nil }
    text = text.replacingOccurrences(of: "\t", with: "  ")
    return text.split(separator: "\n", maxSplits: 80, omittingEmptySubsequences: false).prefix(80).joined(separator: "\n")
  }

  func updatePreview() {
    previewGeneration += 1
    let generation = previewGeneration
    guard let entry = selectedFile else {
      previewTitle.stringValue = tildePath(cwd.path)
      previewMeta.stringValue = ""
      showPreviewText("", mono: false)
      return
    }
    previewTitle.stringValue = entry.name + (entry.isDir ? "/" : "")
    let kind = (try? entry.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription ?? ""
    let when = shortDate(entry.modified)
    if entry.isDir {
      let inside = (try? FileManager.default.contentsOfDirectory(at: entry.url, includingPropertiesForKeys: fileKeys)) ?? []
      let list = inside.compactMap { fileEntry($0) }.filter { showHidden || !$0.hidden }.sorted(by: fileOrder)
      previewMeta.stringValue = [kind, "\(list.count) \(list.count == 1 ? "item" : "items")", when].filter { !$0.isEmpty }
        .joined(separator: "  ·  ")
      showPreviewText(
        list.isEmpty ? "Empty folder" : list.prefix(60).map { $0.name + ($0.isDir ? "/" : "") }.joined(separator: "\n"),
        mono: false)
      return
    }
    let size = ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
    previewMeta.stringValue = [kind, size, when].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    if let text = textHead(entry.url, size: entry.size) {
      showPreviewText(text.isEmpty ? "Empty file" : text, mono: !text.isEmpty)
      return
    }
    // Images, PDFs, documents, videos …: the thumbnail Quick Look makes; else the file's icon.
    showPreviewImage(NSWorkspace.shared.icon(forFile: entry.url.path))
    let scale = window.backingScaleFactor
    let request = QLThumbnailGenerator.Request(
      fileAt: entry.url, size: CGSize(width: 340, height: 420), scale: scale, representationTypes: .thumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
      guard let image = thumbnail?.nsImage else { return }
      DispatchQueue.main.async {
        if generation == self.previewGeneration { self.showPreviewImage(image) }
      }
    }
  }
}

// MARK: - Claude usage (⌘5): Claude Code's transcripts, summed up

/// One reply from Claude, from a transcript line's message.usage.
struct UsageEvent: Codable {
  let t: Double  // when (epoch seconds)
  let i: Int  // input tokens
  let o: Int  // output tokens (written by Claude)
  let w: Int  // cache writes
  let r: Int  // cache reads
  let m: String  // model id
  let p: String  // project folder (cwd)
  let s: String  // session id
  var total: Int { i + o + w + r }
}

/// What was read so far: how far into each transcript, and every reply by key.
/// Claude Code deletes transcripts after 30 days; the replies stay here.
struct UsageCache: Codable {
  var files: [String: Int] = [:]
  var events: [String: UsageEvent] = [:]  // "<message id>|<request id>" (streamed replies repeat)
}

let usageCachePath = NSHomeDirectory() + "/.local/state/island-mac/claude-usage.json"

/// Reads what is new in ~/.claude/projects/**/*.jsonl (whole lines only) into the
/// cache, saves it, and returns every reply, oldest first. Call off the main thread.
func loadUsage() -> [UsageEvent] {
  var cache =
    (try? JSONDecoder().decode(UsageCache.self, from: Data(contentsOf: URL(fileURLWithPath: usageCachePath))))
    ?? UsageCache()
  let fractional = ISO8601DateFormatter()
  fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  let plain = ISO8601DateFormatter()
  let needle = Data("\"usage\"".utf8)
  var changed = false
  let root = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/projects")
  if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) {
    for case let url as URL in walker where url.pathExtension == "jsonl" {
      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
      var start = cache.files[url.path] ?? 0
      if start > size { start = 0 }  // rewritten: read it again (the keys keep it from counting twice)
      guard size > start, let handle = try? FileHandle(forReadingFrom: url) else { continue }
      try? handle.seek(toOffset: UInt64(start))
      let data = handle.readDataToEndOfFile()
      try? handle.close()
      guard let end = data.lastIndex(of: 0x0A) else { continue }
      let whole = data[data.startIndex...end]
      cache.files[url.path] = start + whole.count
      changed = true
      for line in whole.split(separator: 0x0A) where line.range(of: needle) != nil {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
          let message = object["message"] as? [String: Any], let usage = message["usage"] as? [String: Any],
          let model = message["model"] as? String, model != "<synthetic>",
          let stamp = object["timestamp"] as? String, let date = fractional.date(from: stamp) ?? plain.date(from: stamp)
        else { continue }
        func n(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let key = "\(message["id"] as? String ?? stamp)|\(object["requestId"] as? String ?? "")"
        cache.events[key] = UsageEvent(
          t: date.timeIntervalSince1970, i: n("input_tokens"), o: n("output_tokens"),
          w: n("cache_creation_input_tokens"), r: n("cache_read_input_tokens"), m: model,
          p: object["cwd"] as? String ?? "", s: object["sessionId"] as? String ?? "")
      }
    }
  }
  if changed, let data = try? JSONEncoder().encode(cache) {
    try? FileManager.default.createDirectory(
      atPath: (usageCachePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? data.write(to: URL(fileURLWithPath: usageCachePath), options: .atomic)
  }
  return cache.events.values.sorted { $0.t < $1.t }
}

/// 14_532_000 -> "14.5M", 123_400_000 -> "123M", 74_112 -> "74K".
func tokenCount(_ n: Int) -> String {
  let v = Double(n)
  func f(_ x: Double, _ unit: String) -> String { x < 10 ? String(format: "%.1f%@", x, unit) : String(format: "%.0f%@", x, unit) }
  if v >= 1e9 { return f(v / 1e9, "B") }
  if v >= 1e6 { return f(v / 1e6, "M") }
  if v >= 1e3 { return f(v / 1e3, "K") }
  return "\(n)"
}

/// "claude-opus-5-5" -> "Opus 5.5", "claude-3-5-sonnet-20241022" -> "3.5 Sonnet".
func modelName(_ id: String) -> String {
  var words: [String] = []
  var digits: [String] = []
  for part in id.split(separator: "-").map(String.init) where part != "claude" && !(part.count == 8 && Int(part) != nil) {
    if Int(part) != nil {
      digits.append(part)
    } else {
      if !digits.isEmpty { words.append(digits.joined(separator: ".")); digits = [] }
      words.append(part.capitalizedFirst)
    }
  }
  if !digits.isEmpty { words.append(digits.joined(separator: ".")) }
  return words.joined(separator: " ")
}

/// A thin rounded bar: a track and a filled part.
final class Meter: NSView {
  var fraction: CGFloat
  let color: NSColor
  init(_ fraction: CGFloat, _ color: NSColor, height: CGFloat = 6) {
    self.fraction = min(max(fraction, 0), 1)
    self.color = color
    super.init(frame: .zero)
    heightAnchor.constraint(equalToConstant: height).isActive = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draw(_ dirtyRect: NSRect) {
    let r = bounds.height / 2
    options.fg.withAlphaComponent(0.08).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
    guard fraction > 0 else { return }
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(bounds.width * fraction, bounds.height), height: bounds.height), xRadius: r, yRadius: r).fill()
  }
}

/// Segments side by side in one bar (the token mix).
final class SegmentBar: NSView {
  let parts: [(CGFloat, NSColor)]
  init(_ parts: [(CGFloat, NSColor)]) {
    self.parts = parts
    super.init(frame: .zero)
    heightAnchor.constraint(equalToConstant: 10).isActive = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draw(_ dirtyRect: NSRect) {
    NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).addClip()
    var x: CGFloat = 0
    let total = max(parts.reduce(0) { $0 + $1.0 }, 1)
    for (value, color) in parts {
      let w = max(bounds.width * value / total, value > 0 ? 3 : 0)
      color.setFill()
      NSRect(x: x, y: 0, width: w, height: bounds.height).fill()
      x += w + 2
    }
  }
}

/// Tokens per day: one bar a day, today in the accent, the day's number below; hover for the total.
final class DayChart: NSView {
  let days: [(label: String, total: Int, tip: String)]
  init(_ days: [(label: String, total: Int, tip: String)]) {
    self.days = days
    super.init(frame: .zero)
    heightAnchor.constraint(equalToConstant: 160).isActive = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { false }
  override func draw(_ dirtyRect: NSRect) {
    removeAllToolTips()
    guard !days.isEmpty else { return }
    let top = CGFloat(days.map(\.total).max() ?? 1)
    let gap: CGFloat = 8
    let w = (bounds.width - gap * CGFloat(days.count - 1)) / CGFloat(days.count)
    let base: CGFloat = 20
    for (n, day) in days.enumerated() {
      let x = CGFloat(n) * (w + gap)
      let h = top > 0 ? max((bounds.height - base - 4) * CGFloat(day.total) / top, day.total > 0 ? 3 : 1) : 1
      let today = n == days.count - 1
      (today ? options.accent : options.accent.withAlphaComponent(0.5)).setFill()
      NSBezierPath(roundedRect: NSRect(x: x, y: base, width: w, height: h), xRadius: 3, yRadius: 3).fill()
      let label = NSAttributedString(
        string: day.label, attributes: [.font: mono(11), .foregroundColor: today ? options.fg : options.dim])
      label.draw(at: NSPoint(x: x + (w - label.size().width) / 2, y: 2))
      addToolTip(NSRect(x: x, y: 0, width: w, height: bounds.height), owner: day.tip as NSString, userData: nil)
    }
  }
}

extension Controller {
  /// ⌘5 again: read the logs anew.
  func reloadUsage() {
    usageEvents = nil
    renderUsage()
  }

  func openInFiles(_ path: String) {
    setView(filesView)
    cd(URL(fileURLWithPath: path))
  }

  @objc func projectClicked(_ sender: NSButton) {
    if let path = sender.identifier?.rawValue, !path.isEmpty { openInFiles(path) }
  }

  /// A vertical stack whose views all take its full width (inside its insets).
  func fillWidth(_ stack: NSStackView) {
    for view in stack.arrangedSubviews {
      view.widthAnchor.constraint(
        equalTo: stack.widthAnchor, constant: -(stack.edgeInsets.left + stack.edgeInsets.right)
      ).isActive = true
    }
  }

  /// A rounded panel with a small title, its content stacked below.
  func usageCard(_ title: String, _ views: [NSView]) -> NSView {
    let card = NSView()
    card.wantsLayer = true
    card.layer?.cornerRadius = 10
    card.layer?.backgroundColor =
      (options.glass ? options.fg.withAlphaComponent(0.05) : (options.alt ?? options.sel.withAlphaComponent(0.4))).cgColor
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .width
    stack.spacing = 10
    stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
    if !title.isEmpty { stack.addArrangedSubview(label(title, size: 12, color: options.dim)) }
    for view in views { stack.addArrangedSubview(view) }
    fillWidth(stack)
    stack.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      stack.topAnchor.constraint(equalTo: card.topAnchor),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor),
    ])
    return card
  }

  /// A figure: its icon and label, the number large, a bar, a line below.
  func statCard(_ symbol: String, _ title: String, _ value: String, _ color: NSColor, _ fraction: CGFloat, _ sub: String, tip: String)
    -> NSView
  {
    let head = NSStackView()
    head.orientation = .horizontal
    head.spacing = 7
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    icon.contentTintColor = color
    head.addArrangedSubview(icon)
    head.addArrangedSubview(label(title, size: 12, color: options.dim))
    let big = label(value, size: 28, weight: .bold, color: color)
    let line = label(sub, size: 12, color: options.dim)
    line.lineBreakMode = .byTruncatingTail
    let card = usageCard("", [head, big, Meter(fraction, color, height: 4), line])
    card.toolTip = tip
    return card
  }

  /// "name ━━━━━━━━━━━ 258M": a name (a button when it opens something), a bar, a number.
  func barLine(_ name: String, _ value: String, _ fraction: CGFloat, _ color: NSColor, nameWidth: CGFloat, path: String? = nil, tip: String? = nil)
    -> NSView
  {
    let title: NSView
    if let path {
      let button = NSButton()
      button.isBordered = false
      button.alignment = .left
      button.attributedTitle = NSAttributedString(string: name, attributes: [.font: mono(13), .foregroundColor: options.fg])
      button.identifier = NSUserInterfaceItemIdentifier(path)
      button.toolTip = tildePath(path) + "   ·   click to open in Files"
      button.target = self
      button.action = #selector(projectClicked(_:))
      (button.cell as? NSButtonCell)?.lineBreakMode = .byTruncatingTail
      title = button
    } else {
      title = label(name, size: 13, color: options.fg)
    }
    let number = label(value, size: 13, color: options.dim)
    number.alignment = .right
    let meter = Meter(fraction, color, height: 8)
    meter.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let row = NSStackView(views: [title, meter, number])
    row.orientation = .horizontal
    row.distribution = .fill
    row.spacing = 12
    title.widthAnchor.constraint(equalToConstant: nameWidth).isActive = true
    number.widthAnchor.constraint(equalToConstant: 56).isActive = true
    row.toolTip = tip
    return row
  }

  /// Builds the dashboard from the cached replies (reading the logs first when needed).
  func renderUsage() {
    usagePane.subviews.forEach { $0.removeFromSuperview() }
    guard let events = usageEvents else {
      let wait = label("Reading Claude Code’s logs…", size: 13, color: options.dim)
      wait.translatesAutoresizingMaskIntoConstraints = false
      usagePane.addSubview(wait)
      NSLayoutConstraint.activate([
        wait.centerXAnchor.constraint(equalTo: usagePane.centerXAnchor),
        wait.centerYAnchor.constraint(equalTo: usagePane.centerYAnchor),
      ])
      setCount("")
      if !usageLoading {
        usageLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
          let loaded = loadUsage()
          DispatchQueue.main.async {
            self.usageEvents = loaded
            self.usageLoading = false
            if self.view == usageView { self.renderUsage() }
          }
        }
      }
      return
    }

    let cal = Calendar.current
    let now = Date()
    let today = cal.startOfDay(for: now)
    let day = { (offset: Int) in cal.date(byAdding: .day, value: offset, to: today)!.timeIntervalSince1970 }
    let month = events.filter { $0.t >= day(-29) }
    let todays = events.filter { $0.t >= day(0) }
    let week = events.filter { $0.t >= day(-6) }
    func sum(_ list: [UsageEvent], _ part: (UsageEvent) -> Int = { $0.total }) -> Int { list.reduce(0) { $0 + part($1) } }

    // The 5-hour blocks: one starts on the hour of the first reply after the last block ended.
    var blockStart = 0.0
    var blockEnd = 0.0
    var blockTotal = 0
    for e in events {
      if e.t >= blockEnd {
        blockStart = floor(e.t / 3600) * 3600
        blockEnd = blockStart + 5 * 3600
        blockTotal = 0
      }
      blockTotal += e.total
    }
    let blockActive = blockEnd > now.timeIntervalSince1970
    let clock = DateFormatter()
    clock.dateFormat = "HH:mm"
    let left = Int(blockEnd - now.timeIntervalSince1970) / 60

    let dayLabel = DateFormatter()
    dayLabel.dateFormat = "d MMM"
    let days: [(label: String, total: Int, tip: String)] = (0..<14).map { n in
      let from = day(n - 13)
      let to = day(n - 12)
      let total = sum(events.filter { $0.t >= from && $0.t < to })
      let date = Date(timeIntervalSince1970: from)
      return ("\(cal.component(.day, from: date))", total, "\(dayLabel.string(from: date))   ·   \(tokenCount(total)) tokens")
    }
    let busiest = (7..<14).max { days[$0].total < days[$1].total }.map { n -> String in
      let date = Date(timeIntervalSince1970: day(n - 13))
      return "busiest: \(dayLabel.string(from: date)), \(tokenCount(days[n].total))"
    }

    let input = sum(month) { $0.i + $0.w + $0.r }
    let hit = input > 0 ? Double(sum(month) { $0.r }) / Double(input) : 0
    let monthTotal = max(sum(month), 1)

    let match = { (text: String) in self.tokens.allSatisfy { folded(text).contains($0) } }
    var byModel: [String: Int] = [:]
    var byProject: [String: Int] = [:]
    for e in month {
      byModel[e.m, default: 0] += e.total
      byProject[e.p, default: 0] += e.total
    }
    let models = byModel.sorted { $0.value > $1.value }.filter { match(modelName($0.key) + " " + $0.key) }
    let projects = byProject.sorted { $0.value > $1.value }.filter { match($0.key) }
    usageProjectsShown = projects.map(\.key)
    let topModel = CGFloat(models.first?.value ?? 1)
    let topProject = CGFloat(projects.first?.value ?? 1)
    let colors = [options.accent] + options.palette

    let stats = NSStackView(views: [
      statCard(
        "calendar", "Today", tokenCount(sum(todays)), options.accent, 1,
        "\(Set(todays.map(\.s)).count) sessions   ·   \(tokenCount(sum(todays) { $0.o })) written by Claude",
        tip: "All tokens today, cache reads included"),
      statCard(
        "clock", "This 5-hour block", blockActive ? tokenCount(blockTotal) : "—", hue(2),
        blockActive ? CGFloat(5 * 60 - left) / 300 : 0,
        blockActive
          ? "\(clock.string(from: Date(timeIntervalSince1970: blockStart)))–\(clock.string(from: Date(timeIntervalSince1970: blockEnd)))   ·   resets in \(left / 60)h \(left % 60)m"
          : "no block running",
        tip: "Claude's usage windows run 5 hours from the first message. The bar is the time used."),
      statCard(
        "bolt", "Last 7 days", tokenCount(sum(week)), hue(0), CGFloat(sum(week)) / CGFloat(monthTotal),
        busiest ?? "",
        tip: "The bar is the share of the last 30 days"),
      statCard(
        "cylinder.split.1x2", "Cache hits", String(format: "%.1f%%", hit * 100), options.green ?? hue(1), CGFloat(hit),
        "of the input came from the cache", tip: "Cache reads ÷ all input tokens, last 30 days"),
    ])
    stats.orientation = .horizontal
    stats.distribution = .fillEqually
    stats.alignment = .top
    stats.spacing = 12

    let chart = usageCard("Tokens per day · last 14 days", [DayChart(days)])
    let modelCard = usageCard(
      "By model · 30 days",
      models.isEmpty
        ? [label("No model matches.", size: 13, color: options.dim)]
        : models.prefix(5).enumerated().map { n, m in
          barLine(modelName(m.key), tokenCount(m.value), CGFloat(m.value) / topModel, colors[n % colors.count], nameWidth: 120, tip: m.key)
        })
    let projectCard = usageCard(
      "By project · 30 days",
      projects.isEmpty
        ? [label("No project matches.", size: 13, color: options.dim)]
        : projects.prefix(7).enumerated().map { n, p in
          barLine(
            p.key.isEmpty ? "(unknown)" : (p.key as NSString).lastPathComponent, tokenCount(p.value), CGFloat(p.value) / topProject,
            colors[n % colors.count], nameWidth: 220, path: p.key)
        })
    let mixParts: [(String, Int, NSColor)] = [
      ("Cache reads", sum(month) { $0.r }, options.green ?? hue(1)),
      ("Cache writes", sum(month) { $0.w }, hue(2)),
      ("Written by Claude", sum(month) { $0.o }, hue(3)),
      ("New input", sum(month) { $0.i }, hue(0)),
    ]
    var mixViews: [NSView] = [SegmentBar(mixParts.map { (CGFloat($0.1), $0.2) })]
    for (name, value, color) in mixParts {
      let dot = NSView()
      dot.wantsLayer = true
      dot.layer?.backgroundColor = color.cgColor
      dot.layer?.cornerRadius = 2
      dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
      dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
      let share = String(format: "%.1f%%", Double(value) * 100 / Double(monthTotal))
      let number = label("\(tokenCount(value))   \(share)", size: 13, color: options.dim)
      number.alignment = .right
      let row = NSStackView(views: [dot, label(name, size: 13, color: options.fg), number])
      row.orientation = .horizontal
      row.spacing = 8
      row.distribution = .fill
      number.setContentHuggingPriority(.defaultLow, for: .horizontal)
      mixViews.append(row)
    }
    let mixCard = usageCard("Where the tokens go · 30 days", mixViews)

    func pair(_ a: NSView, _ b: NSView) -> NSView {
      let row = NSStackView(views: [a, b])
      row.orientation = .horizontal
      row.distribution = .fill
      row.alignment = .top
      row.spacing = 12
      a.widthAnchor.constraint(equalTo: b.widthAnchor, multiplier: 1.5).isActive = true
      a.heightAnchor.constraint(equalTo: b.heightAnchor).isActive = true
      return row
    }
    let page = NSStackView(views: [stats, pair(chart, modelCard), pair(projectCard, mixCard)])
    page.orientation = .vertical
    page.alignment = .width
    page.spacing = 12
    page.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
    fillWidth(page)
    page.translatesAutoresizingMaskIntoConstraints = false
    usagePane.addSubview(page)
    NSLayoutConstraint.activate([
      page.leadingAnchor.constraint(equalTo: usagePane.leadingAnchor),
      page.trailingAnchor.constraint(equalTo: usagePane.trailingAnchor),
      page.topAnchor.constraint(equalTo: usagePane.topAnchor),
    ])
    setCount("\(month.count) replies · 30 days")
  }
}

// MARK: - Themes view (⌘6)

extension Controller {
  func browseThemes() {
    let hits = themes.indices.filter { i in
      tokens.allSatisfy { folded(themes[i].title + " " + themes[i].name + " " + themes[i].ghostty).contains($0) }
    }
    items.append(.header("Themes"))
    items += hits.map { .theme($0) }
    if hits.isEmpty { items.append(.message("No theme matches “\(field.stringValue)”.")) }
    setCount("\(themes.count) themes")
  }

  var activeThemeRow: Int? {
    items.firstIndex { if case .theme(let i) = $0 { return themes[i].name == currentThemeName }; return false }
  }

  /// A theme drawn in its own colours: its background, its name in its foreground,
  /// a line of "code" and its palette as dots.
  func themeCard(_ theme: Theme) -> NSView {
    let cell = NSView()
    let card = NSView()
    card.wantsLayer = true
    let bg = theme.paint("BG") ?? .black
    let fg = theme.paint("FG") ?? .white
    let dim = theme.paint("FG_DIM") ?? fg
    let accent = theme.paint("ACCENT") ?? fg
    card.layer?.backgroundColor = bg.cgColor
    card.layer?.cornerRadius = 9
    card.layer?.borderWidth = 1
    card.layer?.borderColor = (theme.paint("BG_HIGHLIGHT") ?? dim).cgColor

    let name = NSMutableAttributedString(
      string: theme.title, attributes: [.font: mono(14, .bold), .foregroundColor: fg])
    if theme.name == currentThemeName {
      name.append(NSAttributedString(string: "   ● in use", attributes: [.font: mono(11, .semibold), .foregroundColor: accent]))
    }
    let title = NSTextField(labelWithAttributedString: name)
    // A line of "code" in the theme's colours.
    let code = NSMutableAttributedString()
    for (word, key) in [("func ", "IRIS"), ("portal", "ACCENT"), ("(", "FG_DIM"), ("\"tabs\"", "GREEN"), (", ", "FG_DIM"), ("42", "GOLD"), (")", "FG_DIM"), ("  // ", "FG_MUTED"), (theme.ghostty, "FG_MUTED")] {
      code.append(NSAttributedString(string: word, attributes: [.font: mono(11.5), .foregroundColor: theme.paint(key) ?? dim]))
    }
    let sample = NSTextField(labelWithAttributedString: code)
    sample.lineBreakMode = .byTruncatingTail
    let dots = NSStackView()
    dots.orientation = .horizontal
    dots.spacing = 6
    for key in ["ACCENT", "IRIS", "FOAM", "GREEN", "GOLD", "ROSE", "LOVE"] {
      guard let c = theme.paint(key) else { continue }
      let dot = NSView()
      dot.wantsLayer = true
      dot.layer?.backgroundColor = c.cgColor
      dot.layer?.cornerRadius = 6
      dot.widthAnchor.constraint(equalToConstant: 12).isActive = true
      dot.heightAnchor.constraint(equalToConstant: 12).isActive = true
      dots.addArrangedSubview(dot)
    }
    for view in [card, title, sample, dots] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    cell.addSubview(card)
    for view in [title, sample, dots] as [NSView] { card.addSubview(view) }
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
      card.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
      card.topAnchor.constraint(equalTo: cell.topAnchor, constant: 6),
      card.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -6),
      title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      title.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
      sample.leadingAnchor.constraint(equalTo: title.leadingAnchor),
      sample.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
      sample.trailingAnchor.constraint(lessThanOrEqualTo: dots.leadingAnchor, constant: -16),
      dots.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      dots.centerYAnchor.constraint(equalTo: card.centerYAnchor),
    ])
    return cell
  }
}

// MARK: - Main

trace("process started")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
trace("app ready")

// An Edit menu so Cmd+A / Cmd+C / Cmd+V / Cmd+X work in the search field.
let menu = NSMenu()
let editItem = NSMenuItem()
let edit = NSMenu(title: "Edit")
edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
editItem.submenu = edit
menu.addItem(editItem)
app.mainMenu = menu

apps = scanApps()
trace("apps scanned: \(apps.count)")
let controller = Controller()
trace("window built")
NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
  controller.handleCommand(event) || controller.normalKey(event) ? nil : event
}
if options.snapshot == nil { controller.show() }
trace("window shown")

// Read the rows off the main thread (the producer may still be working), show
// them, then look up favicons and fill those in.
DispatchQueue.global(qos: .userInteractive).async {
  let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
  let parsed = parseRows(input)
  trace("stdin read: \(parsed.count) rows")
  DispatchQueue.main.async {
    rows = parsed
    controller.filter()
    controller.scrollToTop()
    trace("rows displayed")
    loadIcons {
      controller.iconsLoaded()
      trace("favicons displayed")
      if let path = options.capture {
        controller.press(ProcessInfo.processInfo.environment["ISLAND_PICKER_KEYS"] ?? "")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { controller.capture(to: path) }
      } else if let path = options.snapshot {
        let keys = ProcessInfo.processInfo.environment["ISLAND_PICKER_KEYS"] ?? ""
        if keys.isEmpty {
          controller.snapshot(to: path)
        } else {
          controller.press(keys)
          DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { controller.snapshot(to: path) }
        }
      }
    }
  }
}
app.run()
