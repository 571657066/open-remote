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

package hostio

// RouteTransaction is an experimental, session-loop-owned protocol. It does
// not itself move media, unlock input, or confirm native display. Its caller
// must perform each requested local action and report completion. The old and
// new labels identify authenticated peer connections, not network addresses.
// The normal user interface does not enable this protocol yet.
type RoutePeer uint8

const (
	RouteOld RoutePeer = iota + 1
	RouteNew
)

type RouteAction uint8

const (
	RouteNoAction RouteAction = iota
	RouteActivate
	RouteRestore
	RouteFinalize
	RouteCloseUnused
)

type RouteOutbound struct {
	Peer    RoutePeer
	Message RouteMessage
}

func routeTxnMessage(id, kind string, peer RoutePeer) RouteOutbound {
	return RouteOutbound{Peer: peer, Message: RouteMessage{Kind: kind, Version: 1, ID: id}}
}

// HostRouteTransaction is the decision maker. After sending commit-done it
// may retry completion or become blocked, but it must never decide rollback.
// The application must keep both input and files gated until LocalFinalized.
type HostRouteTransaction struct {
	id    string
	phase string
}

func NewHostRouteTransaction(id string) *HostRouteTransaction {
	if !ValidDisplayID(id) {
		return nil
	}
	return &HostRouteTransaction{id: id, phase: "ready"}
}

func (t *HostRouteTransaction) Phase() string { return t.phase }

func (t *HostRouteTransaction) Begin() bool {
	if t.phase != "ready" {
		return false
	}
	t.phase = "wait-staged"
	return true
}

// Receive accepts only the expected transaction and authenticated connection.
// Returning RouteActivate/RouteRestore/RouteFinalize requires a local action;
// the corresponding Local... method advances only after it really succeeded.
func (t *HostRouteTransaction) Receive(peer RoutePeer, m RouteMessage) RouteAction {
	if m.Version != 1 || m.ID != t.id {
		return RouteNoAction
	}
	if m.Kind == "rollback-request" && peer == RouteOld {
		return t.Rollback()
	}
	switch {
	case t.phase == "wait-staged" && peer == RouteOld && m.Kind == "commit-staged":
		t.phase = "activating"
		return RouteActivate
	case t.phase == "wait-displayed" && peer == RouteNew && m.Kind == "commit-displayed":
		t.phase = "wait-confirmed"
	case t.phase == "wait-confirmed" && peer == RouteNew && m.Kind == "commit-confirmed":
		// This is the irreversible decision point. Never restore the old peer
		// after emitting commit-done; a lost ACK leaves the result pending.
		t.phase = "wait-done-ack"
	case t.phase == "wait-done-ack" && peer == RouteNew && m.Kind == "commit-done-ack":
		t.phase = "finalizing"
		return RouteFinalize
	case t.phase == "wait-rollback-ready" && peer == RouteOld && m.Kind == "rollback-ready":
		t.phase = "wait-rollback-ack"
	case t.phase == "wait-rollback-ack" && peer == RouteOld && m.Kind == "rollback-done-ack":
		t.phase = "finalizing-rollback"
		return RouteFinalize
	case t.phase == "wait-complete-ack" && peer == RouteNew && m.Kind == "commit-complete-ack":
		t.phase = "committed"
		return RouteCloseUnused
	case t.phase == "wait-rollback-complete-ack" && peer == RouteOld && m.Kind == "rollback-complete-ack":
		t.phase = "rolled-back"
		return RouteCloseUnused
	}
	return RouteNoAction
}

func (t *HostRouteTransaction) LocalActivated(ok bool) RouteAction {
	if t.phase != "activating" {
		return RouteNoAction
	}
	if !ok {
		return t.Rollback()
	}
	t.phase = "wait-displayed"
	return RouteNoAction
}

// Rollback is allowed only before the commit decision. The caller must first
// verify the old connection remains usable and restore its ownership.
func (t *HostRouteTransaction) Rollback() RouteAction {
	switch t.phase {
	case "ready", "wait-staged", "activating", "wait-displayed", "wait-confirmed":
		t.phase = "restoring"
		return RouteRestore
	}
	return RouteNoAction
}

func (t *HostRouteTransaction) LocalRestored(ok bool) {
	if t.phase != "restoring" {
		return
	}
	if !ok {
		t.phase = "blocked"
		return
	}
	t.phase = "wait-rollback-ready"
}

func (t *HostRouteTransaction) LocalFinalized(ok bool) {
	switch t.phase {
	case "finalizing":
		if ok {
			t.phase = "wait-complete-ack"
		} else {
			t.phase = "blocked"
		}
	case "finalizing-rollback":
		if ok {
			t.phase = "wait-rollback-complete-ack"
		} else {
			t.phase = "blocked"
		}
	}
}

// Retry returns the currently valid outbound message. Callers retry it on a
// timer and retain terminal outcomes long enough to answer duplicate ACKs.
func (t *HostRouteTransaction) Retry() (RouteOutbound, bool) {
	switch t.phase {
	case "wait-staged":
		return routeTxnMessage(t.id, "commit-prepare", RouteOld), true
	case "wait-displayed":
		return routeTxnMessage(t.id, "commit-activated", RouteOld), true
	case "wait-confirmed":
		return routeTxnMessage(t.id, "commit-confirm", RouteNew), true
	case "wait-done-ack":
		return routeTxnMessage(t.id, "commit-done", RouteNew), true
	case "wait-complete-ack":
		return routeTxnMessage(t.id, "commit-complete", RouteNew), true
	case "committed":
		return routeTxnMessage(t.id, "commit-received", RouteNew), true
	case "wait-rollback-ready":
		return routeTxnMessage(t.id, "rollback", RouteOld), true
	case "wait-rollback-ack":
		return routeTxnMessage(t.id, "rollback-done", RouteOld), true
	case "wait-rollback-complete-ack":
		return routeTxnMessage(t.id, "rollback-complete", RouteOld), true
	case "rolled-back":
		return routeTxnMessage(t.id, "rollback-received", RouteOld), true
	}
	return RouteOutbound{}, false
}

// ViewerRouteTransaction advances on native display evidence only after the
// corresponding complete, marked IDR has actually reached its output.
// An ACK from Go's RTP assembler alone is not native display evidence.
type ViewerRouteTransaction struct {
	id              string
	phase           string
	commitFrame     bool
	commitDisplayed bool
	commitVote      bool
	rollbackFrame   bool
}

func NewViewerRouteTransaction(id string) *ViewerRouteTransaction {
	if !ValidDisplayID(id) {
		return nil
	}
	return &ViewerRouteTransaction{id: id, phase: "ready"}
}

func (t *ViewerRouteTransaction) Phase() string { return t.phase }

func (t *ViewerRouteTransaction) Receive(peer RoutePeer, m RouteMessage) RouteAction {
	if m.Version != 1 || m.ID != t.id {
		return RouteNoAction
	}
	if m.Kind == "rollback" && peer == RouteOld {
		switch t.phase {
		case "ready", "activating", "wait-staged-display", "wait-host-activation", "wait-commit-display", "wait-confirm", "wait-done", "request-rollback":
			t.phase = "restoring"
			return RouteRestore
		}
		return RouteNoAction
	}
	switch {
	case t.phase == "ready" && peer == RouteOld && m.Kind == "commit-prepare":
		t.phase = "activating"
		return RouteActivate
	case t.phase == "wait-host-activation" && peer == RouteOld && m.Kind == "commit-activated":
		if t.commitDisplayed {
			t.phase = "wait-confirm"
		} else {
			t.phase = "wait-commit-display"
		}
	case t.phase == "wait-confirm" && peer == RouteNew && m.Kind == "commit-confirm":
		t.commitVote = true
		t.phase = "wait-done"
	case t.phase == "wait-done" && peer == RouteNew && m.Kind == "commit-done":
		t.phase = "wait-complete"
	case t.phase == "request-rollback" && t.commitVote && peer == RouteNew && m.Kind == "commit-done":
		// A rollback request races the coordinator's decision. Once our vote
		// was sent, a decided commit takes precedence over that request.
		t.phase = "wait-complete"
	case t.phase == "wait-complete" && peer == RouteNew && m.Kind == "commit-complete":
		t.phase = "finalizing"
		return RouteFinalize
	case t.phase == "wait-rollback-done" && peer == RouteOld && m.Kind == "rollback-done":
		t.phase = "wait-rollback-complete"
	case t.phase == "wait-rollback-complete" && peer == RouteOld && m.Kind == "rollback-complete":
		t.phase = "finalizing-rollback"
		return RouteFinalize
	case t.phase == "wait-final-received" && peer == RouteNew && m.Kind == "commit-received":
		t.phase = "committed"
	case t.phase == "wait-rollback-received" && peer == RouteOld && m.Kind == "rollback-received":
		t.phase = "rolled-back"
	}
	return RouteNoAction
}

func (t *ViewerRouteTransaction) LocalActivated(ok bool) {
	if t.phase != "activating" {
		return
	}
	if !ok {
		t.phase = "request-rollback"
		return
	}
	t.phase = "wait-staged-display"
}

// StagedDisplayed acknowledges the cached IDR only after the native renderer
// has displayed it. The caller binds this event to the current transaction.
func (t *ViewerRouteTransaction) StagedDisplayed(id string) bool {
	if id != t.id || t.phase != "wait-staged-display" {
		return false
	}
	t.phase = "wait-host-activation"
	return true
}

// ObserveFrame is called only after successful output of a complete access
// unit, never just upon receipt of an RTP packet.
func (t *ViewerRouteTransaction) ObserveFrame(frame []byte) bool {
	if !ContainsIDR(frame) {
		return false
	}
	id, phase := RouteFrameID(frame)
	if id != t.id {
		return false
	}
	switch {
	case phase == "commit" && (t.phase == "wait-host-activation" || t.phase == "wait-commit-display"):
		t.commitFrame = true
		return true
	case phase == "rollback" && t.phase == "wait-rollback-display":
		t.rollbackFrame = true
		return true
	}
	return false
}

// Displayed must come from the native decoder/display after ObserveFrame. A
// premature or mismatched acknowledgement does not advance the transaction.
func (t *ViewerRouteTransaction) Displayed(id, phase string) bool {
	if id != t.id {
		return false
	}
	switch {
	case phase == "commit" && (t.phase == "wait-host-activation" || t.phase == "wait-commit-display") && t.commitFrame:
		t.commitDisplayed = true
		if t.phase == "wait-commit-display" {
			t.phase = "wait-confirm"
		}
		return true
	case phase == "rollback" && t.phase == "wait-rollback-display" && t.rollbackFrame:
		t.phase = "wait-rollback-done"
		return true
	}
	return false
}

func (t *ViewerRouteTransaction) RequestRollback() {
	switch t.phase {
	case "ready", "activating", "wait-staged-display", "wait-host-activation", "wait-commit-display", "wait-confirm", "wait-done":
		t.phase = "request-rollback"
	}
}

func (t *ViewerRouteTransaction) LocalRestored(ok bool) {
	if t.phase != "restoring" {
		return
	}
	if !ok {
		t.phase = "blocked"
		return
	}
	t.phase = "wait-rollback-display"
}

func (t *ViewerRouteTransaction) LocalFinalized(ok bool) {
	switch t.phase {
	case "finalizing":
		if ok {
			t.phase = "wait-final-received"
		} else {
			t.phase = "blocked"
		}
	case "finalizing-rollback":
		if ok {
			t.phase = "wait-rollback-received"
		} else {
			t.phase = "blocked"
		}
	}
}

func (t *ViewerRouteTransaction) Retry() (RouteOutbound, bool) {
	switch t.phase {
	case "wait-host-activation":
		return routeTxnMessage(t.id, "commit-staged", RouteOld), true
	case "wait-confirm":
		return routeTxnMessage(t.id, "commit-displayed", RouteNew), true
	case "wait-done":
		return routeTxnMessage(t.id, "commit-confirmed", RouteNew), true
	case "wait-complete":
		return routeTxnMessage(t.id, "commit-done-ack", RouteNew), true
	case "wait-final-received":
		return routeTxnMessage(t.id, "commit-complete-ack", RouteNew), true
	case "request-rollback":
		return routeTxnMessage(t.id, "rollback-request", RouteOld), true
	case "wait-rollback-done":
		return routeTxnMessage(t.id, "rollback-ready", RouteOld), true
	case "wait-rollback-complete":
		return routeTxnMessage(t.id, "rollback-done-ack", RouteOld), true
	case "wait-rollback-received":
		return routeTxnMessage(t.id, "rollback-complete-ack", RouteOld), true
	}
	return RouteOutbound{}, false
}
