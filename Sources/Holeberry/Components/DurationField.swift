import AppKit

/// A duration entry field mimicking the macOS Clock app's Timer tab:
/// clickable h/min/s segments with unit captions, keyboard-adjustable.
/// Designed for use as an NSAlert.accessoryView.
final class DurationField: NSView {
  /// Actions produced by duration-field key handling.
  enum KeyEvent: Equatable, Sendable {
    case confirm
    case cancel
    case arrowLeft
    case arrowRight
    case arrowDown
    case arrowUp
    case digit(Int)
    case passthrough
  }

  // MARK: - Public API

  /// The currently selected duration in seconds.
  var duration: TimeInterval {
    get {
      DurationSegments(
        hours: state.values[0],
        minutes: state.values[1],
        seconds: state.values[2]
      ).totalSeconds
    }
    set {
      state.setSeconds(newValue)
      syncSegmentValues()
      onChange?(duration)
    }
  }

  /// Called whenever the user changes any segment.
  var onChange: ((TimeInterval) -> Void)?

  // MARK: - Constants

  private static let digitFontSize: CGFloat = 32
  static let unit: [String] = ["h", "min", "s"]

  // MARK: - Private state

  private var state: DurationInputState
  private let now: () -> Date
  private var segments: [SegmentView] = []

  // MARK: - Init

  init(initialDuration: TimeInterval = 5 * 60, now: @escaping () -> Date = { Date() }) {
    self.state = DurationInputState(seconds: initialDuration)
    self.now = now
    super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
    buildUI()
    syncActiveSegment()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var acceptsFirstResponder: Bool { true }

  override func becomeFirstResponder() -> Bool {
    guard super.becomeFirstResponder() else { return false }
    // Re-activate the default segment so the highlight is drawn reliably
    // when the field gains first responder status.
    state.select(1)
    syncActiveSegment()
    return true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // The accessory view is added to the alert's window hierarchy just
    // before runModal.  This is the earliest safe moment to become first
    // responder — calling makeFirstResponder earlier (in init or in
    // runDurationPicker) would fail because the view has no window yet.
    if window != nil {
      window?.makeFirstResponder(self)
    }
  }

  // MARK: - UI Building

  private func buildUI() {
    let digitFont = NSFont.monospacedDigitSystemFont(ofSize: Self.digitFontSize, weight: .regular)
    let row = NSStackView()
    row.orientation = .horizontal
    row.spacing = 0
    row.alignment = .lastBaseline

    for i in Self.unit.indices {
      let column = makeColumn(for: i, font: digitFont)
      row.addArrangedSubview(column)

      if i < Self.unit.count - 1 {
        let colon = NSTextField(labelWithString: ":")
        colon.font = digitFont
        colon.textColor = .labelColor
        colon.alignment = .center
        colon.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.addArrangedSubview(colon)
      }
    }

    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      row.centerXAnchor.constraint(equalTo: centerXAnchor),
      row.topAnchor.constraint(equalTo: topAnchor),
      row.bottomAnchor.constraint(equalTo: bottomAnchor),
      row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
      row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
    ])
  }

  private func makeColumn(for index: Int, font: NSFont) -> NSStackView {
    let segment = SegmentView(
      index: index,
      value: state.values[index],
      font: font
    ) { [weak self] in
      guard let self else { return }
      window?.makeFirstResponder(self)
      state.select(index)
      syncActiveSegment()
    }
    segments.append(segment)

    let caption = NSTextField(labelWithString: Self.unit[index])
    caption.font = .systemFont(ofSize: 11, weight: .medium)
    caption.textColor = .secondaryLabelColor
    caption.alignment = .center

    let col = NSStackView(views: [caption, segment])
    col.orientation = .vertical
    col.spacing = 2
    col.alignment = .centerX
    return col
  }

  // MARK: - Keyboard

  override func keyDown(with event: NSEvent) {
    switch Self.keyEvent(
      keyCode: event.keyCode,
      characters: event.charactersIgnoringModifiers
    ) {
    case .confirm:
      NSApp.stopModal(withCode: .alertFirstButtonReturn)
    case .cancel:
      NSApp.stopModal(withCode: .alertSecondButtonReturn)
    case .arrowLeft:
      moveActive(by: -1)
    case .arrowRight:
      moveActive(by: 1)
    case .arrowDown:
      adjust(by: -1)
    case .arrowUp:
      adjust(by: 1)
    case .digit(let digit):
      typeDigit(digit)
    case .passthrough:
      super.keyDown(with: event)  // Tab → buttons, etc.
    }
  }

  static func keyEvent(keyCode: UInt16, characters: String?) -> KeyEvent {
    switch keyCode {
    case 36:
      return .confirm
    case 53:
      return .cancel
    case 123:
      return .arrowLeft
    case 124:
      return .arrowRight
    case 125:
      return .arrowDown
    case 126:
      return .arrowUp
    default:
      if let characters,
        let digit = Int(characters),
        (0...9).contains(digit)
      {
        return .digit(digit)
      }
      return .passthrough
    }
  }

  private func moveActive(by delta: Int) {
    state.moveActive(by: delta)
    syncActiveSegment()
  }

  private func adjust(by delta: Int) {
    state.adjust(by: delta)
    syncSegmentValues()
    onChange?(duration)
  }

  private func typeDigit(_ digit: Int) {
    state.typeDigit(digit, now: now())
    syncSegmentValues()
    onChange?(duration)
    syncActiveSegment()
  }

  private func syncSegmentValues() {
    for index in segments.indices {
      segments[index].value = state.values[index]
    }
  }

  private func syncActiveSegment() {
    for index in segments.indices {
      segments[index].isActive = (index == state.activeIndex)
    }
  }

  // MARK: - Accessibility

  override func accessibilityChildren() -> [Any]? { segments }
  override func accessibilityRole() -> NSAccessibility.Role? { .group }
  override func accessibilityLabel() -> String? { "Duration" }
  override func accessibilityValue() -> Any? {
    DurationSegments(
      hours: state.values[0],
      minutes: state.values[1],
      seconds: state.values[2]
    ).accessibilityDescription
  }
}

// MARK: - Segment View

/// A single clickable, highlightable digit segment (e.g. the "15" in 00:15:00).
private final class SegmentView: NSView {
  let index: Int

  var value: Int {
    didSet {
      textField.stringValue = String(format: "%02d", value)
      setAccessibilityValue(String(value))
    }
  }

  var isActive = false {
    didSet { needsDisplay = true }
  }

  private let textField = NSTextField(labelWithString: "00")
  private let onSelect: () -> Void

  init(index: Int, value: Int, font: NSFont, onSelect: @escaping () -> Void) {
    self.index = index
    self.value = value
    self.onSelect = onSelect
    super.init(frame: .zero)

    textField.font = font
    textField.textColor = .labelColor
    textField.alignment = .center
    textField.stringValue = String(format: "%02d", value)
    textField.isEnabled = false  // prevent text editing; we own input

    addSubview(textField)
    textField.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      textField.topAnchor.constraint(equalTo: topAnchor),
      textField.bottomAnchor.constraint(equalTo: bottomAnchor)
    ])

    // Accessibility
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(DurationField.unit[index])
    setAccessibilityValue(String(value))
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var firstBaselineOffsetFromTop: CGFloat {
    textField.firstBaselineOffsetFromTop
  }

  override func draw(_ dirtyRect: NSRect) {
    guard isActive else { return }
    let highlightPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
    NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
    highlightPath.fill()
  }

  override func mouseDown(with event: NSEvent) {
    onSelect()
  }
}
