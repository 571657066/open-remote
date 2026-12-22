// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

import ApplicationServices
import Cocoa
import CoreGraphics
import QuartzCore

/// Native macOS permission companion bar docked directly below (or inside the
/// bottom edge of) the System Settings window.
///
/// Follows System Settings at 60fps across spaces/monitors, stays visible only
/// while System Settings is frontmost (or while dragging / celebrating grant),
/// exposes a tactile app-bundle DragTile for drag-and-drop into TCC lists, and
/// morphs into an animated green checkmark once granted.
@MainActor
final class PermissionGuidePanel: NSObject {
  enum Kind {
    case screen
    case input
    case fullDisk
  }

  static let shared = PermissionGuidePanel()

  private var panel: _DockedGuidePanel?
  private var kind: Kind = .screen
  private var trackTimer: Timer?
  private var pollTimer: Timer?
  private var activateObserver: NSObjectProtocol?
  private var autoCloseWork: DispatchWorkItem?
  private var finishing = false
  private var fadingOut = false
  private var isDragging = false
  private var seenSettings = false
  private var missingSettingsTicks = 0
  private var placedBelow: Bool?
  private var animatingUntil = Date.distantPast
  private var generation = 0

  private var reduceMotion: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  private var isZh: Bool {
    Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
  }

  func show(kind: Kind) {
    dismiss()
    self.kind = kind
    finishing = false
    fadingOut = false
    isDragging = false
    seenSettings = false
    missingSettingsTicks = 0
    placedBelow = nil
    animatingUntil = .distantPast
    generation += 1

    let appURL = Bundle.main.bundleURL
    let appName = isZh ? "开源远控" : "Open Remote"
    let p = _DockedGuidePanel(appURL: appURL, appName: appName, isZh: isZh)
    p.onClose = { [weak self] in self?.dismiss() }
    p.onRelaunch = { [weak self] in
      self?.dismiss()
      RemoteChannel.relaunchApp()
    }
    p.onDragChange = { [weak self] dragging in
      self?.isDragging = dragging
    }
    panel = p

    let track = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.trackSettingsWindow() }
    }
    RunLoop.main.add(track, forMode: .common)
    trackTimer = track

    let poll = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.pollStatus() }
    }
    RunLoop.main.add(poll, forMode: .common)
    pollTimer = poll

    activateObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.pollStatus()
        self?.trackSettingsWindow()
      }
    }

    let timeout = DispatchWorkItem { [weak self] in self?.dismiss() }
    autoCloseWork = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: timeout)

    trackSettingsWindow()
    pollStatus()
  }

  func dismiss() {
    generation += 1
    trackTimer?.invalidate()
    trackTimer = nil
    pollTimer?.invalidate()
    pollTimer = nil
    autoCloseWork?.cancel()
    autoCloseWork = nil
    if let observer = activateObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      activateObserver = nil
    }
    panel?.orderOut(nil)
    panel = nil
    finishing = false
    fadingOut = false
    isDragging = false
    seenSettings = false
    missingSettingsTicks = 0
    placedBelow = nil
  }

  private func pollStatus() {
    guard !finishing, let panel else { return }
    switch kind {
    case .input:
      if AXIsProcessTrusted() {
        completeWithCelebration()
      }
    case .fullDisk:
      if RemoteChannel.fullDiskAllowed {
        completeWithCelebration()
      }
    case .screen:
      if CGPreflightScreenCaptureAccess() {
        completeWithCelebration()
      } else if RemoteChannel.screenGrantedSinceLaunch {
        finishing = true
        pollTimer?.invalidate()
        pollTimer = nil
        panel.showRelaunchNeeded()
      }
    }
  }

  private func completeWithCelebration() {
    guard !finishing, let panel else { return }
    finishing = true
    pollTimer?.invalidate()
    pollTimer = nil
    panel.showGranted()
    let token = generation
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      guard let self, self.generation == token else { return }
      self.fadingOut = true
      self.panel?.setShown(false)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
        guard let self, self.generation == token else { return }
        self.dismiss()
      }
    }
  }

  private func trackSettingsWindow() {
    guard let panel, !fadingOut else { return }

    let settingsRunning = !NSRunningApplication.runningApplications(
      withBundleIdentifier: _SettingsWindow.bundleID
    ).isEmpty
    if settingsRunning {
      seenSettings = true
      missingSettingsTicks = 0
    } else if seenSettings {
      missingSettingsTicks += 1
      if missingSettingsTicks >= 30 {
        dismiss()
        return
      }
    }

    let settingsActive =
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == _SettingsWindow.bundleID
    guard (settingsActive || finishing || isDragging),
          let settingsFrame = _SettingsWindow.frame()
    else {
      panel.setShown(false)
      return
    }

    let preferredSize = _GuideCardView.size
    let inset: CGFloat = 14
    let gap: CGFloat = 10
    let width = min(preferredSize.width, max(320, settingsFrame.width - 2 * inset))
    let height = preferredSize.height

    let screen = NSScreen.screens.max { lhs, rhs in
      let li = lhs.frame.intersection(settingsFrame)
      let ri = rhs.frame.intersection(settingsFrame)
      return (li.width * li.height) < (ri.width * ri.height)
    }
    let visibleMinY = screen?.visibleFrame.minY ?? 0

    // Prefer docking directly below System Settings; slide inside bottom edge if tight.
    let belowY = settingsFrame.minY - gap - height
    let below = belowY >= visibleMinY
    let targetY = below ? belowY : settingsFrame.minY + inset
    let targetX = settingsFrame.maxX - inset - width
    let target = NSRect(x: targetX, y: targetY, width: width, height: height).integral

    if let previous = placedBelow, previous != below, panel.isVisible, !reduceMotion {
      animatingUntil = Date().addingTimeInterval(0.3)
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.3
        ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        panel.animator().setFrame(target, display: true)
      }
    } else if Date() >= animatingUntil, panel.frame != target {
      panel.setFrame(target, display: true)
    }

    placedBelow = below
    panel.setShown(true)
  }
}

// MARK: - System Settings Window Tracking

private enum _SettingsWindow {
  static let bundleID = "com.apple.systempreferences"

  static func frame() -> NSRect? {
    let pids = Set(
      NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .map(\.processIdentifier)
    )
    guard !pids.isEmpty,
          let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
          ) as? [[String: Any]]
    else {
      return nil
    }

    var best: CGRect?
    for window in list {
      guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
            pids.contains(pid),
            (window[kCGWindowLayer as String] as? Int) == 0,
            let dict = window[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
            rect.width > 300,
            rect.height > 200,
            (window[kCGWindowAlpha as String] as? Double ?? 1) > 0
      else {
        continue
      }
      if best == nil || (rect.width * rect.height) > (best!.width * best!.height) {
        best = rect
      }
    }
    guard let cgRect = best else { return nil }
    return appKitFrame(fromGlobalTopLeft: cgRect)
  }

  /// Multi-monitor safe conversion from CG global top-left bounds to AppKit coordinates.
  private static func appKitFrame(fromGlobalTopLeft rect: CGRect) -> NSRect {
    let entries: [(frame: NSRect, cgBounds: CGRect)] = NSScreen.screens.compactMap { screen in
      guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
        return nil
      }
      let displayID = CGDirectDisplayID(number.uint32Value)
      return (screen.frame, CGDisplayBounds(displayID))
    }
    if let matched = entries.max(by: { lhs, rhs in
      let li = lhs.cgBounds.intersection(rect)
      let ri = rhs.cgBounds.intersection(rect)
      return (li.width * li.height) < (ri.width * ri.height)
    }), !matched.cgBounds.intersection(rect).isEmpty {
      let localX = rect.minX - matched.cgBounds.minX
      let localY = rect.minY - matched.cgBounds.minY
      return NSRect(
        x: matched.frame.minX + localX,
        y: matched.frame.maxY - localY - rect.height,
        width: rect.width,
        height: rect.height
      )
    }
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
    return NSRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
  }
}

// MARK: - Panel & Views

private var _reduceMotion: Bool {
  NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
}

private func _resolvedCGColor(_ color: NSColor, in view: NSView) -> CGColor {
  var cg = color.cgColor
  view.effectiveAppearance.performAsCurrentDrawingAppearance {
    cg = color.cgColor
  }
  return cg
}

@MainActor
private final class _DockedGuidePanel: NSPanel {
  private let card: _GuideCardView
  private var shown = false

  init(appURL: URL, appName: String, isZh: Bool) {
    card = _GuideCardView(appURL: appURL, appName: appName, isZh: isZh)
    super.init(
      contentRect: NSRect(origin: .zero, size: _GuideCardView.size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    level = .floating
    isFloatingPanel = true
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    contentView = card
    animationBehavior = .none
    alphaValue = 0
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func setShown(_ on: Bool) {
    guard on != shown else { return }
    shown = on
    ignoresMouseEvents = !on
    if on {
      orderFrontRegardless()
      card.slideIn()
    }
    NSAnimationContext.runAnimationGroup(
      { ctx in
        ctx.duration = _reduceMotion ? 0.01 : (on ? 0.24 : 0.16)
        animator().alphaValue = on ? 1 : 0
      },
      completionHandler: { [weak self] in
        Task { @MainActor in
          if let self, !self.shown { self.orderOut(nil) }
        }
      }
    )
  }

  func showGranted() { card.showGranted() }
  func showRelaunchNeeded() { card.showRelaunchNeeded() }

  var onClose: () -> Void {
    get { card.onClose }
    set { card.onClose = newValue }
  }

  var onRelaunch: () -> Void {
    get { card.onRelaunch }
    set { card.onRelaunch = newValue }
  }

  var onDragChange: (Bool) -> Void {
    get { card.onDragChange }
    set { card.onDragChange = newValue }
  }
}

private final class _GuideCardView: NSView {
  static let size = NSSize(width: 500, height: 80)

  private let isZh: Bool
  private let appName: String
  private let badge = _DirectionBadge()
  private let titleField: NSTextField
  private let hintField: NSTextField
  private let tile: _DragTileView
  private let relaunchButton = NSButton()
  private let closeButton = NSButton()

  var onClose: () -> Void = {}
  var onRelaunch: () -> Void = {}
  var onDragChange: (Bool) -> Void = { _ in }

  init(appURL: URL, appName: String, isZh: Bool) {
    self.isZh = isZh
    self.appName = appName
    titleField = NSTextField(
      labelWithString: isZh ? "拖到上方列表中" : "Drag into the list above"
    )
    hintField = NSTextField(
      labelWithString: isZh ? "然后打开「\(appName)」开关。" : "Then turn on \(appName)."
    )
    tile = _DragTileView(appURL: appURL, appName: appName, isZh: isZh)
    super.init(frame: NSRect(origin: .zero, size: Self.size))

    wantsLayer = true
    layer?.cornerRadius = 20
    layer?.cornerCurve = .continuous
    layer?.borderWidth = 1 / (NSScreen.main?.backingScaleFactor ?? 2)
    layer?.masksToBounds = true

    titleField.font = .systemFont(ofSize: 15, weight: .semibold)
    titleField.textColor = .labelColor
    titleField.lineBreakMode = .byTruncatingTail
    addSubview(titleField)

    hintField.font = .systemFont(ofSize: 12)
    hintField.textColor = .secondaryLabelColor
    hintField.lineBreakMode = .byTruncatingTail
    addSubview(hintField)

    addSubview(badge)
    addSubview(tile)

    relaunchButton.title = isZh ? "立即重启生效" : "Reopen Now"
    relaunchButton.bezelStyle = .rounded
    relaunchButton.controlSize = .regular
    relaunchButton.target = self
    relaunchButton.action = #selector(relaunchTapped)
    relaunchButton.isHidden = true
    addSubview(relaunchButton)

    closeButton.image = NSImage(
      systemSymbolName: "xmark.circle.fill",
      accessibilityDescription: isZh ? "关闭" : "Close"
    )?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
    closeButton.isBordered = false
    closeButton.contentTintColor = .tertiaryLabelColor
    closeButton.toolTip = isZh ? "关闭" : "Close"
    closeButton.target = self
    closeButton.action = #selector(closeTapped)
    addSubview(closeButton)

    tile.onDragChange = { [weak self] dragging in
      self?.badge.setDragging(dragging)
      self?.onDragChange(dragging)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func layout() {
    super.layout()
    let h = bounds.height
    let w = bounds.width
    let tileW: CGFloat = w >= 460 ? 172 : 144
    let tileH: CGFloat = 48

    closeButton.frame = NSRect(x: w - 12 - 18, y: (h - 18) / 2, width: 18, height: 18)
    tile.frame = NSRect(
      x: closeButton.frame.minX - 10 - tileW,
      y: (h - tileH) / 2,
      width: tileW,
      height: tileH
    )

    let relaunchW: CGFloat = 116
    let relaunchH: CGFloat = 28
    relaunchButton.frame = NSRect(
      x: closeButton.frame.minX - 10 - relaunchW,
      y: (h - relaunchH) / 2,
      width: relaunchW,
      height: relaunchH
    )

    let cy = h / 2
    badge.frame = NSRect(x: 20, y: cy - 20, width: 40, height: 40)

    let textX = badge.frame.maxX + 14
    let trailingEdge: CGFloat
    if !tile.isHidden {
      trailingEdge = tile.frame.minX - 12
    } else if !relaunchButton.isHidden {
      trailingEdge = relaunchButton.frame.minX - 12
    } else {
      trailingEdge = w - 24
    }
    let textW = max(0, trailingEdge - textX)
    titleField.frame = NSRect(x: textX, y: cy, width: textW, height: 20)
    hintField.frame = NSRect(x: textX, y: cy - 18, width: textW, height: 16)
  }

  override func viewDidChangeEffectiveAppearance() {
    let bg = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(white: 0.16, alpha: 0.98)
        : NSColor(white: 0.985, alpha: 0.98)
    }
    let border = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(white: 1, alpha: 0.14)
        : NSColor(white: 0, alpha: 0.12)
    }
    layer?.backgroundColor = _resolvedCGColor(bg, in: self)
    layer?.borderColor = _resolvedCGColor(border, in: self)
    badge.refreshColor()
  }

  override func viewDidMoveToWindow() {
    viewDidChangeEffectiveAppearance()
  }

  @objc private func closeTapped() { onClose() }
  @objc private func relaunchTapped() { onRelaunch() }

  func slideIn() {
    guard !_reduceMotion, let layer else { return }
    let anim = CABasicAnimation(keyPath: "transform.translation.y")
    anim.fromValue = -10
    anim.toValue = 0
    anim.duration = 0.28
    anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    layer.add(anim, forKey: "slideIn")
  }

  func showGranted() {
    badge.showCheck()
    swapText(titleField, isZh ? "已完成" : "All set")
    swapText(hintField, isZh ? "\(appName) 已获得权限。" : "\(appName) has access.")
    tile.isEnabled = false
    closeButton.isHidden = true
    relaunchButton.isHidden = true
    hideTile()
  }

  func showRelaunchNeeded() {
    badge.showCheck()
    swapText(titleField, isZh ? "已开启，重启后生效" : "Enabled — reopen to apply")
    swapText(
      hintField,
      isZh ? "点击右侧按钮重启「\(appName)」。" : "Reopen \(appName) to finish."
    )
    tile.isEnabled = false
    relaunchButton.isHidden = false
    hideTile()
  }

  private func hideTile() {
    NSAnimationContext.runAnimationGroup(
      { ctx in
        ctx.duration = _reduceMotion ? 0.01 : 0.2
        tile.animator().alphaValue = 0
      },
      completionHandler: { [weak self] in
        Task { @MainActor in
          self?.tile.isHidden = true
          self?.needsLayout = true
        }
      }
    )
  }

  private func swapText(_ field: NSTextField, _ text: String) {
    if !_reduceMotion {
      let transition = CATransition()
      transition.type = .fade
      transition.duration = 0.2
      field.wantsLayer = true
      field.layer?.add(transition, forKey: "swap")
    }
    field.stringValue = text
  }
}

/// Circular accent badge with a gently bobbing upward arrow pointing toward the
/// System Settings list; morphs into a spring-popping green checkmark on grant.
private final class _DirectionBadge: NSView {
  private let arrow = CALayer()
  private let check = CAShapeLayer()
  private var done = false

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = 20
    layer?.cornerCurve = .continuous

    if let symbol = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 18, weight: .bold)) {
      let white = NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect)
        NSColor.white.set()
        rect.fill(using: .sourceAtop)
        return true
      }
      arrow.contents = white.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? white
      arrow.bounds = CGRect(origin: .zero, size: white.size)
      arrow.contentsGravity = .resizeAspect
    }
    arrow.position = CGPoint(x: 20, y: 20)
    arrow.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
    layer?.addSublayer(arrow)

    let path = CGMutablePath()
    path.move(to: CGPoint(x: 12.5, y: 20.5))
    path.addLine(to: CGPoint(x: 18, y: 14.5))
    path.addLine(to: CGPoint(x: 28, y: 26))
    check.path = path
    check.fillColor = nil
    check.strokeColor = NSColor.white.cgColor
    check.lineWidth = 3.2
    check.lineCap = .round
    check.lineJoin = .round
    check.strokeEnd = 0
    layer?.addSublayer(check)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidMoveToWindow() {
    guard window != nil, !done else { return }
    refreshColor()
    setDragging(false)
  }

  func setDragging(_ dragging: Bool) {
    guard !done, !_reduceMotion else { return }
    arrow.removeAllAnimations()
    let ease = CAMediaTimingFunction(name: .easeInEaseOut)
    func loop(_ keyPath: String, _ from: CGFloat, _ to: CGFloat, _ duration: CFTimeInterval) {
      let anim = CABasicAnimation(keyPath: keyPath)
      anim.fromValue = from
      anim.toValue = to
      anim.duration = duration
      anim.autoreverses = true
      anim.repeatCount = .infinity
      anim.timingFunction = ease
      arrow.add(anim, forKey: keyPath)
    }
    if dragging {
      loop("transform.scale", 0.94, 1.08, 0.9)
    } else {
      loop("transform.translation.y", -1.5, 3.5, 0.85)
      loop("transform.rotation.z", -4 * .pi / 180, 4 * .pi / 180, 1.7)
    }
  }

  func refreshColor() {
    layer?.backgroundColor = _resolvedCGColor(done ? .systemGreen : .controlAccentColor, in: self)
  }

  func showCheck() {
    done = true
    let fromColor = layer?.backgroundColor
    refreshColor()
    arrow.removeAllAnimations()
    check.strokeEnd = 1
    guard !_reduceMotion else {
      arrow.opacity = 0
      return
    }

    let recolor = CABasicAnimation(keyPath: "backgroundColor")
    recolor.fromValue = fromColor
    recolor.duration = 0.25
    layer?.add(recolor, forKey: "recolor")

    let fadeOut = CABasicAnimation(keyPath: "opacity")
    fadeOut.fromValue = 1
    fadeOut.toValue = 0
    fadeOut.duration = 0.15
    arrow.opacity = 0
    arrow.add(fadeOut, forKey: "out")

    let draw = CABasicAnimation(keyPath: "strokeEnd")
    draw.fromValue = 0
    draw.toValue = 1
    draw.duration = 0.3
    draw.beginTime = CACurrentMediaTime() + 0.1
    draw.fillMode = .backwards
    draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
    check.add(draw, forKey: "draw")

    let pop = CASpringAnimation(keyPath: "transform.scale")
    pop.fromValue = 0.85
    pop.toValue = 1
    pop.damping = 11
    pop.initialVelocity = 6
    pop.duration = pop.settlingDuration
    layer?.add(pop, forKey: "pop")
  }
}

/// Tactile app-bundle pill tile with app icon, display name, grabber grip,
/// hand cursors, and native NSDraggingSource for dropping into System Settings.
private final class _DragTileView: NSView, NSDraggingSource {
  var isEnabled = true
  var onDragChange: (Bool) -> Void = { _ in }

  private let appURL: URL
  private let icon: NSImage
  private let iconView: NSImageView
  private let nameField: NSTextField
  private let gripView = NSImageView()
  private var downEvent: NSEvent?
  private var dragged = false
  private var hovering = false { didSet { updateAppearance(animated: true) } }

  init(appURL: URL, appName: String, isZh: Bool) {
    self.appURL = appURL
    icon = NSWorkspace.shared.icon(forFile: appURL.path)
    iconView = NSImageView(image: icon)
    nameField = NSTextField(labelWithString: appName)
    super.init(frame: .zero)

    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.cornerCurve = .continuous
    layer?.borderWidth = 1 / (NSScreen.main?.backingScaleFactor ?? 2)

    addSubview(iconView)

    nameField.font = .systemFont(ofSize: 13, weight: .medium)
    nameField.textColor = .labelColor
    nameField.lineBreakMode = .byTruncatingTail
    addSubview(nameField)

    gripView.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
    gripView.contentTintColor = .tertiaryLabelColor
    addSubview(gripView)

    addTrackingArea(
      NSTrackingArea(
        rect: .zero,
        options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self
      )
    )
    toolTip = isZh ? "按住拖动到上方系统设置列表" : "Drag into the System Settings list above"
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func layout() {
    super.layout()
    let h = bounds.height
    iconView.frame = NSRect(x: 10, y: (h - 34) / 2, width: 34, height: 34)
    gripView.frame = NSRect(x: bounds.width - 10 - 15, y: (h - 15) / 2, width: 15, height: 15)
    nameField.frame = NSRect(
      x: 52,
      y: (h - 18) / 2,
      width: max(0, gripView.frame.minX - 52 - 4),
      height: 18
    )
  }

  private func updateAppearance(animated: Bool) {
    let fillAlpha: CGFloat = (hovering && isEnabled) ? 0.12 : 0.06
    let fillColor = _resolvedCGColor(NSColor.labelColor.withAlphaComponent(fillAlpha), in: self)
    let borderColor = _resolvedCGColor(NSColor.labelColor.withAlphaComponent(0.10), in: self)
    if animated, !_reduceMotion, let from = layer?.backgroundColor {
      let anim = CABasicAnimation(keyPath: "backgroundColor")
      anim.fromValue = from
      anim.duration = 0.12
      layer?.add(anim, forKey: "hover")
    }
    layer?.backgroundColor = fillColor
    layer?.borderColor = borderColor
  }

  override func viewDidChangeEffectiveAppearance() { updateAppearance(animated: false) }
  override func viewDidMoveToWindow() { updateAppearance(animated: false) }
  override func mouseEntered(with event: NSEvent) { hovering = true }
  override func mouseExited(with event: NSEvent) { hovering = false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    downEvent = event
    NSCursor.closedHand.set()
  }

  override func mouseDragged(with event: NSEvent) {
    guard isEnabled, !dragged, let down = downEvent else { return }
    let p0 = down.locationInWindow
    let p1 = event.locationInWindow
    guard hypot(p1.x - p0.x, p1.y - p0.y) > 3 else { return }
    dragged = true

    let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
    let size = NSSize(width: 64, height: 64)
    let origin = convert(p1, from: nil)
    item.setDraggingFrame(
      NSRect(
        x: origin.x - size.width / 2,
        y: origin.y - size.height / 2,
        width: size.width,
        height: size.height
      ),
      contents: icon
    )
    lift(up: true)
    onDragChange(true)
    beginDraggingSession(with: [item], event: down, source: self)
  }

  override func mouseUp(with event: NSEvent) {
    downEvent = nil
    NSCursor.openHand.set()
  }

  private func lift(up: Bool) {
    guard let layer else { return }
    let target: CGFloat = up ? 1.04 : 1
    let opacity: Float = up ? 0.45 : 1
    guard !_reduceMotion else {
      layer.transform = CATransform3DMakeScale(target, target, 1)
      layer.opacity = opacity
      return
    }
    let scale = CASpringAnimation(keyPath: "transform.scale")
    scale.fromValue = layer.presentation()?.value(forKeyPath: "transform.scale") ?? 1
    scale.toValue = target
    scale.damping = 14
    scale.stiffness = 260
    scale.mass = 1
    scale.duration = scale.settlingDuration
    layer.transform = CATransform3DMakeScale(target, target, 1)
    layer.add(scale, forKey: "lift")

    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = layer.presentation()?.opacity ?? 1
    fade.toValue = opacity
    fade.duration = 0.15
    layer.opacity = opacity
    layer.add(fade, forKey: "dim")
  }

  func draggingSession(
    _ session: NSDraggingSession,
    sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    .copy
  }

  func draggingSession(
    _ session: NSDraggingSession,
    endedAt screenPoint: NSPoint,
    operation: NSDragOperation
  ) {
    dragged = false
    downEvent = nil
    lift(up: false)
    onDragChange(false)
  }
}
