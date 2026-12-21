// island-picker — native popup picker with favicons and grouped rows.
//
// Used by bin/island-chrome-tabs; built by bin/island-picker-build into
// ~/.local/state/island-mac/bin/island-picker.
//
// stdin : one row per line, TAB-separated:  <group id> <group label> <title> <url>
//         Consecutive rows with the same group id are shown under one header.
// stdout: the 0-based input index of the chosen row. Exit 1 when cancelled.
//
// The window opens immediately; rows are read from stdin in the background and
// favicons are filled in after that, so a slow producer never delays the popup.
//
// Favicons come from Chrome's local "Favicons" SQLite databases (opened
// read-only/immutable, so a running Chrome is not disturbed) — no network.
//
// Options: --bg --fg --dim --sel --accent <hex>   theme colours (default: system look)
//          --prompt <text>                        placeholder of the search field
//          --query <text>                         initial filter
//          --snapshot <file.png>                  render to a PNG and exit (for development)

import AppKit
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
  var snapshot: String?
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
    case "--snapshot": options.snapshot = value
    default: break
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

struct Row {
  let index: Int
  let group: String
  let label: String
  let title: String
  let url: String
  let shortURL: String
  let haystack: String
  var icon: NSImage?
}

func folded(_ s: String) -> String {
  s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}

func parseRows(_ input: String) -> [Row] {
  var parsed: [Row] = []
  for (index, line) in input.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
    let f = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
    guard f.count == 4 else { continue }
    var short = f[3]
    if let scheme = short.range(of: "://") { short = String(short[scheme.upperBound...]) }
    if short.hasSuffix("/") { short.removeLast() }
    parsed.append(
      Row(
        index: index, group: f[0], label: f[1], title: f[2].isEmpty ? short : f[2], url: f[3],
        shortURL: short, haystack: folded(f[2] + " " + f[3]), icon: nil))
  }
  return parsed
}

/// Filled in by `load()` once stdin has been read. Main thread only.
var rows: [Row] = []

// MARK: - Views

final class KeyPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

final class RowView: NSTableRowView {
  override func drawSelection(in dirtyRect: NSRect) {
    // Accent-tinted: a theme's own highlight colour is too close to its background.
    options.accent.withAlphaComponent(0.24).setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 7, yRadius: 7).fill()
  }
  override var isEmphasized: Bool {
    get { true }
    set {}
  }
  override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

enum Item {
  case header(String)
  case tab(Int)  // index into `rows`
}

final class Controller: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
  NSWindowDelegate
{
  let window: KeyPanel
  let field = NSTextField()
  let count = NSTextField(labelWithString: "")
  let table = NSTableView()
  let scroll = NSScrollView()
  var items: [Item] = []
  var tokens: [String] = []

  override init() {
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let visible = screen.visibleFrame
    let size = NSSize(width: min(820, visible.width - 80), height: min(540, visible.height - 80))
    let origin = NSPoint(
      x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.06)
    window = KeyPanel(
      contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .fullSizeContentView],
      backing: .buffered, defer: false)
    super.init()

    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.level = .floating
    window.hidesOnDeactivate = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.delegate = self

    // Background: the theme colour when given, else the system's frosted look.
    let root: NSView
    if let bg = options.bg {
      root = NSView()
      root.wantsLayer = true
      root.layer?.backgroundColor = bg.cgColor
      root.layer?.borderWidth = 1
      root.layer?.borderColor = options.sel.cgColor
      // Dark themes need the dark appearance for the caret and scrollers.
      let luminance = 0.2126 * bg.redComponent + 0.7152 * bg.greenComponent + 0.0722 * bg.blueComponent
      window.appearance = NSAppearance(named: luminance < 0.5 ? .darkAqua : .aqua)
    } else {
      let effect = NSVisualEffectView()
      effect.material = .popover
      effect.state = .active
      effect.wantsLayer = true
      root = effect
    }
    root.layer?.cornerRadius = 14
    root.layer?.masksToBounds = true
    window.contentView = root

    let glass = NSImageView()
    glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
    glass.contentTintColor = options.dim
    glass.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)

    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 20)
    field.textColor = options.fg
    field.placeholderAttributedString = NSAttributedString(
      string: options.prompt,
      attributes: [.foregroundColor: options.dim, .font: NSFont.systemFont(ofSize: 20)])
    field.cell?.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.delegate = self
    field.stringValue = options.query

    count.font = .systemFont(ofSize: 12)
    count.textColor = options.dim
    count.setContentHuggingPriority(.required, for: .horizontal)
    count.setContentCompressionResistancePriority(.required, for: .horizontal)

    let rule = NSView()
    rule.wantsLayer = true
    rule.layer?.backgroundColor = options.sel.cgColor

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

    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = table
    scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 6, right: 0)
    scroll.automaticallyAdjustsContentInsets = false

    for view in [glass, field, count, rule, scroll] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    NSLayoutConstraint.activate([
      glass.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
      glass.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 28),
      glass.widthAnchor.constraint(equalToConstant: 20),
      field.leadingAnchor.constraint(equalTo: glass.trailingAnchor, constant: 10),
      field.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
      field.trailingAnchor.constraint(equalTo: count.leadingAnchor, constant: -12),
      count.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
      count.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
      rule.topAnchor.constraint(equalTo: root.topAnchor, constant: 56),
      rule.heightAnchor.constraint(equalToConstant: 1),
      rule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      rule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: rule.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
    filter()
  }

  // MARK: Filtering and selection

  func filter() {
    tokens = folded(field.stringValue).split(separator: " ").map(String.init)
    items = []
    var shown = 0
    var group: String?
    for (i, row) in rows.enumerated() where tokens.allSatisfy({ row.haystack.contains($0) }) {
      if row.group != group {
        items.append(.header(row.label))
        group = row.group
      }
      items.append(.tab(i))
      shown += 1
    }
    count.stringValue =
      rows.isEmpty ? "" : shown == rows.count ? "\(shown) tabs" : "\(shown) of \(rows.count)"
    table.reloadData()
    move(from: -1, by: 1)
  }

  /// Favicons arrive after the rows are on screen: patch the image views of the
  /// rows that already exist (rows built later pick the icon up themselves).
  func iconsLoaded() {
    table.enumerateAvailableRowViews { rowView, row in
      guard row < self.items.count, case .tab(let i) = self.items[row], let image = rows[i].icon,
        let cell = rowView.view(atColumn: 0) as? NSView,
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

  func move(from start: Int, by step: Int) {
    var r = start + step
    while r >= 0, r < items.count {
      if case .tab = items[r] {
        table.selectRowIndexes([r], byExtendingSelection: false)
        // Keep the group header in view when landing on a group's first tab.
        if r == 1 {
          scrollToTop()
        } else {
          table.scrollRowToVisible(step < 0 ? r - 1 : r)
        }
        return
      }
      r += step
    }
  }

  func accept() {
    let r = table.selectedRow
    guard r >= 0, r < items.count, case .tab(let i) = items[r] else { return }
    print(rows[i].index)
    exit(0)
  }

  @objc func clicked() {
    guard table.clickedRow >= 0, case .tab = items[table.clickedRow] else { return }
    table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
    accept()
  }

  func controlTextDidChange(_ note: Notification) { filter() }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
      move(from: table.selectedRow, by: 1)
    case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
      move(from: table.selectedRow, by: -1)
    case #selector(NSResponder.insertNewline(_:)):
      accept()
    case #selector(NSResponder.cancelOperation(_:)):
      exit(1)
    default:
      return false
    }
    return true
  }

  func windowDidResignKey(_ note: Notification) {
    if options.snapshot == nil { exit(1) }
  }

  // MARK: Table

  func numberOfRows(in tableView: NSTableView) -> Int { items.count }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    if case .header = items[row] { return 30 }
    return 34
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    if case .tab = items[row] { return true }
    return false
  }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }

  /// `text` with every occurrence of a search token drawn in the accent colour.
  func highlighted(_ text: String, font: NSFont, color: NSColor, lineBreak: NSLineBreakMode)
    -> NSAttributedString
  {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = lineBreak
    let out = NSMutableAttributedString(
      string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    let ns = text as NSString
    for token in tokens {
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

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let cell = NSView()
    switch items[row] {
    case .header(let text):
      let label = NSTextField(
        labelWithAttributedString: NSAttributedString(
          string: text.uppercased(),
          attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: options.dim,
            .kern: 0.6,
          ]))
      label.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(label)
      NSLayoutConstraint.activate([
        label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
        label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -5),
      ])

    case .tab(let i):
      let tab = rows[i]
      let icon = NSImageView()
      icon.imageScaling = .scaleProportionallyUpOrDown
      if let image = tab.icon {
        icon.image = image
      } else {
        icon.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        icon.contentTintColor = options.dim
      }
      let title = NSTextField(
        labelWithAttributedString: highlighted(
          tab.title, font: .systemFont(ofSize: 14), color: options.fg, lineBreak: .byTruncatingTail))
      let url = NSTextField(
        labelWithAttributedString: highlighted(
          tab.shortURL, font: .systemFont(ofSize: 12), color: options.dim, lineBreak: .byTruncatingTail))
      title.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(490), for: .horizontal)
      title.setContentHuggingPriority(NSLayoutConstraint.Priority(240), for: .horizontal)
      url.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(500), for: .horizontal)
      url.setContentHuggingPriority(NSLayoutConstraint.Priority(260), for: .horizontal)
      for view in [icon, title, url] as [NSView] {
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(view)
      }
      NSLayoutConstraint.activate([
        icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
        icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        icon.widthAnchor.constraint(equalToConstant: 18),
        icon.heightAnchor.constraint(equalToConstant: 18),
        title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
        title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        url.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 16),
        url.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -20),
        url.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        url.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, multiplier: 0.36),
      ])
    }
    return cell
  }

  // MARK: Showing

  func show() {
    window.layoutIfNeeded()
    scrollToTop()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(field)
    NSApp.activate(ignoringOtherApps: true)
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

let controller = Controller()
trace("window built")
if options.snapshot == nil { controller.show() }
trace("window shown")

// Read the rows off the main thread (the producer may still be working), show
// them, then look up favicons and fill those in.
DispatchQueue.global(qos: .userInteractive).async {
  let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
  let parsed = parseRows(input)
  trace("stdin read: \(parsed.count) rows")
  DispatchQueue.main.async {
    if parsed.isEmpty { exit(1) }
    rows = parsed
    controller.filter()
    controller.scrollToTop()
    trace("rows displayed")
    DispatchQueue.global(qos: .userInitiated).async {
      let store = FaviconStore()
      trace("favicon databases opened")
      let icons = parsed.map { store.icon(for: $0.url) }
      trace("favicons looked up")
      DispatchQueue.main.async {
        for (i, icon) in icons.enumerated() { rows[i].icon = icon }
        controller.iconsLoaded()
        trace("favicons displayed")
        if let path = options.snapshot { controller.snapshot(to: path) }
      }
    }
  }
}
app.run()
