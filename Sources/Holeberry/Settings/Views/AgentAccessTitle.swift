import AppKit
import QuartzCore
import SwiftUI

struct AgentAccessTitle: View {
  let isOn: Bool

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.controlActiveState) private var controlActiveState
  @State private var sweepProgress: CGFloat = 0

  private var isDrifting: Bool {
    isOn && !reduceMotion && controlActiveState != .inactive
  }

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "sparkles")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(isOn ? AnyShapeStyle(restGradient) : AnyShapeStyle(Color.secondary))
        .accessibilityHidden(true)

      titleView
    }
    .onChange(of: isOn) { _, newValue in
      if newValue {
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: 0.95)) {
          sweepProgress = 1
        }
      } else {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
          sweepProgress = 0
        }
      }
    }
  }

  private var titleView: some View {
    let text = Text("Allow AI agents to use Holeberry")
    return ZStack(alignment: .leading) {
      text
        .foregroundStyle(Color.primary)
        .opacity(isOn ? 0 : 1)
        .accessibilityHidden(isOn)

      text
        .foregroundStyle(Color.clear)
        .overlay {
          GeometryReader { proxy in
            AgentTitleGradientLayer(
              colors: gradientColors,
              isOn: isOn,
              isRunning: isDrifting
            )
            .frame(width: proxy.size.width, height: proxy.size.height)
          }
          .mask(text)
          .accessibilityHidden(true)
        }
        .overlay {
          sweepBand
            .mask(text)
            .accessibilityHidden(true)
        }
        .opacity(isOn ? 1 : 0)
        .accessibilityHidden(!isOn)
    }
  }

  private var titleColors: [Color] {
    if colorScheme == .dark {
      return [ShimmerColor.blush, ShimmerColor.rose, ShimmerColor.lilac]
    }
    return [ShimmerColor.violet, ShimmerColor.magenta, ShimmerColor.raspberry]
  }

  private var restGradient: LinearGradient {
    LinearGradient(colors: titleColors, startPoint: .leading, endPoint: .trailing)
  }

  private var gradientColors: [CGColor] {
    let colors = titleColors.map { NSColor($0).cgColor }
    // Mirrored stops must repeat after exactly two widths.
    return [0, 1, 2, 1, 0, 1, 2, 1, 0].map { colors[$0] }
  }

  private var bandColors: [Color] {
    if colorScheme == .dark {
      return [
        Color.clear,
        ShimmerColor.rose.opacity(0.25),
        ShimmerColor.berry.opacity(0.95),
        Color.white.opacity(0.95),
        ShimmerColor.lilac.opacity(0.95),
        ShimmerColor.orchid.opacity(0.2),
        Color.clear
      ]
    }
    return [
      Color.clear,
      ShimmerColor.hotPink.opacity(0.3),
      ShimmerColor.hotPink.opacity(0.8),
      ShimmerColor.hotPink,
      ShimmerColor.hotPink.opacity(0.9),
      ShimmerColor.hotPink.opacity(0.35),
      Color.clear
    ]
  }

  private var sweepBand: some View {
    GeometryReader { proxy in
      let bandWidth = proxy.size.width * 0.46
      LinearGradient(colors: bandColors, startPoint: .leading, endPoint: .trailing)
        .frame(width: bandWidth, height: proxy.size.height + 8)
        .offset(x: -bandWidth + sweepProgress * (proxy.size.width + bandWidth), y: -4)
    }
  }
}

// Measured app + WindowServer (580x520 Settings): 8.7% at 15 fps, 5.9% off; 8-10 fps and mask-free were no cheaper.
private struct AgentTitleGradientLayer: NSViewRepresentable {
  let colors: [CGColor]
  let isOn: Bool
  let isRunning: Bool

  func makeNSView(context: Context) -> AgentGradientView { AgentGradientView() }

  func updateNSView(_ view: AgentGradientView, context: Context) {
    view.update(colors: colors, isOn: isOn, isRunning: isRunning)
  }
}

private final class AgentGradientView: NSView {
  private static let driftKey = "drift"
  private static let duration: CFTimeInterval = 8
  private let gradientLayer = CAGradientLayer()
  private var lastOn = false
  private var isPaused: Bool { gradientLayer.speed == 0 }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
    gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
    // An implicit animation never advances on a paused layer, so the old value would stay visible.
    gradientLayer.actions = ["colors": NSNull(), "bounds": NSNull(), "position": NSNull()]
    layer?.addSublayer(gradientLayer)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    let changed = gradientLayer.frame.width != width * 4
    gradientLayer.frame = CGRect(x: 0, y: 0, width: width * 4, height: bounds.height)
    guard changed && width > 0 && lastOn else { return }
    let paused = isPaused
    start(width: width)
    if paused { pause() }
  }

  func update(colors: [CGColor], isOn: Bool, isRunning: Bool) {
    gradientLayer.colors = colors
    let changed = isOn != lastOn
    lastOn = isOn
    if changed && isOn { start(width: bounds.width) }
    if isOn && isRunning {
      if isPaused { resume() }
    } else if !isPaused && (isOn || changed) {
      pause()
    }
  }

  private func start(width: CGFloat) {
    gradientLayer.speed = 1
    gradientLayer.timeOffset = 0
    gradientLayer.beginTime = 0
    let animation = CABasicAnimation(keyPath: "transform.translation.x")
    animation.fromValue = CGFloat.zero
    animation.toValue = -width * 2
    animation.duration = Self.duration
    animation.repeatCount = .infinity
    animation.timingFunction = CAMediaTimingFunction(name: .linear)
    animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
    animation.isRemovedOnCompletion = false
    gradientLayer.add(animation, forKey: Self.driftKey)
  }

  private func pause() {
    gradientLayer.timeOffset = gradientLayer.convertTime(CACurrentMediaTime(), from: nil)
    gradientLayer.speed = 0
  }

  private func resume() {
    let pausedTime = gradientLayer.timeOffset
    gradientLayer.speed = 1
    gradientLayer.timeOffset = 0
    gradientLayer.beginTime = 0
    gradientLayer.beginTime = gradientLayer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
  }
}

private enum ShimmerColor {
  static let violet = Color(.sRGB, red: 147 / 255, green: 51 / 255, blue: 234 / 255)
  static let magenta = Color(.sRGB, red: 176 / 255, green: 38 / 255, blue: 138 / 255)
  static let raspberry = Color(.sRGB, red: 214 / 255, green: 36 / 255, blue: 110 / 255)
  static let blush = Color(.sRGB, red: 253 / 255, green: 214 / 255, blue: 245 / 255)
  static let rose = Color(.sRGB, red: 240 / 255, green: 171 / 255, blue: 252 / 255)
  static let lilac = Color(.sRGB, red: 232 / 255, green: 214 / 255, blue: 255 / 255)
  static let berry = Color(.sRGB, red: 242 / 255, green: 123 / 255, blue: 201 / 255)
  static let orchid = Color(.sRGB, red: 192 / 255, green: 132 / 255, blue: 252 / 255)
  static let hotPink = Color(.sRGB, red: 255 / 255, green: 94 / 255, blue: 182 / 255)
}
