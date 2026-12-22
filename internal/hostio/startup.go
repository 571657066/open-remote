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

// StartupTiming contains elapsed milliseconds measured on the host, starting
// at receipt of the connection request. No clock synchronization is needed.
type StartupTiming struct {
	ApprovalSent       int64  `json:"approvalSentMs"`
	Accepted           int64  `json:"acceptedMs"`
	OfferSent          int64  `json:"offerSentMs"`
	AnswerReceived     int64  `json:"answerReceivedMs"`
	PeerConnected      int64  `json:"peerConnectedMs"`
	CaptureReady       *int64 `json:"captureReadyMs,omitempty"`
	FirstEncoded       *int64 `json:"firstEncodedMs,omitempty"`
	FirstSampleWritten *int64 `json:"firstSampleWrittenMs,omitempty"`
}

func (t *StartupTiming) Valid() bool {
	if t == nil {
		return false
	}
	previous := int64(0)
	for _, elapsed := range []int64{t.ApprovalSent, t.Accepted, t.OfferSent, t.AnswerReceived, t.PeerConnected} {
		if elapsed < previous || elapsed > 180_000 {
			return false
		}
		previous = elapsed
	}
	if t.CaptureReady != nil && (*t.CaptureReady < t.PeerConnected || *t.CaptureReady > 180_000) {
		return false
	}
	if t.FirstEncoded == nil || t.FirstSampleWritten == nil {
		return t.FirstEncoded == nil && t.FirstSampleWritten == nil
	}
	return *t.FirstEncoded >= t.PeerConnected && *t.FirstSampleWritten >= *t.FirstEncoded && *t.FirstSampleWritten <= 180_000
}
