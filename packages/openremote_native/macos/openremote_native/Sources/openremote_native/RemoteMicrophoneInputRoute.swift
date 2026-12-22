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

import Foundation

/// Owns the temporary default input for all host sessions in this process. Main thread only.
final class RemoteMicrophoneInputRoute {
  static let shared = RemoteMicrophoneInputRoute(
    virtualInput: RemoteMicrophoneDevice.blackHoleUID,
    currentInput: RemoteMicrophoneDevice.defaultInputUID,
    selectInput: RemoteMicrophoneDevice.setDefaultInput)

  private enum Phase { case switching, active, restoring }
  private struct Route {
    let id = UUID()
    let previousInput: String
    var phase: Phase
  }

  private let virtualInput: String
  private let currentInput: () -> String?
  private let selectInput: (String) -> Bool
  private let schedule: (@escaping () -> Void) -> Void
  private var owners = Set<ObjectIdentifier>()
  private var route: Route?

  var hasPendingRestore: Bool { owners.isEmpty && route != nil }

  init(
    virtualInput: String, currentInput: @escaping () -> String?, selectInput: @escaping (String) -> Bool,
    schedule: @escaping (@escaping () -> Void) -> Void = { action in
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { action() }
    }
  ) {
    self.virtualInput = virtualInput
    self.currentInput = currentInput
    self.selectInput = selectInput
    self.schedule = schedule
  }

  func acquire(for owner: ObjectIdentifier) {
    guard owners.insert(owner).inserted, owners.count == 1, route == nil else { return }
    useVirtualInput()
  }

  func release(for owner: ObjectIdentifier) {
    guard owners.remove(owner) != nil, owners.isEmpty, let route else { return }
    if route.phase == .active { checkRoute(route.id) }
  }

  private func useVirtualInput() {
    guard let previous = currentInput(), previous != virtualInput, selectInput(virtualInput) else { return }
    follow(Route(previousInput: previous, phase: .switching))
  }

  private func follow(_ route: Route) {
    self.route = route
    checkRoute(route.id)
  }

  private func checkRoute(_ id: UUID, remaining: Int = 20) {
    guard let route, route.id == id else { return }
    if let current = currentInput() {
      switch route.phase {
      case .switching:
        if current == virtualInput {
          self.route?.phase = .active
          if owners.isEmpty { restore(route.previousInput) }
          return
        }
        if current != route.previousInput { self.route = nil; return }
      case .active:
        guard owners.isEmpty else { return }
        if current == virtualInput { restore(route.previousInput) }
        else { self.route = nil }
        return
      case .restoring:
        if current != virtualInput {
          self.route = nil
          if current == route.previousInput, !owners.isEmpty { useVirtualInput() }
          return
        }
      }
    }
    // HAL changes can take effect after AudioObjectSetPropertyData returns.
    // In particular, a stop between the request and its completion still restores the input.
    guard remaining > 0 else { self.route = nil; return }
    schedule { [weak self] in self?.checkRoute(id, remaining: remaining - 1) }
  }

  private func restore(_ previous: String) {
    guard selectInput(previous) else { route = nil; return }
    follow(Route(previousInput: previous, phase: .restoring))
  }
}
